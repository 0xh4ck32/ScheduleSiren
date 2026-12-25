import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: iPhone to Watch state (PRD §13.1, WR-01 to WR-08)

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 18) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}
private let zoom = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil)

private func meeting(_ id: String, _ start: Date, state: SnapshotAlarmState = .verified, group: String? = nil) -> SnapshotMeeting {
    SnapshotMeeting(id: id, title: "Fictional \(id)", meetingStart: start, alarmDate: start, alarmVerified: state == .verified,
                    isFallbackToStart: false, alarmGroupKey: group, alarmState: state)
}
private func snapshot(_ meetings: [SnapshotMeeting], checked: Date = at(9), health: SnapshotHealth = .healthy) -> SyncSnapshot {
    SyncSnapshot(version: SyncSnapshot.currentVersion, generatedAt: checked, meetings: meetings, verifiedAlarmCount: meetings.count,
                 unscheduledCount: 0, coverageEnd: nil, lastCalendarReadAt: checked, lastReconciliationAt: checked, health: health)
}
private func line(_ id: String, _ start: Date, end: Date?, link: MeetingLink? = zoom, decision: EligibilityDecision = .eligible) -> AgendaLine {
    AgendaLine(id: id, title: "Fictional \(id)", startDate: start, decision: decision, plannedAlarmDate: start,
               isFallbackToStart: false, isVerified: true, joinLink: link, endDate: end)
}
private func outcome(_ lines: [AgendaLine] = [], worked: Bool = true) -> ReconciliationOutcome {
    ReconciliationOutcome(
        lines: lines, unscheduledOccurrenceIDs: [], lastCalendarReadAt: worked ? at(9) : nil, lastReconciliationAt: worked ? at(9) : nil,
        verifiedAlarmCount: 0, unscheduledCount: 0, coverageEnd: nil, health: worked ? .healthy : .needsAttention,
        failures: worked ? [] : ["Fictional failure"])
}
private func state(
    _ meetings: [SnapshotMeeting], lines: [AgendaLine] = [], worked: Bool = true, setup: Bool = false, titles: Bool = true, now: Date = at(9)
) -> WatchState {
    WatchState(snapshot: snapshot(meetings), outcome: outcome(lines, worked: worked), needsSetup: setup, showsTitles: titles, now: now)
}
private func alarm(_ s: WatchState, now: Date) -> WidgetContent.Alarm? { WidgetContent(state: s, now: now, calendar: utc)?.rows.first?.alarm }

@Test func watchShowsAnAlarmAsSetOnlyWhileTheDataIsRecent() {
    let s = state([meeting("a", at(20))])
    #expect(alarm(s, now: at(14, 59)) == .verified(at(20)))
    #expect(alarm(s, now: at(15)) == .unknown)
    #expect(WidgetContent(state: s, now: at(15), calendar: utc)?.notice == .stale)
}

@Test func watchDoesNotTrustAlarmsAfterAFailedCheck() {
    let s = state([meeting("a", at(10))], worked: false)
    #expect(alarm(s, now: at(9, 1)) == .unknown)
    #expect(WidgetContent(state: s, now: at(9, 1), calendar: utc)?.notice == .needsAttention)
}

@Test func olderDataNeverTurnsAnOffOrMissingAlarmIntoUnknown() {
    #expect(alarm(state([meeting("a", at(20), state: .off)]), now: at(16)) == .off)
    #expect(alarm(state([meeting("a", at(20), state: .missing)]), now: at(16)) == .missing)
}

@Test func iPhoneWidgetsKeepShowingTheLastKnownAlarm() {
    let row = WidgetContent(snapshot: snapshot([meeting("a", at(20))]), now: at(16), calendar: utc).rows.first
    #expect(row?.alarm == .verified(at(20)))
}

@Test func watchAppListsMeetingsThatShareAnAlarmSeparately() {
    let s = state([meeting("a", at(10), group: "g"), meeting("b", at(10), group: "g")])
    #expect(WidgetContent(state: s, now: at(9), calendar: utc)?.rows.count == 1)
    #expect(WidgetContent(state: s, now: at(9), calendar: utc, groupsSharedAlarms: false)?.rows.map(\.id) == ["a", "b"])
}

@Test func theNextSevenDaysReachTheWatch() {
    let s = state([meeting("a", at(10)), meeting("b", at(8, day: 25)), meeting("c", at(9, day: 25))])
    #expect(s.snapshot?.meetings.map(\.id) == ["a", "b"])
}

@Test func meetingsThatWontRingAreSentWithTheReason() throws {
    let s = state([], lines: [
        line("rings", at(10), end: nil), line("over", at(7), end: at(8), decision: .excluded(.markedFree)),
        line("free", at(11), end: at(12), decision: .excluded(.markedFree)),
        line("word", at(12), end: at(13), decision: .excluded(.keywordExcluded("secret"))),
        line("far", at(10, day: 26), end: nil, decision: .excluded(.canceled)),
    ])
    #expect(s.status?.skipped.map(\.id) == ["free", "word"])
    #expect(s.status?.skipped.first?.reason == .markedFree)
    #expect(s.status?.skipped.first?.title == "Fictional free")
    #expect(!String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("secret"), "A keyword can be part of a title")
    #expect(state([], lines: [line("free", at(11), end: nil, decision: .excluded(.markedFree))], titles: false).status?.skipped.first?.title == nil)
}

@Test func ownAlarmTimesAndProblemsReachTheWatch() throws {
    let own = AgendaLine(id: "own", title: "Fictional", startDate: at(10), decision: .eligible, plannedAlarmDate: at(9, 50), isFallbackToStart: false,
                         isVerified: true, leadOverride: try LeadTime(minutes: 10))
    #expect(state([], lines: [own, line("a", at(11), end: nil)]).status?.ownLeadMinutes == ["own": 10])
    #expect(state([], worked: false).status?.problems == ["Fictional failure"])
    #expect(state([], lines: [own], setup: true).status == nil)
}

@Test func theWatchKnowsWhenThePhoneIsSetNotToRing() {
    let off = WatchState(snapshot: snapshot([], health: .paused), outcome: outcome(), needsSetup: false, showsTitles: true, ringsOnPhone: false, now: at(9))
    #expect(off.status?.ringsOnPhone == false)
    #expect(WidgetContent(state: off, now: at(9), calendar: utc)?.notice == .offOnPhone, "Not a pause: resuming wouldn't help")
    #expect(!off.showsSame(as: WatchState(snapshot: snapshot([], health: .paused), outcome: outcome(), needsSetup: false, showsTitles: true, now: at(9))))
}

/// Saved before the update, or sent by an iPhone that isn't updated yet.
@Test func aStateFromAnOlderVersionStillOpens() throws {
    var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state([meeting("a", at(10))]))) as? [String: Any])
    old["status"] = nil
    let read = try #require(WatchState(transferred: JSONSerialization.data(withJSONObject: old)))
    #expect(read.status == nil && read.snapshot?.meetings.count == 1)
}

/// WatchConnectivity refuses messages over 64 KB.
@Test func aVeryFullWeekStillFitsInAMessage() throws {
    let name = String(repeating: "Fictional ", count: 30)
    let meetings = (0..<100).map { _ in SnapshotMeeting(id: UUID().uuidString + UUID().uuidString, title: name, meetingStart: at(10), alarmDate: at(10),
                                                  alarmVerified: true, isFallbackToStart: false, alarmGroupKey: UUID().uuidString) }
    let lines = (0..<200).map { index in
        AgendaLine(id: UUID().uuidString + "\(index)", title: name, startDate: at(11), decision: .excluded(.markedFree), plannedAlarmDate: nil,
                   isFallbackToStart: false, isVerified: false)
    }
    let sent = state(meetings, lines: lines)
    #expect(try JSONEncoder().encode(sent).count < 60_000)
    #expect(sent.snapshot?.meetings.count == 100, "A meeting that rings is never left out")
}

@Test func joinCoversEligibleMeetingsWithALinkUntilTheyEnd() {
    let s = state([], lines: [
        line("now", at(8, 45), end: at(9, 30)), line("next", at(11), end: nil), line("nolink", at(8, 50), end: at(10), link: nil),
        line("excluded", at(8, 50), end: at(10), decision: .excluded(.allDay)), line("over", at(8), end: at(9)),
    ])
    #expect(s.joinable.map(\.id) == ["now", "next"])
    #expect(s.inProgress(at: at(9)).map(\.id) == ["now"])
    #expect(s.inProgress(at: at(9, 30)).isEmpty)
    #expect(s.inProgress(at: at(11, 59)).map(\.id) == ["next"], "No end given: an hour")
    #expect(s.canJoin("next") && !s.canJoin("nolink"))
}

@Test func linksAndHiddenTitlesStayOnTheIPhone() throws {
    let hidden = SnapshotMeeting(id: "a", title: nil, meetingStart: at(10), alarmDate: at(10), alarmVerified: true, isFallbackToStart: false)
    let sent = try JSONEncoder().encode(state([hidden], lines: [line("a", at(10), end: nil)], titles: false))
    let text = String(decoding: sent, as: UTF8.self)
    #expect(!text.contains("zoom") && !text.contains("5550100123") && !text.contains("Fictional"))
}

@Test func beforeSetupNothingIsSent() {
    let s = state([meeting("a", at(10))], lines: [line("a", at(10), end: nil)], setup: true)
    #expect(s.snapshot == nil && s.joinable.isEmpty)
    #expect(WidgetContent(state: s, now: at(9)) == nil)
}

@Test func theNewestStateWins() {
    let old = state([], now: at(9)), new = state([], now: at(10)), future = state([], now: at(9, day: 25))
    #expect(new.replaces(old, now: at(10)) && !old.replaces(new, now: at(10)) && old.replaces(nil, now: at(9)))
    #expect(new.replaces(future, now: at(10)), "The clock was set back")
}

@Test func onlyVisibleChangesCountAsNew() {
    let a = state([meeting("a", at(10))], now: at(9))
    #expect(a.showsSame(as: state([meeting("a", at(10))], now: at(9, 30))))
    #expect(!a.showsSame(as: state([meeting("a", at(10), state: .off)], now: at(9))))
    #expect(!a.showsSame(as: state([meeting("a", at(10))], worked: false, now: at(9))))
}

@Test func messagesSurviveTheTrip() throws {
    let requests: [WatchRequest] = [.refresh, .setAlarm(id: "a", enabled: false), .pause(until: at(12)), .pause(until: nil), .resume, .join(id: "a"),
                                   .setLeadTime(id: "a", minutes: 10), .setLeadTime(id: "a", minutes: nil), .testAlarm(true), .settings,
                                   .change(.extraLeadMinutes([10, 0])), .change(.calendar(id: "work", rings: false)), .change(.workingHours(nil)),
                                   .change(.calendarLead(id: "work", minutes: nil)), .change(.ringsOnPhone(false))]
    for request in requests {
        #expect(try JSONDecoder().decode(WatchRequest.self, from: JSONEncoder().encode(request)) == request)
    }
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = WatchStateStore(directoryURL: directory), s = state([meeting("a", at(10))], lines: [line("a", at(10), end: nil)])
    #expect(store.read() == nil)
    try store.write(s)
    #expect(store.read() == s)
    try Data("{}".utf8).write(to: directory.appending(path: "watch-state.json"))
    #expect(store.read() == nil)
}

@Test func aSnoozedMeetingStaysUntilItRingsAgain() {
    func m(_ id: String, until: Date?) -> SnapshotMeeting {
        SnapshotMeeting(id: id, title: id, meetingStart: at(12), alarmDate: at(12), alarmVerified: true, isFallbackToStart: false,
                        alarmGroupKey: "g", snoozedUntil: until)
    }
    let s = state([m("a", until: at(12, 9)), m("b", until: at(12, 9)), meeting("next", at(12, 30))], now: at(12, 1))
    func rows(_ now: Date) -> [WidgetContent.Row] { WidgetContent(state: s, now: now, calendar: utc)?.rows ?? [] }
    #expect(rows(at(12, 1)).map(\.id) == ["a", "next"], "Meetings sharing the alarm are one row")
    #expect(rows(at(12, 1)).first?.alarm == .snoozed(at(12, 9)))
    #expect(rows(at(12, 1)).first?.shownTime == at(12, 9))
    #expect(rows(at(12, 9)).map(\.id) == ["next"])
    #expect(WidgetContent.timelineDates(snapshot: s.snapshot, now: at(12, 1), calendar: utc).contains(at(12, 9)))
}
