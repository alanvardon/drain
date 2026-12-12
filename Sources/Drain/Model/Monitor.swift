import SwiftUI
import AppKit

struct KillRequest: Identifiable {
    let id = UUID()
    let targets: [ProcInfo]
    let force: Bool
    let appPid: Int32?
    let title: String
    let message: String
}

@MainActor
@Observable
final class Monitor {
    /// One app-wide instance. Views read it directly instead of through the SwiftUI
    /// environment: an environment lookup that misses (seen in table cells and
    /// menus) is a fatal assertion, while a direct reference can't miss.
    static let shared = Monitor()

    var battery: BatteryInfo?
    var system = SystemInfo()
    var processes: [ProcInfo] = []
    var apps: [AppGroup] = []
    var leftovers: [LeftoverTree] = []
    var assertions: [SleepAssertion] = []
    var insights: [Insight] = []
    var powerHistory: [Sample] = []
    var cpuHistory: [Sample] = []

    var selection: SidebarItem? = .overview
    var interval: Double = UserDefaults.standard.object(forKey: "interval") as? Double ?? 2 {
        didSet { UserDefaults.standard.set(interval, forKey: "interval") }
    }
    var isPaused = false
    var quitting: [Int32: Date] = [:]
    var killRequest: KillRequest?
    var lastUpdate: Date?
    var isThrottledInBackground = false

    let ledger = EnergyLedger()
    /// Set by an always-alive view so notifications and the menu can reopen the window.
    @ObservationIgnored var openMainWindow: (() -> Void)?
    @ObservationIgnored private let sampler = Sampler()
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var hotSince: [Int32: Date] = [:]
    @ObservationIgnored private var notified: Set<Int32> = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let me = getuid()
    private let historyLimit = 300

    init() {
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isPaused { await self.refresh() }
                let wait = self.nextInterval()
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    // MARK: Derived

    /// Colour that reflects how hard the Mac is working right now.
    var mood: Color {
        guard let b = battery else { return .teal }
        if b.isCharging || b.onAC { return .teal }
        switch b.drawWatts {
        case ..<8: return .green
        case ..<18: return .orange
        default: return .red
        }
    }

    var batterySymbol: String {
        guard let b = battery else { return "bolt.fill" }
        if b.isCharging { return "battery.100percent.bolt" }
        switch b.percent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var maxAppCPU: Double { max(apps.first?.cpu ?? 1, 1) }

    func isStuck(_ pid: Int32) -> Bool {
        guard let t = quitting[pid] else { return false }
        return Date().timeIntervalSince(t) > 4
    }

    // MARK: Sampling

    func refresh() async {
        let snap = await sampler.sample()
        apply(snap)
    }

    private func nextInterval() -> Double {
        let visible = NSApp?.windows.contains { w in
            w.isVisible && w.occlusionState.contains(.visible)
                && !String(describing: type(of: w)).contains("StatusBar")
        } ?? true
        // Watching battery drain shouldn't itself drain the battery.
        if isThrottledInBackground == visible { isThrottledInBackground = !visible }
        return visible ? interval : max(interval, 15)
    }

    private func apply(_ s: Snapshot) {
        let now = Date()
        // No animation on periodic ticks: animating glass every 2 s costs real battery.
        battery = s.battery
        system = s.system
        processes = s.processes
        apps = Grouping.apps(from: s.processes, me: me)
        leftovers = Grouping.leftovers(from: s.processes)
        assertions = s.assertions

        let alive = Set(s.processes.map(\.pid))
        quitting = quitting.filter { alive.contains($0.key) }

        if let w = s.battery?.drawWatts { powerHistory.append(Sample(date: now, value: w)) }
        cpuHistory.append(Sample(date: now, value: s.system.cpuPercent))
        if powerHistory.count > historyLimit { powerHistory.removeFirst(powerHistory.count - historyLimit) }
        if cpuHistory.count > historyLimit { cpuHistory.removeFirst(cpuHistory.count - historyLimit) }

        let dt = lastTick.map { min(now.timeIntervalSince($0), 30) } ?? 0
        lastTick = now
        ledger.record(apps: apps, dt: dt, watts: s.battery?.drawWatts,
                      onBattery: !(s.battery?.onAC ?? true), at: now)
        checkHot(now)

        insights = InsightBuilder.build(processes: processes, apps: apps, leftovers: leftovers,
                                        battery: battery, system: system, assertions: assertions)
        lastUpdate = now
    }

    // MARK: Hot-process notifications

    private func checkHot(_ now: Date) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "notifyHot") as? Bool ?? true else { hotSince = [:]; return }
        let minutes = defaults.object(forKey: "hotMinutes") as? Int ?? 10
        let selfPid = getpid()
        var still: [Int32: Date] = [:]
        for p in processes where p.uid == me && p.pid != selfPid {
            // Start counting at 50%; keep counting down to 30% so one quiet sample doesn't reset it.
            if let since = hotSince[p.pid], p.cpu >= 30 {
                still[p.pid] = since
            } else if p.cpu >= 50 {
                still[p.pid] = now
            }
            if let since = still[p.pid], now.timeIntervalSince(since) >= Double(minutes * 60),
               !notified.contains(p.pid) {
                notified.insert(p.pid)
                Notifier.shared.postHot(p, minutes: minutes)
            }
        }
        hotSince = still
        let alive = Set(processes.map(\.pid))
        notified = notified.filter { alive.contains($0) }
    }

    // MARK: Quitting

    func requestQuit(_ procs: [ProcInfo], force: Bool = false, label: String? = nil) {
        let targets = procs.filter { $0.safety != .protected && $0.uid == me }
        guard !targets.isEmpty else { return }
        let name = label ?? (targets.count == 1 ? targets[0].title : "\(targets.count) processes")
        killRequest = KillRequest(targets: targets, force: force, appPid: nil,
                                  title: force ? "Force quit \(name)?" : "Quit \(name)?",
                                  message: message(for: targets, force: force))
    }

    func requestQuit(group: AppGroup, force: Bool = false) {
        let targets = group.processes.filter { $0.safety != .protected && $0.uid == me }
        guard !targets.isEmpty else { return }
        let viaApp = group.mainPid.flatMap { pid in targets.contains { $0.pid == pid } ? pid : nil }
        var msg = message(for: targets, force: force)
        if viaApp != nil && !force {
            msg = "\(group.name) is asked to quit normally, so it can save your work.\n\n" + msg
        }
        killRequest = KillRequest(targets: targets, force: force, appPid: viaApp,
                                  title: force ? "Force quit \(group.name)?" : "Quit \(group.name)?",
                                  message: msg)
    }

    private func message(for targets: [ProcInfo], force: Bool) -> String {
        var lines = targets.prefix(6).map { p in
            "• \(p.title)\(p.subtitle.map { " (\($0))" } ?? "") · pid \(p.pid)"
        }
        if targets.count > 6 { lines.append("• …and \(targets.count - 6) more") }
        let reasons = Array(Set(targets.map(\.reason))).sorted().prefix(2)
        if !reasons.isEmpty { lines.append(""); lines.append(contentsOf: reasons) }
        if force { lines.append(""); lines.append("Force quitting skips cleanup. Unsaved work is lost.") }
        return lines.joined(separator: "\n")
    }

    func perform(_ req: KillRequest) {
        let current = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        // Re-verify each target: the pid must still belong to the same program.
        let valid = req.targets.filter { t in
            guard let c = current[t.pid] else { return false }
            return c.path == t.path && c.safety != .protected && c.uid == me
        }

        if let pid = req.appPid, let app = NSRunningApplication(processIdentifier: pid),
           valid.contains(where: { $0.pid == pid }) {
            if req.force { app.forceTerminate() } else { app.terminate() }
        }
        for t in valid where t.pid != req.appPid {
            kill(t.pid, req.force ? SIGKILL : SIGTERM)
        }
        let now = Date()
        for t in valid { quitting[t.pid] = now }

        Task {
            try? await Task.sleep(for: .seconds(1.2))
            await refresh()
            try? await Task.sleep(for: .seconds(3.5))
            await refresh()
        }
    }
}
