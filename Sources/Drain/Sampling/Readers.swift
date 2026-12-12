import Foundation
import Darwin
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

enum Shell {
    /// Runs a tool with the C locale so decimal points are stable.
    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Battery

enum BatteryReader {
    static func read() -> BatteryInfo? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = props?.takeRetainedValue() as? [String: Any] else { return nil }

        func int(_ key: String) -> Int? {
            (d[key] as? NSNumber).map { Int(truncatingIfNeeded: $0.int64Value) }
        }
        func bool(_ key: String) -> Bool { (d[key] as? NSNumber)?.boolValue ?? false }

        let percent = int("CurrentCapacity") ?? 0
        let charging = bool("IsCharging")
        var remaining = int("TimeRemaining")
        if let r = remaining, r <= 0 || r >= 65535 { remaining = nil }

        // Amperage is a signed 16-bit-ish value surfaced through an unsigned field.
        var amps = Double(int("InstantAmperage") ?? int("Amperage") ?? 0)
        if amps > 32767 { amps -= 65536 }

        var systemWatts: Double?
        if let tele = d["PowerTelemetryData"] as? [String: Any],
           let load = (tele["SystemLoad"] as? NSNumber)?.doubleValue, load > 0 {
            systemWatts = load / 1000
        }
        var adapter: Int?
        if let a = d["AdapterDetails"] as? [String: Any], let w = (a["Watts"] as? NSNumber)?.intValue, w > 0 {
            adapter = w
        }

        return BatteryInfo(
            percent: percent,
            isCharging: charging,
            onAC: bool("ExternalConnected"),
            fullyCharged: bool("FullyCharged"),
            minutesRemaining: remaining,
            cycleCount: int("CycleCount") ?? 0,
            designCapacity: int("DesignCapacity") ?? 0,
            nominalCapacity: int("NominalChargeCapacity") ?? int("AppleRawMaxCapacity") ?? 0,
            voltage: Double(int("Voltage") ?? 0) / 1000,
            amperage: amps / 1000,
            temperature: Double(int("Temperature") ?? 0) / 100,
            systemWatts: systemWatts,
            adapterWatts: adapter
        )
    }
}

// MARK: - System

enum SystemReader {
    static func read() -> SystemInfo {
        var s = SystemInfo()

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 { s.load = loads }

        let page = Double(getpagesize())
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let gb = 1024.0 * 1024 * 1024
        s.memoryTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / gb
        if kr == KERN_SUCCESS {
            let app = Double(stats.internal_page_count) - Double(stats.purgeable_count)
            let used = app + Double(stats.wire_count) + Double(stats.compressor_page_count)
            s.memoryUsedGB = used * page / gb
            s.compressedGB = Double(stats.compressor_page_count) * page / gb
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            s.swapUsedGB = Double(swap.xsu_used) / gb
        }

        var tv = timeval()
        size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        if sysctl(&mib, 2, &tv, &size, nil, 0) == 0 {
            s.uptime = Date().timeIntervalSince1970 - Double(tv.tv_sec)
        }

        s.thermal = ProcessInfo.processInfo.thermalState
        return s
    }

    /// Cumulative busy/total CPU ticks across all cores.
    static func cpuTicks() -> (busy: UInt64, total: UInt64) {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return (0, 0) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(cpuCount) {
            let base = Int(CPU_STATE_MAX) * i
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let sys = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            busy += user + sys + nice
            total += user + sys + nice + idle
        }
        return (busy, total)
    }
}

// MARK: - Per-process

enum ProcReader {
    static func rusage(_ pid: Int32) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        return r == 0 ? info : nil
    }

    static func path(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    /// Command-line arguments via KERN_PROCARGS2 (only works for processes we own).
    static func args(_ pid: Int32) -> [String]? {
        var argmax: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&mib, 2, &argmax, &size, nil, 0) == 0, argmax > 0 else { return nil }

        var buf = [UInt8](repeating: 0, count: Int(argmax))
        size = buf.count
        mib = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return nil }

        let argc = buf.withUnsafeBytes { $0.load(as: Int32.self) }
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }   // exec path
        while i < size, buf[i] == 0 { i += 1 }   // padding
        var args: [String] = []
        while args.count < argc, i < size {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}

struct PSRow {
    let pid: Int32
    let ppid: Int32
    let uid: UInt32
    let cpu: Double
    let rssKB: Double
    let elapsed: TimeInterval?
    let comm: String

    init?(_ line: Substring) {
        var fields: [Substring] = []
        var rest = line[...]
        for _ in 0..<6 {
            rest = rest.drop(while: { $0 == " " })
            guard let end = rest.firstIndex(of: " ") else { return nil }
            fields.append(rest[..<end])
            rest = rest[end...]
        }
        let comm = rest.drop(while: { $0 == " " })
        guard let pid = Int32(fields[0]), let ppid = Int32(fields[1]),
              let cpu = Double(fields[3]), let rss = Double(fields[4]), !comm.isEmpty else { return nil }
        self.pid = pid
        self.ppid = ppid
        self.uid = UInt32(truncatingIfNeeded: Int64(fields[2]) ?? 0)
        self.cpu = cpu
        self.rssKB = rss
        self.elapsed = PSRow.parseElapsed(fields[5])
        self.comm = String(comm)
    }

    /// [[dd-]hh:]mm:ss
    static func parseElapsed(_ s: Substring) -> TimeInterval? {
        var days = 0.0
        var rest = s
        if let dash = s.firstIndex(of: "-") {
            days = Double(s[..<dash]) ?? 0
            rest = s[s.index(after: dash)...]
        }
        let parts = rest.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return days * 86_400 + parts.reduce(0) { $0 * 60 + $1 }
    }
}

// MARK: - Ports & sleep assertions

enum PortReader {
    static func listening() -> [Int32: [Int]] {
        let out = Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"])
        var result: [Int32: Set<Int>] = [:]
        var pid: Int32 = 0
        for line in out.split(separator: "\n") {
            if line.first == "p" {
                pid = Int32(line.dropFirst()) ?? 0
            } else if line.first == "n", let colon = line.lastIndex(of: ":"),
                      let port = Int(line[line.index(after: colon)...]) {
                result[pid, default: []].insert(port)
            }
        }
        return result.mapValues { $0.sorted() }
    }
}

enum AssertionReader {
    static let ignored: Set<String> = ["UserIsActive", "ApplePushServiceTask", "InternalPreventDisplaySleep"]

    static func read(names: [Int32: String]) -> [SleepAssertion] {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&dict) == kIOReturnSuccess,
              let d = dict?.takeRetainedValue() as NSDictionary? else { return [] }
        var out: [SleepAssertion] = []
        for (key, value) in d {
            guard let pid = (key as? NSNumber)?.int32Value, let list = value as? [[String: Any]] else { continue }
            for (i, a) in list.enumerated() {
                let type = a["AssertType"] as? String ?? "Unknown"
                guard !ignored.contains(type) else { continue }
                var pname = names[pid]
                if pname == nil {
                    var buf = [CChar](repeating: 0, count: 256)
                    if proc_name(pid, &buf, UInt32(buf.count)) > 0 { pname = String(cString: buf) }
                }
                out.append(SleepAssertion(
                    id: "\(pid)-\(i)-\(type)",
                    pid: pid,
                    processName: pname ?? "pid \(pid)",
                    type: type,
                    name: a["AssertName"] as? String ?? ""
                ))
            }
        }
        return out.sorted { $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending }
    }
}
