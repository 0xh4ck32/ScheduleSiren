import EventKit
import Foundation
import MeetingAlarmCore
import Synchronization
import Testing

// The app's own logic from calendar to alert, without windows or a real
// calendar. Alarms here are due a moment after the test sets them.

private struct FictionalCalendar: CalendarReading {
    let meetings: [MeetingOccurrence]
    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) -> [MeetingOccurrence] {
        meetings.filter { $0.endDate > from && $0.startDate < to }
    }
}

@MainActor
final class Rig {
    let app: MacCoordinator
    var isInUse = true

    init(titles: [String] = ["Fictional"], permissions: MacPermissions = MacPermissions(status: { .fullAccess }), startsIn delay: TimeInterval = 0.5, calendar: (any CalendarReading)? = nil, snapshots: MacSnapshots? = nil, warnings: (any WarningCenter)? = nil, configure: (SettingsStore) -> Void = { _ in }) {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        settings.onboardingCompleted = true
        settings.sendsProblemReports = false
        configure(settings)
        let start = Date() + delay
        let link = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil)
        let calendar = calendar ?? FictionalCalendar(meetings: titles.map {
            MeetingOccurrence(id: $0, title: $0, startDate: start, endDate: start + 1800, isAllDay: false, joinLink: link)
        })
        var inUse: () -> Bool = { true }
        app = MacCoordinator(
            defaults: defaults, calendar: calendar, permissions: permissions,
            presence: { MacPresence(isLocked: !inUse(), isDisplayAsleep: false, idle: 0) }, snapshots: snapshots, warnings: warnings)
        inUse = { [weak self] in self?.isInUse ?? false }
    }

    /// Waits for `condition`; false after 5 seconds.
    func waits(for condition: () -> Bool) async -> Bool {
        for _ in 0..<250 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }
}

@Suite @MainActor struct MacCoordinatorTests {
    @Test func aDueMeetingAlertsAndDismissingItIsFinal() async throws {
        let rig = Rig()
        await rig.app.check()
        #expect(rig.app.outcome?.verifiedAlarmCount == 1)
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        let alert = try #require(rig.app.alerts.first)
        #expect(alert.meetings.map(\.title) == ["Fictional"])
        #expect(alert.meetings.first?.link != nil)
        rig.app.dismiss(alert.id)
        #expect(await rig.waits { rig.app.alerts.isEmpty && rig.app.outcome?.lines.first?.isAlarmOffByUser == true })
        await rig.app.check()
        #expect(rig.app.alerts.isEmpty && rig.app.outcome?.verifiedAlarmCount == 0)
    }

    @Test func snoozeClosesTheAlertAndSaysUntilWhen() async throws {
        let rig = Rig()
        await rig.app.check()
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        rig.app.snooze(try #require(rig.app.alerts.first).id)
        #expect(await rig.waits { rig.app.alerts.isEmpty && rig.app.outcome?.lines.first?.snoozedUntil != nil })
    }

    @Test func nobodyAtTheMacMeansSilenceAndARecord() async {
        let rig = Rig()
        rig.isInUse = false
        await rig.app.check()
        #expect(await rig.waits { rig.app.skippedToday == 1 })
        #expect(rig.app.alerts.isEmpty)
    }

    /// Checks remove alerts that belong to no meeting, but not this one.
    @Test func aCheckLeavesTheTestAlertAlone() async throws {
        let rig = Rig(startsIn: 3600)
        rig.app.sendTestAlert()
        try await Task.sleep(for: .milliseconds(300))
        await rig.app.check()
        #expect(await rig.waits { rig.app.alerts.contains { $0.id == MacCoordinator.testAlertID.uuidString } })
    }

    /// The setting for people who leave alerts to the iPhone.
    @Test func alertsCanBeLeftToTheIPhone() async throws {
        let rig = Rig { $0.alertsOnMac = false }
        await rig.app.check()
        #expect(rig.app.outcome?.verifiedAlarmCount == 0)
        #expect(rig.app.outcome?.lines.count == 1, "The menu still lists meetings")
        try await Task.sleep(for: .seconds(1))
        #expect(rig.app.alerts.isEmpty && rig.app.skippedToday == 0)
    }

    @Test func pausingClosesAnAlert() async {
        let rig = Rig()
        await rig.app.check()
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        await rig.app.setPaused(true, until: Date() + 3600)
        #expect(await rig.waits { rig.app.alerts.isEmpty })
        #expect(rig.app.isPaused)
    }

    @Test func meetingsDueTogetherShareAnAlertAndTitlesCanBeHidden() async throws {
        let rig = Rig(titles: ["Fictional A", "Fictional B"]) { $0.snapshotShowsTitles = false }
        await rig.app.check()
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        #expect(rig.app.alerts.count == 1)
        #expect(rig.app.alerts.first?.meetings.map(\.title) == ["Meeting", "Meeting"])
    }

    /// After "Allow", macOS kept reporting "not determined" to the running
    /// app, which then asked again and again and never showed a meeting.
    @Test func allowingTheCalendarCountsAtOnce() async {
        let rig = Rig(permissions: MacPermissions(status: { .notDetermined }, ask: { true }))
        rig.app.openCalendarPrivacy = { Issue.record("Nothing to change in System Settings") }
        await rig.app.check()
        #expect(!rig.app.calendarAccess)
        await rig.app.requestCalendarAccess()
        #expect(rig.app.calendarAccess)
        #expect(rig.app.outcome?.lines.count == 1)
    }

    @Test func afterARefusalTheButtonOpensSystemSettings() async {
        for status in [EKAuthorizationStatus.notDetermined, .denied] {
            let rig = Rig(permissions: MacPermissions(status: { status }, ask: { false }))
            var opened = 0
            rig.app.openCalendarPrivacy = { opened += 1 }
            if status == .notDetermined { await rig.app.requestCalendarAccess() }
            #expect(opened == 0)
            await rig.app.requestCalendarAccess()
            #expect(opened == 1 && !rig.app.calendarAccess)
        }
    }

    /// The alert still comes, but the widgets stop showing meetings.
    @Test func takingBackCalendarAccessClearsTheWidgetsAndKeepsTheAlert() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("access-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let status = Mutex(EKAuthorizationStatus.fullAccess)
        let rig = Rig(
            permissions: MacPermissions(status: { status.withLock { $0 } }), startsIn: 2,
            snapshots: MacSnapshots(directory: { folder }, updateWidgets: {}))
        await rig.app.check()
        #expect(SnapshotStore(directoryURL: folder).read()?.meetings.count == 1)
        status.withLock { $0 = .writeOnly }
        await rig.app.check()
        #expect(!rig.app.calendarAccess && SnapshotStore(directoryURL: folder).read()?.meetings.isEmpty == true)
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
    }

    @Test func aCheckForgetsOldSkippedAlertsAndHiddenTitles() async {
        func skipped(_ title: String, hoursAgo: Double) -> SkippedAlert {
            SkippedAlert(date: Date() - hoursAgo * 3600, title: title, start: Date(), code: title)
        }
        let rig = Rig(startsIn: 3600) {
            $0.snapshotShowsTitles = false
            $0.skippedAlerts = [skipped("Old", hoursAgo: 37), skipped("Recent", hoursAgo: 1)]
        }
        await rig.app.check()
        #expect(rig.app.settings.skippedAlerts.map(\.code) == ["Recent"] && rig.app.settings.skippedAlerts.first?.title == nil)
    }
}
