import Foundation

/// The next 7 days as the Watch app lists them: meetings that ring and, with
/// the reason, those that don't.
public struct WatchAgenda: Sendable, Hashable {
    public enum Item: Sendable, Hashable, Identifiable {
        case meeting(WidgetContent.Row)
        case skipped(SkippedMeeting)

        public var id: String {
            switch self {
            case .meeting(let row): row.id
            case .skipped(let meeting): meeting.id
            }
        }

        public var start: Date {
            switch self {
            case .meeting(let row): row.start
            case .skipped(let meeting): meeting.start
            }
        }
    }

    public struct Day: Sendable, Hashable, Identifiable {
        public let date: Date
        /// 1 is tomorrow.
        public let daysAhead: Int
        public let items: [Item]
        public var id: Date { date }
    }

    public let content: WidgetContent
    /// Today's next meetings: several when they start at the same moment.
    public let next: [WidgetContent.Row]
    /// Going on now, to be joined late.
    public let running: [JoinableMeeting]
    /// The others left today.
    public let rest: [Item]
    /// Days after today with anything in them.
    public let later: [Day]
    private let allSkipped: [SkippedMeeting]

    /// nil until the iPhone has checked the calendar once.
    public init?(state: WatchState, now: Date, calendar: Calendar = .current) {
        guard let content = WidgetContent(state: state, now: now, calendar: calendar, groupsSharedAlarms: false) else { return nil }
        self.content = content
        allSkipped = state.status?.skipped ?? []
        let next = content.rows.filter { $0.start == content.rows.first?.start }
        self.next = next
        let listed = Set(content.rows.map(\.id))
        running = state.inProgress(at: now).filter { !listed.contains($0.id) }

        func sorted(_ items: [Item]) -> [Item] { items.sorted { ($0.start, $0.id) < ($1.start, $1.id) } }
        let today = calendar.startOfDay(for: now)
        let skipped = Dictionary(grouping: allSkipped.filter { $0.start > now }) { calendar.startOfDay(for: $0.start) }
        rest = sorted(content.rows.dropFirst(next.count).map(Item.meeting) + (skipped[today] ?? []).map(Item.skipped))
        let rows = Dictionary(uniqueKeysWithValues: content.laterDays.map { ($0.date, $0.rows) })
        later = Set(rows.keys).union(skipped.keys).filter { $0 > today }.sorted().map { date in
            Day(date: date, daysAhead: calendar.dateComponents([.day], from: today, to: date).day ?? 0,
                items: sorted((rows[date] ?? []).map(Item.meeting) + (skipped[date] ?? []).map(Item.skipped)))
        }
    }

    public func row(_ id: String) -> WidgetContent.Row? {
        (content.rows + content.laterDays.flatMap(\.rows)).first { $0.id == id }
    }

    public func skipped(_ id: String) -> SkippedMeeting? { allSkipped.first { $0.id == id } }
}
