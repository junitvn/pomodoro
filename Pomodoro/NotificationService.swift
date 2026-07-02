import Foundation
import UserNotifications

/// Wraps `UNUserNotificationCenter`: authorization plus the overtime and
/// break/focus transition alerts (all with the default sound).
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private var authorized = false

    /// Request authorization once, at first launch.
    func requestAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            self?.authorized = granted
            if let error { NSLog("Notification authorization error: \(error.localizedDescription)") }
        }
    }

    // MARK: - Alerts

    func overtimeReminder(count: Int) {
        post(title: "Still working",
             body: count == 1 ? "You've hit your focus target — time to wrap up or take a break."
                              : "Overtime continues. Consider stepping away.")
    }

    func breakStarted() {
        post(title: "Break started", body: "Focus paused — enjoy your break.")
    }

    /// Shown whenever a focus session starts with no direct user action: the
    /// user began working while idle, or a break ended (on return, or while present).
    func focusAutoStarted() {
        post(title: "Pomodoro started", body: "Focus time has begun — good luck!")
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content,
                                            trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // This is a menu-bar agent with no foreground window, so always surface the banner.
        completionHandler([.banner, .sound])
    }
}
