import Foundation
import SwiftUI

/// How safe it is to quit a process from Drain.
enum Safety: Int, Comparable, Sendable {
    case safe, caution, protected

    static func < (a: Safety, b: Safety) -> Bool { a.rawValue < b.rawValue }

    var short: String {
        switch self {
        case .safe: "Safe"
        case .caution: "Care"
        case .protected: "System"
        }
    }

    var color: Color {
        switch self {
        case .safe: .green
        case .caution: .orange
        case .protected: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.seal.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .protected: "lock.fill"
        }
    }
}

struct ProcInfo: Identifiable, Hashable, Sendable {
    let pid: Int32
    let ppid: Int32
    let uid: UInt32
    let name: String
    let path: String
    let args: [String]
    var cpu: Double            // % of one core
    var memoryMB: Double
    var watts: Double?         // estimated, own processes only
    var runningFor: TimeInterval?

    // Filled in by Classifier
    var safety: Safety = .protected
    var reason: String = ""
    var role: String?
    var title: String = ""
    var subtitle: String?
    var appName: String?
    var appPath: String?
    var location: String?
    var ports: [Int] = []
    var isLeftover = false
    var isOrphan = false
    var groupKey: String = ""

    var id: Int32 { pid }
    var isOwn: Bool { uid == getuid() }

    // Sort keys for Table
    var wattsSort: Double { watts ?? -1 }
    var runningSort: Double { runningFor ?? 0 }
    var pidSort: Int { Int(pid) }
    var safetyRank: Int { safety.rawValue }
}

struct AppGroup: Identifiable, Sendable {
    let id: String
    let name: String
    let appPath: String?
    let iconPath: String?
    let isSystem: Bool
    var processes: [ProcInfo]
    var cpu: Double
    var memoryMB: Double
    var watts: Double?
    var mainPid: Int32?
    var safety: Safety
}

struct LeftoverTree: Identifiable, Sendable {
    var id: Int32 { root.pid }
    let root: ProcInfo
    let members: [ProcInfo]
    var cpu: Double { members.reduce(0) { $0 + $1.cpu } }
    var memoryMB: Double { members.reduce(0) { $0 + $1.memoryMB } }
    var ports: [Int] { Array(Set(members.flatMap(\.ports))).sorted() }
    var location: String? { root.location ?? members.lazy.compactMap(\.location).first }
}

struct BatteryInfo: Sendable {
    var percent: Int
    var isCharging: Bool
    var onAC: Bool
    var fullyCharged: Bool
    var minutesRemaining: Int?
    var cycleCount: Int
    var designCapacity: Int
    var nominalCapacity: Int
    var voltage: Double        // V
    var amperage: Double       // A, negative while discharging
    var temperature: Double    // °C
    var systemWatts: Double?   // whole-machine draw reported by the battery controller
    var adapterWatts: Int?

    var healthPercent: Double {
        designCapacity > 0 ? Double(nominalCapacity) / Double(designCapacity) * 100 : 0
    }
    var batteryWatts: Double { voltage * amperage }
    var drawWatts: Double { systemWatts ?? abs(batteryWatts) }
}

struct SystemInfo: Sendable {
    var cpuPercent: Double = 0
    var cores: Int = ProcessInfo.processInfo.activeProcessorCount
    var load: [Double] = [0, 0, 0]
    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = 0
    var compressedGB: Double = 0
    var swapUsedGB: Double = 0
    var uptime: TimeInterval = 0
    var thermal: ProcessInfo.ThermalState = .nominal
}

struct SleepAssertion: Identifiable, Sendable {
    let id: String
    let pid: Int32
    let processName: String
    let type: String
    let name: String
}

struct Sample: Identifiable, Sendable {
    let date: Date
    let value: Double
    var id: Date { date }
}

struct Snapshot: Sendable {
    var battery: BatteryInfo?
    var system: SystemInfo
    var processes: [ProcInfo]
    var assertions: [SleepAssertion]
}

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case overview, apps, history, processes, cleanup, sleep

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .apps: "Apps"
        case .history: "History"
        case .processes: "Processes"
        case .cleanup: "Clean up"
        case .sleep: "Sleep blockers"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .apps: "square.grid.2x2"
        case .history: "chart.bar.xaxis"
        case .processes: "list.bullet.rectangle"
        case .cleanup: "sparkles"
        case .sleep: "moon.zzz"
        }
    }
}
