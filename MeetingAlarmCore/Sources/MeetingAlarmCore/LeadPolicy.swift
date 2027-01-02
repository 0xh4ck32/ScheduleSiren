import Foundation

/// Which lead times apply to a meeting (FR-02, FR-03). Most specific wins:
/// the event's own alert times (when enabled and usable), then its
/// calendar's lead time, then the user's defaults. A per-meeting override
/// is applied later by `OverrideApplicator` and beats all of them.
public struct LeadPolicy: Sendable, Hashable {
    /// Alarms per meeting. Keeps one meeting from eating AlarmKit capacity.
    public static let maximumAlarmsPerMeeting = 3

    public let defaults: [LeadTime]
    public let usesEventAlerts: Bool
    /// Keyed by calendar identifier.
    public let perCalendar: [String: LeadTime]

    public init(defaults: [LeadTime], usesEventAlerts: Bool = false, perCalendar: [String: LeadTime] = [:]) {
        self.defaults = defaults
        self.usesEventAlerts = usesEventAlerts
        self.perCalendar = perCalendar
    }

    /// Distinct lead times, earliest alarm first; never empty.
    /// An all-day event rings once, at the time chosen for all of them.
    public func leads(for occurrence: MeetingOccurrence) -> [LeadTime] {
        if occurrence.isAllDay { return [.atStart] }
        if usesEventAlerts {
            let alerts = Self.normalized(occurrence.alertMinutes.compactMap { try? LeadTime(minutes: $0) })
            if !alerts.isEmpty { return alerts }
        }
        if let id = occurrence.calendarID, let lead = perCalendar[id] { return [lead] }
        let leads = Self.normalized(defaults)
        return leads.isEmpty ? [.atStart] : leads
    }

    /// Over the limit, the alarms nearest the start are the ones to keep.
    private static func normalized(_ leads: [LeadTime]) -> [LeadTime] {
        Array(Set(leads).sorted { $0.minutes > $1.minutes }.suffix(maximumAlarmsPerMeeting))
    }
}

/// Timed pause (FR-09). Only alarms inside the pause are removed; later ones
/// stay scheduled, so resuming never depends on iOS waking the app.
public enum PauseFilter {
    public static func apply(_ desired: [PlannedAlarm], until: Date) -> [PlannedAlarm] {
        let ringing = Set(desired.filter { $0.alarmDate >= until }.map(\.occurrence.id))
        var rescued: Set<String> = []
        return desired.compactMap { alarm in
            if alarm.alarmDate >= until { return alarm }
            let occurrence = alarm.occurrence
            // Every alarm of this meeting falls inside the pause, but the
            // meeting itself does not: ring at its start instead.
            guard !ringing.contains(occurrence.id), occurrence.startDate >= until,
                  rescued.insert(occurrence.id).inserted else { return nil }
            return PlannedAlarm(occurrence: occurrence, alarmDate: occurrence.startDate,
                                isFallbackToStart: true, slot: alarm.slot)
        }
    }
}
