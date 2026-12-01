import Foundation
import OverclaudeCore
import UserNotifications

/// macOS notifications for the alerts, with a Move button where one helps.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    weak var model: AppModel?
    var onOpen: (() -> Void)?

    func setUp() {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let move = UNNotificationAction(identifier: "move", title: "Move", options: [])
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
            if action == "move", let target, let mac, let to {
                let ok = await self.model?.move(macTarget: target, mac: mac, to: to, expect: expect) ?? false
                // The panel is closed: say how it went as a notification.
                Notifier.post(Alert(key: "moved:\(target):\(Date().timeIntervalSince1970)", rule: .summary,
                                    title: ok ? "\(mac) moved to \(to)" : "\(mac) didn't move",
                                    body: ok ? "Undo is in the panel for 10 minutes." : (self.model?.toast ?? ""), at: Date()))
            } else if action == UNNotificationDefaultActionIdentifier {
                self.onOpen?()
            }
        }
    }
}
