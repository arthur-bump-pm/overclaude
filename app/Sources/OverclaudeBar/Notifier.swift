import Foundation
import OverclaudeCore
import UserNotifications

/// macOS notifications for the alerts, with a Move button where one helps.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    weak var model: AppModel?
    var onOpen: (() -> Void)?
    /// Opens the dashboard window (set by the app delegate).
    var onOpenDashboard: (() -> Void)?

    func setUp() {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let move = UNNotificationAction(identifier: "move", title: "Move…", options: [.foreground])
        let later = UNNotificationAction(identifier: "later", title: "Later", options: [])
        c.setNotificationCategories([
            UNNotificationCategory(identifier: "move", actions: [move, later], intentIdentifiers: []),
            UNNotificationCategory(identifier: "plain", actions: [], intentIdentifiers: [])
        ])
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Whether macOS lets this app show notifications.
    static func authorized() async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    /// A sample alert, so you can see how alerts look (and that they arrive).
    static func test() {
        let content = UNMutableNotificationContent()
        content.title = "Huddle"
        content.body = "This is how alerts look. Real ones say which account or Mac needs you."
        content.sound = .default
        content.categoryIdentifier = "plain"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content, trigger: nil))
    }

    static func post(_ a: Alert) {
        let content = UNMutableNotificationContent()
        content.title = a.title
        content.body = a.body
        content.threadIdentifier = a.rule.rawValue
        if case let .move(target, mac, to, expect) = a.action {
            content.categoryIdentifier = "move"
            content.userInfo = ["macTarget": target, "mac": mac, "to": to, "expect": expect ?? ""]
        } else {
            content.categoryIdentifier = "plain"
        }
        if a.rule == .deadLogin || a.rule == .macStopped { content.sound = .default }
        let req = UNNotificationRequest(identifier: a.key, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let target = info["macTarget"] as? String, mac = info["mac"] as? String, to = info["to"] as? String
        let expect = (info["expect"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        // Answer macOS right away; the move can take a while.
        completionHandler()
        Task { @MainActor in
            if action == "move", let target, let to {
                // Never move straight from a notification: open the same confirm card
                // the Accounts page uses, so every switch is confirmed once.
                _ = mac; _ = expect
                self.onOpenDashboard?()
                // Launched cold from the notification: wait for the first reading.
                for _ in 0..<60 where self.model?.status == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
                if let m = self.model, let s = m.status,
                   let mm = s.allMacs.first(where: { $0.moveTarget == target }), let u = s.usage(alias: to) {
                    m.renewing = nil
                    m.show(.accounts)
                    m.askMove(mm, to: u)
                }
            } else if action == UNNotificationDefaultActionIdentifier {
                self.onOpen?()
            }
        }
    }
}
