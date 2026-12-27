import Foundation

/// What a widget shows for a snapshot at a moment (widget-design §6.1,
/// §7.1). Pure, so every state is tested on the host; widget views only
/// lay it out. `rows` is scoped to the rest of today (owner requirement);
/// later days are kept apart in `laterDays`, so no view can mix them up.
public struct WidgetContent: Sendable, Hashable {
    /// Age after which the data is called out as possibly outdated.
    public static let staleAfter: TimeInterval = 6 * 3600
    /// From here on the countdown's wording needs no hours.
    public static let countdownInMinutes: TimeInterval = 3600

    public enum Notice: Sendable, Hashable {
        case paused(until: Date?)
        /// The person turned alarms off on the iPhone. Apple Watch only.
        case offOnPhone
        case needsAttention
        case stale
    }

    public enum Alarm: Sendable, Hashable {
        /// Confirmed by AlarmKit at the last sync and still ahead.
        case verified(Date)
        /// Snoozed; rings again at this moment.
        case snoozed(Date)
        /// Its last alarm moment is behind us.
        case passed
        case off
        /// Silent only until the pause ends.
        case paused
        case missing
        /// Was confirmed once, but the data is too old or the last check
        /// failed (WR-07). Apple Watch only.
        case unknown
    }

    /// One alarm's worth of meetings: meetings that ring together share a row.
    public struct Row: Sendable, Hashable, Identifiable {
        public let id: String
        /// "Meeting" when the user hides titles.
        public let title: String
        public let start: Date
        public let alarm: Alarm
        public let isFallbackToStart: Bool

        /// The time to show: a snoozed meeting's next ring, else the start.
        public var shownTime: Date { if case .snoozed(let date) = alarm { date } else { start } }

        /// Minutes from the next alarm to the start; nil when none is ahead.
        public var alarmLeadMinutes: Int? {
            guard case .verified(let date) = alarm else { return nil }
            return Int((start.timeIntervalSince(date) / 60).rounded())
        }
    }

    /// A day after today with meetings.
    public struct Day: Sendable, Hashable, Identifiable {
        /// Its first moment.
        public let date: Date
        /// Whole days from today: 1 is tomorrow.
        public let daysAhead: Int
        public let rows: [Row]
        public var id: Date { date }

        public init(date: Date, daysAhead: Int, rows: [Row]) {
            self.date = date
            self.daysAhead = daysAhead
            self.rows = rows
        }
    }

    public let rows: [Row]
    /// For when today has nothing left. Always shown with the day's name.
    public let laterDays: [Day]
    /// Whether an empty `laterDays` means the coming days are free. Old data
    /// or a failed check can't tell.
    public let knowsComingDays: Bool
    public let notice: Notice?
    public let syncedAt: Date

    /// - Parameters:
    ///   - groupsSharedAlarms: false lists every meeting by itself.
    ///   - alarmsConfirmed: false when the last check failed.
    ///   - isOffOnPhone: the iPhone is set not to ring.
    ///   - trustsStaleAlarms: false shows alarms in old data as `unknown`.
    public init(
        snapshot: SyncSnapshot, now: Date, calendar: Calendar = .current,
        groupsSharedAlarms: Bool = true, alarmsConfirmed: Bool = true, trustsStaleAlarms: Bool = true, isOffOnPhone: Bool = false
    ) {
        let isStale = snapshot.isStale(referenceNow: now, maxAge: Self.staleAfter)
        let trusted = alarmsConfirmed && (trustsStaleAlarms || !isStale)
        let isPaused = !isOffOnPhone && snapshot.health == .paused && snapshot.pausedUntil.map { $0 > now } ?? true
        func rows(_ meetings: [SnapshotMeeting]) -> [Row] {
            let sorted = meetings.sorted { ($0.meetingStart, $0.id) < ($1.meetingStart, $1.id) }
            return Dictionary(grouping: sorted) { groupsSharedAlarms ? $0.alarmGroupKey ?? $0.id : $0.id }.values
                .map { Self.row($0, now: now, trusted: trusted, isPaused: isPaused) }
                .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        }
        let today = calendar.startOfDay(for: now)
        let days = Dictionary(grouping: snapshot.meetings) { calendar.startOfDay(for: $0.meetingStart) }
        self.rows = rows((days[today] ?? []).filter { $0.meetingStart > now || Self.isSnoozed($0, at: now) })
        laterDays = days.filter { $0.key > today }
            .map { date, meetings in
                Day(date: date, daysAhead: calendar.days(from: today, to: date), rows: rows(meetings))
            }
            .sorted { $0.date < $1.date }
        knowsComingDays = !isStale && alarmsConfirmed && snapshot.health != .needsAttention
        syncedAt = snapshot.generatedAt

        if isOffOnPhone {
            notice = .offOnPhone
        } else if isPaused {
            notice = .paused(until: snapshot.pausedUntil)
        } else if !alarmsConfirmed || snapshot.health == .needsAttention || snapshot.unscheduledCount > 0 {
            notice = .needsAttention
        } else if isStale {
            notice = .stale
        } else {
            notice = nil
        }
    }

    private static func isSnoozed(_ meeting: SnapshotMeeting, at now: Date) -> Bool {
        meeting.snoozedUntil.map { $0 > now } ?? false
    }

    private static func row(_ meetings: [SnapshotMeeting], now: Date, trusted: Bool, isPaused: Bool) -> Row {
        let first = meetings[0]
        let titles = meetings.compactMap(\.title)
        let alarm: Alarm
        switch first.alarmState {
        case .off: alarm = isPaused && first.isPaused == true ? .paused : .off
        case .missing: alarm = .missing
        case .verified where trusted && isSnoozed(first, at: now):
            alarm = first.snoozedUntil.map(Alarm.snoozed) ?? .passed
        case .verified:
            let dates = meetings.flatMap { [$0.alarmDate] + $0.laterAlarmDates }
            alarm = dates.filter { $0 > now }.min().map { trusted ? .verified($0) : .unknown } ?? .passed
        }
        // One title is left whole for the layout to fit; several share a line.
        let title = if titles.count < meetings.count { AlarmTitleComposer.genericTitle }
        else if titles.count == 1 { titles[0] }
        else { AlarmTitleComposer.compose(memberTitles: titles) }
        return Row(
            id: first.id,
            title: title,
            start: first.meetingStart, alarm: alarm, isFallbackToStart: first.isFallbackToStart)
    }

    /// Entries for one timeline: each moment something flips. The countdown
    /// and the data's age run by themselves and need no entries.
    public static func timelineDates(snapshot: SyncSnapshot?, now: Date, calendar: Calendar = .current) -> [Date] {
        guard let snapshot,
              let midnight = calendar.dateInterval(of: .day, for: now)?.end else { return [now] }
        // Tomorrow's first alarms can ring before midnight.
        let upcomingMeetings = snapshot.meetings.filter { $0.meetingStart > now }
        var dates = [snapshot.pausedUntil, snapshot.generatedAt.addingTimeInterval(staleAfter), midnight].compactMap(\.self)
        for meeting in upcomingMeetings {
            dates += [meeting.meetingStart, meeting.meetingStart - countdownInMinutes, meeting.alarmDate] + meeting.laterAlarmDates
        }
        // The snoozed row goes away when its alarm rings again.
        dates += snapshot.meetings.compactMap(\.snoozedUntil).flatMap { [$0, $0 - countdownInMinutes] }
        let upcoming = Set(dates.filter { $0 > now && $0 <= midnight }).sorted()
        return [now] + upcoming.prefix(99)
    }
}

extension Calendar {
    /// Counted from noon to noon: where the clocks skip midnight, a day starts
    /// at 1:00 and is less than 24 hours before the next one.
    func days(from: Date, to: Date) -> Int {
        guard let start = date(bySettingHour: 12, minute: 0, second: 0, of: from),
              let end = date(bySettingHour: 12, minute: 0, second: 0, of: to) else { return 0 }
        return dateComponents([.day], from: start, to: end).day ?? 0
    }
}
