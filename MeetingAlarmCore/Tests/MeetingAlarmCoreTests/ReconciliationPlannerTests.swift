import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: reconciliation diff on GROUPS (FR-12, PRD §6.3, G0 §15.2.5)

// The diff operates on desired GROUPS instead of per-occurrence alarms:
// desired group with no owned record → .schedule; owned but unregistered
// (lost) → re-arm (.schedule, same deterministic ID); owned + registered
// + identity matches → .keep; owned record whose identity is no longer
// desired → .cancel (stale group / split block / removed member). A group
// whose membership/date/title changed gets a NEW identity: the old
// records are replaced via the schedule-first path (FR-12 ordering).

private let now = fixtureDate(2026, 12, 18, 9, 0)

/// Singleton group through the real builder (identity = v1 alarmID).
private func desired(_ occurrenceID: String, at hour: Int, minute: Int = 0) -> PlannedAlarmGroup {
    let start = fixtureDate(2026, 12, 18, hour, minute)
    let alarm = PlannedAlarm(
        occurrence: timedOccurrence(
            id: occurrenceID,
            start: start,
            end: fixtureDate(2026, 12, 18, hour, minute + 30)
        ),
        alarmDate: start,
        isFallbackToStart: false
    )
    return AlarmGroupBuilder().group(desired: [alarm]).first!
}

/// Multi-member group through the real builder (identity = v2 groupAlarmID).
private func groupOf(_ ids: [String], at hour: Int) -> PlannedAlarmGroup {
    let start = fixtureDate(2026, 12, 18, hour)
    let members = ids.map { id in
        PlannedAlarm(
            occurrence: timedOccurrence(id: id, start: start, end: start.addingTimeInterval(1800)),
            alarmDate: start,
            isFallbackToStart: false
        )
    }
    return AlarmGroupBuilder().group(desired: members).first!
}

private func owned(_ alarmID: String, occurrenceIDs: [String], hour: Int, minute: Int = 0) -> OwnershipRecord {
    OwnershipRecord(
        alarmID: alarmID,
        occurrenceIDs: occurrenceIDs,
        alarmDate: fixtureDate(2026, 12, 18, hour, minute)
    )
}

@Test func missingGroupIsScheduled() {
    let group = desired("occ-a", at: 14)

    let plan = ReconciliationPlanner().plan(
        desired: [group],
        owned: [],
        registeredAlarmIDs: []
    )

    #expect(plan.actions == [.schedule(group)])
    #expect(plan.unscheduled.isEmpty)
}

@Test func obsoleteOwnedAlarmIsCanceled() {
    let plan = ReconciliationPlanner().plan(
        desired: [],
        owned: [owned("alarm-x", occurrenceIDs: ["occ-a"], hour: 14)],
        registeredAlarmIDs: ["alarm-x"]
    )

    #expect(plan.actions == [.cancel(alarmID: "alarm-x")])
}

@Test func matchingGroupIsKeptNotRescheduled() {
    // §9: "Calendar refresh repeats → no duplicate alarms". Idempotent no-op.
    let group = desired("occ-a", at: 14)

    let plan = ReconciliationPlanner().plan(
        desired: [group],
        owned: [owned(group.identity.uuidString, occurrenceIDs: group.occurrenceIDs, hour: 14)],
        registeredAlarmIDs: [group.identity.uuidString]
    )

    #expect(plan.actions == [.keep(alarmID: group.identity.uuidString)])
}

@Test func ownedGroupAlarmMissingFromAlarmKitIsRearmedWithTheSameID() {
    // The alarm vanished (restart/cancel elsewhere) but is still desired:
    // re-arm with the SAME deterministic identity instead of a silent gap.
    let group = desired("occ-a", at: 14)

    let plan = ReconciliationPlanner().plan(
        desired: [group],
        owned: [owned(group.identity.uuidString, occurrenceIDs: group.occurrenceIDs, hour: 14)],
        registeredAlarmIDs: []
    )

    #expect(plan.actions == [.schedule(group)])
}

@Test func changedAlarmIsReplacedScheduleFirstThenCancel() {
    // FR-12: replacement must not lose the earlier schedule on failure
    // (schedule first) and must not leave duplicates (cancel after).
    // The desired singleton has a NEW identity (v1, date 15:00); the
    // owned record at 14:00 covers the same occurrence → replace.
    let group = desired("occ-a", at: 15)

    let plan = ReconciliationPlanner().plan(
        desired: [group],
        owned: [owned("alarm-x", occurrenceIDs: ["occ-a"], hour: 14)],
        registeredAlarmIDs: ["alarm-x"]
    )

    #expect(plan.actions == [.replace(cancelling: ["alarm-x"], with: group)])
}

@Test func groupMembershipChangeReplacesTheOldGroupAlarm() {
    // §15.2.2/§15.2.9: a member join/cancel changes the group identity;
    // the OLD group alarm is cancelled via the replace path
    // (schedule-first), never silently dropped.
    let group = groupOf(["a", "b"], at: 14)

    let plan = ReconciliationPlanner().plan(
        desired: [group],
        owned: [owned("old-group", occurrenceIDs: ["a"], hour: 14)],
        registeredAlarmIDs: ["old-group"]
    )

    #expect(plan.actions == [.replace(cancelling: ["old-group"], with: group)])
}

@Test func alarmsNotOwnedByTheAppAreNeverTouched() {
    // FR-09: never alter Clock alarms or other apps' alarms.
    let plan = ReconciliationPlanner().plan(
        desired: [],
        owned: [],
        registeredAlarmIDs: ["clock-app-alarm", "other-app-alarm"]
    )

    #expect(plan.actions.isEmpty)
}

@Test func staleDuplicateOwnedRecordIsCanceledDeterministically() {
    // A replace whose cancel step failed can leave TWO owned records for
    // one alarm. Reconciliation must converge deterministically: keep the
    // record matching the desired identity, cancel the stale duplicate
    // (FR-12: no duplicates), regardless of input ordering.
    let group = desired("occ-a", at: 15)
    let stale = owned("alarm-old", occurrenceIDs: ["occ-a"], hour: 14)
    let current = owned(group.identity.uuidString, occurrenceIDs: ["occ-a"], hour: 15)
    let registered: Set<String> = ["alarm-old", group.identity.uuidString]

    let planFirst = ReconciliationPlanner().plan(
        desired: [group], owned: [stale, current], registeredAlarmIDs: registered
    )
    let planSecond = ReconciliationPlanner().plan(
        desired: [group], owned: [current, stale], registeredAlarmIDs: registered
    )

    #expect(planFirst.actions.contains(.cancel(alarmID: "alarm-old")))
    #expect(planFirst.actions.contains(.keep(alarmID: group.identity.uuidString)))
    #expect(planFirst.actions == planSecond.actions)
}

@Test func removedMembersAlarmIsCancelledWithoutReplacing() {
    // §15.2.5: an owned record whose identity is no longer desired AND
    // whose members left the plan entirely → plain .cancel via the
    // stale-record path (mutations run before cancellations, so a new
    // alarm for "a" is armed first).
    let groupA = desired("a", at: 14)

    let plan = ReconciliationPlanner().plan(
        desired: [groupA],
        owned: [owned("alarm-b", occurrenceIDs: ["b"], hour: 15)],
        registeredAlarmIDs: ["alarm-b"]
    )

    #expect(plan.actions == [.schedule(groupA), .cancel(alarmID: "alarm-b")])
}

@Test func removedMemberFromAKeptGroupCancelsTheStaleRecord() {
    // The desired group {a,b} is already armed (identity match → keep);
    // an OLD record covering the pre-split membership {a,b,c} is stale
    // and cancelled — the kept alarm is never replaced.
    let group = groupOf(["a", "b"], at: 14)

    let plan = ReconciliationPlanner().plan(
        desired: [group],
        owned: [
            owned(group.identity.uuidString, occurrenceIDs: ["a", "b"], hour: 14),
            owned("stale-alarm", occurrenceIDs: ["a", "b", "c"], hour: 14),
        ],
        registeredAlarmIDs: [group.identity.uuidString, "stale-alarm"]
    )

    #expect(plan.actions == [.cancel(alarmID: "stale-alarm"), .keep(alarmID: group.identity.uuidString)])
}

@Test func planIsPureAndRepeatableForTheSameInput() {
    // FR-12 idempotency at the diff level: same inputs → identical plan.
    let desiredGroups = [groupOf(["a", "b"], at: 14), desired("c", at: 16)]
    let ownedRecords = [owned("stale", occurrenceIDs: ["z"], hour: 10)]

    let first = ReconciliationPlanner().plan(desired: desiredGroups, owned: ownedRecords, registeredAlarmIDs: ["stale"])
    let second = ReconciliationPlanner().plan(desired: desiredGroups, owned: ownedRecords, registeredAlarmIDs: ["stale"])

    #expect(first == second)
}