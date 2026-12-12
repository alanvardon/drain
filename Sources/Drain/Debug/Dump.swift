import Foundation

/// `Drain.app/Contents/MacOS/Drain --dump` prints one classified snapshot as
/// text and exits. Handy for checking the classifier from a terminal.
enum DebugDump {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--dump") else { return }
        let sampler = Sampler()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var snap: Snapshot?
        Task.detached {
            _ = await sampler.sample()                    // prime the counters
            try? await Task.sleep(for: .seconds(2))
            snap = await sampler.sample()
            done.signal()
        }
        done.wait()
        guard let s = snap else { exit(1) }

        if let b = s.battery {
            print(String(format: "Battery %d%%  draw %.1f W  health %.0f%%  cycles %d  remaining %@",
                         b.percent, b.drawWatts, b.healthPercent, b.cycleCount,
                         b.minutesRemaining.map { "\($0) min" } ?? "—"))
        }
        let sys = s.system
        print(String(format: "Load %.2f  mem %.1f/%.0f GB  swap %.1f GB  uptime %@",
                     sys.load[0], sys.memoryUsedGB, sys.memoryTotalGB, sys.swapUsedGB, Fmt.duration(sys.uptime)))

        print("\nTop processes:")
        for p in s.processes.prefix(15) {
            print(String(format: "%6d %6.1f%% %7@ %8@  %-8@ %@%@", p.pid, p.cpu, Fmt.watts(p.watts), Fmt.mem(p.memoryMB),
                         p.safety.short, p.title, p.subtitle.map { " — \($0)" } ?? ""))
        }

        let leftovers = Grouping.leftovers(from: s.processes)
        print("\nLeftovers (\(leftovers.count)):")
        for t in leftovers {
            print("  \(t.root.title) [\(t.location ?? "-")] ports=\(t.ports) members=\(t.members.count) orphan=\(t.root.isOrphan) pid=\(t.root.pid)")
        }

        let apps = Grouping.apps(from: s.processes, me: getuid())
        print("\nTop apps:")
        for g in apps.prefix(8) {
            print(String(format: "  %-28@ %6.1f%% %8@ %@ (%d procs)", g.name, g.cpu, Fmt.mem(g.memoryMB), g.safety.short, g.processes.count))
        }

        print("\nInsights:")
        for i in InsightBuilder.build(processes: s.processes, apps: apps, leftovers: leftovers,
                                      battery: s.battery, system: s.system, assertions: s.assertions) {
            print("  • \(i.title)")
        }
        print("\nSleep assertions: " + s.assertions.map { "\($0.processName):\($0.type)" }.joined(separator: ", "))
        exit(0)
    }
}
