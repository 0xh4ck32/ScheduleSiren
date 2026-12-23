import Foundation
import MeetingAlarmCore

/// App Group plumbing + PoC-grade ownership persistence.
///
/// PoC scope: JSON in the shared container via atomic writes. The production
/// store (Phase 3) adds protection classes, bounded dismissed-history
/// pruning (PRD §6.3), and stale-write protection between app/extension
/// processes. The snapshot itself uses core `SnapshotStore` (tested).
enum PoCStores {
    static let appGroupID = MeetingAlarmShared.appGroupID

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var snapshotStore: SnapshotStore? {
        containerURL.map(SnapshotStore.init(directoryURL:))
    }

    // MARK: Ownership records (app-owned alarm evidence, FR-09/FR-12)

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    private static let ownershipKey = "poc.ownershipRecords.v1"

    static func loadOwnership() -> [OwnershipRecord] {
        guard let data = defaults.data(forKey: ownershipKey),
              let records = try? JSONDecoder().decode([OwnershipRecord].self, from: data)
        else {
            return []
        }
        return records
    }

    static func saveOwnership(_ records: [OwnershipRecord]) {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: ownershipKey)
        }
    }
}