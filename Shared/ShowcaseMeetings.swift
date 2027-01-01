#if DEBUG
import Foundation

/// Made-up meetings for the App Store screenshots (docs/SCREENSHOTS.md), the
/// same on every platform. Release builds don't contain them.
struct ShowcaseMeeting {
    let title: String
    let start: Date
    let minutes: Int
    var link: String?

    /// The first one starts at a half or full hour, 20 to 50 minutes from now,
    /// so nothing rings while the pictures are taken.
    static func all(now: Date = Date(), calendar: Calendar = .current) -> [ShowcaseMeeting] {
        let halfHour: TimeInterval = 30 * 60
        let first = Date(timeIntervalSince1970: ((now.timeIntervalSince1970 + 20 * 60) / halfHour).rounded(.up) * halfHour)
        func later(_ days: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: days, to: now)!
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let zoom = "https://zoom.us/j/5550100123"
        return [
            .init(title: "Design Review", start: first, minutes: 45, link: zoom),
            .init(title: "1:1 with Alex", start: first + 3 * halfHour, minutes: 30),
            .init(title: "Customer Call", start: first + 6 * halfHour, minutes: 60, link: "https://meet.google.com/abc-defg-hij"),
            .init(title: "Sprint Planning", start: first + 9 * halfHour, minutes: 60, link: zoom),
            .init(title: "Team Standup", start: later(1, 9, 30), minutes: 15, link: zoom),
            .init(title: "Roadmap Planning", start: later(1, 14), minutes: 60),
            .init(title: "Budget Review", start: later(2, 11), minutes: 45),
            .init(title: "Project Kickoff", start: later(3, 10), minutes: 60, link: zoom),
            .init(title: "Weekly Planning", start: later(6, 9), minutes: 30),
        ]
    }

    /// For the picture of a day with a meeting that doesn't ring. Not in `all`,
    /// where the Watch pictures show every meeting with an alarm.
    static func lunch(now: Date = Date()) -> ShowcaseMeeting {
        .init(title: "Lunch", start: all(now: now)[0].start + 2 * 60 * 60, minutes: 60)
    }

    /// Rings `seconds` from now, for the picture of the alarm itself.
    static func ringing(in seconds: TimeInterval, now: Date = Date()) -> ShowcaseMeeting {
        .init(title: "Design Review", start: now + seconds, minutes: 45, link: "https://zoom.us/j/5550100123")
    }
}
#endif
