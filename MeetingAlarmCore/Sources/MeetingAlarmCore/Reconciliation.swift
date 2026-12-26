import Foundation

/// Persisted mapping proving an alarm belongs to this app (FR-09: only
/// app-owned alarms are ever cancelled or replaced). The app generates the
/// alarm identity; this record is the ownership evidence used during
/// reconciliation (PRD §6.3.5).
///
/// Since G0 (widget-design §15.2.4) this is 1-to-Many: a grouped alarm
/// maps ONE alarm → MANY member occurrences, so the dismissal/stale-record
/// paths can reach every member. `alarmID` stays the diff key and the
/// record stays deterministic across launches (FR-12).
public struct OwnershipRecord: Sendable, Hashable, Codable {
    public let alarmID: String
    /// Member occurrence IDs covered by this alarm — one entry for a
    /// singleton, many for a grouped block (§15.2.4). Consumers treat it
    /// as a SET (the planner sorts/compares defensively); the coordinator
    /// always writes sorted group member IDs.
    public let occurrenceIDs: [String]
    public let alarmDate: Date
    /// Each member's own alarm moment. Records from builds before 2026-12-19
    /// can hold moments later than `alarmDate`.
    /// Stopping it stops exactly these. nil in records from older builds.
    public let memberAlarmDates: [String: Date]?
    /// Each member's `MeetingCode`, so that an answer can be shared without
    /// reading the calendar first. nil in records from older builds.
    public internal(set) var memberCodes: [String: String]?

    public init(
        alarmID: String, occurrenceIDs: [String], alarmDate: Date, memberAlarmDates: [String: Date]? = nil, memberCodes: [String: String]? = nil
    ) {
        self.memberCodes = memberCodes
        self.alarmID = alarmID
        self.occurrenceIDs = occurrenceIDs
        self.alarmDate = alarmDate
        self.memberAlarmDates = memberAlarmDates
    }

    /// Record for a scheduled group.
    init(group: PlannedAlarmGroup) {
        self.init(
            alarmID: group.identity.uuidString, occurrenceIDs: group.occurrenceIDs, alarmDate: group.alarmDate,
            memberAlarmDates: Dictionary(group.members.map { ($0.occurrence.id, $0.alarmDate) }) { max($0, $1) }, memberCodes: group.memberCodes)
    }

    /// What stopping this alarm means for each member.
    func stops(at date: Date, kind: DismissalRecord.Kind = .stopped) -> [DismissalRecord] {
        occurrenceIDs.map {
            DismissalRecord(occurrenceID: $0, dismissedAt: date, kind: kind, alarmDate: memberAlarmDates?[$0])
        }
    }

    /// Convenience for singleton (standalone) alarms.
    public init(alarmID: String, occurrenceID: String, alarmDate: Date) {
        self.init(alarmID: alarmID, occurrenceIDs: [occurrenceID], alarmDate: alarmDate)
    }

    private enum CodingKeys: String, CodingKey {
        case alarmID
        case occurrenceIDs
        /// Legacy field name (pre-G0 builds). Decode-only.
        case occurrenceID
        case alarmDate
        case memberAlarmDates
        case memberCodes
    }

    /// Legacy migration (§15.2.4/§15.2.9): records written by older builds
    /// carry `occurrenceID` (singular). They decode as one-element arrays;
    /// the next save re-encodes them with the new field name, so the
    /// migration is implicit and lossless. A record missing BOTH fields is
    /// corrupt and must fail loudly — a failed read must never look like
    /// "no alarms" (FR-09).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        alarmID = try container.decode(String.self, forKey: .alarmID)
        alarmDate = try container.decode(Date.self, forKey: .alarmDate)
        memberAlarmDates = try container.decodeIfPresent([String: Date].self, forKey: .memberAlarmDates)
        memberCodes = try container.decodeIfPresent([String: String].self, forKey: .memberCodes)
        if let ids = try container.decodeIfPresent([String].self, forKey: .occurrenceIDs), !ids.isEmpty {
            occurrenceIDs = ids
        } else if let legacyID = try container.decodeIfPresent(String.self, forKey: .occurrenceID) {
            occurrenceIDs = [legacyID]
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "OwnershipRecord requires occurrenceIDs (or legacy occurrenceID)"
                )
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(alarmID, forKey: .alarmID)
        try container.encode(occurrenceIDs, forKey: .occurrenceIDs)
        try container.encode(alarmDate, forKey: .alarmDate)
        try container.encodeIfPresent(memberAlarmDates, forKey: .memberAlarmDates)
        try container.encodeIfPresent(memberCodes, forKey: .memberCodes)
    }
}

/// A single serialized mutation for the executor (app-target coordinator).
public enum ReconciliationAction: Sendable, Hashable {
    /// Register a desired group alarm that has no owned registration
    /// (singleton groups included — downstream is uniform, §15.2.1).
    case schedule(PlannedAlarmGroup)
    /// Cancel an app-owned alarm that is no longer desired.
    case cancel(alarmID: String)
    /// Changed alarm (member cancelled/moved, group renamed, privacy
    /// toggle — §15.2.2): the executor MUST schedule `with` first and only
    /// cancel `cancelling` after the new schedule is verified, so a
    /// replacement failure cannot lose the earlier alarm while duplicates
    /// are not left behind (FR-12). `cancelling` can carry SEVERAL stale
    /// IDs (e.g. a group that split into singletons cancels the old group
    /// alarm; a replace whose cancel previously failed leaves duplicates).
    case replace(cancelling: [String], with: PlannedAlarmGroup)
    /// Desired alarm already verified present and unchanged: no mutation.
    case keep(alarmID: String)
}

public struct ReconciliationPlan: Sendable, Hashable {
    /// Ordered mutations: schedules, then replacements, then cancellations,
    /// then keeps — deterministic for a given input (idempotent re-runs).
    public let actions: [ReconciliationAction]
    /// Desired GROUPS that could not be mutated within the observed
    /// capacity, in desired (nearest-first) order. The UI must report
    /// these as unscheduled gaps (FR-11, FR-15) — never as armed, and a
    /// PARTIAL group is never presented as armed: overflow maps the whole
    /// group to its member occurrence IDs (§15.2.5).
    public let unscheduled: [PlannedAlarmGroup]

    public init(actions: [ReconciliationAction], unscheduled: [PlannedAlarmGroup] = []) {
        self.actions = actions
        self.unscheduled = unscheduled
    }

    /// Alarms still to be set, and old ones still to be removed. Both are 0
    /// when AlarmKit holds exactly what is wanted.
    var openWork: (toSet: Int, toRemove: Int) {
        var work = (toSet: 0, toRemove: 0)
        for action in actions {
            switch action {
            case .schedule: work.toSet += 1
            case .replace(let old, _): work.toSet += 1; work.toRemove += old.count
            case .cancel: work.toRemove += 1
            case .keep: break
            }
        }
        return work
    }

    /// Flat member-occurrence-ID view of the unscheduled groups, for
    /// honest per-meeting gap reporting in the UI (FR-11).
    public var unscheduledOccurrenceIDs: [String] {
        unscheduled.flatMap(\.occurrenceIDs)
    }
}

/// Pure diff between the desired plan (GROUPS, §15.2.5) and the app-owned
/// registrations, checked against what AlarmKit currently reports. Failed
/// calendar reads must never reach this planner with an empty `desired`
/// derived from a failed fetch — the coordinator guards that (PRD
/// §6.3.6); this type only diffs faithfully.
///
/// Group semantics (§15.2.5):
/// - desired group with no owned record → `.schedule`;
/// - owned but not registered (lost) → re-arm `.schedule` (same
///   deterministic ID);
/// - owned + registered + identity matches → `.keep`;
/// - owned record whose identity is no longer desired → `.cancel`
///   (stale group / split block / removed member).
/// Capacity = ONE slot per GROUP; overflow unschedules the WHOLE group.
public struct ReconciliationPlanner: Sendable {
    public init() {}

    /// - Parameters:
    ///   - capacityLimit: how many alarms AlarmKit holds in total, from an
    ///     observed `maximumLimitReached` (never a hardcoded guess); nil =
    ///     unknown. One slot per GROUP, nearest first: a far alarm gives up
    ///     its slot to a nearer one, and overflow is reported via
    ///     `unscheduled`.
    ///   - activeAlarmIDs: owned alarms ringing or snoozed right now. They
    ///     are kept whatever the plan says, and never count as stale.
    ///   - leftoverAlarmIDs: registered alarms that belong to no meeting and
    ///     no record. They are cancelled and take no slot.
    public func plan(
        desired: [PlannedAlarmGroup],
        owned: [OwnershipRecord],
        registeredAlarmIDs: Set<String>,
        capacityLimit: Int? = nil,
        activeAlarmIDs: Set<String> = [],
        leftoverAlarmIDs: Set<String> = []
    ) -> ReconciliationPlan {
        let desiredIDs = Set(desired.map(\.identity.uuidString))
        let ownedIDs = Set(owned.map(\.alarmID))
        // Groups beyond the slots we can use; another feature's alarms (the
        // test alarm) and active ones occupy slots too.
        var fitting = desired
        var overflow: [PlannedAlarmGroup] = []
        if let capacityLimit {
            let occupied = registeredAlarmIDs.filter {
                (!ownedIDs.contains($0) && !leftoverAlarmIDs.contains($0)) || (activeAlarmIDs.contains($0) && !desiredIDs.contains($0))
            }.count
            let slots = max(0, capacityLimit - occupied)
            fitting = Array(desired.prefix(slots))
            overflow = Array(desired.dropFirst(slots))
        }
        // Owned records consumed by this plan (kept, re-armed, or the
        // cancel phase of a replace). Everything unclaimed at the end is
        // stale and gets cancelled.
        var claimed = activeAlarmIDs.intersection(ownedIDs)

        // Mutations that register alarms, kept in desired order so capacity
        // prioritizes the nearest groups (FR-11).
        var mutationCandidates: [(action: ReconciliationAction, group: PlannedAlarmGroup)] = []
        var keeps: [ReconciliationAction] = claimed.sorted().map { .keep(alarmID: $0) }
        var cancellations: [ReconciliationAction] = []

        for group in fitting {
            let groupID = group.identity.uuidString
            if activeAlarmIDs.contains(groupID) { continue } // kept above
            // Records whose alarmID IS this group's deterministic identity.
            // Sorted defensively: selection must be input-order independent
            // (deterministic plans).
            let exactMatches = owned
                .filter { $0.alarmID == groupID && !claimed.contains($0.alarmID) }
                .sorted { $0.alarmID < $1.alarmID }

            if let primary = exactMatches.first {
                claimed.insert(primary.alarmID)
                if registeredAlarmIDs.contains(primary.alarmID) {
                    keeps.append(.keep(alarmID: primary.alarmID))
                } else {
                    // Owned but absent from AlarmKit (lost): re-arm with
                    // the same deterministic ID.
                    mutationCandidates.append((.schedule(group), group))
                }
                // Extra records with the same alarmID (stale duplicates,
                // e.g. a replace whose cancel failed) are canceled.
                for extra in exactMatches.dropFirst() {
                    claimed.insert(extra.alarmID)
                    cancellations.append(.cancel(alarmID: extra.alarmID))
                }
            } else {
                // No identity match: owned records covering this group's
                // members are STALE (old group alarm, pre-upgrade
                // per-occurrence alarms). Replace them: schedule the new
                // group FIRST, cancel the old records only after
                // verification (FR-12 — a failed replacement must not lose
                // coverage). Sorting by alarmID keeps the cancel list
                // deterministic.
                let memberSet = Set(group.occurrenceIDs)
                let stale = owned
                    .filter { record in
                        !claimed.contains(record.alarmID)
                            // Another alarm of the same meeting is not stale.
                            && !desiredIDs.contains(record.alarmID)
                            && !Set(record.occurrenceIDs).isDisjoint(with: memberSet)
                    }
                    .sorted { $0.alarmID < $1.alarmID }
                if stale.isEmpty {
                    mutationCandidates.append((.schedule(group), group))
                } else {
                    for record in stale { claimed.insert(record.alarmID) }
                    mutationCandidates.append((.replace(cancelling: stale.map(\.alarmID), with: group), group))
                }
            }
        }

        // Owned side: cancel records no desired group claims — their
        // occurrence left the plan entirely (cancelled event, dismissed,
        // moved out of the horizon) or their alarm was superseded.
        for record in owned.filter({ !claimed.contains($0.alarmID) }).sorted(by: { $0.alarmID < $1.alarmID }) {
            cancellations.append(.cancel(alarmID: record.alarmID))
        }
        cancellations += leftoverAlarmIDs.sorted().map { .cancel(alarmID: $0) }

        guard let capacityLimit else {
            return ReconciliationPlan(actions: mutationCandidates.map(\.action) + cancellations + keeps)
        }

        // Near the limit, cancellations go first to free their slots, and a
        // replacement that has no spare slot must cancel before scheduling
        // (elsewhere it schedules first, FR-12).
        let cancelled = cancellations.filter {
            if case .cancel(let id) = $0 { registeredAlarmIDs.contains(id) } else { false }
        }
        var free = capacityLimit - registeredAlarmIDs.count + cancelled.count
        var mutations: [ReconciliationAction] = []
        for (action, group) in mutationCandidates {
            if case .replace(let stale, _) = action {
                let freed = stale.filter(registeredAlarmIDs.contains).count
                if free < 1, freed > 0 {
                    mutations += stale.map { .cancel(alarmID: $0) } + [.schedule(group)]
                } else {
                    mutations.append(action)
                }
                free += freed - 1
            } else {
                mutations.append(action)
                free -= 1
            }
        }
        return ReconciliationPlan(actions: cancellations + mutations + keeps, unscheduled: overflow)
    }
}
