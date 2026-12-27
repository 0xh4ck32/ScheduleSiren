import Foundation

/// Whether the app may read the calendar.
public enum CalendarAccess: Sendable, Hashable {
    case granted
    /// The person or a profile said no, or allowed only adding events.
    case revoked
    /// Not asked yet, or the system can't say. Never a reason to remove anything.
    case undetermined
}

/// Reasons to doubt a read. EventKit reports no errors: it just returns no
/// events, and taking that for an empty calendar would remove every alarm.
public enum CalendarReadError: Error, Hashable, Sendable {
    case accessLost, noCalendars
    /// None of them is there. A full sync can give a calendar a new ID.
    case chosenCalendarsMissing

    /// - Parameters:
    ///   - calendars: the IDs of all calendars there are.
    ///   - chosen: nil = all calendars.
    public static func check(access: CalendarAccess, calendars: Set<String>, chosen: [String]?) throws(CalendarReadError) {
        if access == .revoked { throw .accessLost }
        if calendars.isEmpty { throw .noCalendars }
        if let chosen, !chosen.isEmpty, calendars.isDisjoint(with: chosen) { throw .chosenCalendarsMissing }
    }

    /// What the person can do about it; nil when it is the missing permission.
    var advice: String? {
        switch self {
        case .accessLost: nil
        case .noCalendars: "Schedule Siren found no calendars on this device. Check your accounts in the Calendar app."
        case .chosenCalendarsMissing: "The calendars you chose can't be found. Check your calendars in Settings."
        }
    }
}

/// The calendars whose meetings ring.
public enum ChosenCalendars {
    /// After the person turned one on or off. Also drops those that are gone:
    /// the list on screen can't show them, so nobody could turn them off.
    /// - Parameter chosen: nil = all calendars.
    public static func turning(_ id: String, on isOn: Bool, chosen: [String]?, available: [String]) -> [String] {
        let kept = (chosen ?? available).filter { $0 != id && (available.isEmpty || available.contains($0)) }
        return isOn ? kept + [id] : kept
    }
}

/// How one occurrence of a calendar event is named on this device. Saved with
/// alarms and choices, so the form must not change.
public enum OccurrenceID {
    /// - Parameter anchor: when the occurrence was first due, also after a move.
    public static func make(event: String, anchor: Date) -> String { "\(event)|\(Int(anchor.timeIntervalSince1970))" }

    /// nil for anything that isn't in this form.
    static func anchor(of id: String) -> Date? {
        guard let bar = id.lastIndex(of: "|"), let seconds = Int(id[id.index(after: bar)...]) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}

extension Data {
    /// Replaces the file at once and keeps it out of backups, which need no
    /// copy of what the next check writes again. Each write makes a new file,
    /// so it is marked each time. A mark that fails must not lose the data.
    func writeOutsideBackups(to url: URL) throws {
        try write(to: url, options: .atomic)
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
