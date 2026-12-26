import Foundation
import Testing
@testable import MeetingAlarmCore

private let office = "Example Office\n200 Example Street, Springfield, IL 62701"

@Test(arguments: [
    (office, true), ("1 Infinite Loop, Cupertino, CA", true), ("Hauptstraße 5, 10115 Berlin", true),
    ("Conference Room 4", false), ("Teams Meeting", false), ("Building 5, Floor 2", false),
]) func onlyAddressesAreOnAMap(location: String, isOnMap: Bool) throws {
    let place = try #require(EventPlace(location: location))
    #expect(place.isOnMap == isOnMap)
    for app in MapsApp.allCases { #expect((app.url(for: place) != nil) == isOnMap) }
}

@Test func aPlaceHasANameAndItsAddress() throws {
    let place = try #require(EventPlace(location: " Example Office \n\n200 Example Street, Springfield, IL 62701\n"))
    #expect(place.name == "Example Office")
    #expect(place.detail == "200 Example Street, Springfield, IL 62701")
    #expect(place.text == "Example Office, 200 Example Street, Springfield, IL 62701")
}

@Test(arguments: [nil, "", " \n ", "https://zoom.us/j/5550100123", "HTTPS://example.com/room"] as [String?])
func aLocationWithoutAPlaceIsLeftOut(location: String?) {
    #expect(EventPlace(location: location) == nil)
}

@Test func mapsAppsGetTheAddress() throws {
    let place = try #require(EventPlace(location: "R&D + Lab\n200 Example Street, Springfield, IL 62701"))
    let address = "200%20Example%20Street,%20Springfield,%20IL%2062701"
    #expect(MapsApp.apple.url(for: place)?.absoluteString == "maps://?q=\(address)")
    #expect(MapsApp.google.url(for: place)?.absoluteString == "https://www.google.com/maps/search/?api=1&query=\(address)")
    #expect(MapsApp.waze.url(for: place)?.absoluteString == "https://waze.com/ul?q=\(address)")
}

@Test func aPlaceWithCoordinatesNeedsNoAddress() throws {
    let spot = EventPlace.Coordinate(latitude: 30.25, longitude: -97.75)
    let place = try #require(EventPlace(location: "R&D + Café", coordinate: spot))
    #expect(place.isOnMap)
    #expect(MapsApp.apple.url(for: place)?.absoluteString == "maps://?q=R%26D%20%2B%20Caf%C3%A9&ll=30.25,-97.75")
    #expect(MapsApp.google.url(for: place)?.absoluteString == "https://www.google.com/maps/search/?api=1&query=30.25,-97.75")
    #expect(MapsApp.waze.url(for: place)?.absoluteString == "https://waze.com/ul?ll=30.25,-97.75")
    #expect(EventPlace.Coordinate(latitude: 0, longitude: 0) == nil)
    #expect(EventPlace.Coordinate(latitude: 91, longitude: 0) == nil)
}

/// Calendar saves coordinates with a picked address. Waze got only those, with
/// `navigate=yes`, and didn't load the address.
@Test(arguments: [
    ("Example Office\n200 Example Street\nSpringfield, IL 62701", "200%20Example%20Street,%20Springfield,%20IL%2062701"),
    ("R&D + Lab\n200 Example Street, Springfield, IL 62701", "200%20Example%20Street,%20Springfield,%20IL%2062701"),
    ("Hauptstraße 5, 10115 Berlin", "Hauptstra%C3%9Fe%205,%2010115%20Berlin"),
]) func wazeSearchesForTheAddressAlsoWithCoordinates(location: String, query: String) throws {
    let spot = EventPlace.Coordinate(latitude: 30.25, longitude: -97.75)
    let place = try #require(EventPlace(location: location, coordinate: spot))
    #expect(MapsApp.waze.url(for: place)?.absoluteString == "https://waze.com/ul?q=\(query)")
}

@Test func theOrganizerComesFirstAndRoomsLast() {
    let info = EventInfo(people: [
        .init(name: "Room 4", reply: .accepted, isRoom: true), .init(name: "Dana", reply: .declined), .init(name: "Unknown reply"),
        .init(name: "Kim", reply: .waiting), .init(name: "Lee", reply: .tentative), .init(name: "Sam", reply: .accepted),
        .init(name: "Alex", reply: .accepted), .init(name: "Zoe", isOrganizer: true),
    ])
    #expect(info.people.map(\.name) == ["Zoe", "Alex", "Sam", "Lee", "Kim", "Unknown reply", "Dana", "Room 4"])
}

@Test func notesInHTMLBecomeText() {
    let html = "<p>Agenda:</p><ul><li>Plan &amp; budget</li><li>Q&lt;A</li></ul>See <a href=\"https://example.com/doc\">the plan</a><br>Bye"
    #expect(EventNotes.plainText(html) == "Agenda:\n\n• Plan & budget\n• Q<A\nSee the plan (https://example.com/doc)\nBye")
    #expect(EventNotes.plainText("<a href=\"https://example.com\">https://example.com</a>") == "https://example.com")
}

@Test func plainNotesStayAsTheyAre() {
    #expect(EventNotes.plainText("If a < b and c > d,\r\ncall <alex@example.com> &amp; Sam") == "If a < b and c > d,\ncall <alex@example.com> &amp; Sam")
    #expect(EventNotes.plainText("One\n\n\n\n\nTwo  \n") == "One\n\nTwo")
    #expect(EventNotes.plainText(" \n") == nil)
    #expect(EventNotes.plainText("<p>&nbsp;</p>") == nil)
}

@Test func onlyWebLinksInNotesAreLinks() {
    let text = "Read https://example.com/a?b=1, mail alex@example.com, not file:///etc or myapp://x"
    let links = EventNotes.links(in: text)
    #expect(links.map(\.url.absoluteString) == ["https://example.com/a?b=1"])
    #expect(links.first.map { String(text[$0.range]) } == "https://example.com/a?b=1")
}

@Test func onlyMeetingLinksOpenWithoutAsking() throws {
    #expect(EventNotes.isKnown(try #require(URL(string: "https://zoom.us/j/5550100123"))))
    #expect(!EventNotes.isKnown(try #require(URL(string: "https://zoom.us.example.com/j/5550100123"))))
}

@Test func timesShowTheEndAndTheDuration() throws {
    let start = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 15)))
    #expect(EventTime.duration(from: start, to: start + 45 * 60) == "45 min")
    #expect(EventTime.duration(from: start, to: start + 90 * 60) == "1 hr, 30 min")
    #expect(EventTime.duration(from: start, to: start + 24 * 3600) == "1 day")
    #expect(EventTime.text(start: start, end: start + 3600).hasSuffix("(1 hr)"))
    for end in [nil, start] { #expect(!EventTime.text(start: start, end: end).contains("(")) }
    let day = Calendar.current.startOfDay(for: start)
    let one = EventTime.day(start: day, end: nil, isAllDay: false)
    for end in [day + 24 * 3600, day + 24 * 3600 - 1] { #expect(EventTime.day(start: day, end: end, isAllDay: true) == one) }
    #expect(EventTime.day(start: day, end: day + 72 * 3600, isAllDay: true).contains("27"))
}

@Test func theWatchGetsDetailsOnlyWhenAskedAndWithTitlesShown() throws {
    let info = EventInfo(place: EventPlace(location: "Secret Office"), people: [.init(name: "Secret Person")], notes: String(repeating: "Secret ", count: 1000))
    let line = AgendaLine(
        id: "a", title: "T", startDate: Date(), decision: .eligible, plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false, info: info)
    #expect(WatchDetails(line: line, showsTitles: false) == nil)
    #expect(WatchDetails(line: nil, showsTitles: true) == nil)
    let details = try #require(WatchDetails(line: line, showsTitles: true))
    #expect(details.info.notes?.count == 1501)
    #expect(details.info.place == info.place)
    let outcome = ReconciliationOutcome(
        lines: [line], unscheduledOccurrenceIDs: [], lastCalendarReadAt: Date(), lastReconciliationAt: Date(),
        verifiedAlarmCount: 0, unscheduledCount: 0, coverageEnd: nil, health: .healthy, failures: [])
    let state = WatchState(snapshot: nil, outcome: outcome, needsSetup: false, showsTitles: true, now: Date())
    let sent = try JSONEncoder().encode(WatchReply(result: .done, state: state))
    #expect(!String(decoding: sent, as: UTF8.self).contains("Secret"))
    let answer = WatchReply(result: .done, state: state, details: details)
    #expect(try JSONDecoder().decode(WatchReply.self, from: JSONEncoder().encode(answer)) == answer)
}
