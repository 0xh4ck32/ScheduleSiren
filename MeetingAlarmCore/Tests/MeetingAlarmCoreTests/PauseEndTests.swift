import Foundation
import Testing
@testable import MeetingAlarmCore

@Test func thePauseEndNamesWhatIsNeeded() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    func date(_ month: Int, _ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }
    let now = date(12, 18, 9)
    func text(_ end: Date) -> String {
        PauseEnd.text(end, now: now, calendar: calendar, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{202F}", with: " ")
    }
    #expect(text(date(12, 18, 15)) == "3:00 PM")
    #expect(text(date(12, 19, 15)) == "Sat 3:00 PM")
    #expect(text(date(12, 19, 0)) == "Saturday, Dec 19")
    #expect(text(date(12, 29, 0)) == "Tuesday, Dec 29")
    #expect(text(date(12, 29, 15)).hasPrefix("Dec 29"))
    #expect(PauseEnd.earliestDay(now: now, calendar: calendar) == date(12, 19, 0))
    #expect(PauseEnd.untilDay(date(12, 29, 17), calendar: calendar) == date(12, 29, 0))
}

/// Shortcuts take a duration, an end, or neither.
@Test func aShortcutsPauseEndsAfterADurationOrAtATime() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(try PauseEnd.end(after: nil, at: nil, now: now) == nil, "Until resumed")
    #expect(try PauseEnd.end(after: 3600, at: nil, now: now) == now + 3600)
    #expect(try PauseEnd.end(after: nil, at: now + 60, now: now) == now + 60)
    #expect(try PauseEnd.end(after: 3600, at: now + 60, now: now) == now + 60, "The exact time wins")
    #expect(throws: PauseEnd.IsOver.self) { try PauseEnd.end(after: 0, at: nil, now: now) }
    #expect(throws: PauseEnd.IsOver.self) { try PauseEnd.end(after: 3600, at: now, now: now) }
}
