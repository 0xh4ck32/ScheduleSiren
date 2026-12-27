import CoreLocation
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

@Test func onlyAClearNoCountsAsTakenBack() {
    #expect(CalendarService.access(for: .fullAccess) == .granted)
    for status in [EKAuthorizationStatus.denied, .restricted, .writeOnly] { #expect(CalendarService.access(for: status) == .revoked) }
    #expect(CalendarService.access(for: .notDetermined) == .undetermined)
}

@Test func withoutAChosenCalendarNothingIsRead() throws {
    #expect(try CalendarService.fetchOccurrences(from: .now, to: .now + 3600, calendarIDs: []).isEmpty)
}

@Test func anEventWithoutDatesIsSkipped() {
    #expect(CalendarService.normalize(EKEvent(eventStore: EKEventStore())) == nil)
}

@Test func anEventKeepsItsPlaceAndNotes() throws {
    let meeting = try #require(CalendarService.normalize(event {
        let place = EKStructuredLocation(title: "Example Office\n200 Example Street, Springfield, IL 62701")
        place.geoLocation = CLLocation(latitude: 30.25, longitude: -97.75)
        $0.structuredLocation = place
        $0.notes = "Bring the sketches."
    }))
    #expect(meeting.info.place?.name == "Example Office")
    #expect(meeting.info.place?.coordinate?.latitude == 30.25)
    #expect(meeting.info.notes == "Bring the sketches.")
    #expect(meeting.info.people.isEmpty)
    #expect(try #require(CalendarService.normalize(event())).info.isEmpty)
}

/// EventKit makes no people for tests, so their parts are tested alone.
@Test func peopleAreNamedByTheirAddressWhenTheCalendarHasNoName() throws {
    let address = try #require(URL(string: "mailto:alex@example.com"))
    #expect(CalendarService.name("Alex", url: address) == "Alex")
    for name in [nil, ""] { #expect(CalendarService.name(name, url: address) == "alex@example.com") }
    #expect(CalendarService.name(nil, url: try #require(URL(string: "urn:uuid:1"))) == "Unknown")
    let replies: [(EKParticipantStatus, EventPerson.Reply?)] = [
        (.accepted, .accepted), (.declined, .declined), (.tentative, .tentative), (.pending, .waiting), (.unknown, nil), (.delegated, nil)]
    for (status, reply) in replies { #expect(CalendarService.reply(status) == reply) }
}

/// EventKit ignores the availability set on an event that is in no calendar,
/// and makes events only itself, so the test gives them another class.
private final class FreeEvent: EKEvent {
    override var availability: EKEventAvailability { get { .free } set {} }
}
private final class BusyEvent: EKEvent {
    override var availability: EKEventAvailability { get { .busy } set {} }
}

@Test func onlyAnEventShownAsFreeIsMarkedFree() throws {
    func isMarkedFree(_ kind: AnyClass) throws -> Bool {
        try #require(CalendarService.normalize(event { object_setClass($0, kind) })).isMarkedFree
    }
    #expect(try isMarkedFree(FreeEvent.self))
    #expect(try !isMarkedFree(BusyEvent.self))
    #expect(try !isMarkedFree(EKEvent.self), "Not every calendar knows free and busy")
}
