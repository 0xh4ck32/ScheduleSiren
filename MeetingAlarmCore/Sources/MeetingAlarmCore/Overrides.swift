import Foundation

/// Durable per-occurrence user choice (FR-08). Overrides survive
/// reconciliation: the planner re-applies them, never overwrites them.
public enum OccurrenceOverride: Sendable, Hashable {
    /// User disabled the alarm for this occurrence.
    case disabled
    /// User changed this occurrence's advance notice.
    case leadTime(LeadTime)
    /// User turned on the alarm of an event marked Free, maybe with its own
    /// advance notice.
    case enabled(LeadTime?)

    public var lead: LeadTime? {
        switch self {
        case .disabled: nil
        case .leadTime(let lead): lead
        case .enabled(let lead): lead
        }
    }

    /// What to store when the user wants the alarm of `line`. Only an event
    /// marked Free needs a choice to ring.
    public static func on(_ line: AgendaLine?, lead: LeadTime? = nil) -> OccurrenceOverride? {
        line?.isMarkedFree == true ? .enabled(lead) : lead.map(leadTime)
    }
}

/// Bookkeeping that a stop/snooze already happened for an occurrence
/// (FR-07, PRD §6.3: bounded dismissed history sufficient to prevent
/// rearming; pruning is the store's job, not the planner's).
public struct DismissalRecord: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// User stopped the alarm: the occurrence must NOT be rearmed.
        case stopped
        /// User snoozed: the system re-fires the same alarm, so the
        /// occurrence stays in the desired plan. (Assumption flagged for
        /// physical-device verification — PoC protocol T3.)
        case snoozed
    }

    public let occurrenceID: String
    public let dismissedAt: Date
    public let kind: Kind
    /// This meeting's alarm moment that was stopped. Its later alarms still
    /// ring. nil = the whole occurrence (records from older builds).
    public let alarmDate: Date?

    public init(occurrenceID: String, dismissedAt: Date, kind: Kind, alarmDate: Date? = nil) {
        self.occurrenceID = occurrenceID
        self.dismissedAt = dismissedAt
        self.kind = kind
        self.alarmDate = alarmDate
    }

    /// An alarm can only be stopped once it rings. One that vanished earlier
    /// was lost, not stopped. The second allows for rounding.
    static func canBeStopped(alarmAt alarmDate: Date, on date: Date) -> Bool {
        alarmDate <= date.addingTimeInterval(1)
    }

    /// Saved by a build that took every vanished alarm for a stop.
    var isFalseStop: Bool {
        guard kind == .stopped, let alarmDate else { return false }
        return !Self.canBeStopped(alarmAt: alarmDate, on: dismissedAt)
    }

    /// A stopped alarm never comes back: not at the same moment, and not as
    /// the "missed lead time" fallback at the meeting start (FR-07).
    func suppresses(_ alarm: PlannedAlarm) -> Bool {
        guard kind == .stopped, occurrenceID == alarm.occurrence.id else { return false }
        guard let alarmDate else { return true }
        return alarm.isFallbackToStart || alarm.alarmDate <= alarmDate
    }
}

/// Pure decision logic for turning AlarmKit update-stream observations
/// into FR-07 dismissal records. Verified SDK facts driving this design:
/// `Alarm.State` has no `.stopped` case (scheduled/countdown/paused/
/// alerting only) and `Alarm` exposes no metadata — a user stop surfaces
/// as the alarm DISAPPEARING from the stream, and occurrence mapping
/// happens app-side through ownership records (alarmID → occurrenceID).
/// This type decides WHICH disappearances count as user stops: previously
/// observed, still app-owned (FR-09), and not cancelled by us (a
/// reconciler cancel must never suppress the occurrence).
public enum DismissalDetector {
    public static func stoppedAlarmIDs(
        previous: Set<String>,
        current: Set<String>,
        owned: Set<String>,
        selfCancelled: Set<String>
    ) -> Set<String> {
        let disappeared = previous.subtracting(current)
        return disappeared.intersection(owned).subtracting(selfCancelled)
    }
}

/// Applies durable overrides and dismissal history to a desired plan.
/// Pure and order-preserving: same input → same output (idempotent),
/// so repeated reconciliations never drift.
public struct OverrideApplicator: Sendable {
    public let timing: TimingPlanner

    public init(timing: TimingPlanner = TimingPlanner()) {
        self.timing = timing
    }

    public func resolve(
        _ desired: [PlannedAlarm],
        overrides: [String: OccurrenceOverride],
        dismissals: [DismissalRecord],
        now: Date
    ) -> [PlannedAlarm] {
        let dismissalsByOccurrence = Dictionary(grouping: dismissals, by: \.occurrenceID)
        // A lead override replaces all of a meeting's alarms with one, at
        // the position of its first.
        var overridden: Set<String> = []

        return desired.flatMap { item -> [PlannedAlarm] in
            let occurrence = item.occurrence
            let alarms: [PlannedAlarm]
            switch overrides[occurrence.id] {
            case .disabled:
                return []
            case .leadTime where occurrence.isAllDay, .enabled where occurrence.isAllDay:
                alarms = [item]
            case .leadTime(let lead), .enabled(let lead?):
                guard overridden.insert(occurrence.id).inserted else { return [] }
                alarms = timing.alarms(for: occurrence, leads: [lead], now: now)
            case .enabled(nil), nil:
                alarms = [item]
            }
            let stops = dismissalsByOccurrence[occurrence.id] ?? []
            return alarms.filter { alarm in !stops.contains { $0.suppresses(alarm) } }
        }
    }
}
