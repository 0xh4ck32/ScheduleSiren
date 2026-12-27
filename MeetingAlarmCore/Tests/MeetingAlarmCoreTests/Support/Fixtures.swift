import Foundation
@testable import MeetingAlarmCore

// Shared fictional fixtures for core tests (PRD §5: realistic fictional
// meeting fixtures in tests; never real user data).

func fixtureDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return Calendar(identifier: .gregorian).date(from: components)!
}

/// A normal confirmed timed meeting, 30 minutes long.
func timedOccurrence(
    id: String = "poc-meeting",
    title: String = "PoC Timed Meeting",
    start: Date = fixtureDate(2026, 12, 18, 14),
    end: Date = fixtureDate(2026, 12, 18, 14, 30),
    isAllDay: Bool = false,
    status: EventStatus = .confirmed,
    participation: ParticipationStatus? = nil
) -> MeetingOccurrence {
    MeetingOccurrence(
        id: id,
        title: title,
        startDate: start,
        endDate: end,
        isAllDay: isAllDay,
        status: status,
        participation: participation
    )
}

/// Days whose midnight the clocks skip, so that they start at 1:00.
let daysWithoutMidnight = [("Africa/Cairo", 2027, 4, 30), ("America/Santiago", 2027, 9, 5), ("Asia/Beirut", 2027, 3, 28)]

func gregorian(in zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}
