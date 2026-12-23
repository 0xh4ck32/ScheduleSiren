import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: several alarms per meeting, event alert times, per-calendar lead (FR-02/FR-03)

private func m(_ minutes: Int) -> LeadTime { try! LeadTime(minutes: minutes) }
private let start = fixtureDate(2026, 12, 18, 14)

private func occurrence(calendarID: String? = nil, alerts: [Int] = []) -> MeetingOccurrence {
    MeetingOccurrence(id: "a", title: "Fictional", startDate: start, endDate: start.addingTimeInterval(1800),
                      isAllDay: false, calendarID: calendarID, alertMinutes: alerts)
}

@Test func leadPolicyOrdersDeduplicatesAndCapsDefaults() {
    let policy = LeadPolicy(defaults: [m(0), m(10), m(10), m(30), m(5)])
    #expect(policy.leads(for: occurrence()) == [m(10), m(5), m(0)], "Nearest the start win")
    #expect(LeadPolicy(defaults: []).leads(for: occurrence()) == [m(0)], "Never silently no alarm")
}

@Test func calendarLeadReplacesTheDefaults() {
    let policy = LeadPolicy(defaults: [m(10), m(0)], perCalendar: ["work": m(5)])
    #expect(policy.leads(for: occurrence(calendarID: "work")) == [m(5)])
    #expect(policy.leads(for: occurrence(calendarID: "home")) == [m(10), m(0)])
}

@Test func eventAlertsWinWhenEnabledAndFallBackOtherwise() {
    let policy = LeadPolicy(defaults: [m(0)], usesEventAlerts: true, perCalendar: ["work": m(5)])
    #expect(policy.leads(for: occurrence(calendarID: "work", alerts: [15, 60])) == [m(60), m(15)])
    #expect(policy.leads(for: occurrence(calendarID: "work")) == [m(5)])
    // One day before is outside the supported range: not usable.
    #expect(policy.leads(for: occurrence(alerts: [1440, -5])) == [m(0)])
    // Over the cap, the alerts nearest the start are kept.
    #expect(policy.leads(for: occurrence(alerts: [60, 30, 10, 5])) == [m(30), m(10), m(5)])
    let off = LeadPolicy(defaults: [m(0)])
    #expect(off.leads(for: occurrence(alerts: [15])) == [m(0)])
}

private func plan(_ leads: [LeadTime], now: Date) -> [PlannedAlarm] {
    AlarmPlanBuilder().plan(occurrences: [occurrence()], leads: LeadPolicy(defaults: leads), now: now)
}

@Test func eachLeadTimeProducesItsOwnAlarm() {
    let alarms = plan([m(10), m(0)], now: start.addingTimeInterval(-3600))
    #expect(alarms.map(\.alarmDate) == [start.addingTimeInterval(-600), start])
    #expect(alarms.map(\.slot) == [0, 1])
    #expect(Set(alarms.map(\.id)).count == 2)
}

@Test func aMissedEarlyAlarmDoesNotFallBackWhenAnotherStillRings() {
    let alarms = plan([m(10), m(5)], now: start.addingTimeInterval(-7 * 60))
    #expect(alarms.map(\.alarmDate) == [start.addingTimeInterval(-300)])
    #expect(alarms.allSatisfy { !$0.isFallbackToStart })
    #expect(alarms.map(\.slot) == [1], "The slot stays stable as earlier alarms pass")
}

@Test func allMissedLeadsFallBackToOneAlarmAtStart() {
    let alarms = plan([m(10), m(5)], now: start.addingTimeInterval(-60))
    #expect(alarms.map(\.alarmDate) == [start])
    #expect(alarms.first?.isFallbackToStart == true)
}

// MARK: Grouping

private func startingTogether() -> [MeetingOccurrence] {
    [
        timedOccurrence(id: "a", title: "A", start: start, end: start.addingTimeInterval(3600)),
        timedOccurrence(id: "b", title: "B", start: start, end: start.addingTimeInterval(5400)),
    ]
}

@Test func meetingsStartingTogetherShareEachAlarm() {
    let desired = AlarmPlanBuilder().plan(
        occurrences: startingTogether(), leads: LeadPolicy(defaults: [m(10), m(0)]), now: start.addingTimeInterval(-7200))
    let groups = AlarmGroupBuilder().group(desired: desired)
    #expect(groups.map(\.alarmDate) == [start.addingTimeInterval(-600), start])
    #expect(groups.allSatisfy { $0.occurrenceIDs == ["a", "b"] })
    #expect(Set(groups.map(\.identity)).count == 2)
}

@Test func presentationOptionsChangeTheIdentityOnlyWhenTheyChange() {
    let desired = plan([m(0)], now: start.addingTimeInterval(-3600))
    func id(_ o: AlarmOptions?) -> UUID {
        AlarmGroupBuilder().group(desired: desired, options: o)[0].identity
    }
    let five = AlarmOptions(snoozeMinutes: 5, soundID: "default", prefersJoinButton: false)
    let ten = AlarmOptions(snoozeMinutes: 10, soundID: "default", prefersJoinButton: false)
    let chime = AlarmOptions(snoozeMinutes: 5, soundID: "chime", prefersJoinButton: false)
    #expect(id(five) == id(five))
    #expect(Set([id(nil), id(five), id(ten), id(chime)]).count == 4)
    // No link: preferring Join changes nothing about this alarm.
    let join = AlarmOptions(snoozeMinutes: 5, soundID: "default", prefersJoinButton: true)
    #expect(id(join) == id(five))
}

@Test func theSecondButtonIsJoinOnlyForLinkedMeetingsThatPreferIt() {
    let link = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/1", location: nil, notes: nil)
    let linked = MeetingOccurrence(id: "l", title: "L", startDate: start, endDate: start.addingTimeInterval(60),
                                   isAllDay: false, joinLink: link)
    func presentation(_ o: MeetingOccurrence, prefersJoin: Bool, titles: Bool = true) -> AlarmPresentationSpec? {
        AlarmGroupBuilder().group(
            desired: [PlannedAlarm(occurrence: o, alarmDate: start, isFallbackToStart: false)], showsTitles: titles,
            options: AlarmOptions(snoozeMinutes: 5, soundID: "default", prefersJoinButton: prefersJoin)
        )[0].presentation
    }
    #expect(presentation(linked, prefersJoin: true)?.secondary == .join)
    #expect(presentation(linked, prefersJoin: false)?.secondary == .snooze(minutes: 5))
    #expect(presentation(linked, prefersJoin: false)?.canJoin == true)
    #expect(presentation(occurrence(), prefersJoin: true)?.secondary == .snooze(minutes: 5))
    #expect(presentation(linked, prefersJoin: false, titles: false)?.lockScreenTitle == "Meeting")
    #expect(presentation(linked, prefersJoin: false)?.lockScreenTitle == "L")
}

// MARK: Overrides and dismissals with several alarms

@Test func aMeetingOverrideReplacesAllItsAlarmsWithOne() {
    let now = start.addingTimeInterval(-7200)
    let resolved = OverrideApplicator().resolve(
        plan([m(10), m(0)], now: now), overrides: ["a": .leadTime(m(30))], dismissals: [], now: now)
    #expect(resolved.map(\.alarmDate) == [start.addingTimeInterval(-1800)])
}

@Test func stoppingTheEarlyAlarmKeepsTheLaterOne() {
    let now = start.addingTimeInterval(-540)
    let early = start.addingTimeInterval(-600)
    let stop = DismissalRecord(occurrenceID: "a", dismissedAt: now, kind: .stopped, alarmDate: early)
    let resolved = OverrideApplicator().resolve(plan([m(10), m(0)], now: now), overrides: [:], dismissals: [stop], now: now)
    #expect(resolved.map(\.alarmDate) == [start])
}

@Test func stoppingTheOnlyAlarmNeverFallsBackToStart() {
    let now = start.addingTimeInterval(-540)
    let stop = DismissalRecord(occurrenceID: "a", dismissedAt: now, kind: .stopped, alarmDate: start.addingTimeInterval(-600))
    #expect(OverrideApplicator().resolve(plan([m(10)], now: now), overrides: [:], dismissals: [stop], now: now).isEmpty)
    #expect(OverrideApplicator().resolve(
        plan([m(0)], now: now), overrides: ["a": .leadTime(m(10))], dismissals: [stop], now: now).isEmpty)
}

// MARK: Timed pause

@Test func timedPauseSilencesOnlyAlarmsInsideIt() {
    let until = start.addingTimeInterval(-5 * 60)
    let now = start.addingTimeInterval(-7200)
    let alarms = plan([m(10), m(0)], now: now)
    #expect(PauseFilter.apply(alarms, until: until).map(\.alarmDate) == [start])
    // The only alarm is inside the pause but the meeting is not: ring at start.
    let single = PauseFilter.apply(plan([m(10)], now: now), until: until)
    #expect(single.map(\.alarmDate) == [start])
    #expect(single.first?.isFallbackToStart == true)
    #expect(PauseFilter.apply(alarms, until: start.addingTimeInterval(60)).isEmpty)
}

@Test func slotsLandingOnTheSameMomentBecomeOneAlarm() {
    let meetings = startingTogether()
    let groups = AlarmGroupBuilder().group(desired: [
        PlannedAlarm(occurrence: meetings[0], alarmDate: start, isFallbackToStart: false, slot: 1),
        PlannedAlarm(occurrence: meetings[1], alarmDate: start, isFallbackToStart: false, slot: 0),
    ])
    #expect(groups.map(\.occurrenceIDs) == [["a", "b"]])
}
