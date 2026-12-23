import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Meetings that ring together (widget-design §15.1)

// Owner decision 2026-12-19: meetings share an alarm only when they are due
// at the same moment; overlapping meetings each ring. Every worked example
// from the §15.1 table is pinned below, and PairwiseAlarmTests covers the
// combinations. Fictional fixtures only.

private let referenceNow = fixtureDate(2026, 12, 18, 8, 0)

private func at(_ hour: Int, _ minute: Int = 0) -> Date {
    fixtureDate(2026, 12, 18, hour, minute)
}

private func planned(
    _ id: String,
    title: String,
    start: Date,
    end: Date,
    alarmDate: Date? = nil
) -> PlannedAlarm {
    PlannedAlarm(
        occurrence: timedOccurrence(id: id, title: title, start: start, end: end),
        alarmDate: alarmDate ?? start,
        isFallbackToStart: false
    )
}

/// Pipeline-faithful grouping: eligibility → timing → overrides/dismissals
/// → grouping (§15.1 "pipeline placement (ordering is load-bearing)").
private func grouped(
    _ occurrences: [MeetingOccurrence],
    overrides: [String: OccurrenceOverride] = [:],
    dismissals: [DismissalRecord] = [],
    showsTitles: Bool = true,
    now: Date = referenceNow
) -> [PlannedAlarmGroup] {
    let zeroLead = try! LeadTime(minutes: 0)
    let desired = AlarmPlanBuilder(eligibility: EligibilityPolicy()).plan(
        occurrences: occurrences, lead: zeroLead, now: now
    )
    let resolved = OverrideApplicator().resolve(
        desired, overrides: overrides, dismissals: dismissals, now: now
    )
    return AlarmGroupBuilder().group(desired: resolved, showsTitles: showsTitles)
}

// MARK: - §15.1 worked-example table

@Test func sameStartMeetingsGroupWithOneFiringAtTheEarliestMoment() {
    // §15.1 row 1: A 9:00–9:30, B 9:00–10:00 (same start) → 1 group,
    // fires 9:00 (lead 0), title "A · B".
    let a = planned("a", title: "A", start: at(9), end: at(9, 30))
    let b = planned("b", title: "B", start: at(9), end: at(10))

    let groups = AlarmGroupBuilder().group(desired: [a, b])

    #expect(groups.count == 1)
    #expect(groups.first?.members.map(\.occurrence.id) == ["a", "b"])
    #expect(groups.first?.alarmDate == at(9))
    #expect(groups.first?.presentedTitle == "A · B")
    #expect(groups.first?.isGrouped == true)
}

@Test func backToBackMeetingsDoNotGroup() {
    // §15.1 row 2: A 9:00–10:00, B 10:00–11:00 → two separate alarms.
    // They are due at different moments.
    let a = planned("a", title: "A", start: at(9), end: at(10))
    let b = planned("b", title: "B", start: at(10), end: at(11))

    let groups = AlarmGroupBuilder().group(desired: [a, b])

    #expect(groups.count == 2)
    #expect(groups.map(\.alarmDate) == [at(9), at(10)], "Nearest-first output")
    #expect(groups.map { $0.members.map(\.occurrence.id) } == [["a"], ["b"]])
}

@Test func chainedOverlappingMeetingsEachRing() {
    // Regression: one 10:00 alarm covered meetings at 10:00, 10:30, 11:00
    // and 11:30, because each overlapped the next.
    let chain = [("a", at(10)), ("b", at(10, 30)), ("c", at(11)), ("d", at(11, 30))].map { id, start in
        planned(id, title: id.uppercased(), start: start, end: start.addingTimeInterval(3600))
    }

    let groups = AlarmGroupBuilder().group(desired: chain)

    #expect(groups.map(\.alarmDate) == [at(10), at(10, 30), at(11), at(11, 30)])
    #expect(groups.map(\.presentedTitle) == ["A", "B", "C", "D"])
}

@Test func meetingEndingExactlyWhenAnotherStartsDoesNotGroup() {
    // §15.1 row 4: A 9:00–10:00, B 8:00–9:00 (B ends as A starts) → 2 alarms.
    let a = planned("a", title: "A", start: at(9), end: at(10))
    let b = planned("b", title: "B", start: at(8), end: at(9))

    let groups = AlarmGroupBuilder().group(desired: [a, b])

    #expect(groups.count == 2)
    #expect(groups.map(\.alarmDate) == [at(8), at(9)], "Nearest-first output")
}

@Test func disabledMemberIsRemovedBeforeGroupingLeavingASingleton() {
    // §15.1 row 5: A 9:00–10:00, B 9:00–10:00, user disables B (FR-08)
    // → 1 singleton alarm for A (B is removed before grouping; it neither
    // fires nor appears in the alarm title).
    let occurrences = [
        timedOccurrence(id: "a", title: "A", start: at(9), end: at(10)),
        timedOccurrence(id: "b", title: "B", start: at(9), end: at(10)),
    ]

    let groups = grouped(occurrences, overrides: ["b": .disabled])

    #expect(groups.count == 1)
    #expect(groups.first?.members.map(\.occurrence.id) == ["a"])
    #expect(groups.first?.isGrouped == false)
    #expect(
        groups.first?.identity == AlarmIdentity.alarmID(occurrenceID: "a", alarmDate: at(9)),
        "Singleton keeps the v1 identity (§15.2.3)"
    )
}

@Test func cancelledMeetingNeverRings() {
    // §15.1 row 6: A 9:00–10:00, B 9:30–10:30; A cancelled → 1 singleton
    // alarm for B at 9:30 (eligibility runs before grouping; all-day/
    // canceled/declined occurrences never reach grouping).
    let a = MeetingOccurrence(
        id: "a", title: "A", startDate: at(9), endDate: at(10),
        isAllDay: false, status: .canceled
    )
    let b = timedOccurrence(id: "b", title: "B", start: at(9, 30), end: at(10, 30))

    let groups = grouped([a, b])

    #expect(groups.count == 1)
    #expect(groups.first?.members.map(\.occurrence.id) == ["b"])
    #expect(groups.first?.alarmDate == at(9, 30))
}

@Test func alreadyStartedMeetingIsSkippedAndTheRestStillRing() {
    // FR-13: a meeting under way gets no late alarm. now = 9:30.
    let occurrences = [
        timedOccurrence(id: "a", title: "A", start: at(9), end: at(11)),
        timedOccurrence(id: "b", title: "B", start: at(10), end: at(11)),
        timedOccurrence(id: "c", title: "C", start: at(10), end: at(11, 30)),
    ]

    let groups = grouped(occurrences, now: at(9, 30))

    #expect(groups.map(\.occurrenceIDs) == [["b", "c"]])
    #expect(groups.first?.alarmDate == at(10))
}

// MARK: - Fire time, determinism, edge shapes

@Test func leadTimesDecideWhoRingsTogetherNotStartTimes() {
    // A 9:00 and B 9:30. B's own 30-minute lead lands on A's start, so they
    // share; with A at 30 minutes they ring at 8:30 and 9:30.
    let a = planned("a", title: "A", start: at(9), end: at(10))
    let b = planned("b", title: "B", start: at(9, 30), end: at(10, 30))
    func dates(leadFor id: String) -> [Date] {
        let resolved = OverrideApplicator().resolve(
            [a, b], overrides: [id: .leadTime(try! LeadTime(minutes: 30))], dismissals: [], now: referenceNow)
        return AlarmGroupBuilder().group(desired: resolved).map(\.alarmDate)
    }

    #expect(dates(leadFor: "b") == [at(9)])
    #expect(dates(leadFor: "a") == [at(8, 30), at(9, 30)])
}

@Test func groupingIsDeterministicUnderInputShuffling() {
    // §15.1 determinism: the same input set in ANY order produces the
    // same groups — same members, fire dates, titles, identities, and
    // output order (occurrences are sorted before clustering).
    let a = planned("a", title: "A", start: at(9), end: at(10))
    let b = planned("b", title: "B", start: at(9), end: at(10, 30))
    let c = planned("c", title: "C", start: at(10), end: at(11))
    let d = planned("d", title: "D", start: at(14), end: at(15))

    let forward = AlarmGroupBuilder().group(desired: [a, b, c, d])
    let backward = AlarmGroupBuilder().group(desired: [d, c, b, a])
    let rotated = AlarmGroupBuilder().group(desired: [b, d, a, c])

    #expect(forward == backward)
    #expect(forward == rotated)
    #expect(forward.map(\.alarmDate) == [at(9), at(10), at(14)], "Nearest-first output")
}

@Test func zeroLengthMeetingsFollowTheSameRule() {
    let a = planned("a", title: "A", start: at(9), end: at(10))
    let inside = planned("z", title: "Z", start: at(9, 30), end: at(9, 30))
    let simultaneous = planned("s", title: "S", start: at(9), end: at(9))

    let groups = AlarmGroupBuilder().group(desired: [inside, a, simultaneous])

    #expect(groups.map(\.occurrenceIDs) == [["a", "s"], ["z"]])
}

// MARK: - Uniform downstream shape + identity wiring

@Test func singleMemberDesiredAlarmStillProducesAGroup() {
    // Downstream uniformity (§15.2.1): even a calendar with no overlaps
    // produces groups — a single-member group carries the occurrence
    // alone, presents its own title, and keeps the v1 identity.
    let a = planned("a", title: "Solo Meeting", start: at(9), end: at(10))

    let groups = AlarmGroupBuilder().group(desired: [a])

    #expect(groups.count == 1)
    #expect(groups.first?.members == [a])
    #expect(groups.first?.presentedTitle == "Solo Meeting", "Singletons present their own title (§15.2.3)")
    #expect(groups.first?.identity == AlarmIdentity.alarmID(occurrenceID: "a", alarmDate: at(9)))
    #expect(groups.first?.isGrouped == false)
}

@Test func multiMemberGroupsUseTheV2GroupIdentity() {
    let a = planned("a", title: "A", start: at(9), end: at(10))
    let b = planned("b", title: "B", start: at(9), end: at(10, 30))

    let groups = AlarmGroupBuilder().group(desired: [a, b])

    let expected = AlarmIdentity.groupAlarmID(
        memberIDs: ["a", "b"], alarmDate: at(9), titleFingerprint: "A · B"
    )
    #expect(groups.first?.identity == expected)
}

@Test func privacyModePresentsTheGenericLabelForGroupsOnly() {
    // §15.3: generic-title mode (snapshotShowsTitles == false) → group
    // alarms present the generic label "Meeting" — no names. Singleton
    // alarms keep their current behavior (out of scope, §15.2.3) and
    // keep presenting the occurrence title.
    let a = planned("a", title: "Confidential A", start: at(9), end: at(10))
    let b = planned("b", title: "Confidential B", start: at(9), end: at(10, 30))

    let privateGroups = AlarmGroupBuilder().group(desired: [a, b], showsTitles: false)
    #expect(privateGroups.count == 1)
    #expect(privateGroups.first?.presentedTitle == AlarmTitleComposer.genericTitle)

    let privateSingle = AlarmGroupBuilder().group(desired: [a], showsTitles: false)
    #expect(privateSingle.first?.presentedTitle == "Confidential A")
}

@Test func emptyDesiredProducesNoGroups() {
    #expect(AlarmGroupBuilder().group(desired: []).isEmpty)
}