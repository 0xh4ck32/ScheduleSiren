import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: deterministic alarm identity (FR-12 restart safety)

// Rationale: if the app is killed after AlarmKit accepted a schedule but
// before ownership bookkeeping was persisted, re-planning must produce the
// SAME alarm identity, so re-scheduling replaces rather than duplicates.

@Test func deterministicAlarmIDIsStableForSameInput() {
    let date = fixtureDate(2026, 12, 18, 14)

    let first = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: date)
    let second = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: date)

    #expect(first == second)
}

@Test func differentAlarmDateYieldsDifferentAlarmID() {
    let first = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: fixtureDate(2026, 12, 18, 14))
    let second = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: fixtureDate(2026, 12, 18, 15))

    #expect(first != second)
}

@Test func differentOccurrenceYieldsDifferentAlarmID() {
    let date = fixtureDate(2026, 12, 18, 14)

    let first = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: date)
    let second = AlarmIdentity.alarmID(occurrenceID: "occ-b", alarmDate: date)

    #expect(first != second)
}

@Test func derivedIDUsesCustomUUIDVersionAndVariantBits() {
    // RFC 9562: version nibble '8' = custom derivation method;
    // variant nibble (first char of clock-seq group) must be 8, 9, a, or b.
    let id = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: fixtureDate(2026, 12, 18, 14))
    let groups = id.uuidString.split(separator: "-")

    #expect(groups.count == 5)
    #expect(groups[2].first == "8")
    #expect(["8", "9", "a", "b"].contains(groups[3].first!.lowercased()))
}

// MARK: - G0 slice: v1 golden pin + group identity (v2 namespace, §15.2)

@Test func v1SingletonIdentityIsGoldenUnchanged() {
    // §15.2.3 promises single-meeting alarms keep their EXISTING identity
    // across the grouped-alarms upgrade (device ownership continuity:
    // fingerprinting singletons would mass-re-arm every existing alarm).
    // This pins the exact v1 derivation — namespace, payload order,
    // Double formatting, RFC 9562 v8 stamping — cross-checked against an
    // independent SHA-256 implementation. It must never drift.
    let id = AlarmIdentity.alarmID(
        occurrenceID: "golden-occurrence",
        alarmDate: Date(timeIntervalSince1970: 1_800_000_000)
    )
    #expect(id.uuidString == "AEFC0009-B01D-8FC3-8D12-70D60DFD8B6C")
}

@Test func groupIdentityIsStableAndMemberOrderIndependent() {
    // §15.2.2 idempotency: same membership/date/content → same UUID
    // (restart-safe, FR-12). Member IDs are sorted internally, so input
    // order must not matter.
    let date = fixtureDate(2026, 12, 18, 9)
    let first = AlarmIdentity.groupAlarmID(memberIDs: ["b", "a"], alarmDate: date, titleFingerprint: "A · B")
    let second = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: date, titleFingerprint: "A · B")
    #expect(first == second)
}

@Test func groupIdentityChangesWithMembership() {
    // §15.2.2: membership change (member cancelled/moved/added) → new
    // identity → the old group alarm is replaced, not kept.
    let date = fixtureDate(2026, 12, 18, 9)
    let pair = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: date, titleFingerprint: "A · B")
    let trio = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b", "c"], alarmDate: date, titleFingerprint: "A · B")
    let single = AlarmIdentity.groupAlarmID(memberIDs: ["a"], alarmDate: date, titleFingerprint: "A")
    #expect(pair != trio)
    #expect(pair != single)
}

@Test func groupIdentityChangesWithFireDate() {
    let title = "A · B"
    let first = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: fixtureDate(2026, 12, 18, 9), titleFingerprint: title)
    let second = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: fixtureDate(2026, 12, 18, 10), titleFingerprint: title)
    #expect(first != second)
}

@Test func groupIdentityChangesWithPresentedTitle() {
    // §15.2.2: a rename OR the privacy toggle switching to the generic
    // label changes the title fingerprint → new identity → the alarm
    // re-arms showing CURRENT names (no stale-name group alarms).
    let date = fixtureDate(2026, 12, 18, 9)
    let named = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: date, titleFingerprint: "A · B")
    let renamed = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: date, titleFingerprint: "A2 · B")
    let generic = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: date, titleFingerprint: AlarmTitleComposer.genericTitle)
    #expect(named != renamed)
    #expect(named != generic)
    #expect(renamed != generic)
}

@Test func groupIdentityIsUnambiguousForPipeContainingMemberIDs() {
    // Occurrence IDs are composed as "eventID|occurrenceKey"
    // (CalendarService.normalize), so member IDs CAN contain "|". The
    // payload encoding must not conflate different memberships that a
    // naive separator-join would render identical.
    let date = fixtureDate(2026, 12, 18, 9)
    let one = AlarmIdentity.groupAlarmID(memberIDs: ["x|y"], alarmDate: date, titleFingerprint: "t")
    let two = AlarmIdentity.groupAlarmID(memberIDs: ["x", "y"], alarmDate: date, titleFingerprint: "t")
    #expect(one != two)
}

@Test func groupIDUsesCustomUUIDVersionAndVariantBits() {
    // Same RFC 9562 v8 / RFC 4122 variant stamping as the v1 derivation.
    let id = AlarmIdentity.groupAlarmID(
        memberIDs: ["a", "b"], alarmDate: fixtureDate(2026, 12, 18, 9), titleFingerprint: "A · B"
    )
    let groups = id.uuidString.split(separator: "-")
    #expect(groups.count == 5)
    #expect(groups[2].first == "8")
    #expect(["8", "9", "a", "b"].contains(groups[3].first!.lowercased()))
}