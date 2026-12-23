import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: capacity-aware planning (FR-11, FR-12, G0 §15.2.5)

// AlarmKit may impose device-dependent limits (AlarmError.maximumLimitReached).
// The PRD forbids hardcoding an assumed maximum: the executor passes the
// observed capacity; the planner prioritizes nearest alarms and reports the
// overflow so the UI can show gaps honestly (FR-11, FR-15). Since G0 the
// unit of capacity is ONE GROUP registration: overflow unschedules the
// WHOLE group and maps it to ALL member occurrence IDs — a partial group
// is never presented as armed.

/// Singleton group through the real builder (identity = v1 alarmID).
private func desiredAt(_ hour: Int, id: String = "occ") -> PlannedAlarmGroup {
    let start = fixtureDate(2026, 12, 18, hour)
    let alarm = PlannedAlarm(
        occurrence: timedOccurrence(
            id: id,
            start: start,
            end: fixtureDate(2026, 12, 18, hour, 30)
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

@Test func capacityLimitsMutationsToNearestGroups() {
    let desired = [desiredAt(14, id: "a"), desiredAt(15, id: "b"), desiredAt(16, id: "c")]

    let plan = ReconciliationPlanner().plan(
        desired: desired,
        owned: [],
        registeredAlarmIDs: [],
        capacityLimit: 2
    )

    #expect(plan.actions == [.schedule(desiredAt(14, id: "a")), .schedule(desiredAt(15, id: "b"))])
    #expect(plan.unscheduled.flatMap(\.occurrenceIDs) == ["c"])
}

@Test func capacityOverflowMapsWholeGroupsToAllMemberIDs() {
    // §15.2.5: one slot per GROUP; overflow unschedules the WHOLE group
    // and maps it to ALL member occurrence IDs for honest gap reporting.
    let morning = groupOf(["a", "b"], at: 14)
    let afternoon = groupOf(["c", "d"], at: 15)

    let plan = ReconciliationPlanner().plan(
        desired: [morning, afternoon],
        owned: [],
        registeredAlarmIDs: [],
        capacityLimit: 1
    )

    #expect(plan.actions == [.schedule(morning)])
    #expect(plan.unscheduled == [afternoon])
    #expect(plan.unscheduled.flatMap(\.occurrenceIDs) == ["c", "d"])
}

@Test func unlimitedCapacitySchedulesEverything() {
    let desired = [desiredAt(14, id: "a"), desiredAt(15, id: "b"), desiredAt(16, id: "c")]

    let plan = ReconciliationPlanner().plan(
        desired: desired,
        owned: [],
        registeredAlarmIDs: []
    )

    #expect(plan.actions.count == 3)
    #expect(plan.unscheduled.isEmpty)
}

@Test func cancellationsAreNotLimitedByCapacity() {
    // Freeing slots never consumes capacity.
    let obsolete = (1...3).map { idx in
        OwnershipRecord(alarmID: "alarm-\(idx)", occurrenceIDs: ["gone-\(idx)"], alarmDate: fixtureDate(2026, 12, 18, 10))
    }

    let plan = ReconciliationPlanner().plan(
        desired: [],
        owned: obsolete,
        registeredAlarmIDs: ["alarm-1", "alarm-2", "alarm-3"],
        capacityLimit: 1
    )

    #expect(plan.actions == [
        .cancel(alarmID: "alarm-1"),
        .cancel(alarmID: "alarm-2"),
        .cancel(alarmID: "alarm-3"),
    ])
    #expect(plan.unscheduled.isEmpty)
}