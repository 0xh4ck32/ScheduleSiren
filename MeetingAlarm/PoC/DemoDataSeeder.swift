#if DEBUG && targetEnvironment(simulator)
import CoreLocation
import EventKit
import Foundation
import MeetingAlarmCore

/// Fictional demo data for AUTOMATED UI TESTING (docs/TESTING.md).
///
/// HARD GATES (both required by the #if above):
/// - DEBUG only — release builds contain NO calendar write path at all,
///   preserving the PRD PR-03 read-only guarantee end to end.
/// - Simulator only — the app NEVER writes to a real user's calendar.
///
/// Events are clearly fictional ("Fictional …" prefix), seeded relative
/// to "now" so the horizon always contains them, and re-seeding is
/// idempotent (previous Fictional events are removed first). Titles are
/// synthetic — they contain no real user data (PR-05 fixtures policy).
enum DemoDataSeeder {
    static let titlePrefix = "Fictional"

    private static let freeTitle = "On-Call Standup"

    /// The simulator's own calendar doesn't store whether an event is free.
    static func isMarkedFree(_ event: EKEvent) -> Bool { event.title == "\(titlePrefix) \(freeTitle)" }

    /// Removes any previously seeded Fictional events, then seeds a
    /// deterministic fictional set. Requires calendar FULL ACCESS to be
    /// already granted (the UI test harness grants it first).
    /// Returns the number of events created. Throws on EventKit failure
    /// — callers surface it honestly, never silently.
    @discardableResult
    static func seed() throws -> Int {
        let store = EKEventStore()
        guard let calendar = store.defaultCalendarForNewEvents else {
            throw SeederError.noDefaultCalendar
        }
        let now = Date()
        let horizonEnd = now.addingTimeInterval(8 * 24 * 60 * 60)

        // Idempotent re-seed: remove prior Fictional events in range.
        let showcaseTitles = Set(ShowcaseMeeting.all().map(\.title))
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-24 * 60 * 60),
            end: horizonEnd,
            calendars: [calendar]
        )
        for event in store.events(matching: predicate)
        where event.title?.hasPrefix(titlePrefix) == true || showcaseTitles.contains(event.title ?? "") {
            try store.remove(event, span: .thisEvent)
        }

        func make(_ title: String, start: Date, durationMinutes: Int, isAllDay: Bool = false) -> EKEvent {
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = "\(titlePrefix) \(title)"
            event.startDate = start
            event.endDate = start.addingTimeInterval(TimeInterval(durationMinutes * 60))
            event.isAllDay = isAllDay
            return event
        }

        let hour: TimeInterval = 3600
        // The Watch shows only today, so late in the evening they must be closer.
        let gap = CommandLine.arguments.contains("-MASeedCloseTogether") ? hour / 6 : hour
        var created = 0
        // NOTE: no canceled-event fixture — EKEvent.status is read-only in
        // this SDK, so a genuine .canceled event cannot be synthesized.
        // The canceled exclusion path is unit-tested in core
        // (EligibilityPolicyTests); the UI suite covers what EventKit can
        // honestly produce.
        var events: [EKEvent] = [
            // Normal eligible meetings (lead-0 alarms expected).
            make("Standup", start: now.addingTimeInterval(1 * gap), durationMinutes: 30),
            make("Design Review", start: now.addingTimeInterval(3 * gap), durationMinutes: 60),
            make("Customer Call", start: now.addingTimeInterval(26 * hour), durationMinutes: 45),
            make("1:1", start: now.addingTimeInterval(3 * 24 * hour), durationMinutes: 30),
            // Exclusion explanation to verify in the UI (FR-04).
            make("All-Day Block", start: Self.startOfToday(), durationMinutes: 0, isAllDay: true),
            // In-progress fixture: started recently, still overlapping the
            // fetch window → appears with the honest "Already started"
            // state (FR-13: never fired late as a burst).
            make("Past Meeting", start: now.addingTimeInterval(-10 * 60), durationMinutes: 30),
        ]
        // Fictional join link, for the Join button.
        events[1].url = URL(string: "https://zoom.us/j/5550100123")
        // Fictional place and notes, for the details. EventKit can't add
        // people, so unit tests cover those.
        events[0].location = "Room 4B"
        let office = EKStructuredLocation(title: "Example Office\n200 Example Street, Springfield, IL 62701")
        office.geoLocation = CLLocation(latitude: 39.8, longitude: -89.65)
        events[1].structuredLocation = office
        events[1].notes = "Bring the sketches. Plan: https://example.com/plan"
        if CommandLine.arguments.contains("-MASeedOneToday") { events.remove(at: 1) }
        if CommandLine.arguments.contains("-MASeedSameTime") {
            events.append(make("Planning", start: events[0].startDate, durationMinutes: 60))
        }
        if CommandLine.arguments.contains("-MASeedFreeEvent") {
            events.append(make(freeTitle, start: now.addingTimeInterval(27 * hour), durationMinutes: 30))
        }
        if CommandLine.arguments.contains("-MASeedAllDayEvent") {
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Self.startOfToday()) ?? now
            events.append(make("Offsite", start: tomorrow, durationMinutes: 0, isAllDay: true))
        }
        if CommandLine.arguments.contains("-MASeedRingingSoon") {
            events.append(make("Quick Sync", start: now.addingTimeInterval(45), durationMinutes: 30))
        }
        // The App Store screenshots need titles without the prefix.
        if CommandLine.arguments.contains("-MASeedShowcase") {
            // Without the simulator's holidays, which change with the date.
            SettingsStore().selectedCalendarIDs = [calendar.calendarIdentifier]
            SettingsStore().declinedWarnings = true // no offer of notifications
            var meetings = ShowcaseMeeting.all()
            if CommandLine.arguments.contains("-MASeedRingingSoon") { meetings[0] = .ringing(in: 45) }
            if CommandLine.arguments.contains("-MASeedLunch") { meetings.append(.lunch()) }
            events = meetings.map { meeting in
                let event = make("", start: meeting.start, durationMinutes: meeting.minutes)
                event.title = meeting.title
                event.url = meeting.link.flatMap(URL.init(string:))
                return event
            }
        }
        for event in events {
            try store.save(event, span: .thisEvent)
            created += 1
        }
        AlarmLog.app.info("demo seeder: created \(created, privacy: .public) fictional events (simulator only)")
        return created
    }

    private static func startOfToday() -> Date {
        Calendar.current.startOfDay(for: Date())
    }

    enum SeederError: Error { case noDefaultCalendar }
}
#else
/// Non-DEBUG / device builds: the seeder does not exist at all. The UI
/// hides the debug section; UI tests XCTSkip seed-dependent flows.
enum DemoDataSeeder {
    static let titlePrefix = "Fictional"
    static func seed() throws -> Int {
        preconditionFailure("DemoDataSeeder is DEBUG+simulator only")
    }
}
#endif