import Foundation

// One device's calendar has a new, moved or deleted meeting, so the person's
// other devices look at theirs. The meeting itself comes through the calendar
// account, never through us.

/// What a check found different from the check before. Meetings are named only
/// by `MeetingCode`. A moved or renamed meeting is one gone and one new.
public struct CalendarChange: Sendable, Hashable, Codable {
    static let keeps: TimeInterval = 86400
    /// After this, a calendar that still lacks it is not about to get it.
    static let isFresh: TimeInterval = 600

    public let id: UUID
    public let changedAt: Date
    public let new: Set<String>
    public let gone: Set<String>

    public init(id: UUID = UUID(), changedAt: Date, new: Set<String>, gone: Set<String>) {
        self.id = id
        self.changedAt = changedAt
        self.new = new
        self.gone = gone
    }

    /// See `SharedPause.received(at:)`.
    func received(at date: Date) -> CalendarChange {
        CalendarChange(id: id, changedAt: min(changedAt, date), new: new, gone: gone)
    }

    /// The same order on every device, also for two changes at one moment.
    func isNewer(than other: CalendarChange) -> Bool {
        (changedAt, id.uuidString) > (other.changedAt, other.id.uuidString)
    }
}

/// The meetings ahead, as the last check saw them. Kept between launches.
struct CalendarRecord: Sendable, Hashable, Codable {
    private let end: Date
    private let starts: [String: Date]

    init(_ lines: [AgendaLine], now: Date) {
        end = now.addingTimeInterval(PauseSharing.alarmRange)
        starts = Dictionary(
            lines.filter { $0.startDate > now }.map { (MeetingCode.code(title: $0.title, start: $0.startDate), $0.startDate) },
            uniquingKeysWith: { first, _ in first })
    }

    /// Only what both checks could see: a day later there is one more day of
    /// meetings, and some have begun.
    func changes(since old: CalendarRecord, now: Date) -> (new: Set<String>, gone: Set<String>) {
        (Set(starts.filter { old.starts[$0.key] == nil && $0.value < old.end }.keys),
         Set(old.starts.filter { starts[$0.key] == nil && $0.value > now && $0.value < end }.keys))
    }

    func lacks(_ change: CalendarChange) -> Bool {
        change.new.contains { starts[$0] == nil } || change.gone.contains { starts[$0] != nil }
    }
}
