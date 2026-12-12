import SwiftUI
import Charts

struct ContentView: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        @Bindable var m = m
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            ZStack {
                AmbientBackground(tint: m.mood)
                    .backgroundExtensionEffect()
                detail
            }
            .navigationTitle((m.selection ?? .overview).title)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Picker("Refresh", selection: $m.interval) {
                            Text("Every second").tag(1.0)
                            Text("Every 2 seconds").tag(2.0)
                            Text("Every 5 seconds").tag(5.0)
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("Refresh rate", systemImage: "timer")
                    }
                    Button {
                        m.isPaused.toggle()
                    } label: {
                        Label(m.isPaused ? "Resume" : "Pause", systemImage: m.isPaused ? "play.fill" : "pause.fill")
                    }
                    .help(m.isPaused ? "Resume live updates" : "Pause live updates")
                }
            }
        }
        .alert(m.killRequest?.title ?? "",
               isPresented: Binding(get: { m.killRequest != nil }, set: { if !$0 { m.killRequest = nil } }),
               presenting: m.killRequest) { req in
            Button(req.force ? "Force Quit" : "Quit", role: .destructive) { m.perform(req) }
            Button("Cancel", role: .cancel) {}
        } message: { req in
            Text(req.message)
        }
    }

    private var subtitle: String {
        if m.isPaused { return "Paused" }
        guard let b = m.battery else { return "" }
        return "\(b.percent)% · \(Fmt.watts(b.drawWatts))"
    }

    @ViewBuilder private var detail: some View {
        switch m.selection ?? .overview {
        case .overview: OverviewView()
        case .apps: AppsView()
        case .history: HistoryView()
        case .processes: ProcessesView()
        case .cleanup: CleanupView()
        case .sleep: SleepView()
        }
    }
}

struct Sidebar: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        @Bindable var m = m
        List(selection: $m.selection) {
            Section("Monitor") {
                ForEach(SidebarItem.allCases) { item in
                    // Tagged rows, not NavigationLink(value:): on macOS 26 the latter sets the
                    // List selection to nil on click, so the sidebar never navigates.
                    Label(item.title, systemImage: item.symbol)
                        .badge(badge(for: item))
                        .tag(item)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { footer }
    }

    private func badge(for item: SidebarItem) -> Int {
        switch item {
        case .cleanup: m.leftovers.count
        case .sleep: m.assertions.count
        default: 0
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let b = m.battery {
                HStack(spacing: 8) {
                    Image(systemName: m.batterySymbol)
                        .foregroundStyle(m.mood)
                    Text("\(b.percent)%").monospacedDigit()
                    Spacer()
                    Text(Fmt.watts(b.drawWatts))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: b.drawWatts))
                }
                .font(.callout.weight(.semibold))
                Chart(m.powerHistory.suffix(60)) { s in
                    AreaMark(x: .value("t", s.date), y: .value("W", s.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(m.mood.opacity(0.35).gradient)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 34)
            }
            HStack(spacing: 6) {
                Circle()
                    .fill(m.isPaused ? Color.secondary : Color.green)
                    .frame(width: 7, height: 7)
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(10)
    }

    private var statusText: String {
        if m.isPaused { return "Paused" }
        if m.isThrottledInBackground { return "Live · slowed while hidden" }
        return "Live · every \(m.interval == 1 ? "second" : "\(Int(m.interval)) s")"
    }
}

// MARK: - Menu bar

struct MenuBarLabel: View {
    let monitor: Monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: monitor.batterySymbol)
            if let w = monitor.battery?.drawWatts {
                Text(String(format: "%.0f W", w)).monospacedDigit()
            }
        }
        .task {
            // The menu-bar label is always alive, so it owns the "reopen window" hook.
            monitor.openMainWindow = { openWindow(id: "main") }
            Notifier.shared.configure(monitor: monitor)
            if UserDefaults.standard.object(forKey: "notifyHot") as? Bool ?? true {
                Notifier.shared.requestAuthorization()
            }
        }
    }
}

struct MenuPanel: View {
    @Environment(Monitor.self) private var m
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(alignment: .leading, spacing: 14) {
                if let b = m.battery {
                    HStack(alignment: .center, spacing: 16) {
                        BatteryRing(percent: b.percent, charging: b.isCharging)
                            .frame(width: 70, height: 70)
                            .scaleEffect(0.82)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text(String(format: "%.1f", b.drawWatts))
                                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .contentTransition(.numericText(value: b.drawWatts))
                                Text("W").font(.title3).foregroundStyle(.secondary)
                            }
                            Text(b.isCharging ? "Charging"
                                 : b.minutesRemaining.map { "About \(Fmt.minutes($0)) left" } ?? "Estimating…")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }

                Chart(m.powerHistory.suffix(90)) { s in
                    AreaMark(x: .value("t", s.date), y: .value("W", s.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(m.mood.opacity(0.35).gradient)
                    LineMark(x: .value("t", s.date), y: .value("W", s.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(m.mood)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 46)

                VStack(spacing: 8) {
                    ForEach(m.apps.prefix(5)) { g in
                        HStack(spacing: 8) {
                            ProcIcon(path: g.iconPath, isSystem: g.isSystem, size: 18)
                            Text(g.name).lineLimit(1)
                            Spacer()
                            Text(Fmt.pct(g.cpu)).monospacedDigit().foregroundStyle(cpuTint(g.cpu))
                        }
                        .font(.callout)
                    }
                }
                .padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))

                if !m.leftovers.isEmpty {
                    Button {
                        open(.cleanup)
                    } label: {
                        Label("\(m.leftovers.count) dev leftover\(m.leftovers.count == 1 ? "" : "s") to clean up",
                              systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.green)
                }

                HStack {
                    Button("Open Drain") { open(.overview) }
                        .buttonStyle(.glass)
                    Spacer()
                    SettingsLink { Image(systemName: "gearshape") }
                        .buttonStyle(.glass)
                        .help("Settings")
                    Button("Quit") { NSApp.terminate(nil) }
                        .buttonStyle(.glass)
                }
            }
            .padding(16)
        }
        .frame(width: 320)
    }

    private func open(_ item: SidebarItem) {
        m.selection = item
        openWindow(id: "main")
        NSApp.activate()
    }
}
