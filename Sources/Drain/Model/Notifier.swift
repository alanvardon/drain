import AppKit
import UserNotifications

/// Posts "running hot" notifications and routes taps back into the app.
/// A tap never quits anything directly: it opens Drain and shows the usual
/// confirmation dialog.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    weak var monitor: Monitor?
    private var configured = false

    func configure(monitor: Monitor) {
        self.monitor = monitor
        guard !configured else { return }
        configured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let quit = UNNotificationAction(identifier: "quit", title: "Quit…", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "hot", actions: [quit], intentIdentifiers: []),
            UNNotificationCategory(identifier: "hot-info", actions: [], intentIdentifiers: []),
        ])
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func postHot(_ p: ProcInfo, minutes: Int) {
        let content = UNMutableNotificationContent()
        let label = p.role.map { "\(p.title) (\($0))" } ?? p.title
        content.title = "\(label) is running hot"
        var body = "\(Fmt.pct(p.cpu)) CPU for over \(minutes) min."
        if p.role == "GPU" {
            body += " A tab is redrawing constantly. Check the browser's Task Manager."
        } else if p.safety != .protected {
            body += " Quit it if you're not using it."
        }
        content.body = body
        content.sound = .default
        content.categoryIdentifier = (p.safety == .protected || p.role == "GPU") ? "hot-info" : "hot"
        content.userInfo = ["pid": Int(p.pid)]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "hot-\(p.pid)", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let pid = (response.notification.request.content.userInfo["pid"] as? Int).map { Int32($0) }
        let wantsQuit = response.actionIdentifier == "quit"
        await MainActor.run {
            guard let m = Notifier.shared.monitor else { return }
            m.selection = .processes
            m.openMainWindow?()
            NSApp.activate()
            if wantsQuit, let pid, let p = m.processes.first(where: { $0.pid == pid }) {
                m.requestQuit([p])
            }
        }
    }
}
