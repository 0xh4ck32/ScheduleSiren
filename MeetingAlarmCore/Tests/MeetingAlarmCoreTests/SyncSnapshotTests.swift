import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: shared snapshot contract (FR-15, FR-16, PRD §6.3)

// The App Group snapshot is the ONLY channel to widgets and the health UI:
// versioned, purpose-limited, honestly stale-aware. "Verified" alarm counts
// may only ever reflect verified AlarmKit state, never local intent (FR-15).

private func meeting(_ id: String, title: String? = "PoC Standup", verified: Bool = true) -> SnapshotMeeting {
    SnapshotMeeting(
        id: id,
        title: title,
        meetingStart: fixtureDate(2026, 12, 18, 14),
        alarmDate: fixtureDate(2026, 12, 18, 14),
        alarmVerified: verified,
        isFallbackToStart: false
    )
}

private func snapshot(
    generatedAt: Date = fixtureDate(2026, 12, 18, 9),
    meetings: [SnapshotMeeting] = [meeting("a")],
    health: SnapshotHealth = .healthy
) -> SyncSnapshot {
    SyncSnapshot(
        version: SyncSnapshot.currentVersion,
        generatedAt: generatedAt,
        meetings: meetings,
        verifiedAlarmCount: 1,
        unscheduledCount: 0,
        coverageEnd: fixtureDate(2026, 12, 25, 9),
        lastCalendarReadAt: fixtureDate(2026, 12, 18, 8, 55),
        lastReconciliationAt: fixtureDate(2026, 12, 18, 9),
        health: health
    )
}

@Test func snapshotRoundTripsThroughJSON() {
    // Contract stability for the App Group container shared with extensions.
    let original = snapshot(health: .stale)

    let data = try! JSONEncoder().encode(original)
    let decoded = try! JSONDecoder().decode(SyncSnapshot.self, from: data)

    #expect(decoded == original)
    #expect(decoded.version == SyncSnapshot.currentVersion)
}

@Test func snapshotIsStaleWhenOlderThanThreshold() {
    let snap = snapshot(generatedAt: fixtureDate(2026, 12, 18, 9))

    #expect(snap.isStale(referenceNow: fixtureDate(2026, 12, 18, 16), maxAge: 6 * 3600))
    #expect(!snap.isStale(referenceNow: fixtureDate(2026, 12, 18, 14), maxAge: 6 * 3600))
}

@Test func nextMeetingIsFirstOfChronologicalMeetings() {
    let snap = snapshot(
        meetings: [
            meeting("first", title: "PoC Kickoff"),
            meeting("second", title: "PoC 1:1"),
        ]
    )

    #expect(snap.nextMeeting?.id == "first")
}

@Test func titleLessMeetingIsRepresentableForPrivacyMode() {
    // FR-17/PR-04: generic label option — the snapshot must be able to
    // carry NO title at all (Lock Screen / widget privacy preference).
    let snap = snapshot(meetings: [meeting("a", title: nil)])

    #expect(snap.meetings.first?.title == nil)
}

// MARK: - G0 slice: snapshot v3 alarmGroupKey (§15.4)

@Test func groupKeyRoundTripsThroughJSON() {
    // v3 additive field: the opaque group correlation key survives the
    // App Group round-trip; standalone entries keep nil.
    let groupKey = AlarmIdentity.groupAlarmID(
        memberIDs: ["occ-a", "occ-b"],
        alarmDate: fixtureDate(2026, 12, 18, 14),
        titleFingerprint: "Fictional A · Fictional B"
    ).uuidString
    let grouped = SnapshotMeeting(
        id: "occ-a", title: "Fictional A",
        meetingStart: fixtureDate(2026, 12, 18, 14),
        alarmDate: fixtureDate(2026, 12, 18, 14),
        alarmVerified: true, isFallbackToStart: false,
        alarmGroupKey: groupKey
    )

    let snap = snapshot(meetings: [grouped, meeting("solo")])
    let data = try! JSONEncoder().encode(snap)
    let decoded = try! JSONDecoder().decode(SyncSnapshot.self, from: data)

    #expect(decoded.meetings.first?.alarmGroupKey == groupKey)
    #expect(decoded.meetings.last?.alarmGroupKey == nil, "Standalone alarms carry no group key")
    #expect(decoded.version == SyncSnapshot.currentVersion)
}

@Test func keylessGroupEntriesDecodeWithNilKey() {
    // Wire-contract compatibility: JSON written without the v3 field
    // (or any reader tolerating its absence) decodes to nil — an entry
    // with no key is standalone, never "unknown group".
    let json = """
    {"id": "occ-a", "title": null, "meetingStart": 0, "alarmDate": 0, \
    "alarmVerified": true, "isFallbackToStart": false}
    """
    let entry = try! JSONDecoder().decode(SnapshotMeeting.self, from: Data(json.utf8))

    #expect(entry.alarmGroupKey == nil)
}

// MARK: - Widget same-day scoping (owner-reported regressions)
//
// Two owner-reported widget bugs drive these tests:
//  1. A finished meeting lingered on the widget as "upcoming" (a 15:00
//     meeting showed after 15:00 had passed).
//  2. An event on a FUTURE date surfaced on today's widget (an "OOO" event
//     at 17:00 while today's calendar had no such meeting).
// The fix scopes the widget to meetings that are BOTH not-started-yet AND on
// the same calendar day as the reference time (SyncSnapshot.nextMeetingToday).

/// Pinned-UTC calendar so same-day assertions are deterministic on any host
/// time zone (the shared `fixtureDate` uses the machine's calendar).
private let utcCalendar: Calendar = {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal
}()

private func utcDate(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
    utcCalendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: min))!
}

private func meetingStarting(_ date: Date, id: String) -> SnapshotMeeting {
    SnapshotMeeting(
        id: id, title: "Fictional Meeting",
        meetingStart: date, alarmDate: date,
        alarmVerified: true, isFallbackToStart: false
    )
}

@Test func nextMeetingTodayExcludesMeetingsThatAlreadyStarted() {
    // Regression 1: a 15:00 meeting must not show after 15:00 has passed.
    let started = meetingStarting(utcDate(2026, 12, 18, 15), id: "past")
    let snap = snapshot(meetings: [started])

    #expect(snap.nextMeetingToday(referenceNow: utcDate(2026, 12, 18, 15, 30), calendar: utcCalendar) == nil)
}

@Test func nextMeetingTodayExcludesOtherDays() {
    // Regression 2: a FUTURE date's 17:00 event must not show on today's widget.
    let future = meetingStarting(utcDate(2026, 12, 25, 17), id: "future")
    let snap = snapshot(meetings: [future])

    #expect(snap.nextMeetingToday(referenceNow: utcDate(2026, 12, 18, 16), calendar: utcCalendar) == nil)
}

@Test func nextMeetingTodayReturnsEarliestUpcomingToday() {
    let later = meetingStarting(utcDate(2026, 12, 18, 19), id: "later")
    let soonest = meetingStarting(utcDate(2026, 12, 18, 17), id: "soonest")
    let snap = snapshot(meetings: [later, soonest])  // deliberately unordered

    #expect(snap.nextMeetingToday(referenceNow: utcDate(2026, 12, 18, 16), calendar: utcCalendar)?.id == "soonest")
}

@Test func nextMeetingTodayIsNilWhenNothingUpcomingToday() {
    let snap = snapshot(meetings: [])

    #expect(snap.nextMeetingToday(referenceNow: utcDate(2026, 12, 18, 16), calendar: utcCalendar) == nil)
}

@Test func meetingStartingExactlyNowIsNotUpcoming() {
    // Boundary: start == referenceNow means the meeting has begun — not upcoming.
    let atNow = meetingStarting(utcDate(2026, 12, 18, 16), id: "now")
    let snap = snapshot(meetings: [atNow])

    #expect(snap.nextMeetingToday(referenceNow: utcDate(2026, 12, 18, 16), calendar: utcCalendar) == nil)
}