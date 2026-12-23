import Foundation

/// Persistence for the shared `SyncSnapshot` (PRD §6.3: atomic writes,
/// versioned contract, purpose-limited). The directory is injected: the app
/// and widget extensions pass their App Group container, tests pass a temp
/// directory — no entitlements needed to test the contract.
public struct SnapshotStore: Sendable {
    public let directoryURL: URL

    private var snapshotURL: URL {
        directoryURL.appendingPathComponent("sync-snapshot.json")
    }

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    /// Atomic write: `Data.write(options: .atomic)` writes to an auxiliary
    /// file and renames it into place, so readers never observe a partial
    /// snapshot even if the writer is interrupted (PRD §6.3).
    public func write(_ snapshot: SyncSnapshot) throws {
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: snapshotURL, options: .atomic)
    }

    /// Reads the snapshot, rejecting any version this build doesn't understand
    /// (never misinterpret a future schema). Nil when absent/corrupt/unknown.
    public func read() -> SyncSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? JSONDecoder().decode(SyncSnapshot.self, from: data),
              (SyncSnapshot.oldestReadableVersion...SyncSnapshot.currentVersion).contains(snapshot.version)
        else {
            return nil
        }
        return snapshot
    }
}