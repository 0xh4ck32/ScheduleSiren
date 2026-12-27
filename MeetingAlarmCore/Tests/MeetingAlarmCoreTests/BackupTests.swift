import Foundation
import Testing
@testable import MeetingAlarmCore

/// Meetings and the history can be made again, so no backup needs a copy.
struct BackupTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func isLeftOut(_ name: String) throws -> Bool? {
        // A new URL each time: a used one remembers what it read.
        try folder.appendingPathComponent(name).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
    }

    /// Twice, because every write replaces the file and its attributes.
    @Test func filesWithMeetingsStayOutOfBackups() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: .now, meetings: [], verifiedAlarmCount: 0, unscheduledCount: 0,
            coverageEnd: nil, lastCalendarReadAt: nil, lastReconciliationAt: nil, health: .healthy)
        let state = WatchState(snapshot: snapshot, outcome: nil, needsSetup: false, showsTitles: true, now: .now)
        let history = History(directoryURL: folder)
        for _ in 0..<2 {
            try SnapshotStore(directoryURL: folder).write(snapshot)
            try WatchStateStore(directoryURL: folder).write(state)
            history.add(.leftScreen)
            for name in ["sync-snapshot.json", "watch-state.json", History.fileName] { #expect(try isLeftOut(name) == true, "\(name)") }
        }
        #expect(SnapshotStore(directoryURL: folder).read() == snapshot)
        #expect(history.lines.count == 2)
        try Data().write(to: folder.appendingPathComponent("control"))
        #expect(try isLeftOut("control") == false, "Otherwise the test proves nothing")
    }
}
