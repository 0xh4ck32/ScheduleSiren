import Foundation

/// The end of a timed pause, for "paused until …".
public enum PauseEnd {
    public static func text(_ end: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if calendar.isDate(end, inSameDayAs: now) { return end.formatted(style.hour().minute()) }
        // Whole days: the time would only say midnight.
        if end == calendar.startOfDay(for: end) { return end.formatted(style.weekday(.wide).month(.abbreviated).day()) }
        let isSoon = end.timeIntervalSince(now) < 6 * 86400
        return isSoon ? end.formatted(style.weekday().hour().minute()) : end.formatted(style.month(.abbreviated).day().hour().minute())
    }

    /// Alarms are silent on every day before the chosen one.
    public static func untilDay(_ day: Date, calendar: Calendar = .current) -> Date { calendar.startOfDay(for: day) }

    /// Tomorrow: until then is "the rest of today".
    public static func earliestDay(now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(86400)
    }
}
