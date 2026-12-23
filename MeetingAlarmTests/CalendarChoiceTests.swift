import Foundation
import Testing
#if os(iOS)
@testable import MeetingAlarm
#endif

// CalendarChoice.displayTitle disambiguates same-titled calendars by their
// EventKit account/source name (owner report: the Google calendar titled
// "Calendar" was indistinguishable in the settings checklist).
@Test func displayTitleAppendsDistinctSourceName() {
    let choice = CalendarService.CalendarChoice(id: "c1", title: "Calendar", sourceName: "Google")
    #expect(choice.displayTitle == "Calendar — Google")
}

@Test func displayTitleOmitsNilSource() {
    let choice = CalendarService.CalendarChoice(id: "c1", title: "Calendar", sourceName: nil)
    #expect(choice.displayTitle == "Calendar")
}

@Test func displayTitleOmitsEmptySource() {
    let choice = CalendarService.CalendarChoice(id: "c1", title: "Calendar", sourceName: "")
    #expect(choice.displayTitle == "Calendar")
}

@Test func displayTitleOmitsSourceAlreadyInTitle() {
    // No redundant "iCloud — iCloud" / "Google Calendar — Google".
    let same = CalendarService.CalendarChoice(id: "c1", title: "iCloud", sourceName: "iCloud")
    #expect(same.displayTitle == "iCloud")
    let contained = CalendarService.CalendarChoice(id: "c2", title: "Google Calendar", sourceName: "Google")
    #expect(contained.displayTitle == "Google Calendar")
}

@Test func displayTitleAppendsDifferentAccount() {
    let choice = CalendarService.CalendarChoice(id: "c1", title: "Work", sourceName: "Google")
    #expect(choice.displayTitle == "Work — Google")
}

@Test func calendarsGroupByAccountWithSubscriptionsLast() {
    func choice(_ id: String, _ title: String, _ name: String, _ source: String, secondary: Bool = false) -> CalendarService.CalendarChoice {
        .init(id: id, title: title, sourceName: name, sourceID: source, isSecondary: secondary)
    }
    let accounts = CalendarService.CalendarAccount.group([
        choice("h", "Holidays", "A Subscriptions", "s0", secondary: true),
        choice("w", "Work", "Google", "s2"),
        choice("c", "Calendar", "Google", "s2"),
        choice("g", "Calendar", "Google", "s3"), // second account, same name
        choice("e", "Calendar", "Exchange", "s1"),
    ])
    #expect(accounts.map(\.name) == ["Exchange", "Google", "Google", "A Subscriptions"])
    #expect(accounts.map { $0.calendars.map(\.id) } == [["e"], ["c", "w"], ["g"], ["h"]])
}
