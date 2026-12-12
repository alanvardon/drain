import SwiftUI
import Charts

struct OverviewView: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        ScrollView {
            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 16) {
                    HeroCard()
                    HStack(spacing: 16) {
                        HistoryChart(title: "Power draw", unit: "W", samples: m.powerHistory,
                                     tint: m.mood, format: { Fmt.watts($0) }, floor: 10)
                        HistoryChart(title: "CPU", unit: "%", samples: m.cpuHistory,
                                     tint: .blue, format: { Fmt.pct($0) }, floor: 100)
                    }
                    StatGrid()
                    HStack(alignment: .top, spacing: 16) {
                        InsightsCard()
                        TopAppsCard()
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Hero

struct HeroCard: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        HStack(spacing: 28) {
            if let b = m.battery {
                BatteryRing(percent: b.percent, charging: b.isCharging)
                    .frame(width: 136, height: 136)

                VStack(alignment: .leading, spacing: 6) {
                    Text(statusLine(b))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(String(format: "%.1f", b.drawWatts))
                            .font(.system(size: 64, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: b.drawWatts))
                        Text("W")
                            .font(.system(size: 28, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    Text(remainingLine(b))
                        .font(.title3)
                        .contentTransition(.numericText())
                }

                Spacer(minLength: 12)

                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        Chip(symbol: "heart.fill", label: "Health", value: "\(Int(b.healthPercent.rounded()))%",
                             tint: b.healthPercent < 80 ? .orange : .pink)
                        Chip(symbol: "arrow.triangle.2.circlepath", label: "Cycles", value: "\(b.cycleCount)", tint: .indigo)
                    }
                    GridRow {
                        Chip(symbol: "thermometer.medium", label: "Battery", value: String(format: "%.0f °C", b.temperature),
                             tint: b.temperature > 40 ? .red : .teal)
                        Chip(symbol: "fanblades.fill", label: "Thermal", value: Fmt.thermal(m.system.thermal),
                             tint: m.system.thermal == .nominal ? .green : .orange)
                    }
                }
                .fixedSize()
            } else {
                ContentUnavailableView("No battery found", systemImage: "powerplug",
                                       description: Text("This Mac runs on mains power."))
            }
        }
        .glassCard(padding: 24, radius: 28, tint: m.mood)
    }

    private func statusLine(_ b: BatteryInfo) -> String {
        if b.isCharging { return "Charging" + (b.adapterWatts.map { " · \($0) W adapter" } ?? "") }
        if b.onAC { return b.fullyCharged ? "Fully charged · on power" : "On power adapter" }
        return "On battery · whole-Mac power draw"
    }

    private func remainingLine(_ b: BatteryInfo) -> String {
        if b.isCharging {
            return b.minutesRemaining.map { "Full in about \(Fmt.minutes($0))" } ?? "Calculating…"
        }
        if b.onAC { return "Not using the battery" }
        return b.minutesRemaining.map { "About \(Fmt.minutes($0)) left at this rate" } ?? "Estimating time left…"
    }
}

struct BatteryRing: View {
    let percent: Int
    let charging: Bool

    private var tint: Color {
        if charging { return .green }
        switch percent {
        case ...20: return .red
        case ...40: return .orange
        default: return .green
        }
    }

    var body: some View {
        let fraction = Double(percent) / 100
        ZStack {
            Circle().stroke(.quaternary.opacity(0.5), lineWidth: 14)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.55), tint], center: .center,
                                    startAngle: .degrees(0), endAngle: .degrees(360 * max(fraction, 0.01))),
                    style: StrokeStyle(lineWidth: 14, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.35), radius: 6)
            VStack(spacing: 0) {
                if charging {
                    Image(systemName: "bolt.fill").foregroundStyle(.yellow).font(.callout)
                }
                Text("\(percent)%")
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(percent)))
                Text("battery").font(.caption).foregroundStyle(.secondary)
            }
        }
        .animation(.smooth, value: percent)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Battery \(percent) percent\(charging ? ", charging" : "")")
    }
}

struct Chip: View {
    let symbol: String
    let label: String
    let value: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.callout.weight(.semibold)).monospacedDigit()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minWidth: 118, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

// MARK: - Charts

struct HistoryChart: View {
    let title: String
    let unit: String
    let samples: [Sample]
    let tint: Color
    let format: (Double) -> String
    let floor: Double

    var body: some View {
        let top = max(floor, (samples.map(\.value).max() ?? 0) * 1.15)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                if let last = samples.last {
                    Text(format(last.value))
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .contentTransition(.numericText(value: last.value))
                }
            }
            Chart(samples) { s in
                AreaMark(x: .value("Time", s.date), y: .value(unit, s.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.4), tint.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", s.date), y: .value(unit, s.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            .chartYScale(domain: 0...top)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel {
                        if let d = v.as(Double.self) { Text("\(Int(d)) \(unit)") }
                    }
                }
            }
            .frame(height: 150)
            .overlay {
                if samples.count < 2 {
                    Text("Collecting…").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .glassCard()
    }
}

// MARK: - Stats

struct StatGrid: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        let s = m.system
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 16)], spacing: 16) {
            StatTile(symbol: "cpu", title: "CPU", value: Fmt.pct(s.cpuPercent),
                     caption: "across \(s.cores) cores", tint: cpuTint(s.cpuPercent))
            StatTile(symbol: "speedometer", title: "Load", value: String(format: "%.1f", s.load[0]),
                     caption: String(format: "5 min %.1f · 15 min %.1f", s.load[1], s.load[2]),
                     tint: s.load[0] > Double(s.cores) * 0.7 ? .orange : .green)
            StatTile(symbol: "memorychip", title: "Memory",
                     value: String(format: "%.1f / %.0f GB", s.memoryUsedGB, s.memoryTotalGB),
                     caption: String(format: "%.1f GB compressed", s.compressedGB),
                     tint: s.memoryUsedGB / max(s.memoryTotalGB, 1) > 0.85 ? .orange : .blue)
            StatTile(symbol: "externaldrive", title: "Swap", value: String(format: "%.1f GB", s.swapUsedGB),
                     caption: s.swapUsedGB > 1 ? "memory is tight" : "fine", tint: s.swapUsedGB > 1 ? .orange : .green)
            StatTile(symbol: "clock.arrow.circlepath", title: "Uptime", value: Fmt.duration(s.uptime),
                     caption: s.uptime > 14 * 86_400 ? "a restart would help" : "since last restart",
                     tint: s.uptime > 14 * 86_400 ? .orange : .green)
            StatTile(symbol: "moon.zzz", title: "Sleep blockers", value: "\(m.assertions.count)",
                     caption: m.assertions.isEmpty ? "Mac can sleep" : "active right now",
                     tint: m.assertions.isEmpty ? .green : .indigo)
        }
    }
}

struct StatTile: View {
    let symbol: String
    let title: String
    let value: String
    let caption: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .glassCard(padding: 14, radius: 18)
    }
}

// MARK: - Insights & top apps

struct InsightsCard: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("What's draining the battery", systemImage: "lightbulb.max.fill")
                .font(.headline)
            ForEach(m.insights) { i in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: i.symbol)
                        .font(.callout)
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(i.color.gradient, in: .circle)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(i.title).font(.callout.weight(.semibold))
                        Text(i.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let action = i.action, let label = i.actionLabel {
                        Button(label) {
                            switch action {
                            case .show(let item): m.selection = item
                            case .quit(let procs): m.requestQuit(procs)
                            }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
        }
        .glassCard()
    }
}

struct TopAppsCard: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Top energy users", systemImage: "bolt.horizontal.fill").font(.headline)
                Spacer()
                Button("All apps") { m.selection = .apps }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            ForEach(m.apps.prefix(7)) { g in
                HStack(spacing: 10) {
                    ProcIcon(path: g.iconPath, isSystem: g.isSystem, size: 26)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(g.name).font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text(Fmt.pct(g.cpu))
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                                .contentTransition(.numericText(value: g.cpu))
                        }
                        UsageBar(value: g.cpu, max: m.maxAppCPU, tint: cpuTint(g.cpu))
                    }
                }
            }
        }
        .glassCard()
    }
}
