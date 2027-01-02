import Foundation
import Testing
@testable import MeetingAlarmCore

// Alarms for all-day events and declined invitations. Fictional fixtures only.

private let calendar = Calendar.current
private let midnight = calendar.startOfDay(for: fixtureDate(2027, 1, 4, 12)) // a Monday
private func at(_ hour: Int, day: Int = 0) -> Date {
    calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: day, to: midnight)!)!
}

private func offsite(_ id: String = "offsite", day: Int = 0, days: Int = 1, free: Bool = false, participation: ParticipationStatus? = nil) -> MeetingOccurrence {
    MeetingOccurrence(
        id: id, title: "Fictional Offsite", startDate: calendar.date(byAdding: .day, value: day, to: midnight)!,
        endDate: calendar.date(byAdding: .day, value: day + days, to: midnight)! - 1, isAllDay: true, participation: participation, isMarkedFree: free,
        calendarID: "own", alertMinutes: [30])
}

private final class Rig {
    let calendar = FakeCalendar(), alarms = FakeAlarms(), overrides = FakeOverrideStore(), ownership = FakeOwnershipStore()
    let snapshots = FakeSnapshotWriter()
    let coordinator: ReconciliationCoordinator

    init(_ events: [MeetingOccurrence], now: Date) {
        calendar.occurrences = events
        coordinator = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: FakePermissions(), ownership: ownership,
            overrides: overrides, snapshots: snapshots, refresh: FakeRefreshScheduler(), clock: { now })
    }

    func check(_ config: ReconciliationConfiguration) async -> ReconciliationOutcome { await coordinator.reconcile(config: config) }
    var ringing: [Date] { ownership.records.map(\.alarmDate).sorted() }
}

private func config(at hour: Int? = 9) -> ReconciliationConfiguration {
    ReconciliationConfiguration(
        leads: LeadPolicy(defaults: [try! LeadTime(minutes: 10), .atStart], usesEventAlerts: true, perCalendar: ["own": try! LeadTime(minutes: 15)]),
        eligibility: EligibilityPolicy(allDayMinute: hour.map { $0 * 60 }))
}

@Test func anAllDayEventRingsOnceAtTheChosenTime() async throws {
    let rig = Rig([offsite(free: true), offsite("tomorrow", day: 1)], now: at(7))
    var outcome = await rig.check(config())
    #expect(rig.ringing == [at(9), at(9, day: 1)], "Without lead times, alerts of its own, or being marked Free in the way")
    let line = try #require(outcome.lines.first)
    #expect(line.isAllDay && line.isVerified && line.startDate == at(9) && line.wantsAlarm)
    #expect(rig.snapshots.written.last?.meetings.first?.alarmDate == at(9))
    #expect(outcome.health == .healthy)

    outcome = await rig.check(config(at: 8))
    #expect(rig.ringing == [at(8), at(8, day: 1)], "A new time moves them")
    outcome = await rig.check(config(at: nil))
    #expect(rig.ringing.isEmpty)
    #expect(outcome.lines.allSatisfy { $0.isAllDay && $0.decision == .excluded(.allDay) })
}

/// A time set for it before it became an all-day event.
@Test(arguments: [OccurrenceOverride.leadTime(try! LeadTime(minutes: 30)), .enabled(try! LeadTime(minutes: 30)), .enabled(nil)])
func anAllDayEventHasNoTimeOfItsOwn(choice: OccurrenceOverride) async {
    let rig = Rig([offsite()], now: at(7))
    rig.overrides.overrides["offsite"] = choice
    _ = await rig.check(config())
    #expect(rig.ringing == [at(9)])
}

@Test func oneAllDayEventCanBeTurnedOff() async {
    let rig = Rig([offsite()], now: at(7))
    rig.overrides.overrides["offsite"] = .disabled
    let line = await rig.check(config()).lines.first
    #expect(rig.ringing.isEmpty && line?.isAlarmOffByUser == true)
}

@Test func anAllDayEventOfSeveralDaysRingsOnlyOnItsFirst() async {
    let rig = Rig([offsite(day: -1, days: 4)], now: at(7))
    let outcome = await rig.check(config())
    #expect(rig.ringing.isEmpty && outcome.health == .healthy)
}

@Test func anAllDayEventIsOverForTheDayOnceItRang() async {
    let rig = Rig([offsite()], now: at(10))
    #expect(await rig.check(config()).unscheduledCount == 0)
    #expect(rig.ringing.isEmpty)
}

/// Its time is beyond the 7 days until then: that is no missing alarm.
@Test func anAllDayEventOnTheLastDayWaitsForItsTime() async {
    let early = Rig([offsite(day: 7)], now: at(7))
    let outcome = await early.check(config())
    #expect(outcome.lines.isEmpty && outcome.health == .healthy)
    let late = Rig([offsite(day: 7)], now: at(10))
    _ = await late.check(config())
    #expect(late.ringing == [at(9, day: 7)])
}

@Test func hoursDontCountForAllDayEventsButDaysDo() {
    func decision(_ days: Set<Int>) -> EligibilityDecision {
        let policy = EligibilityPolicy(
            allDayMinute: 7 * 60, workingHours: WorkingHours(startMinute: 9 * 60, endMinute: 17 * 60, weekdays: days), calendar: calendar)
        return policy.evaluation(for: policy.placed(offsite()))
    }
    #expect(decision([2]) == .eligible)
    #expect(decision([3]) == .excluded(.nonWorkingDay))
}

/// The iPhone and the Mac can have different times, or the switch off.
@Test func devicesRecognizeAnAllDayEventAtAnyTime() {
    let event = offsite()
    let codes = [nil, 0, 8 * 60, 9 * 60].map { EligibilityPolicy(allDayMinute: $0).placed(event).code }
    #expect(Set(codes) == [MeetingCode.code(title: event.title, start: event.startDate)])
}

@Test func aDeclinedInvitationRingsOnlyIfIncluded() {
    let declined = timedOccurrence(id: "declined", participation: .declined)
    #expect(EligibilityPolicy().evaluation(for: declined) == .excluded(.declinedInvitation))
    #expect(EligibilityPolicy(includesDeclined: true).evaluation(for: declined) == .eligible)
    #expect(EligibilityPolicy(allDayMinute: 540).evaluation(for: offsite(participation: .declined)) == .excluded(.declinedInvitation))
}

@Test func theWatchKnowsWhichEventsAreAllDay() async throws {
    let rig = Rig([offsite(participation: .declined)], now: at(7))
    let outcome = await rig.check(config())
    let state = WatchState(snapshot: nil, outcome: outcome, needsSetup: false, showsTitles: true, now: at(7))
    let skipped = try #require(state.status?.skipped.first)
    #expect(skipped.isAllDay && skipped.reason == .declinedInvitation)
    #expect(try JSONDecoder().decode(SkippedMeeting.self, from: JSONEncoder().encode(skipped)) == skipped)
}

/// The Watch app can be newer than the iPhone app, and the other way round.
@Test func settingsFromAnOlderPhoneStillArrive() throws {
    var settings = WatchSettings()
    settings.includesDeclined = true
    settings.includesAllDay = true
    settings.allDayMinute = 480
    var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
    for key in ["includesDeclined", "includesAllDay", "allDayMinute"] { old[key] = nil }
    let decoded = try JSONDecoder().decode(WatchSettings.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(decoded == WatchSettings())
}
