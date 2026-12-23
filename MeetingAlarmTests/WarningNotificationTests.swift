import Foundation
import MeetingAlarmCore
import Testing
import UserNotifications
@testable import MeetingAlarm

@MainActor
final class WarningNotificationTests {
    /// Holds what iOS would show or keep for later.
    private final class FakeCenter: WarningCenter, @unchecked Sendable {
        var pending: [String: UNNotificationRequest] = [:]
        var delivered: [String: UNNotificationRequest] = [:]
        var posted = 0

        func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable ((any Error)?) -> Void)?) {
            defer { completionHandler?(nil) }
            if request.trigger == nil {
                delivered[request.identifier] = request
                posted += 1
            } else {
                pending[request.identifier] = request
            }
        }
        func removePendingNotificationRequests(withIdentifiers ids: [String]) { ids.forEach { pending[$0] = nil } }
        func removeDeliveredNotifications(withIdentifiers ids: [String]) { ids.forEach { delivered[$0] = nil } }
    }

    private let center = FakeCenter()
    private let now = Date()
    private let suite = "warning-tests-\(UUID().uuidString)"

    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    private func check(failures: [String] = [], wasRead: Bool = true, paused: Bool = false, isAppOpen: Bool = false) async throws {
        let outcome = ReconciliationOutcome(
            lines: [], unscheduledOccurrenceIDs: [], lastCalendarReadAt: wasRead ? now : nil, lastReconciliationAt: wasRead ? now : nil,
            verifiedAlarmCount: 0, unscheduledCount: 0, coverageEnd: nil, health: .healthy, failures: failures)
        let settings = SettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
        await WarningNotifications(center: center, settings: settings)
            .update(CheckWarnings(outcome: outcome, pausedOpenEnded: paused), isAppOpen: isAppOpen, now: now)
    }

    @Test func everyCheckPostponesTheMissedCheckWarning() async throws {
        try await check()
        let request = try #require(center.pending[WarningNotifications.overdueID])
        let trigger = try #require(request.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(trigger.timeInterval >= CheckWarnings.overdueAfter - 1)
        #expect(center.posted == 0)

        try await check(failures: ["Fictional problem."], wasRead: false)
        #expect(center.pending[WarningNotifications.overdueID] === request, "A failed check must not postpone it")

        try await check(paused: true)
        #expect(center.pending.isEmpty)
    }

    @Test func aProblemIsReportedOnceAndClearedWhenFixed() async throws {
        try await check(failures: ["Fictional problem."])
        try await check(failures: ["Fictional problem."])
        #expect(center.posted == 1)
        #expect(center.delivered[WarningNotifications.problemID]?.content.body == "Fictional problem.")

        try await check()
        #expect(center.delivered.isEmpty)

        try await check(failures: ["Fictional problem."])
        #expect(center.posted == 2, "It came back")
    }

    @Test func theOpenAppShowsProblemsItself() async throws {
        try await check(failures: ["Fictional problem."], isAppOpen: true)
        #expect(center.posted == 0)
    }

    /// Checks remove alarms that belong to no meeting. After a restart the app
    /// must still know which one is the test alarm.
    @Test func theTestAlarmIsRemembered() throws {
        let settings = SettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(settings.testAlarm == nil)
        let id = UUID()
        settings.testAlarm = (id, now)
        #expect(settings.testAlarm?.id == id)
        settings.testAlarm = nil
        #expect(settings.testAlarm == nil)
    }
}
