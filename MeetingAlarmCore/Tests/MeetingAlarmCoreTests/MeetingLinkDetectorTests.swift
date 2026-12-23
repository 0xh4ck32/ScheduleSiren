import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: validated join links (FR-18, PR-06). Fictional links only.

private func detect(url: String? = nil, location: String? = nil, notes: String? = nil) -> MeetingLink? {
    MeetingLinkDetector.link(eventURL: url, location: location, notes: notes)
}

@Test(arguments: [
    ("https://zoom.us/j/1234567890?pwd=abc", MeetingLink.Provider.zoom),
    ("https://us02web.zoom.us/j/1234567890", .zoom),
    ("https://example.zoom.us/my/fictional.room", .zoom),
    ("https://meet.google.com/abc-defg-hij", .googleMeet),
    ("https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d", .teams),
    ("https://teams.microsoft.com/meet/123456?p=abc", .teams),
    ("https://teams.live.com/meet/9876543210", .teams),
    ("https://example.webex.com/meet/fictional", .webex),
    ("https://example.webex.com/example/j.php?MTID=m123", .webex),
])
func recognizesSupportedProviders(url: String, provider: MeetingLink.Provider) {
    let link = detect(url: url)
    #expect(link?.provider == provider)
    #expect(link?.url.absoluteString == url)
}

@Test(arguments: [
    "http://zoom.us/j/1234567890",              // not HTTPS
    "zoommtg://zoom.us/join?confno=1",          // custom scheme
    "https://zoom.us.example.com/j/123",        // look-alike suffix
    "https://evilzoom.us/j/123",                // look-alike prefix
    "https://zoom.us@example.com/j/123",        // user info trick
    "https://user:pw@zoom.us/j/123",            // credentials
    "https://zoom.us:8443/j/123",               // odd port
    "https://x.meet.google.com/abc-defg-hij",   // Meet has no subdomains
    "https://meet.google.com/",                 // not a meeting
    "https://zoom.us/privacy",                  // not a meeting
    "https://teams.microsoft.com/meetingOptions/?x=1", // organizer page
    "https://example.com/j/123",
    "https://webex.com/",
    "javascript:alert(1)",
    "",
])
func rejectsAnythingElse(url: String) {
    #expect(detect(url: url) == nil)
    #expect(detect(notes: "Join here: \(url)") == nil)
}

@Test func findsTheLinkInsideInvitationText() {
    let notes = """
    Agenda: https://example.com/doc
    Join (<https://meet.google.com/abc-defg-hij>).
    Meeting options: https://teams.microsoft.com/meetingOptions/?x=1
    """
    #expect(detect(notes: notes)?.url.absoluteString == "https://meet.google.com/abc-defg-hij")
    #expect(detect(notes: "Call https://zoom.us/j/123.")?.url.absoluteString == "https://zoom.us/j/123")
    #expect(detect(notes: "<a href=\"https://zoom.us/j/1?a=1&amp;b=2\">")?.url.absoluteString == "https://zoom.us/j/1?a=1&b=2")
}

@Test func eventURLWinsOverLocationWhichWinsOverNotes() {
    let zoom = "https://zoom.us/j/1", meet = "https://meet.google.com/abc-defg-hij", webex = "https://x.webex.com/meet/a"
    #expect(detect(url: zoom, location: meet, notes: webex)?.provider == .zoom)
    #expect(detect(url: "https://example.com", location: meet, notes: webex)?.provider == .googleMeet)
    #expect(detect(location: "Room 4", notes: webex)?.provider == .webex)
}

@Test func unwrapsOutlookSafeLinksAndValidatesTheTarget() {
    let wrapped = "https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fzoom.us%2Fj%2F123&data=x"
    #expect(detect(notes: wrapped)?.url.absoluteString == "https://zoom.us/j/123")
    let bad = "https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fexample.com%2Fj%2F123"
    #expect(detect(notes: bad) == nil)
}
