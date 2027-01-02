import Foundation
import Testing
@testable import MeetingAlarmCore

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 18) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func agenda(rings: [(String, Date)] = [], skips: [(String, Date, ExclusionReason)] = [], joinable: [(String, Date)] = [], now: Date = at(9)) -> WatchAgenda? {
    let zoom = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil)
    let snapshot = SyncSnapshot(
        version: SyncSnapshot.currentVersion, generatedAt: now,
        meetings: rings.map {
            SnapshotMeeting(id: $0.0, title: $0.0, meetingStart: $0.1, alarmDate: $0.1, alarmVerified: true, isFallbackToStart: false, alarmState: .verified)
        },
        verifiedAlarmCount: rings.count, unscheduledCount: 0, coverageEnd: nil, lastCalendarReadAt: now, lastReconciliationAt: now, health: .healthy)
    func line(_ id: String, _ start: Date, _ decision: EligibilityDecision, link: MeetingLink? = nil) -> AgendaLine {
        AgendaLine(id: id, title: id, startDate: start, decision: decision, plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false,
                   joinLink: link, endDate: start + 3600)
    }
    let outcome = ReconciliationOutcome(
        lines: skips.map { line($0.0, $0.1, .excluded($0.2)) } + joinable.map { line($0.0, $0.1, .eligible, link: zoom) },
        unscheduledOccurrenceIDs: [], lastCalendarReadAt: now, lastReconciliationAt: now, verifiedAlarmCount: 0, unscheduledCount: 0,
        coverageEnd: nil, health: .healthy, failures: [])
    return WatchAgenda(state: WatchState(snapshot: snapshot, outcome: outcome, needsSetup: false, showsTitles: true, now: now), now: now, calendar: utc)
}

@Test func theWatchShowsTheNextMeetingsApartFromTheRestOfToday() throws {
    let a = try #require(agenda(
        rings: [("b", at(10)), ("a", at(10)), ("late", at(15))],
        skips: [("declined", at(12), .declinedInvitation), ("past", at(8, 30), .markedFree)], joinable: [("running", at(8, 30))]))
    #expect(a.next.map(\.id) == ["a", "b"], "Both start at the same moment")
    #expect(a.running.map(\.id) == ["running"])
    #expect(a.rest.map(\.id) == ["declined", "late"])
    #expect(a.later.isEmpty)
}

@Test func aDayWithOnlySkippedMeetingsIsStillListed() throws {
    let a = try #require(agenda(rings: [("a", at(10, day: 20))], skips: [("free", at(9, day: 19), .markedFree), ("holiday", at(0, day: 20), .allDay)]))
    #expect(a.later.map(\.daysAhead) == [1, 2])
    #expect(a.later.map { $0.items.map(\.id) } == [["free"], ["holiday", "a"]])
}

@Test func everyListedMeetingCanBeOpened() throws {
    let a = try #require(agenda(rings: [("a", at(10)), ("b", at(10, day: 20))], skips: [("free", at(9, day: 19), .markedFree)]))
    #expect(a.row("a")?.start == at(10))
    #expect(a.row("b")?.start == at(10, day: 20))
    #expect(a.skipped("free")?.reason == .markedFree)
    #expect(a.row("gone") == nil && a.skipped("gone") == nil)
}

@Test func beforeTheFirstCheckTheWatchHasNoAgenda() {
    let state = WatchState(snapshot: nil, outcome: nil, needsSetup: true, showsTitles: true, now: at(9))
    #expect(WatchAgenda(state: state, now: at(9), calendar: utc) == nil)
}

/// The Watch shows a change at once, as waiting, until the iPhone answers.
@Test func aSettingChangeShowsInAdvance() {
    var s = WatchSettings()
    s.calendars = [.init(id: "w", name: "Work", account: "Fictional", rings: true, leadMinutes: nil), .init(id: "h", name: "Home", account: "Fictional", rings: true, leadMinutes: 5)]
    s.keywords = ["Lunch"]
    func after(_ change: WatchSettingChange) -> WatchSettings { s.applying(change) }
    let hours = WorkingHours(startMinute: 540, endMinute: 1020, weekdays: [2])
    #expect(after(.ringsOnPhone(false)).ringsOnPhone == false)
    #expect(after(.leadMinutes(10)).leadMinutes == 10)
    #expect(after(.extraLeadMinutes([5, 1])).extraLeadMinutes == [5, 1])
    #expect(after(.usesEventAlerts(true)).usesEventAlerts)
    #expect(after(.sound(id: "x")).soundID == "x")
    #expect(after(.volume(id: "low")).volumeID == "low")
    #expect(after(.snoozeMinutes(10)).snoozeMinutes == 10)
    #expect(after(.prefersJoinButton(true)).prefersJoinButton)
    #expect(after(.showsTitles(false)).showsTitles == false)
    #expect(after(.allCalendars(false)).usesAllCalendars == false)
    #expect(after(.calendar(id: "w", rings: false)).calendars.map(\.rings) == [false, true])
    #expect(after(.calendarLead(id: "h", minutes: nil)).calendars.map(\.leadMinutes) == [nil, nil])
    #expect(after(.workingHours(hours)).workingHours == hours)
    #expect(after(.requiresOtherAttendees(true)).requiresOtherAttendees)
    #expect(after(.includesTentative(false)).includesTentative == false)
    #expect(after(.includesFreeEvents(true)).includesFreeEvents)
    #expect(after(.includesDeclined(true)).includesDeclined == true)
    #expect(after(.includesAllDay(true)).includesAllDay == true)
    #expect(after(.allDayMinute(480)).allDayMinute == 480)
    #expect(after(.addKeyword("Focus")).keywords == ["Lunch", "Focus"])
    #expect(after(.removeKeyword("Lunch")).keywords.isEmpty)
}

/// Regression: tomorrow counted as today when the clocks skip its midnight
/// or today's.
@Test(arguments: daysWithoutMidnight)
func theWatchCountsDaysWithoutAMidnight(zone: String, year: Int, month: Int, day: Int) throws {
    let calendar = gregorian(in: zone)
    func noon(_ ahead: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day + ahead, hour: 12))! }
    for from in [0, -1] {
        let now = noon(from)
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: now,
            meetings: [1, 2].map {
                SnapshotMeeting(id: "\($0)", title: "Fictional", meetingStart: noon(from + $0), alarmDate: noon(from + $0), alarmVerified: true,
                                isFallbackToStart: false, alarmState: .verified)
            },
            verifiedAlarmCount: 2, unscheduledCount: 0, coverageEnd: nil, lastCalendarReadAt: now, lastReconciliationAt: now, health: .healthy)
        let state = WatchState(snapshot: snapshot, outcome: nil, needsSetup: false, showsTitles: true, now: now)
        #expect(try #require(WatchAgenda(state: state, now: now, calendar: calendar)).later.map(\.daysAhead) == [1, 2])
    }
}
