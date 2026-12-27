import Foundation
import MeetingAlarmCore

/// One calendar day of the Upcoming list.
struct AgendaDay: Identifiable {
    let date: Date
    let lines: [AgendaLine]
    var id: Date { date }

    func title(now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.wide))
    }
}

/// What Upcoming shows: the next 7 days, empty ones included.
struct UpcomingAgenda {
    enum Entry: Identifiable {
        case day(AgendaDay)
        /// Consecutive days without meetings.
        case empty([Date])

        var id: Date {
            switch self {
            case .day(let day): day.date
            case .empty(let dates): dates[0]
            }
        }
    }

    let now: Date
    let days: [AgendaDay]

    /// Ended meetings are left out. One that began on an earlier day is
    /// listed under today.
    init(lines: [AgendaLine], now: Date, calendar: Calendar = .current) {
        self.now = now
        let today = calendar.startOfDay(for: now)
        let byDay = Dictionary(grouping: lines.filter { ($0.endDate ?? .distantFuture) > now }) {
            max(calendar.startOfDay(for: $0.startDate), today)
        }
        // Where the clocks skip midnight, today starts at 1:00, the next days don't.
        let week = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today).map(calendar.startOfDay) }
        // Seven days from now reaches into an eighth calendar day.
        days = Set(week).union(byDay.keys).sorted().map { date in
            AgendaDay(date: date, lines: (byDay[date] ?? []).sorted { $0.startDate < $1.startDate })
        }
    }

    var isEmpty: Bool { days.allSatisfy(\.lines.isEmpty) }

    var entries: [Entry] {
        var result: [Entry] = []
        for day in days {
            if !day.lines.isEmpty {
                result.append(.day(day))
            } else if case .empty(let dates) = result.last {
                result[result.count - 1] = .empty(dates + [day.date])
            } else {
                result.append(.empty([day.date]))
            }
        }
        return result
    }

    /// The entry that covers a day, for scrolling to it.
    func entryID(for date: Date) -> Date? {
        entries.last { $0.id <= date }?.id
    }

    func ringingCount(_ day: AgendaDay) -> Int {
        day.lines.count { AlarmStatus(line: $0, now: now).willRing }
    }

    /// "12 meetings will ring in the next 7 days"
    var summary: String {
        let count = days.reduce(0) { $0 + ringingCount($1) }
        return switch count {
        case 0: wording("No meetings will ring", mac: "No alerts") + " in the next 7 days"
        case 1: wording("1 meeting will ring", mac: "1 alert") + " in the next 7 days"
        default: "\(count) " + wording("meetings will ring", mac: "alerts") + " in the next 7 days"
        }
    }

    /// Meetings that should have an alarm but don't.
    var missingCount: Int {
        days.flatMap(\.lines).count { AlarmStatus(line: $0, now: now) == .gap }
    }

    /// "No meetings Saturday or Sunday"
    func emptyText(_ dates: [Date], calendar: Calendar = .current) -> String {
        let names = dates.map {
            calendar.isDate($0, inSameDayAs: now) ? "today" : $0.formatted(.dateTime.weekday(.wide))
        }
        if names.count > 2 { return "No meetings \(names[0]) through \(names[names.count - 1])" }
        return "No meetings " + names.joined(separator: " or ")
    }

    /// Shown beside the list until the user picks a meeting.
    var firstMeeting: AgendaLine? {
        let lines = days.flatMap(\.lines)
        return lines.first { $0.decision == .eligible && $0.startDate > now } ?? lines.first
    }
}
