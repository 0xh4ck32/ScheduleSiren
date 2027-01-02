import Foundation

/// What the Mac menu bar says beside the icon (MR-01).
public enum MenuBarText {
    public enum Style: String, Sendable, CaseIterable {
        case title, time, icon
    }

    /// Today's next meetings: several when they come at the same moment. A
    /// snoozed meeting counts until it rings again.
    public static func next(in lines: [AgendaLine], now: Date, calendar: Calendar = .current) -> (lines: [AgendaLine], at: Date)? {
        let upcoming = lines.filter { $0.decision == .eligible }
            .map { (line: $0, at: $0.snoozedUntil.flatMap { $0 > now ? $0 : nil } ?? $0.startDate) }
            .filter { $0.at > now && calendar.isDate($0.at, inSameDayAs: now) }
        guard let first = upcoming.map(\.at).min() else { return nil }
        return (upcoming.filter { $0.at == first }.map(\.line), first)
    }

    /// nil when only the icon should show.
    public static func text(for lines: [AgendaLine], style: Style, now: Date, calendar: Calendar = .current) -> String? {
        guard style != .icon, let next = next(in: lines, now: now, calendar: calendar) else { return nil }
        let countdown = countdown(to: next.at, now: now)
        guard style == .title, let first = next.lines.first else { return countdown }
        let more = next.lines.count > 1 ? " +\(next.lines.count - 1)" : ""
        return "\(AlarmTitleComposer.truncate(first.title))\(more) · \(countdown)"
    }

    /// Rounded up: "1 min" until the moment itself.
    public static func countdown(to date: Date, now: Date) -> String {
        let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}

/// The meeting the Join shortcut opens (MR-05): the one nearest to now that
/// is running or still to come today.
public enum JoinNext {
    public static func choice(from lines: [AgendaLine], now: Date, calendar: Calendar = .current) -> AgendaLine? {
        lines.filter { line in
            guard line.decision == .eligible, line.joinLink != nil else { return false }
            if line.startDate > now { return calendar.isDate(line.startDate, inSameDayAs: now) }
            return !line.isAllDay && line.endDate.map { $0 > now } ?? false
        }
        .min { abs($0.startDate.timeIntervalSince(now)) < abs($1.startDate.timeIntervalSince(now)) }
    }
}
