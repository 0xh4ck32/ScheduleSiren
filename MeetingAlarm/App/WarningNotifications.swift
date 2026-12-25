import Foundation
import MeetingAlarmCore
import UserNotifications

/// The part of the notification center used here, replaced in tests.
protocol WarningCenter: Sendable {
    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable ((any Error)?) -> Void)?)
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: WarningCenter {}

/// Tells the user, while the app is closed, that alarms need attention or
/// that the calendar hasn't been checked for too long. iOS delivers the second
/// one by itself: each check moves it further into the future, so it only
/// appears when the checks stop. Carries no meeting titles (PR-04).
@MainActor
struct WarningNotifications {
    static let problemID = "warning.problem"
    static let overdueID = "warning.overdue"

    var center: any WarningCenter = UNUserNotificationCenter.current()
    var settings = SettingsStore()

    /// - Parameter isAppOpen: the app then shows the problem itself.
    func update(_ warnings: CheckWarnings, isAppOpen: Bool, now: Date = Date()) async {
        switch warnings.overdue {
        case .at(let date):
            center.removeDeliveredNotifications(withIdentifiers: [Self.overdueID])
            await add(
                Self.overdueID, title: "Your calendar hasn't been checked recently",
                body: "Open Schedule Siren to update your alarms. Alarms already set will still ring.",
                after: max(1, date.timeIntervalSince(now)))
        case .none:
            center.removePendingNotificationRequests(withIdentifiers: [Self.overdueID])
            center.removeDeliveredNotifications(withIdentifiers: [Self.overdueID])
        case .unchanged:
            break
        }

        // Once per problem, not at every background check.
        let known = settings.lastWarning
        settings.lastWarning = warnings.problem
        guard let problem = warnings.problem else {
            center.removeDeliveredNotifications(withIdentifiers: [Self.problemID])
            return
        }
        guard problem != known, !isAppOpen else { return }
        await add(Self.problemID, title: "Your \(alarmNoun)s need attention", body: problem)
    }

    private func add(_ id: String, title: String, body: String, after delay: TimeInterval? = nil) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = delay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        // Awaited: iOS may suspend the app as soon as a background check ends.
        let error = await withCheckedContinuation { continuation in
            center.add(request) { continuation.resume(returning: $0) }
        }
        if let error { AlarmLog.app.info("warning not posted: \(error.localizedDescription, privacy: .public)") }
    }
}
