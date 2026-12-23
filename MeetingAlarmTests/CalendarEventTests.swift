import EventKit
import Foundation
import MeetingAlarmCore
import Testing
#if os(iOS)
@testable import MeetingAlarm
#endif

/// Events made in memory: nothing is read from or saved to a calendar.
private func event(_ configure: (EKEvent) -> Void = { _ in }) -> EKEvent {
    let event = EKEvent(eventStore: EKEventStore())
    event.title = "Fictional Review"
    event.startDate = Date(timeIntervalSince1970: 1_800_000_000)
    event.endDate = event.startDate.addingTimeInterval(1800)
    configure(event)
    return event
}

@Test func anEventBecomesAMeeting() throws {
    let meeting = try #require(CalendarService.normalize(event {
        $0.url = URL(string: "https://zoom.us/j/5550100123")
        $0.addAlarm(EKAlarm(relativeOffset: -600))
        $0.addAlarm(EKAlarm(absoluteDate: Date()))
    }))
    #expect(meeting.title == "Fictional Review")
    #expect(meeting.endDate.timeIntervalSince(meeting.startDate) == 1800)
    #expect(meeting.joinLink?.provider == .zoom)
    #expect(meeting.alertMinutes == [10], "An alert at a fixed date has no lead time")
    #expect(meeting.hasOtherAttendees == false)
    #expect(meeting.participation == nil)
}

@Test func anEventWithoutDatesIsSkipped() {
    #expect(CalendarService.normalize(EKEvent(eventStore: EKEventStore())) == nil)
}
