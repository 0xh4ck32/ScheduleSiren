import Testing
@testable import MeetingAlarmCore

// FR-07 wiring: AlarmKit's update stream has no `.stopped` state (verified
// in the SDK: states are scheduled/countdown/paused/alerting) and `Alarm`
// exposes no metadata. A user stop surfaces as an alarm DISAPPEARING from
// the stream. The tricky part — which disappearances count as user stops —
// is pure decision logic, tested here on the host.

@Test func disappearedOwnedAlarmCountsAsUserStop() {
    let stopped = DismissalDetector.stoppedAlarmIDs(
        previous: ["a", "b"],
        current: ["b"],
        owned: ["a", "b"],
        selfCancelled: []
    )
    #expect(stopped == ["a"])
}

@Test func selfCancelledAlarmsAreNotUserStops() {
    // Our own reconcile cancels alarms; that must not create dismissal
    // records (would permanently suppress the occurrence, FR-07 abuse).
    let stopped = DismissalDetector.stoppedAlarmIDs(
        previous: ["a", "b"],
        current: ["b"],
        owned: ["a", "b"],
        selfCancelled: ["a"]
    )
    #expect(stopped.isEmpty)
}

@Test func otherAppsAlarmsAreIgnored() {
    // Only app-owned alarms (FR-09) may produce our bookkeeping.
    let stopped = DismissalDetector.stoppedAlarmIDs(
        previous: ["foreign"],
        current: [],
        owned: [],
        selfCancelled: []
    )
    #expect(stopped.isEmpty)
}

@Test func stillPresentAlarmsAreNotStops() {
    let stopped = DismissalDetector.stoppedAlarmIDs(
        previous: ["a"],
        current: ["a"],
        owned: ["a"],
        selfCancelled: []
    )
    #expect(stopped.isEmpty)
}

@Test func multipleStopsAndMixedCases() {
    let stopped = DismissalDetector.stoppedAlarmIDs(
        previous: ["a", "b", "c", "d", "e"],
        current: ["b", "e"],
        owned: ["a", "b", "c", "d"],
        selfCancelled: ["c"]
    )
    // a: disappeared, owned, not self-cancelled → stop
    // b: still present → no
    // c: self-cancelled → no
    // d: disappeared, owned, not self-cancelled → stop
    // e: foreign (not owned) → no
    #expect(stopped == ["a", "d"])
}