import Foundation

/// Decides what each process is, what to call it, and whether quitting it is safe.
/// Rule of thumb: Drain never touches processes owned by another user or macOS
/// itself, and only calls something "safe" when it is a recognisable dev tool.
enum Classifier {
    static let criticalNames: Set<String> = [
        "WindowServer", "loginwindow", "Finder", "Dock", "SystemUIServer", "ControlCenter",
        "launchd", "kernel_task", "NotificationCenter", "Spotlight", "coreaudiod", "WindowManager",
        "TextInputMenuAgent", "universalaccessd", "talagent", "cfprefsd", "distnoted",
    ]

    static let systemPrefixes = [
        "/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/usr/bin/", "/bin/",
    ]

    static func annotate(_ procs: inout [ProcInfo], selfPid: Int32, me: UInt32) {
        let parentOf = Dictionary(procs.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })

        var selfChain: Set<Int32> = [selfPid]
        var cur = selfPid
        for _ in 0..<32 {
            guard let p = parentOf[cur], p > 1 else { break }
            selfChain.insert(p)
            cur = p
        }

        for i in procs.indices { classify(&procs[i], selfChain: selfChain, me: me) }

        // Children of a dev leftover (esbuild under vite, helpers under an
        // automated browser) are leftovers too.
        let roots = Set(procs.filter(\.isLeftover).map(\.pid))
        let titleOf = Dictionary(procs.map { ($0.pid, $0.title) }, uniquingKeysWith: { a, _ in a })
        for i in procs.indices where !procs[i].isLeftover && procs[i].uid == me && procs[i].safety != .protected {
            var p = procs[i].ppid
            for _ in 0..<32 {
                if roots.contains(p) {
                    procs[i].isLeftover = true
                    procs[i].safety = .safe
                    procs[i].reason = "Helper of \(titleOf[p] ?? "a dev tool"). Stops with it."
                    procs[i].groupKey = "dev:\(titleOf[p] ?? procs[i].title)"
                    break
                }
                guard let next = parentOf[p], next > 1 else { break }
                p = next
            }
        }
    }

    private static func classify(_ p: inout ProcInfo, selfChain: Set<Int32>, me: UInt32) {
        let args = p.args
        p.role = role(args)
        // Electron apps (VS Code, Slack…) use "renderer" for windows, not tabs.
        let browsers = ["Chrome", "Brave", "Edge", "Arc", "Chromium", "Vivaldi", "Opera"]
        if p.role == "Tab", !browsers.contains(where: { p.path.contains($0) }) { p.role = "Window" }

        if let r = p.path.range(of: ".app/") {
            let appPath = String(p.path[..<r.lowerBound]) + ".app"
            p.appPath = appPath
            p.appName = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        }

        // Titles
        if let appName = p.appName {
            p.title = appName
            if let role = p.role {
                p.subtitle = role
            } else if p.name != appName {
                p.subtitle = p.name
            }
        } else if p.name.contains("Virtualization.VirtualMachine") {
            p.title = "Virtual machine"
            p.subtitle = "Docker or another VM app"
        } else if p.pid == 0 {
            p.title = "kernel_task"
            p.subtitle = "macOS kernel"
        } else if p.name.range(of: #"^\d+(\.\d+)+$"#, options: .regularExpression) != nil {
            // Version-named binaries, e.g. ~/.local/share/claude/versions/2.1.346
            let parts = p.path.split(separator: "/")
            if let v = parts.firstIndex(of: "versions"), v > 0 {
                let tool = String(parts[v - 1])
                p.title = tool == "claude" ? "Claude Code" : tool
            } else {
                p.title = p.name
            }
            p.subtitle = "v\(p.name)"
        } else {
            p.title = p.name
        }
        p.location = location(args)

        // Safety
        let tool = devTool(name: p.name, args: args)

        if selfChain.contains(p.pid) {
            p.safety = .protected
            p.reason = "Runs Drain."
        } else if p.uid != me {
            p.safety = .protected
            p.reason = p.pid == 0 ? "The macOS kernel. High CPU here usually means macOS is managing heat."
                                  : "Owned by macOS or another user."
        } else if let tool {
            p.safety = .safe
            p.isLeftover = true
            p.title = tool.title
            p.subtitle = [p.location, p.ports.isEmpty ? nil : p.ports.map { ":\($0)" }.joined(separator: " ")]
                .compactMap { $0 }.joined(separator: " · ")
            if p.subtitle?.isEmpty == true { p.subtitle = nil }
            p.reason = tool.reason
            if p.ppid == 1 {
                p.isOrphan = true
                p.reason = "Orphaned: whatever started it has exited. " + tool.reason
            }
        } else if criticalNames.contains(p.name) {
            p.safety = .protected
            p.reason = "Core macOS process."
        } else if systemPrefixes.contains(where: { p.path.hasPrefix($0) }) {
            p.safety = .protected
            p.reason = "Part of macOS."
        } else if (p.name == "node" || p.name == "npm") && p.ppid == 1 {
            p.safety = .safe
            p.isLeftover = true
            p.isOrphan = true
            p.reason = "Orphaned Node process: whatever started it has exited."
        } else {
            p.safety = .caution
            switch p.role {
            case "GPU":
                p.reason = "The browser restarts its GPU process at once. Close the busy tab instead."
            case "Tab":
                p.reason = "Closes the tab(s) this process draws. The tab shows a crash page."
            case "Extension":
                p.reason = "Disables a browser extension until the browser restarts."
            default:
                if p.name == "claude" || p.title == "Claude Code" {
                    p.reason = "A Claude Code session. Quitting ends it."
                } else if p.appPath != nil {
                    p.reason = "Part of \(p.appName ?? "an app"). Unsaved work may be lost."
                } else {
                    p.reason = "Your process. Quitting may lose unsaved work."
                }
            }
        }

        p.groupKey = p.appPath.map { "app:\($0)" }
            ?? (p.isLeftover ? "dev:\(p.title)" : "proc:\(p.title)")
    }

    static func role(_ args: [String]) -> String? {
        guard let typeArg = args.first(where: { $0.hasPrefix("--type=") }) else { return nil }
        let type = typeArg.dropFirst("--type=".count)
        switch type {
        case "gpu-process": return "GPU"
        case "renderer":
            return args.contains("--extension-process") ? "Extension" : "Tab"
        case "utility":
            let sub = args.first(where: { $0.hasPrefix("--utility-sub-type=") })?.lowercased() ?? ""
            if sub.contains("network") { return "Network" }
            if sub.contains("audio") { return "Audio" }
            if sub.contains("storage") { return "Storage" }
            if sub.contains("video") { return "Video" }
            return "Utility"
        case "crashpad-handler": return "Crash reporter"
        default: return String(type)
        }
    }

    static func devTool(name: String, args: [String]) -> (title: String, reason: String)? {
        let joined = args.joined(separator: " ")
        if joined.contains("playwright-mcp") || joined.contains("@playwright/mcp") {
            return ("Playwright MCP", "Browser-automation server for an AI agent. Safe to stop. The agent that started it loses browser tools.")
        }
        if joined.contains("node_modules/.bin/vite") || joined.contains("npm exec vite") {
            return ("Vite dev server", "Local web dev server. Safe to stop. Restart it with npm run dev.")
        }
        if joined.contains("vitest") {
            return ("Vitest", "Test runner. Safe to stop.")
        }
        if name == "esbuild" || (joined.contains("esbuild") && joined.contains("--service")) {
            return ("esbuild", "Bundler helper. Safe to stop.")
        }
        if joined.contains("tsc") && joined.contains("--watch") {
            return ("TypeScript watcher", "Type-checker in watch mode. Safe to stop.")
        }
        if isAutomatedBrowser(args) {
            return ("Automated browser", "A browser driven by Playwright, not your everyday browser. Safe to stop.")
        }
        if name == "caffeinate" {
            return ("caffeinate", "Keeps the Mac awake. Stopping it lets the Mac sleep normally.")
        }
        return nil
    }

    static func isAutomatedBrowser(_ args: [String]) -> Bool {
        args.contains { a in
            a == "--enable-automation"
                || a.hasPrefix("--remote-debugging-pipe")
                || a.hasPrefix("--remote-debugging-port")
                || (a.hasPrefix("--user-data-dir=") && (a.contains("playwright") || a.contains("/var/folders/")))
        }
    }

    /// Short hint at where a dev process lives, e.g. a worktree name.
    static func location(_ args: [String]) -> String? {
        for a in args {
            if let r = a.range(of: "/.claude/worktrees/"),
               let first = a[r.upperBound...].split(separator: "/").first {
                return String(first)
            }
        }
        for a in args {
            for marker in ["/Programming/", "/private/tmp/", "/Projects/", "/Developer/"] {
                if let r = a.range(of: marker), let first = a[r.upperBound...].split(separator: "/").first,
                   !first.hasPrefix(".") {
                    return String(first)
                }
            }
        }
        return nil
    }
}

enum Grouping {
    static func apps(from procs: [ProcInfo], me: UInt32) -> [AppGroup] {
        var buckets: [String: [ProcInfo]] = [:]
        let dockerKey = procs.first { $0.appPath?.hasSuffix("/Docker.app") == true }?.groupKey
        for p in procs {
            var key = p.groupKey
            if let dockerKey, p.title == "Virtual machine" { key = dockerKey }
            buckets[key, default: []].append(p)
        }

        return buckets.map { key, ps -> AppGroup in
            let first = ps.first { $0.appPath != nil } ?? ps[0]
            let appPath = first.appPath
            let mainPid = appPath.flatMap { ap in ps.first { $0.path.hasPrefix(ap + "/Contents/MacOS/") }?.pid }
            let watts = ps.compactMap(\.watts)
            let safety: Safety
            if ps.allSatisfy({ $0.safety == .protected }) {
                safety = .protected
            } else if ps.allSatisfy(\.isLeftover) {
                safety = .safe
            } else {
                safety = .caution
            }
            return AppGroup(
                id: key,
                name: appPath != nil ? (first.appName ?? first.title) : first.title,
                appPath: appPath,
                iconPath: appPath ?? (first.path.hasPrefix("/") ? first.path : nil),
                isSystem: first.uid != me,
                processes: ps.sorted { $0.cpu > $1.cpu },
                cpu: ps.reduce(0) { $0 + $1.cpu },
                memoryMB: ps.reduce(0) { $0 + $1.memoryMB },
                watts: watts.isEmpty ? nil : watts.reduce(0, +),
                mainPid: mainPid,
                safety: safety
            )
        }
        .sorted { $0.cpu > $1.cpu }
    }

    static func leftovers(from procs: [ProcInfo]) -> [LeftoverTree] {
        let byPid = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let lefts = procs.filter(\.isLeftover)
        let leftSet = Set(lefts.map(\.pid))

        func root(of p: ProcInfo) -> Int32 {
            var cur = p
            for _ in 0..<32 {
                guard leftSet.contains(cur.ppid), let parent = byPid[cur.ppid] else { break }
                cur = parent
            }
            return cur.pid
        }

        var trees: [Int32: [ProcInfo]] = [:]
        for p in lefts { trees[root(of: p), default: []].append(p) }
        return trees.compactMap { rootPid, members in
            byPid[rootPid].map { LeftoverTree(root: $0, members: members) }
        }
        .sorted { $0.cpu == $1.cpu ? $0.memoryMB > $1.memoryMB : $0.cpu > $1.cpu }
    }
}
