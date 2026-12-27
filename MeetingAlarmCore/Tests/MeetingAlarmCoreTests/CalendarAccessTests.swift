import Foundation
import Testing
@testable import MeetingAlarmCore

/// Without the calendar the app can't update alarms. It then keeps the ones
/// that are set, unless the person wants silence, and shows no old meetings.
struct CalendarAccessTests {
    private static let now = fixtureDate(2026, 12, 18, 9)
    private static func at(_ hour: Int) -> Date { fixtureDate(2026, 12, 18, hour) }

    private let calendar = FakeCalendar(), alarms = FakeAlarms(), permissions = FakePermissions(), ownership = FakeOwnershipStore()
    private let overrides = FakeOverrideStore(), snapshots = FakeSnapshotWriter(), refresh = FakeRefreshScheduler()
    private let coordinator: ReconciliationCoordinator

    /// Alarms at 10 and 14, both set.
    init() async {
        coordinator = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: permissions, ownership: ownership, overrides: overrides,
            snapshots: snapshots, refresh: refresh, clock: { Self.now })
        calendar.occurrences = [10, 14].map { Self.meeting(at: $0) }
        _ = await check()
    }

    private static func meeting(at hour: Int) -> MeetingOccurrence {
        timedOccurrence(
            id: OccurrenceID.make(event: "e\(hour)", anchor: at(hour)), title: "Fictional \(hour)", start: at(hour), end: at(hour) + 1800)
    }

    private func check(paused: Bool = false, until: Date? = nil, calendars: [String]? = nil) async -> ReconciliationOutcome {
        var config = ReconciliationConfiguration.default
        config.paused = paused
        config.pausedUntil = until
        config.calendarIDs = calendars
        return await coordinator.reconcile(config: config)
    }

    private var registered: Int { (try? alarms.registeredAlarms().count) ?? -1 }

    private func expectNothingShown() {
        #expect(snapshots.written.count == 2)
        #expect(snapshots.written.last?.meetings.isEmpty == true && snapshots.written.last?.health == .needsAttention)
        #expect(snapshots.written.last?.verifiedAlarmCount == 0)
    }

    @Test func losingAccessKeepsTheAlarmsButShowsNoMeetings() async {
        permissions.calendarAccess = .revoked
        let outcome = await check()
        #expect(registered == 2 && ownership.records.count == 2 && alarms.cancelled.isEmpty)
        #expect(outcome.failures == ["Calendar access isn't turned on. Alarms already set will still ring, but won't be updated."])
        #expect(outcome.lastReconciliationAt == nil && outcome.lines.isEmpty)
        expectNothingShown()
        #expect(calendar.fetchCount == 1)
        #expect(refresh.requestCount == 2, "A later check notices when access is back")
    }

    @Test func pausingStillWorksWithoutAccess() async {
        permissions.calendarAccess = .revoked
        let outcome = await check(paused: true)
        #expect(registered == 0 && ownership.records.isEmpty)
        #expect(outcome.failures == ["Calendar access isn't turned on, so no alarms are scheduled."])
        expectNothingShown()
    }

    @Test func aTimedPauseRemovesOnlyTheAlarmsInIt() async {
        permissions.calendarAccess = .revoked
        let outcome = await check(until: Self.at(12))
        #expect(registered == 1 && ownership.records.map(\.alarmDate) == [Self.at(14)])
        #expect(outcome.failures.first?.contains("will still ring") == true)
        _ = await check(until: Self.at(8))
        #expect(registered == 1, "That pause is over")
        _ = await check(until: Self.at(15))
        #expect(registered == 0)
    }

    @Test func anAlarmThatCannotBeRemovedIsNamed() async throws {
        permissions.calendarAccess = .revoked
        alarms.cancelFailures = [try #require(ownership.records.first).alarmID]
        let outcome = await check(paused: true)
        #expect(registered == 1 && ownership.records.count == 1)
        #expect(outcome.failures.contains("1 old alarm couldn't be removed and may still ring."))
    }

    @Test func undeterminedAccessTouchesNothing() async {
        permissions.calendarAccess = .undetermined
        _ = await check(paused: true)
        #expect(registered == 2 && snapshots.written.count == 1)
    }

    @Test func givingAccessBackRestoresEverything() async {
        permissions.calendarAccess = .revoked
        _ = await check(paused: true)
        permissions.calendarAccess = .granted
        let outcome = await check()
        #expect(registered == 2 && outcome.health == .healthy)
        #expect(snapshots.written.last?.meetings.count == 2)
    }

    // MARK: Odd reads

    @Test(arguments: [
        (CalendarReadError.noCalendars, "Schedule Siren found no calendars on this device. Check your accounts in the Calendar app."),
        (.chosenCalendarsMissing, "The calendars you chose can't be found. Check your calendars in Settings."),
    ])
    func aDoubtfulReadKeepsTheAlarmsAndSaysWhatToDo(error: CalendarReadError, text: String) async {
        calendar.fetchError = error
        let outcome = await check()
        #expect(registered == 2 && snapshots.written.count == 1)
        #expect(outcome.failures == ["\(text) Alarms already set will still ring, but won't be updated."])
        #expect(outcome.lastReconciliationAt == nil)
    }

    /// Before, an empty read removed them. Now that it fails, a pause has to.
    @Test func pausingWorksWhenTheCalendarCannotBeRead() async {
        for error in [CalendarReadError.noCalendars, CalendarReadError.chosenCalendarsMissing, FakeError.calendarRead] as [any Error] {
            calendar.fetchError = nil
            _ = await check()
            #expect(registered == 2)
            calendar.fetchError = error
            _ = await check(paused: true)
            #expect(registered == 0)
            #expect(snapshots.written.last?.meetings.isEmpty == true, "Widgets must not promise alarms that are gone")
        }
    }

    /// The person can turn it off while the calendar is being read.
    @Test func accessLostDuringTheReadCountsAsLost() async {
        final class Closing: CalendarReading, @unchecked Sendable {
            let permissions: FakePermissions
            init(_ permissions: FakePermissions) { self.permissions = permissions }
            func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence] {
                permissions.calendarAccess = .revoked
                throw CalendarReadError.accessLost
            }
        }
        let coordinator = ReconciliationCoordinator(
            calendar: Closing(permissions), alarms: alarms, permissions: permissions, ownership: ownership, overrides: overrides,
            snapshots: snapshots, refresh: refresh, clock: { Self.now })
        let outcome = await coordinator.reconcile(config: .default)
        #expect(registered == 2)
        #expect(outcome.failures.first?.hasPrefix("Calendar access isn't turned on.") == true)
        expectNothingShown()
    }

    @Test func aReadIsDoubtedOnlyForAReason() throws {
        func check(_ access: CalendarAccess, _ present: Set<String>, chosen: [String]? = nil) throws {
            try CalendarReadError.check(access: access, calendars: present, chosen: chosen)
        }
        #expect(throws: CalendarReadError.accessLost) { try check(.revoked, ["a"]) }
        #expect(throws: CalendarReadError.accessLost) { try check(.revoked, []) }
        #expect(throws: CalendarReadError.noCalendars) { try check(.granted, []) }
        #expect(throws: CalendarReadError.noCalendars) { try check(.granted, [], chosen: ["a"]) }
        #expect(throws: CalendarReadError.chosenCalendarsMissing) { try check(.granted, ["new"], chosen: ["a", "b"]) }
        try check(.granted, ["a"])
        try check(.granted, ["a"], chosen: ["a", "b"])
        try check(.granted, ["a"], chosen: [])
        // macOS can say so for a while after "Allow".
        try check(.undetermined, ["a"])
    }

    /// A full sync can give a calendar a new ID. Its alarms can't be told
    /// from those of deleted meetings, but the person hears about it.
    @Test func oneMissingCalendarIsNamedAsAProblem() async {
        calendar.lacksChosenCalendar = true
        let outcome = await check(calendars: ["a", "gone"])
        #expect(outcome.failures == ["A calendar you chose can't be found. Check your calendars in Settings."])
        #expect(outcome.health == .needsAttention && outcome.lastReconciliationAt != nil && registered == 2)
        #expect(await check(paused: true, calendars: ["a", "gone"]).failures.isEmpty, "Nothing is missed during a pause")
        #expect(await check().failures.isEmpty, "All calendars: none can be missing")
    }

    /// Otherwise the problem above would never go away.
    @Test func changingTheChoiceDropsCalendarsThatAreGone() {
        func turning(_ id: String, _ isOn: Bool, _ chosen: [String]?, _ available: [String] = ["a", "b", "c"]) -> [String] {
            ChosenCalendars.turning(id, on: isOn, chosen: chosen, available: available)
        }
        #expect(turning("b", true, ["a", "gone"]) == ["a", "b"])
        #expect(turning("a", false, ["a", "gone"]) == [])
        #expect(turning("a", false, nil) == ["b", "c"])
        #expect(turning("a", true, ["a"]) == ["a"])
        #expect(turning("a", false, ["a", "b"], []) == ["b"], "A list that didn't load says nothing")
    }

    // MARK: Old choices

    @Test func choicesForLongPastMeetingsAreForgotten() async {
        let day: TimeInterval = 86400
        func id(_ days: Double) -> String { OccurrenceID.make(event: "a|b", anchor: Self.now + days * day) }
        // Moved to today from long ago, so its choice still counts.
        let moved = timedOccurrence(id: id(-200), start: Self.at(16), end: Self.at(17))
        calendar.occurrences.append(moved)
        overrides.overrides = [id(-91): .disabled, id(-89): .disabled, id(3): .disabled, "unknown": .disabled, moved.id: .disabled]
        overrides.dismissals = [
            DismissalRecord(occurrenceID: "old", dismissedAt: Self.now - 91 * day, kind: .stopped),
            DismissalRecord(occurrenceID: "recent", dismissedAt: Self.now - 89 * day, kind: .stopped),
        ]
        _ = await check()
        #expect(Set(overrides.overrides.keys) == [id(-89), id(3), "unknown", moved.id])
        #expect(overrides.dismissals.map(\.occurrenceID) == ["recent"])
    }

    @Test func aFailedReadForgetsNoChoices() async {
        overrides.overrides = [OccurrenceID.make(event: "a", anchor: Self.now - 200 * 86400): .disabled]
        calendar.fetchError = FakeError.calendarRead
        _ = await check()
        #expect(overrides.overrides.count == 1)
    }

    @Test func occurrenceIDsKeepTheirForm() {
        let id = OccurrenceID.make(event: "x|y", anchor: Date(timeIntervalSince1970: 1_800_000_000.7))
        #expect(id == "x|y|1800000000", "Alarms and choices already saved use it")
        #expect(OccurrenceID.anchor(of: id) == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(OccurrenceID.anchor(of: "poc-test-alarm") == nil && OccurrenceID.anchor(of: "x|") == nil)
    }
}
