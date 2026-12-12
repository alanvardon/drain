import Foundation
import Observation
import AppKit

struct AppUsage: Codable, Hashable {
    var cpuSeconds: Double = 0
    var energyWh: Double = 0
    var iconPath: String?
}

struct PowerBucket: Codable, Hashable {
    var sum: Double = 0
    var count: Int = 0
    var average: Double { count > 0 ? sum / Double(count) : 0 }
}

/// One calendar day of usage. Power is bucketed into 10-minute slots (0…143).
struct LedgerDay: Codable, Identifiable {
    var id: String                       // yyyy-MM-dd
    var apps: [String: AppUsage] = [:]
    var power: [Int: PowerBucket] = [:]
    var batteryMinutes: Double = 0

    var averagePower: Double {
        let s = power.values.reduce(0) { $0 + $1.sum }
        let c = power.values.reduce(0) { $0 + $1.count }
        return c > 0 ? s / Double(c) : 0
    }
}

/// Local, on-disk history of which apps used the CPU and how much power the Mac drew.
/// Kept for 14 days in ~/Library/Application Support/Drain/ledger.json. Never leaves the Mac.
@MainActor
@Observable
final class EnergyLedger {
    private(set) var days: [LedgerDay] = []

    @ObservationIgnored private var lastSave = Date()
    @ObservationIgnored private let url: URL
    @ObservationIgnored private let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static let retainedDays = 14

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Drain", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("ledger.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([LedgerDay].self, from: data) {
            days = decoded
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    func key(for date: Date) -> String { keyFormatter.string(from: date) }

    func record(apps: [AppGroup], dt: TimeInterval, watts: Double?, onBattery: Bool, at now: Date) {
        guard dt > 0 else { return }
        let k = key(for: now)
        if days.last?.id != k {
            days.append(LedgerDay(id: k))
            if days.count > Self.retainedDays { days.removeFirst(days.count - Self.retainedDays) }
        }
        var day = days[days.count - 1]
        for g in apps where g.cpu > 0.05 || (g.watts ?? 0) > 0 {
            var u = day.apps[g.name] ?? AppUsage(iconPath: g.iconPath)
            u.cpuSeconds += g.cpu / 100 * dt
            u.energyWh += (g.watts ?? 0) * dt / 3600
            day.apps[g.name] = u
        }
        if let watts {
            let c = Calendar.current.dateComponents([.hour, .minute], from: now)
            let slot = ((c.hour ?? 0) * 60 + (c.minute ?? 0)) / 10
            var b = day.power[slot] ?? PowerBucket()
            b.sum += watts
            b.count += 1
            day.power[slot] = b
        }
        if onBattery { day.batteryMinutes += dt / 60 }
        days[days.count - 1] = day

        if now.timeIntervalSince(lastSave) > 60 {
            save()
            lastSave = now
        }
    }

    /// Usage summed over the most recent `n` days (1 = today).
    func totals(lastDays n: Int) -> [(name: String, usage: AppUsage)] {
        var sum: [String: AppUsage] = [:]
        for day in days.suffix(n) {
            for (name, u) in day.apps {
                var t = sum[name] ?? AppUsage(iconPath: u.iconPath)
                t.cpuSeconds += u.cpuSeconds
                t.energyWh += u.energyWh
                sum[name] = t
            }
        }
        return sum.map { ($0.key, $0.value) }.sorted { $0.usage.cpuSeconds > $1.usage.cpuSeconds }
    }

    var today: LedgerDay? { days.last.flatMap { $0.id == key(for: Date()) ? $0 : nil } }

    func clear() {
        days = []
        save()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(days) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
