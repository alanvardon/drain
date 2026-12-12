import SwiftUI
import ServiceManagement

@main
struct DrainApp: App {
    @State private var monitor = Monitor()

    init() {
        DebugDump.runIfRequested()
        Self.enableLoginItemOnce()
    }

    /// The owner asked for Drain to start at login: register once, then the
    /// Settings toggle is the source of truth.
    private static func enableLoginItemOnce() {
        let key = "loginItemConfigured"
        guard !UserDefaults.standard.bool(forKey: key),
              Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        try? SMAppService.mainApp.register()
        UserDefaults.standard.set(true, forKey: key)
    }

    var body: some Scene {
        Window("Drain", id: "main") {
            ContentView()
                .environment(monitor)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1220, height: 820)
        .windowToolbarStyle(.unified)

        MenuBarExtra {
            MenuPanel().environment(monitor)
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(monitor)
        }
    }
}
