import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: smarter filters (attendees, working hours, weekdays)

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

/// December 2026: the 18th is a Friday.
private func meeting(day: Int = 18, hour: Int, minute: Int = 0, others: Bool? = nil, allDay: Bool = false) -> MeetingOccurrence {
    let start = utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    return MeetingOccurrence(id: "m", title: "Fictional", startDate: start, endDate: start.addingTimeInterval(1800),
                             isAllDay: allDay, hasOtherAttendees: others)
}

@Test func attendeeFilterExcludesOnlyKnownSoloEvents() {
    let policy = EligibilityPolicy(requiresOtherAttendees: true)
    #expect(policy.evaluation(for: meeting(hour: 9, others: false)) == .excluded(.noOtherAttendees))
    #expect(policy.evaluation(for: meeting(hour: 9, others: true)) == .eligible)
    #expect(policy.evaluation(for: meeting(hour: 9, others: nil)) == .eligible, "Unknown is never assumed (FR-04)")
    #expect(EligibilityPolicy().evaluation(for: meeting(hour: 9, others: false)) == .eligible)
}

@Test func eventsMarkedFreeRingOnlyWhenTheUserAsksForThem() {
    let start = utc.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9))!
    let free = MeetingOccurrence(id: "f", title: "Fictional OOO", startDate: start, endDate: start.addingTimeInterval(1800),
                                 isAllDay: false, isMarkedFree: true)
    #expect(EligibilityPolicy().evaluation(for: free) == .excluded(.markedFree))
    #expect(EligibilityPolicy(includesFreeEvents: true).evaluation(for: free) == .eligible)
    #expect(EligibilityPolicy().evaluation(for: meeting(hour: 9)) == .eligible)
}

/// Regression: a colleague's week away, marked Free, overlapped every
/// meeting of the week and pulled them all into one alarm at its start.
@Test func aLongFreeEventDoesNotShareItsAlarmWithTheMeetingsItSpans() throws {
    let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 8))!
    let away = MeetingOccurrence(id: "away", title: "Fictional OOO", startDate: now.addingTimeInterval(3600),
                                 endDate: now.addingTimeInterval(5 * 86400), isAllDay: false, isMarkedFree: true)
    let meetings = [meeting(day: 19, hour: 9), meeting(day: 21, hour: 10)].enumerated().map { index, m in
        MeetingOccurrence(id: "m\(index)", title: m.title, startDate: m.startDate, endDate: m.endDate, isAllDay: false)
    }
    let planned = AlarmPlanBuilder().plan(occurrences: [away] + meetings, lead: .atStart, now: now)
    #expect(AlarmGroupBuilder().group(desired: planned).map(\.alarmDate) == meetings.map(\.startDate))
}

private func hours(_ start: Int, _ end: Int, days: Set<Int> = [2, 3, 4, 5, 6]) -> EligibilityPolicy {
    EligibilityPolicy(workingHours: WorkingHours(startMinute: start * 60, endMinute: end * 60, weekdays: days), calendar: utc)
}

@Test func workingHoursIncludeTheStartAndExcludeTheEnd() {
    let policy = hours(9, 17)
    #expect(policy.evaluation(for: meeting(hour: 9)) == .eligible)
    #expect(policy.evaluation(for: meeting(hour: 16, minute: 59)) == .eligible)
    #expect(policy.evaluation(for: meeting(hour: 17)) == .excluded(.outsideWorkingHours))
    #expect(policy.evaluation(for: meeting(hour: 8, minute: 59)) == .excluded(.outsideWorkingHours))
}

@Test func weekdaysOutsideTheWeekAreExcluded() {
    #expect(hours(9, 17).evaluation(for: meeting(day: 19, hour: 10)) == .excluded(.nonWorkingDay))
    #expect(hours(9, 17, days: [7]).evaluation(for: meeting(day: 19, hour: 10)) == .eligible)
}

@Test func overnightHoursWrapAndBelongToTheDayTheyStart() {
    let friday = hours(22, 6, days: [6])
    #expect(friday.evaluation(for: meeting(hour: 23)) == .eligible)
    #expect(friday.evaluation(for: meeting(day: 19, hour: 2)) == .eligible)
    #expect(friday.evaluation(for: meeting(day: 18, hour: 2)) == .excluded(.nonWorkingDay))
    #expect(friday.evaluation(for: meeting(hour: 12)) == .excluded(.outsideWorkingHours))
}

@Test func equalStartAndEndMeansTheWholeDay() {
    #expect(hours(0, 0).evaluation(for: meeting(hour: 3)) == .eligible)
}

@Test func workingHoursFollowTheInjectedTimeZone() {
    var tokyo = utc
    tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let policy = EligibilityPolicy(
        workingHours: WorkingHours(startMinute: 540, endMinute: 1020, weekdays: [6]), calendar: tokyo)
    #expect(policy.evaluation(for: meeting(hour: 1)) == .eligible) // 10:00 Friday in Tokyo
    #expect(policy.evaluation(for: meeting(hour: 10)) == .excluded(.outsideWorkingHours))
}

@Test func allDayKeepsItsOwnReason() {
    #expect(hours(9, 17).evaluation(for: meeting(day: 19, hour: 0, allDay: true)) == .excluded(.allDay))
}

/// The 9 to 17 of the clock on the wall, also on the days the clocks change.
@Test(arguments: [(3, 14), (11, 7)])
func workingHoursKeepToTheClockOnDaylightSavingDays(month: Int, day: Int) {
    let newYork = gregorian(in: "America/New_York")
    let policy = EligibilityPolicy(workingHours: WorkingHours(startMinute: 540, endMinute: 1020, weekdays: [1]), calendar: newYork)
    func evaluation(_ hour: Int, _ minute: Int = 0) -> EligibilityDecision {
        let start = newYork.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
        return policy.evaluation(for: timedOccurrence(start: start, end: start + 1800))
    }
    #expect(evaluation(8, 59) == .excluded(.outsideWorkingHours))
    #expect(evaluation(9) == .eligible)
    #expect(evaluation(16, 59) == .eligible)
    #expect(evaluation(17) == .excluded(.outsideWorkingHours))
}
