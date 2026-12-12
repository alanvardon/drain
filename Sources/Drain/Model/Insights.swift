import Foundation
import SwiftUI

struct Insight: Identifiable {
    enum Severity { case high, medium, info, good }
    enum Action {
        case show(SidebarItem)
        case quit([ProcInfo])
    }

    let id: String
    let severity: Severity
    let symbol: String
    let title: String
    let detail: String
    var action: Action?
    var actionLabel: String?

    var color: Color {
        switch severity {
        case .high: .red
        case .medium: .orange
        case .info: .blue
        case .good: .green
        }
    }
}

/// Plain-language explanations of why the battery is draining.
enum InsightBuilder {
    static func build(processes: [ProcInfo], apps: [AppGroup], leftovers: [LeftoverTree],
                      battery: BatteryInfo?, system: SystemInfo, assertions: [SleepAssertion]) -> [Insight] {
        var out: [Insight] = []

        // Long-running hot processes
        let hot = processes
            .filter { $0.isOwn && $0.cpu >= 40 && ($0.runningFor ?? 0) >= 600 && !$0.isLeftover }
            .prefix(3)
        for p in hot {
            let label = p.role.map { "\(p.title) (\($0))" } ?? p.title
            var detail = "Busy for \(Fmt.duration(p.runningFor)). "
            var action: Insight.Action?
            var actionLabel: String?
            switch p.role {
            case "GPU":
                detail += "A tab is redrawing constantly (3D, video or animation). Open the browser's Task Manager (Window ▸ Task Manager in Chrome), sort by CPU and close the top tab."
            case "Tab":
                detail += "One page is busy. Quitting this process closes that tab."
                action = .quit([p]); actionLabel = "Close tab"
            default:
                detail += "If you're not using it, quitting it will help battery life."
                action = .quit([p]); actionLabel = "Quit"
            }
            out.append(Insight(id: "hot-\(p.pid)", severity: p.cpu >= 80 ? .high : .medium,
                               symbol: "flame.fill", title: "\(label) at \(Fmt.pct(p.cpu)) CPU",
                               detail: detail, action: action, actionLabel: actionLabel))
        }

        if let k = processes.first(where: { $0.pid == 0 }), k.cpu >= 40 {
            out.append(Insight(id: "kernel", severity: .medium, symbol: "thermometer.high",
                               title: "macOS is throttling (kernel_task \(Fmt.pct(k.cpu)))",
                               detail: "A side effect of heat or sustained load, not a cause. It drops once the busy processes calm down."))
        }

        if system.thermal == .serious || system.thermal == .critical {
            out.append(Insight(id: "thermal", severity: .high, symbol: "thermometer.sun.fill",
                               title: "Your Mac is running hot",
                               detail: "macOS is slowing the CPU to cool down, which costs both speed and battery."))
        }

        if !leftovers.isEmpty {
            let cpu = leftovers.reduce(0) { $0 + $1.cpu }
            let mem = leftovers.reduce(0) { $0 + $1.memoryMB }
            let kinds = Array(Set(leftovers.map(\.root.title))).sorted().prefix(3).joined(separator: ", ")
            out.append(Insight(id: "leftovers", severity: cpu > 20 ? .medium : .info, symbol: "sparkles",
                               title: "\(leftovers.count) dev leftover\(leftovers.count == 1 ? "" : "s") still running",
                               detail: "\(kinds): \(Fmt.pct(cpu)) CPU and \(Fmt.mem(mem)) of memory. They keep the CPU from going idle.",
                               action: .show(.cleanup), actionLabel: "Review"))
        }

        if let vm = processes.first(where: { $0.title == "Virtual machine" }), vm.memoryMB > 2048 {
            out.append(Insight(id: "vm", severity: .info, symbol: "shippingbox.fill",
                               title: "A virtual machine holds \(Fmt.mem(vm.memoryMB))",
                               detail: "Usually Docker Desktop, running for \(Fmt.duration(vm.runningFor)). Quit Docker when you're not using containers."))
        }

        let blockers = assertions.filter { a in
            !["powerd", "WindowServer", "coreaudiod"].contains(a.processName)
                && (a.type.contains("Sleep") || a.type.contains("Idle"))
        }
        if !blockers.isEmpty {
            let names = Array(Set(blockers.map(\.processName))).sorted().prefix(3).joined(separator: ", ")
            out.append(Insight(id: "sleep", severity: .info, symbol: "moon.zzz.fill",
                               title: "\(names) \(blockers.count == 1 ? "is" : "are") keeping your Mac awake",
                               detail: "The Mac can't idle-sleep while this is active.",
                               action: .show(.sleep), actionLabel: "Review"))
        }

        if system.swapUsedGB > 1 {
            out.append(Insight(id: "swap", severity: .info, symbol: "memorychip",
                               title: "Using \(String(format: "%.1f", system.swapUsedGB)) GB of swap",
                               detail: "Memory is tight, so macOS swaps to disk, and that costs energy. Close heavy apps or restart."))
        }

        if system.uptime > 14 * 86_400 {
            out.append(Insight(id: "uptime", severity: .info, symbol: "arrow.clockwise",
                               title: "Up for \(Fmt.duration(system.uptime))",
                               detail: "A restart clears leftover processes, swap and stuck background work."))
        }

        if let b = battery, b.healthPercent > 0, b.healthPercent < 80 {
            out.append(Insight(id: "health", severity: .medium, symbol: "battery.25percent",
                               title: "Battery health \(Int(b.healthPercent.rounded()))%",
                               detail: "The battery holds noticeably less charge than new. Consider a service check."))
        }

        if out.isEmpty {
            out.append(Insight(id: "ok", severity: .good, symbol: "checkmark.circle.fill",
                               title: "Nothing unusual",
                               detail: "No runaway processes or leftovers right now."))
        }
        return out
    }
}

enum Fmt {
    static func pct(_ v: Double) -> String {
        v >= 10 ? String(format: "%.0f%%", v) : String(format: "%.1f%%", v)
    }

    static func mem(_ mb: Double) -> String {
        mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }

    static func watts(_ w: Double?) -> String {
        guard let w else { return "—" }
        if w < 0.05 { return "0 W" }
        return w >= 10 ? String(format: "%.0f W", w) : String(format: "%.1f W", w)
    }

    static func duration(_ t: TimeInterval?) -> String {
        guard let t else { return "—" }
        let s = Int(t)
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return h > 0 ? "\(d) d \(h) h" : "\(d) d" }
        if h > 0 { return m > 0 ? "\(h) h \(m) min" : "\(h) h" }
        if m > 0 { return "\(m) min" }
        return "\(s) s"
    }

    static func minutes(_ m: Int) -> String {
        m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }

    static func thermal(_ t: ProcessInfo.ThermalState) -> String {
        switch t {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }

    static func assertion(_ type: String) -> String {
        switch type {
        case "PreventUserIdleSystemSleep", "NoIdleSleepAssertion": "Keeps Mac awake"
        case "PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion": "Keeps display on"
        case "PreventSystemSleep": "Blocks all sleep"
        case "BackgroundTask": "Background task"
        case "NetworkClientActive": "Network activity"
        case "ExternalMedia": "External media"
        default: type
        }
    }
}
