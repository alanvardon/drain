import SwiftUI

// MARK: - Apps

struct AppsView: View {
    @Environment(Monitor.self) private var m
    @State private var showIdle = false

    private var shown: [AppGroup] {
        showIdle ? m.apps : m.apps.filter { $0.cpu >= 0.5 || $0.memoryMB >= 200 || $0.safety == .safe }
    }

    var body: some View {
        ScrollView {
            GlassEffectContainer(spacing: 6) {
                LazyVStack(spacing: 10) {
                    HStack {
                        Text("\(shown.count) of \(m.apps.count) apps and tools, grouped with their helper processes")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("Show idle", isOn: $showIdle).toggleStyle(.switch).controlSize(.small)
                    }
                    .padding(.horizontal, 4)
                    ForEach(shown) { AppRow(group: $0) }
                }
            }
            .padding(24)
        }
    }
}

struct AppRow: View {
    @Environment(Monitor.self) private var m
    let group: AppGroup
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 12)
                ProcIcon(path: group.iconPath, isSystem: group.isSystem, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).font(.headline).lineLimit(1)
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                UsageBar(value: group.cpu, max: m.maxAppCPU, tint: cpuTint(group.cpu))
                    .frame(width: 110)
                Metric(value: Fmt.pct(group.cpu), label: "CPU").frame(width: 60, alignment: .trailing)
                Metric(value: Fmt.watts(group.watts), label: "Est. power").frame(width: 70, alignment: .trailing)
                Metric(value: Fmt.mem(group.memoryMB), label: "Memory").frame(width: 72, alignment: .trailing)
                quitControl.frame(width: 78, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy) { expanded.toggle() } }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(expanded ? "Collapse processes" : "Show processes")

            if expanded {
                Divider().padding(.horizontal, 16)
                VStack(spacing: 0) {
                    ForEach(group.processes) { ProcessLine(p: $0) }
                }
                .padding(.vertical, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private var summary: String {
        let n = group.processes.count
        var parts = ["\(n) process\(n == 1 ? "" : "es")"]
        if group.isSystem { parts.append("macOS") }
        if group.safety == .safe { parts.append("dev leftover") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var quitControl: some View {
        if group.safety == .protected {
            SafetyBadge(safety: .protected, reason: group.processes.first?.reason ?? "")
        } else {
            Button("Quit") { m.requestQuit(group: group) }
                .buttonStyle(.glass)
                .controlSize(.small)
        }
    }
}

struct ProcessLine: View {
    let p: ProcInfo

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(p.subtitle ?? p.name).font(.callout).lineLimit(1)
                Text("pid \(p.pid) · up \(Fmt.duration(p.runningFor))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            SafetyBadge(safety: p.safety, reason: p.reason)
            Text(Fmt.pct(p.cpu)).monospacedDigit().frame(width: 60, alignment: .trailing)
            Text(Fmt.watts(p.watts)).monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
            Text(Fmt.mem(p.memoryMB)).monospacedDigit().foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
            QuitButton(p: p).frame(width: 78, alignment: .trailing)
        }
        .font(.callout)
        .padding(.leading, 74)
        .padding(.trailing, 16)
        .padding(.vertical, 5)
    }
}

// MARK: - Processes table

struct ProcessesView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", mine = "Mine", quittable = "Quittable", leftovers = "Leftovers"
        var id: String { rawValue }
    }

    @Environment(Monitor.self) private var m
    @State private var sort = [KeyPathComparator(\ProcInfo.cpu, order: .reverse)]
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var selection = Set<Int32>()

    private var rows: [ProcInfo] {
        m.processes.filter { p in
            switch filter {
            case .all: true
            case .mine: p.isOwn
            case .quittable: p.safety != .protected
            case .leftovers: p.isLeftover
            }
        }
        .filter { p in
            query.isEmpty
                || p.title.localizedCaseInsensitiveContains(query)
                || p.name.localizedCaseInsensitiveContains(query)
                || (p.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
                || String(p.pid) == query
        }
        .sorted(using: sort)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("Filter", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
                Spacer()
                Text("\(rows.count) processes").font(.callout).foregroundStyle(.secondary)
            }

            table
                .scrollContentBackground(.hidden)
                .padding(6)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
        }
        .padding(24)
        .searchable(text: $query, placement: .toolbar, prompt: "Search processes")
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            TableColumn("Process", value: \.title) { p in
                HStack(spacing: 8) {
                    ProcIcon(path: p.appPath ?? p.path, isSystem: !p.isOwn, size: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(p.title).lineLimit(1)
                        if let s = p.subtitle {
                            Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .help(p.path)
            }
            .width(min: 200, ideal: 300)

            TableColumn("CPU", value: \.cpu) { p in
                Text(Fmt.pct(p.cpu)).monospacedDigit().foregroundStyle(p.cpu >= 50 ? cpuTint(p.cpu) : .primary)
            }
            .width(64)

            TableColumn("Est. power", value: \.wattsSort) { p in
                Text(Fmt.watts(p.watts)).monospacedDigit().foregroundStyle(.secondary)
                    .help("CPU energy from macOS counters. Excludes GPU and display. Only shown for your own processes.")
            }
            .width(72)

            TableColumn("Memory", value: \.memoryMB) { p in
                Text(Fmt.mem(p.memoryMB)).monospacedDigit()
            }
            .width(76)

            TableColumn("Running", value: \.runningSort) { p in
                Text(Fmt.duration(p.runningFor)).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(84)

            TableColumn("PID", value: \.pidSort) { p in
                Text(String(p.pid)).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(56)

            TableColumn("Safety", value: \.safetyRank) { p in
                SafetyBadge(safety: p.safety, reason: p.reason)
            }
            .width(90)

            TableColumn("") { p in
                QuitButton(p: p)
            }
            .width(70)
        }
        .contextMenu(forSelectionType: Int32.self) { ids in
            let picked = m.processes.filter { ids.contains($0.pid) }
            let quittable = picked.filter { $0.safety != .protected }
            Button("Quit \(quittable.count == 1 ? quittable[0].title : "\(quittable.count) processes")…") {
                m.requestQuit(quittable)
            }
            .disabled(quittable.isEmpty)
            Button("Force Quit…") { m.requestQuit(quittable, force: true) }
                .disabled(quittable.isEmpty)
            Divider()
            if let p = picked.first, p.path.hasPrefix("/") {
                Button("Show in Finder") {
                    NSWorkspace.shared.selectFile(p.appPath ?? p.path, inFileViewerRootedAtPath: "")
                }
            }
            if let p = picked.first {
                Button("Copy Command Line") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(p.args.isEmpty ? p.path : p.args.joined(separator: " "), forType: .string)
                }
            }
        }
    }
}

// MARK: - Clean up

struct CleanupView: View {
    @Environment(Monitor.self) private var m

    private var busyOwn: [AppGroup] {
        m.apps.filter { $0.safety == .caution && $0.cpu >= 20 }
    }

    var body: some View {
        ScrollView {
            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 16) {
                    header

                    if m.leftovers.isEmpty {
                        ContentUnavailableView("Nothing to clean up", systemImage: "checkmark.circle",
                                               description: Text("No dev servers, test runners or automation browsers are running."))
                            .glassCard(padding: 30)
                    } else {
                        ForEach(m.leftovers) { LeftoverRow(tree: $0) }
                    }

                    if !busyOwn.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Busy apps you could quit", systemImage: "flame")
                                .font(.headline)
                            Text("Not leftovers, so Drain asks the app to quit normally and it can save your work.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                        ForEach(busyOwn) { AppRow(group: $0) }
                    }
                }
            }
            .padding(24)
        }
    }

    private var header: some View {
        let all = m.leftovers.flatMap(\.members)
        let cpu = all.reduce(0) { $0 + $1.cpu }
        let mem = all.reduce(0) { $0 + $1.memoryMB }
        return HStack(spacing: 18) {
            Image(systemName: "sparkles")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(LinearGradient(colors: [.green, .teal], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: .rect(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 4) {
                Text("Dev leftovers").font(.title2.weight(.semibold))
                Text(m.leftovers.isEmpty
                     ? "Dev servers, test runners and browser-automation helpers appear here."
                     : "\(m.leftovers.count) running, using \(Fmt.pct(cpu)) CPU and \(Fmt.mem(mem)). They're safe to stop and easy to restart.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !m.leftovers.isEmpty {
                Button {
                    m.requestQuit(all, label: "all \(m.leftovers.count) dev leftovers")
                } label: {
                    Label("Quit all", systemImage: "xmark.circle.fill")
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
                .controlSize(.large)
            }
        }
        .glassCard(padding: 22, radius: 26)
    }
}

struct LeftoverRow: View {
    @Environment(Monitor.self) private var m
    let tree: LeftoverTree

    var body: some View {
        HStack(spacing: 14) {
            ProcIcon(path: tree.root.appPath ?? tree.root.path, isSystem: false, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(tree.root.title).font(.headline)
                    if let loc = tree.location {
                        Text(loc)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.blue.opacity(0.14), in: Capsule())
                    }
                    ForEach(tree.ports, id: \.self) { port in
                        Text(":\(port)")
                            .font(.caption.monospaced())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.purple.opacity(0.14), in: Capsule())
                    }
                    if tree.root.isOrphan {
                        Text("orphaned")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.orange.opacity(0.14), in: Capsule())
                    }
                }
                Text(tree.root.reason).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Text("\(tree.members.count) process\(tree.members.count == 1 ? "" : "es") · up \(Fmt.duration(tree.root.runningFor)) · pid \(tree.root.pid)")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 12)
            Metric(value: Fmt.pct(tree.cpu), label: "CPU").frame(width: 60, alignment: .trailing)
            Metric(value: Fmt.mem(tree.memoryMB), label: "Memory").frame(width: 72, alignment: .trailing)
            if tree.members.contains(where: { m.isStuck($0.pid) }) {
                Button("Force") { m.requestQuit(tree.members, force: true, label: tree.root.title) }
                    .buttonStyle(.glassProminent).tint(.red)
            } else if tree.members.contains(where: { m.quitting[$0.pid] != nil }) {
                ProgressView().controlSize(.small).frame(width: 60)
            } else {
                Button("Quit") { m.requestQuit(tree.members, label: tree.root.title) }
                    .buttonStyle(.glass)
            }
        }
        .glassCard(padding: 16, radius: 18)
    }
}

// MARK: - Sleep blockers

struct SleepView: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        ScrollView {
            GlassEffectContainer(spacing: 6) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Apps can ask macOS not to sleep. powerd's \"Prevent sleep while display is on\" is normal.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    if m.assertions.isEmpty {
                        ContentUnavailableView("Nothing is keeping your Mac awake", systemImage: "moon.zzz",
                                               description: Text("Your Mac can sleep normally."))
                            .glassCard(padding: 30)
                    }
                    ForEach(m.assertions) { a in
                        let proc = m.processes.first { $0.pid == a.pid }
                        HStack(spacing: 14) {
                            ProcIcon(path: proc?.appPath ?? proc?.path, isSystem: !(proc?.isOwn ?? false), size: 30)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(a.processName).font(.headline)
                                Text(a.name.isEmpty ? a.type : a.name)
                                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Text(Fmt.assertion(a.type))
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.indigo.opacity(0.15), in: Capsule())
                            if let proc { QuitButton(p: proc) }
                        }
                        .glassCard(padding: 16, radius: 18)
                    }
                }
            }
            .padding(24)
        }
    }
}
