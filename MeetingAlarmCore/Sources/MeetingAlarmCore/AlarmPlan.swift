import Foundation

/// One desired alarm produced by planning: the occurrence it belongs to,
/// when it should fire, and whether the requested advance moment was missed
/// (FR-13 requires the fallback to be recorded, not silently applied).
public struct PlannedAlarm: Sendable, Hashable, Identifiable {
    public let occurrence: MeetingOccurrence
    public let alarmDate: Date
    public let isFallbackToStart: Bool
    /// Position among the meeting's alarms (0 = earliest lead time). Stable
    /// as earlier alarms pass.
    public let slot: Int

    public var id: String { "\(occurrence.id)#\(slot)" }

    public init(occurrence: MeetingOccurrence, alarmDate: Date, isFallbackToStart: Bool, slot: Int = 0) {
        self.occurrence = occurrence
        self.alarmDate = alarmDate
        self.isFallbackToStart = isFallbackToStart
        self.slot = slot
    }
}

/// Assembles the desired alarm plan for a batch of occurrences:
/// eligibility filtering → timing planning → rolling-horizon windowing
/// (FR-11) → deterministic chronological ordering (nearest first, so a
/// capacity-limited AlarmKit submission prioritizes upcoming meetings and
/// identical alarm times keep a stable, idempotent order).
public struct AlarmPlanBuilder: Sendable {
    /// Rolling scheduling horizon in days (FR-11 default; configurable
    /// internally after device testing per the PRD).
    public let horizonDays: Int

    public let eligibility: EligibilityPolicy
    public let timing: TimingPlanner

    public init(
        eligibility: EligibilityPolicy = EligibilityPolicy(),
        timing: TimingPlanner = TimingPlanner(),
        horizonDays: Int = 7
    ) {
        self.eligibility = eligibility
        self.timing = timing
        self.horizonDays = horizonDays
    }

    public func plan(occurrences: [MeetingOccurrence], lead: LeadTime, now: Date) -> [PlannedAlarm] {
        plan(occurrences: occurrences, leads: LeadPolicy(defaults: [lead]), now: now)
    }

    public func plan(
        occurrences: [MeetingOccurrence], leads: LeadPolicy, overrides: [String: OccurrenceOverride] = [:], now: Date
    ) -> [PlannedAlarm] {
        let horizonEnd = now.addingTimeInterval(TimeInterval(horizonDays) * 24 * 60 * 60)

        let planned: [PlannedAlarm] = occurrences.flatMap { occurrence -> [PlannedAlarm] in
            guard case .eligible = eligibility.evaluation(for: occurrence, choice: overrides[occurrence.id]) else { return [] }
            guard occurrence.startDate <= horizonEnd else { return [] }
            return timing.alarms(for: occurrence, leads: leads.leads(for: occurrence), now: now)
        }

        return planned.sorted { lhs, rhs in
            if lhs.alarmDate != rhs.alarmDate { return lhs.alarmDate < rhs.alarmDate }
            return lhs.occurrence.id < rhs.occurrence.id
        }
    }
}