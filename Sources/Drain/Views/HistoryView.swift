import SwiftUI
import Charts

struct HistoryView: View {
    enum Span: String, CaseIterable, Identifiable {
        case today = "Today", week = "7 days", all = "14 days"
        var id: String { rawValue }
        var days: Int { self == .today ? 1 : self == .week ? 7 : 14 }
    }

    @Environment(Monitor.self) private var m
    @State private var span: Span = .today

    var body: some View {
        let totals = m.ledger.totals(lastDays: span.days)
        let maxCPU = max(totals.first?.usage.cpuSeconds ?? 1, 1)

        ScrollView {
            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 16) {
                    HStack {
                        Picker("Range", selection: $span) {
                            ForEach(Span.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 280)
                        Spacer()
                        if span == .today, let d = m.ledger.today {
                            Text("\(Fmt.minutes(Int(d.batteryMinutes))) on battery today · avg \(Fmt.watts(d.averagePower))")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }

                    chartCard

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Biggest CPU users", systemImage: "chart.bar.fill").font(.headline)
                        if totals.isEmpty {
                            Text("Drain records history while it runs. Check back in a few minutes.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(totals.prefix(15), id: \.name) { row in
                            HStack(spacing: 12) {
                                ProcIcon(path: row.usage.iconPath, isSystem: row.usage.iconPath?.contains(".app") != true
                                         && row.usage.iconPath?.hasPrefix("/Users") != true, size: 26)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(row.name).font(.callout.weight(.medium)).lineLimit(1)
                                        Spacer()
                                        Text(cpuTime(row.usage.cpuSeconds))
                                            .font(.callout.weight(.semibold)).monospacedDigit()
                                        Text(row.usage.energyWh > 0.01 ? String(format: "%.1f Wh", row.usage.energyWh) : "—")
                                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                            .frame(width: 64, alignment: .trailing)
                                    }
                                    UsageBar(value: row.usage.cpuSeconds, max: maxCPU, tint: .indigo)
                                }
                            }
                        }
                        Text("CPU time counts every process. Energy (Wh) is CPU energy for your own processes only.")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    .glassCard()
                }
            }
            .padding(24)
        }
    }

    @ViewBuilder private var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(span == .today ? "Power draw today (10-min average)" : "Average power per day").font(.headline)
            if span == .today {
                let start = Calendar.current.startOfDay(for: Date())
                let slots = (m.ledger.today?.power ?? [:]).sorted { $0.key < $1.key }
                Chart(slots, id: \.key) { slot, bucket in
                    BarMark(x: .value("Time", start.addingTimeInterval(Double(slot) * 600), unit: .minute),
                            y: .value("W", bucket.average), width: .fixed(5))
                        .foregroundStyle(color(bucket.average).gradient)
                        .cornerRadius(2)
                }
                .chartXScale(domain: start...start.addingTimeInterval(86_400))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                        AxisGridLine().foregroundStyle(.quaternary)
                        AxisValueLabel(format: .dateTime.hour())
                    }
                }
                .frame(height: 170)
            } else {
                let days = Array(m.ledger.days.suffix(span.days))
                Chart(days) { d in
                    BarMark(x: .value("Day", d.id), y: .value("W", d.averagePower))
                        .foregroundStyle(color(d.averagePower).gradient)
                        .cornerRadius(4)
                }
                .frame(height: 170)
            }
        }
        .glassCard()
    }

    private func color(_ w: Double) -> Color {
        w < 8 ? .green : w < 18 ? .orange : .red
    }

    private func cpuTime(_ s: Double) -> String {
        s >= 60 ? Fmt.duration(s) + " CPU" : String(format: "%.0f s CPU", s)
    }
}
