import Foundation
import MeetingAlarmCore

// Adapters that the iPhone and Mac apps share.

// MARK: - Calendar adapter

/// EventKit reader implementing the core protocol. Read-only (PR-03);
/// CalendarService owns the fresh-store-per-fetch lifetime discipline.
struct EventKitCalendarReader: CalendarReading {
    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence] {
        try CalendarService.fetchOccurrences(from: from, to: to, calendarIDs: calendarIDs)
    }

    func lacksCalendar(in ids: [String]) -> Bool { CalendarService.lacksCalendar(in: ids) }
}

// MARK: - Persistence adapters

/// Ownership records in the App Group container. NOTE: same UserDefaults
/// key as the PoC store ("poc.ownershipRecords.v1") for device-data
/// continuity — records already on the test device must survive the
/// architecture switch, or the first reconcile would treat every alarm as
/// unowned. Unlike PoCStores' silent `try?` loads, corrupt data THROWS
/// here: a failed read must never look like "no alarms" (FR-09).
struct AppOwnershipStore: OwnershipStoring {
    private static let key = "poc.ownershipRecords.v1"

    /// UserDefaults is thread-safe, though not marked so.
    nonisolated(unsafe) var defaults = UserDefaults.alarmRecords

    func loadOwnership() throws -> [OwnershipRecord] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return try JSONDecoder().decode([OwnershipRecord].self, from: data)
    }

    func saveOwnership(_ records: [OwnershipRecord]) throws {
        defaults.set(try JSONEncoder().encode(records), forKey: Self.key)
    }
}

/// Durable user choices (FR-07/FR-08). Core types stay validation-owned
/// (LeadTime's range lives in core), so persistence uses app-side DTOs.
struct AppOverrideStore: OverrideStoring {
    private struct OverrideDTO: Codable {
        var disabled = false
        var leadMinutes: Int?
        /// An event marked Free was turned on. nil from older versions.
        var enabled: Bool?
    }
    private struct DismissalDTO: Codable {
        var occurrenceID: String
        var dismissedAt: Date
        var stopped: Bool
        /// Absent in records from older builds (= the whole meeting).
        var alarmDate: Date?

        init(_ record: DismissalRecord) {
            occurrenceID = record.occurrenceID
            dismissedAt = record.dismissedAt
            stopped = record.kind == .stopped
            alarmDate = record.alarmDate
        }
    }

    private static let overridesKey = "overrides.v1"
    private static let dismissalsKey = "dismissals.v1"
    /// Bounded dismissed history (PRD §6.3): stops older than this are
    /// pruned on write — long past any scheduling horizon, safe to forget.
    private static let dismissalRetention: TimeInterval = 90 * 24 * 60 * 60

    /// UserDefaults is thread-safe, though not marked so.
    nonisolated(unsafe) var defaults = UserDefaults.alarmRecords

    func loadOverrides() throws -> [String: OccurrenceOverride] {
        let dtos = try loadOverrideDTOs()
        var result: [String: OccurrenceOverride] = [:]
        for (occurrenceID, dto) in dtos {
            if dto.disabled {
                result[occurrenceID] = .disabled
                continue
            }
            let lead = dto.leadMinutes.flatMap { try? LeadTime(minutes: $0) }
            result[occurrenceID] = dto.enabled == true ? .enabled(lead) : lead.map(OccurrenceOverride.leadTime)
        }
        return result
    }

    private func loadOverrideDTOs() throws -> [String: OverrideDTO] {
        guard let data = defaults.data(forKey: Self.overridesKey) else { return [:] }
        return try JSONDecoder().decode([String: OverrideDTO].self, from: data)
    }

    /// FR-08 per-meeting toggle persistence: upsert or clear (nil).
    func saveOverride(_ override: OccurrenceOverride?, for occurrenceID: String) throws {
        var dtos = try loadOverrideDTOs()
        if let override {
            switch override {
            case .disabled:
                dtos[occurrenceID] = OverrideDTO(disabled: true, leadMinutes: nil)
            case .leadTime(let lead):
                dtos[occurrenceID] = OverrideDTO(disabled: false, leadMinutes: lead.minutes)
            case .enabled(let lead):
                dtos[occurrenceID] = OverrideDTO(leadMinutes: lead?.minutes, enabled: true)
            }
        } else {
            dtos.removeValue(forKey: occurrenceID)
        }
        defaults.set(try JSONEncoder().encode(dtos), forKey: Self.overridesKey)
    }

    func loadDismissals() throws -> [DismissalRecord] {
        guard let data = defaults.data(forKey: Self.dismissalsKey) else { return [] }
        let dtos = try JSONDecoder().decode([DismissalDTO].self, from: data)
        return dtos.map {
            DismissalRecord(
                occurrenceID: $0.occurrenceID,
                dismissedAt: $0.dismissedAt,
                kind: $0.stopped ? .stopped : .snoozed,
                alarmDate: $0.alarmDate
            )
        }
    }

    /// Upsert by occurrence (latest observation wins) + prune expired.
    func saveDismissal(_ record: DismissalRecord) throws {
        var dtos = try loadDismissals().map(DismissalDTO.init)
        let cutoff = Date().addingTimeInterval(-Self.dismissalRetention)
        dtos = dtos.filter { $0.dismissedAt >= cutoff }
        dtos.removeAll { $0.occurrenceID == record.occurrenceID }
        dtos.append(DismissalDTO(record))
        defaults.set(try JSONEncoder().encode(dtos), forKey: Self.dismissalsKey)
    }

    func clearDismissals(for occurrenceID: String) throws {
        let all = try loadDismissals()
        let kept = all.filter { $0.occurrenceID != occurrenceID }
        guard kept.count != all.count else { return }
        defaults.set(try JSONEncoder().encode(kept.map(DismissalDTO.init)), forKey: Self.dismissalsKey)
    }
}

extension UserDefaults {
    /// Where the app keeps its alarm records and the user's choices for
    /// single meetings. The Mac's widgets need neither, so they stay
    /// in the app's own settings there.
    static let demoSuite = "com.0xh4ck32.schedulesiren.demo"
    static var alarmRecords: UserDefaults {
        #if os(macOS)
        MacEnvironment.isDemo ? UserDefaults(suiteName: demoSuite) ?? .standard : .standard
        #else
        UserDefaults(suiteName: MeetingAlarmShared.appGroupID) ?? .standard
        #endif
    }
}
