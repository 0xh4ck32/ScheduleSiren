import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: snapshot persistence (PRD §6.3: atomic, versioned)

private func tempDir() -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("snapshot-store-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func sampleSnapshot(version: Int = SyncSnapshot.currentVersion) -> SyncSnapshot {
    SyncSnapshot(
        version: version,
        generatedAt: fixtureDate(2026, 12, 18, 9),
        meetings: [
            SnapshotMeeting(
                id: "a", title: "PoC Standup",
                meetingStart: fixtureDate(2026, 12, 18, 14),
                alarmDate: fixtureDate(2026, 12, 18, 14),
                alarmVerified: true, isFallbackToStart: false
            ),
        ],
        verifiedAlarmCount: 1,
        unscheduledCount: 0,
        coverageEnd: fixtureDate(2026, 12, 25, 9),
        lastCalendarReadAt: fixtureDate(2026, 12, 18, 8, 55),
        lastReconciliationAt: fixtureDate(2026, 12, 18, 9),
        health: .healthy
    )
}

@Test func snapshotRoundTripsThroughStore() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SnapshotStore(directoryURL: dir)

    try! store.write(sampleSnapshot())
    let read = store.read()

    #expect(read == sampleSnapshot())
}

@Test func readReturnsNilWhenNoSnapshotExists() {
    let store = SnapshotStore(directoryURL: tempDir())

    #expect(store.read() == nil)
}

@Test func readRejectsUnknownSnapshotVersion() {
    // Contract honesty: a future/unknown schema must not be misread.
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SnapshotStore(directoryURL: dir)

    try! store.write(sampleSnapshot(version: SyncSnapshot.currentVersion + 1))

    #expect(store.read() == nil)
}

@Test func readRejectsV2SnapshotsForHonestEmptyState() {
    // §15.4: v3 is the grouped-alarms contract. A v2 snapshot on disk
    // (pre-G0 build) must be REJECTED, not misread — widgets then show
    // their honest empty state instead of grouping rows by a heuristic
    // that could misgroup standalone alarms.
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SnapshotStore(directoryURL: dir)

    try! store.write(sampleSnapshot(version: 2))

    #expect(store.read() == nil)
}

@Test func v3GroupedSnapshotRoundTripsThroughStore() {
    // §15.4: grouped members correlate through the opaque alarmGroupKey;
    // the store must preserve it exactly (purpose-limited: no content).
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SnapshotStore(directoryURL: dir)
    let groupKey = "1FB86D3F-19EC-897C-809D-57E86D7469C3"
    let grouped = SnapshotMeeting(
        id: "occ-a", title: "Fictional A",
        meetingStart: fixtureDate(2026, 12, 18, 14),
        alarmDate: fixtureDate(2026, 12, 18, 14),
        alarmVerified: true, isFallbackToStart: false,
        alarmGroupKey: groupKey
    )
    let snap = SyncSnapshot(
        version: SyncSnapshot.currentVersion,
        generatedAt: fixtureDate(2026, 12, 18, 9),
        meetings: [grouped],
        verifiedAlarmCount: 1,
        unscheduledCount: 0,
        coverageEnd: fixtureDate(2026, 12, 25, 9),
        lastCalendarReadAt: fixtureDate(2026, 12, 18, 8, 55),
        lastReconciliationAt: fixtureDate(2026, 12, 18, 9),
        health: .healthy
    )

    try! store.write(snap)

    #expect(store.read() == snap)
    #expect(store.read()?.meetings.first?.alarmGroupKey == groupKey)
}

@Test func v3SnapshotsStayReadableAfterTheUpgrade() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let json = """
    {"version":3,"generatedAt":0,"meetings":[{"id":"a","meetingStart":10,"alarmDate":10,"alarmVerified":true,\
    "isFallbackToStart":false}],"verifiedAlarmCount":1,"unscheduledCount":0,"health":{"healthy":{}}}
    """
    try Data(json.utf8).write(to: dir.appendingPathComponent("sync-snapshot.json"))
    let snapshot = try #require(SnapshotStore(directoryURL: dir).read())
    #expect(snapshot.meetings.first?.alarmState == .verified)
    #expect(snapshot.meetings.first?.laterAlarmDates == [])
    #expect(snapshot.pausedUntil == nil)
}
