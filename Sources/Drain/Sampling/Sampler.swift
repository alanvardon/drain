import Foundation
import Darwin

/// Collects one snapshot of the machine. Keeps previous counters so CPU and
/// energy can be turned into rates.
actor Sampler {
    private struct Counter {
        var cpuNs: UInt64
        var energyNJ: UInt64
        var wallNs: UInt64
    }

    private var counters: [Int32: Counter] = [:]
    private var argsCache: [Int32: (comm: String, path: String, args: [String])] = [:]
    private var ports: [Int32: [Int]] = [:]
    private var portsAt = Date.distantPast
    private var prevTicks: (busy: UInt64, total: UInt64)?
    private let numer: UInt64
    private let denom: UInt64
    private let me = getuid()
    private let selfPid = getpid()

    init() {
        var tb = mach_timebase_info()
        mach_timebase_info(&tb)
        numer = UInt64(tb.numer)
        denom = UInt64(max(tb.denom, 1))
    }

    func sample() -> Snapshot {
        let battery = BatteryReader.read()
        var system = SystemReader.read()

        let ticks = SystemReader.cpuTicks()
        if let p = prevTicks, ticks.total > p.total, ticks.busy >= p.busy {
            system.cpuPercent = Double(ticks.busy - p.busy) / Double(ticks.total - p.total) * 100
        }
        prevTicks = ticks

        if Date().timeIntervalSince(portsAt) > 15 {
            ports = PortReader.listening()
            portsAt = Date()
        }

        var procs = readProcesses()
        Classifier.annotate(&procs, selfPid: selfPid, me: me)

        let names = Dictionary(procs.map { ($0.pid, $0.title) }, uniquingKeysWith: { a, _ in a })
        let assertions = AssertionReader.read(names: names)

        return Snapshot(battery: battery, system: system, processes: procs, assertions: assertions)
    }

    private func readProcesses() -> [ProcInfo] {
        let out = Shell.run("/bin/ps", ["-Axo", "pid=,ppid=,uid=,%cpu=,rss=,etime=,comm="])
        let now = DispatchTime.now().uptimeNanoseconds
        var result: [ProcInfo] = []
        var seen = Set<Int32>()

        for line in out.split(separator: "\n") {
            guard let row = PSRow(line) else { continue }
            seen.insert(row.pid)

            var cpu = row.cpu
            var watts: Double?
            var args: [String] = []
            var path = row.comm

            if row.uid == me {
                if let r = ProcReader.rusage(row.pid) {
                    let cpuNs = (r.ri_user_time + r.ri_system_time) &* numer / denom
                    if let prev = counters[row.pid], now > prev.wallNs, cpuNs >= prev.cpuNs {
                        let dt = Double(now - prev.wallNs)
                        cpu = Double(cpuNs - prev.cpuNs) / dt * 100
                        if r.ri_energy_nj >= prev.energyNJ {
                            watts = Double(r.ri_energy_nj - prev.energyNJ) / dt   // nJ/ns == W
                        }
                    }
                    counters[row.pid] = Counter(cpuNs: cpuNs, energyNJ: r.ri_energy_nj, wallNs: now)
                }
                if let cached = argsCache[row.pid], cached.comm == row.comm {
                    args = cached.args
                    path = cached.path
                } else {
                    args = ProcReader.args(row.pid) ?? []
                    path = ProcReader.path(row.pid) ?? row.comm
                    argsCache[row.pid] = (row.comm, path, args)
                }
            } else if !row.comm.hasPrefix("/"), let p = ProcReader.path(row.pid) {
                path = p
            }

            let name = path.hasPrefix("/") ? (path as NSString).lastPathComponent : path
            var info = ProcInfo(
                pid: row.pid, ppid: row.ppid, uid: row.uid,
                name: name, path: path, args: args,
                cpu: max(cpu, 0), memoryMB: row.rssKB / 1024,
                watts: watts, runningFor: row.elapsed
            )
            info.ports = ports[row.pid] ?? []
            result.append(info)
        }

        counters = counters.filter { seen.contains($0.key) }
        argsCache = argsCache.filter { seen.contains($0.key) }
        return result.sorted { $0.cpu > $1.cpu }
    }
}
