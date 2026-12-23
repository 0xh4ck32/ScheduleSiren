import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: horizon windowing + plan assembly (FR-11, FR-13)

/// Reference "now": Friday 2026-12-18 09:00.
private let now = fixtureDate(2026, 12, 18, 9, 0)
private let zeroLead = try! LeadTime(minutes: 0)

private func builder(horizonDays: Int = 7) -> AlarmPlanBuilder {
    AlarmPlanBuilder(eligibility: EligibilityPolicy(), horizonDays: horizonDays)
}

@Test func eventsWithinHorizonArePlanned() {
    let meeting = timedOccurrence(
        id: "within",
        start: fixtureDate(2026, 12, 24, 10),
        end: fixtureDate(2026, 12, 24, 10, 30)
    )

    let plan = builder().plan(occurrences: [meeting], lead: zeroLead, now: now)

    #expect(plan.map(\.occurrence.id) == ["within"])
    #expect(plan.first?.alarmDate == fixtureDate(2026, 12, 24, 10))
}

@Test func eventsBeyondHorizonAreNotPlanned() {
    let meeting = timedOccurrence(
        id: "beyond",
        start: fixtureDate(2026, 12, 26, 10),
        end: fixtureDate(2026, 12, 26, 10, 30)
    )

    let plan = builder().plan(occurrences: [meeting], lead: zeroLead, now: now)

    #expect(plan.isEmpty)
}

@Test func eventStartingExactlyAtHorizonEndIsIncluded() {
    // Horizon end = now + 7 days = 2026-12-25 09:00; boundary is inclusive.
    let meeting = timedOccurrence(
        id: "boundary",
        start: fixtureDate(2026, 12, 25, 9),
        end: fixtureDate(2026, 12, 25, 9, 30)
    )

    let plan = builder().plan(occurrences: [meeting], lead: zeroLead, now: now)

    #expect(plan.map(\.occurrence.id) == ["boundary"])
}

@Test func ineligibleAndAlreadyStartedEventsAreNotPlanned() {
    let allDay = MeetingOccurrence(
        id: "allday",
        title: "PoC Focus Day",
        startDate: fixtureDate(2026, 12, 19, 9),
        endDate: fixtureDate(2026, 12, 20, 9),
        isAllDay: true
    )
    let yesterday = timedOccurrence(
        id: "yesterday",
        start: fixtureDate(2026, 12, 17, 10),
        end: fixtureDate(2026, 12, 17, 10, 30)
    )

    let plan = builder().plan(occurrences: [allDay, yesterday], lead: zeroLead, now: now)

    #expect(plan.isEmpty)
}

@Test func plansAreSortedByAlarmTimeWithDeterministicTieBreak() {
    let later = timedOccurrence(id: "b-later", start: fixtureDate(2026, 12, 18, 15), end: fixtureDate(2026, 12, 18, 15, 30))
    let earlier = timedOccurrence(id: "a-earlier", start: fixtureDate(2026, 12, 18, 11), end: fixtureDate(2026, 12, 18, 11, 30))

    let plan = builder().plan(occurrences: [later, earlier], lead: zeroLead, now: now)

    #expect(plan.map(\.occurrence.id) == ["a-earlier", "b-later"])
}

@Test func simultaneousMeetingsAreAllPlannedWithoutSilentlyDroppingAny() {
    // PRD §4 "Meeting eligibility and conflicts": never silently drop a
    // meeting; identical alarm times keep a deterministic order.
    let first = timedOccurrence(id: "z-first", title: "PoC Kickoff", start: fixtureDate(2026, 12, 18, 14), end: fixtureDate(2026, 12, 18, 14, 30))
    let second = timedOccurrence(id: "a-second", title: "PoC 1:1", start: fixtureDate(2026, 12, 18, 14), end: fixtureDate(2026, 12, 18, 14, 15))

    let plan = builder().plan(occurrences: [first, second], lead: zeroLead, now: now)

    #expect(plan.map(\.occurrence.id) == ["a-second", "z-first"])
}