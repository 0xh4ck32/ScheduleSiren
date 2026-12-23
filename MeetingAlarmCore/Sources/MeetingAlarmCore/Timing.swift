import Foundation

/// Validated advance-notice lead time before an event start (FR-03).
///
/// Range 0...720 minutes is a documented, reversible default (the PRD
/// requires presets 0/1/5/10/15/30/60 plus a *validated* custom offset;
/// FR-19 requires range validation). Presets themselves live with settings.
public struct LeadTime: Sendable, Hashable {
    public static let minimumMinutes = 0
    public static let maximumMinutes = 720

    public let minutes: Int

    public init(minutes: Int) throws {
        guard (Self.minimumMinutes...Self.maximumMinutes).contains(minutes) else {
            throw LeadTimeError.outOfRange(minutes: minutes)
        }
        self.minutes = minutes
    }

    /// The FR-03 default: ring when the meeting starts.
    public static let atStart = LeadTime(uncheckedMinutes: 0)

    private init(uncheckedMinutes: Int) { minutes = uncheckedMinutes }

    public var timeInterval: TimeInterval {
        TimeInterval(minutes) * 60
    }
}

public enum LeadTimeError: Error, Hashable {
    case outOfRange(minutes: Int)
}

/// What the planner decided for one occurrence (FR-13: missed advance
/// warnings fall back to event start; already-started events are skipped
/// instead of producing historical alarm bursts).
public enum AlarmTimingPlan: Sendable, Hashable {
    /// Arm at this absolute moment.
    case schedule(at: Date)
    /// Advance moment passed but the event is still upcoming: arm at start.
    /// Callers must record that this is a fallback, not the requested lead.
    case fallbackToStart(at: Date)
    /// Event start already passed (or is exactly now): no alarm.
    case skip
}

/// Pure timing planner. All time enters via parameters — the clock is
/// injected, never read from the system (PRD §9).
public struct TimingPlanner: Sendable {
    public init() {}

    public func plan(for occurrence: MeetingOccurrence, lead: LeadTime, now: Date) -> AlarmTimingPlan {
        let desired = occurrence.startDate.addingTimeInterval(-lead.timeInterval)
        if desired > now {
            return .schedule(at: desired)
        }
        if occurrence.startDate > now {
            return .fallbackToStart(at: occurrence.startDate)
        }
        return .skip
    }

    /// One alarm per lead time that is still ahead. FR-13's fallback to the
    /// meeting start applies only when every lead time was missed.
    func alarms(for occurrence: MeetingOccurrence, leads: [LeadTime], now: Date) -> [PlannedAlarm] {
        var scheduled: [PlannedAlarm] = []
        var fallback: PlannedAlarm?
        for (slot, lead) in leads.enumerated() {
            switch plan(for: occurrence, lead: lead, now: now) {
            case .schedule(let date):
                scheduled.append(PlannedAlarm(occurrence: occurrence, alarmDate: date, isFallbackToStart: false, slot: slot))
            case .fallbackToStart(let date):
                fallback = PlannedAlarm(occurrence: occurrence, alarmDate: date, isFallbackToStart: true, slot: slot)
            case .skip:
                break
            }
        }
        return scheduled.isEmpty ? fallback.map { [$0] } ?? [] : scheduled
    }
}