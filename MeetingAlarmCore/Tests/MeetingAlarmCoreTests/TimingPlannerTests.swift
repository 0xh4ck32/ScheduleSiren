import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: alarm timing planning (FR-03, FR-13)

/// Reference "now": one hour before the 14:00 fixture meeting.
private let oneHourBefore = fixtureDate(2026, 12, 18, 13, 0)

@Test func zeroLeadTimeSchedulesAlarmAtEventStart() {
    let plan = TimingPlanner().plan(
        for: timedOccurrence(),
        lead: try! LeadTime(minutes: 0),
        now: oneHourBefore
    )

    #expect(plan == .schedule(at: fixtureDate(2026, 12, 18, 14)))
}

@Test func advanceOffsetSchedulesAlarmBeforeEventStart() {
    let plan = TimingPlanner().plan(
        for: timedOccurrence(),
        lead: try! LeadTime(minutes: 10),
        now: oneHourBefore
    )

    #expect(plan == .schedule(at: fixtureDate(2026, 12, 18, 13, 50)))
}

@Test func missedAdvanceWarningFallsBackToEventStart() {
    // FR-13: the 13:50 advance moment has passed, but the 14:00 meeting
    // is still in the future → arm at start and record the fallback.
    let fiveMinutesBefore = fixtureDate(2026, 12, 18, 13, 55)

    let plan = TimingPlanner().plan(
        for: timedOccurrence(),
        lead: try! LeadTime(minutes: 10),
        now: fiveMinutesBefore
    )

    #expect(plan == .fallbackToStart(at: fixtureDate(2026, 12, 18, 14)))
}

@Test func eventThatAlreadyStartedIsSkipped() {
    // FR-13: no burst of historical alarms for events whose time passed.
    let afterStart = fixtureDate(2026, 12, 18, 14, 1)

    let plan = TimingPlanner().plan(
        for: timedOccurrence(),
        lead: try! LeadTime(minutes: 0),
        now: afterStart
    )

    #expect(plan == .skip)
}

@Test func planningExactlyAtEventStartIsSkipped() {
    // An alarm at the current instant is meaningless; treat as no time left.
    let plan = TimingPlanner().plan(
        for: timedOccurrence(),
        lead: try! LeadTime(minutes: 0),
        now: fixtureDate(2026, 12, 18, 14)
    )

    #expect(plan == .skip)
}

@Test func negativeLeadTimeIsRejected() {
    #expect(throws: LeadTimeError.self) {
        _ = try LeadTime(minutes: -1)
    }
}

@Test func excessiveLeadTimeIsRejected() {
    // Validated range 0...720 minutes (0–12 h); documented reversible default
    // (FR-03 "validated custom offset", FR-19 "validate ranges").
    #expect(throws: LeadTimeError.self) {
        _ = try LeadTime(minutes: 721)
    }
}