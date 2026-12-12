import SwiftUI

@main
struct DrainApp: App {
    @State private var monitor = Monitor()

    init() { DebugDump.runIfRequested() }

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
    }
}
