import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @Environment(Monitor.self) private var m
    @AppStorage("notifyHot") private var notifyHot = true
    @AppStorage("hotMinutes") private var hotMinutes = 10
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var confirmClear = false

    var body: some View {
        @Bindable var m = m
        Form {
            Section("General") {
                Toggle("Open Drain at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: { setLogin($0) }
                ))
                if loginStatus == .requiresApproval {
                    HStack {
                        Text("macOS needs your approval in Login Items.").foregroundStyle(.secondary)
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let loginError {
                    Text(loginError).foregroundStyle(.red).font(.caption)
                }
                Picker("Refresh", selection: $m.interval) {
                    Text("Every second").tag(1.0)
                    Text("Every 2 seconds").tag(2.0)
                    Text("Every 5 seconds").tag(5.0)
                }
            }

            Section {
                Toggle("Notify when a process runs hot", isOn: $notifyHot)
                    .onChange(of: notifyHot) { _, on in if on { Notifier.shared.requestAuthorization() } }
                Picker("After", selection: $hotMinutes) {
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                    Text("20 minutes").tag(20)
                    Text("30 minutes").tag(30)
                }
                .disabled(!notifyHot)
            } header: {
                Text("Notifications")
            } footer: {
                Text("Hot means 50% CPU or more, sustained. Only your own processes. One notification per process.")
            }

            Section {
                LabeledContent("Days kept", value: "\(EnergyLedger.retainedDays)")
                Button("Clear history…", role: .destructive) { confirmClear = true }
            } header: {
                Text("History")
            } footer: {
                Text("Stored only on this Mac in ~/Library/Application Support/Drain.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear { loginStatus = SMAppService.mainApp.status }
        .confirmationDialog("Clear all usage history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { m.ledger.clear() }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func setLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}
