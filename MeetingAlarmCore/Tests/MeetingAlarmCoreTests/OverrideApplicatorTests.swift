import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: overrides + dismissal history (FR-07, FR-08)

// FR-08: per-event overrides (disable/restore, change timing) are durable and
// must survive reconciliation. FR-07: a dismissed (stopped) alarm must not
// cause the same occurrence to be automatically rearmed.

private let now = fixtureDate(2026, 12, 18, 13, 0)

private func planned(_ id: String, hour: Int, isFallback: Bool = false) -> PlannedAlarm {
    PlannedAlarm(
        occurrence: timedOccurrence(
            id: id,
            start: fixtureDate(2026, 12, 18, hour),
            end: fixtureDate(2026, 12, 18, hour, 30)
        ),
        alarmDate: fixtureDate(2026, 12, 18, hour),
        isFallbackToStart: isFallback
    )
}

@Test func disabledOccurrenceIsRemovedFromDesiredPlan() {
    let desired = [planned("a", hour: 14), planned("b", hour: 15)]

    let resolved = OverrideApplicator().resolve(
        desired,
        overrides: ["a": .disabled],
        dismissals: [],
        now: now
    )

    #expect(resolved.map(\.occurrence.id) == ["b"])
}

@Test func leadTimeOverrideChangesAlarmDate() {
    let desired = [planned("a", hour: 14)]

    let resolved = OverrideApplicator().resolve(
        desired,
        overrides: ["a": .leadTime(try! LeadTime(minutes: 15))],
        dismissals: [],
        now: now
    )

    #expect(resolved.first?.alarmDate == fixtureDate(2026, 12, 18, 13, 45))
    #expect(resolved.first?.isFallbackToStart == false)
}

@Test func leadOverridePastItsMomentFallsBackToStartAndIsRecorded() {
    // now 13:30, override lead 60 min → desired moment 13:00 already passed;
    // meeting at 14:00 is still upcoming → fallback, recorded (FR-13).
    let atHalfPast = fixtureDate(2026, 12, 18, 13, 30)

    let resolved = OverrideApplicator().resolve(
        [planned("a", hour: 14)],
        overrides: ["a": .leadTime(try! LeadTime(minutes: 60))],
        dismissals: [],
        now: atHalfPast
    )

    #expect(resolved.first?.alarmDate == fixtureDate(2026, 12, 18, 14))
    #expect(resolved.first?.isFallbackToStart == true)
}

@Test func stoppedOccurrenceIsNotRearmed() {
    let stop = DismissalRecord(occurrenceID: "a", dismissedAt: fixtureDate(2026, 12, 18, 12), kind: .stopped)

    let resolved = OverrideApplicator().resolve(
        [planned("a", hour: 14), planned("b", hour: 15)],
        overrides: [:],
        dismissals: [stop],
        now: now
    )

    #expect(resolved.map(\.occurrence.id) == ["b"])
}

@Test func snoozedRecordDoesNotRemoveOccurrenceFromDesiredPlan() {
    // Assumption (device verification pending, PoC T3): system snooze
    // re-fires the same alarm, so reconciliation must not drop it.
    let snooze = DismissalRecord(occurrenceID: "a", dismissedAt: fixtureDate(2026, 12, 18, 12), kind: .snoozed)

    let resolved = OverrideApplicator().resolve(
        [planned("a", hour: 14)],
        overrides: [:],
        dismissals: [snooze],
        now: now
    )

    #expect(resolved.map(\.occurrence.id) == ["a"])
}

@Test func overrideApplicationIsIdempotentAndOrderPreserving() {
    let desired = [planned("b", hour: 15), planned("a", hour: 14)]
    let overrides: [String: OccurrenceOverride] = ["a": .disabled]

    let once = OverrideApplicator().resolve(desired, overrides: overrides, dismissals: [], now: now)
    let twice = OverrideApplicator().resolve(once, overrides: overrides, dismissals: [], now: now)

    #expect(once.map(\.occurrence.id) == ["b"])
    #expect(twice == once)
}