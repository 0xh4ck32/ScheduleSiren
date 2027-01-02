import Foundation
import MeetingAlarmCore
import UserNotifications

/// A notification beside every full-screen alert, in case that is blocked
/// (MR-04). The app plays the sound, so the notification has none.
@MainActor
final class AlertNotifications: NSObject, UNUserNotificationCenterDelegate {
    enum Action: String { case open, join, snooze }

    var onAction: ((Action, String) -> Void)?
    private var center: UNUserNotificationCenter { .current() }

    func start() { center.delegate = self }

    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert])
    }

    func permission() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }

    func post(_ alert: ActiveAlert, snoozeMinutes: Int) {
        let canJoin = alert.meetings.contains { $0.link != nil }
        let snooze = UNNotificationAction(
            identifier: Action.snooze.rawValue, title: snoozeMinutes == 1 ? "Snooze 1 minute" : "Snooze \(snoozeMinutes) minutes")
        let join = UNNotificationAction(identifier: Action.join.rawValue, title: "Join")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "meeting", actions: [snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: "video", actions: [join, snooze], intentIdentifiers: []),
        ])
        let content = UNMutableNotificationContent()
        content.title = AlarmTitleComposer.compose(memberTitles: alert.meetings.map(\.title))
        if alert.meetings.allSatisfy(\.isAllDay) {
            content.body = "All-day, today"
        } else if let start = alert.meetings.map(\.start).min() {
            content.body = "\(start > Date() ? "Starts" : "Started") at \(start.formatted(.dateTime.hour().minute()))"
        }
        content.categoryIdentifier = canJoin ? "video" : "meeting"
        content.interruptionLevel = .timeSensitive
        center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil)) { error in
            if let error { AlarmLog.app.info("notification not posted: \(error.localizedDescription, privacy: .public)") }
        }
    }

    func remove(_ alertID: String) { center.removeDeliveredNotifications(withIdentifiers: [alertID]) }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier
        let action = Action(rawValue: response.actionIdentifier) ?? .open
        await MainActor.run { onAction?(action, id) }
    }
}
