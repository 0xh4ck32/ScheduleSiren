import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: widget state matrix (docs/widget-design.md §6.1, §7.1, §15.4)

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 18) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func meeting(
    _ id: String, _ start: Date, alarm: Date? = nil, later: [Date] = [], title: String? = "Fictional",
    state: SnapshotAlarmState = .verified, group: String? = nil
) -> SnapshotMeeting {
    SnapshotMeeting(id: id, title: title, meetingStart: start, alarmDate: alarm ?? start, alarmVerified: state == .verified,
                    isFallbackToStart: false, alarmGroupKey: group, laterAlarmDates: later, alarmState: state)
}

private func snapshot(_ meetings: [SnapshotMeeting], gaps: Int = 0, health: SnapshotHealth = .healthy, until: Date? = nil) -> SyncSnapshot {
    SyncSnapshot(version: SyncSnapshot.currentVersion, generatedAt: at(9), meetings: meetings, verifiedAlarmCount: meetings.count,
                 unscheduledCount: gaps, coverageEnd: nil, lastCalendarReadAt: at(9), lastReconciliationAt: at(9),
                 health: health, pausedUntil: until)
}

private func content(_ s: SyncSnapshot, now: Date = at(9, 5)) -> WidgetContent {
    WidgetContent(snapshot: s, now: now, calendar: utc)
}

@Test func widgetListsOnlyTheRestOfToday() {
    let c = content(snapshot([meeting("old", at(8)), meeting("b", at(14)), meeting("a", at(10)), meeting("t", at(10, day: 19))]))
    #expect(c.rows.map(\.id) == ["a", "b"])
    #expect(c.notice == nil)
}

@Test func widgetNoticesFollowPriority() {
    let gap = [meeting("a", at(10), state: .missing)]
    #expect(content(snapshot(gap, gaps: 1, health: .needsAttention)).notice == .needsAttention)
    #expect(content(snapshot([], health: .paused)).notice == .paused(until: nil))
    #expect(content(snapshot([], health: .paused, until: at(11))).notice == .paused(until: at(11)))
    #expect(content(snapshot([], health: .paused, until: at(11)), now: at(11)).notice == nil, "The pause is over")
    #expect(content(snapshot([]), now: at(15)).notice == .stale)
    #expect(content(snapshot([]), now: at(14, 59)).notice == nil)
}

@Test func overlappingMeetingsBecomeOneRow() {
    let c = content(snapshot([meeting("a", at(10), title: "A", group: "g"), meeting("b", at(10, 15), alarm: at(10), title: "B", group: "g")]))
    #expect(c.rows.count == 1)
    #expect(c.rows.first?.title == "A · B")
    #expect(c.rows.first?.start == at(10))
}

@Test func aSingleMeetingKeepsItsFullTitle() {
    let long = "Fictional quarterly planning with everyone involved"
    #expect(content(snapshot([meeting("a", at(10), title: long)])).rows.first?.title == long)
}

@Test func hiddenTitlesUseTheGenericLabel() {
    let c = content(snapshot([meeting("a", at(10), title: nil, group: "g"), meeting("b", at(10), title: nil, group: "g")]))
    #expect(c.rows.first?.title == "Meeting")
}

@Test func alarmTimeMovesToTheNextAlarmAsEarlierOnesPass() {
    let s = snapshot([meeting("a", at(10), alarm: at(9, 50), later: [at(10)])])
    #expect(content(s).rows.first?.alarm == .verified(at(9, 50)))
    #expect(content(s, now: at(9, 55)).rows.first?.alarm == .verified(at(10)))
    let single = snapshot([meeting("a", at(10), alarm: at(9, 50))])
    #expect(content(single, now: at(9, 55)).rows.first?.alarm == .passed, "Never claims an alarm that already rang")
    #expect(content(snapshot([meeting("a", at(10), state: .off)])).rows.first?.alarm == .off)
    #expect(content(snapshot([meeting("a", at(10), state: .missing)])).rows.first?.alarm == .missing)
}

@Test func timelineFlipsAtEveryMomentThatChangesTheWidget() {
    let s = snapshot([meeting("a", at(10), alarm: at(9, 47))], health: .paused, until: at(9, 33))
    let dates = WidgetContent.timelineDates(snapshot: s, now: at(9, 5), calendar: utc)
    #expect(dates.first == at(9, 5))
    for expected in [at(9, 33), at(9, 47), at(10), at(15), at(0, day: 19)] { #expect(dates.contains(expected)) }
    #expect(dates == dates.sorted() && Set(dates).count == dates.count)
    #expect(dates.count <= 100)
    #expect(WidgetContent.timelineDates(snapshot: nil, now: at(9), calendar: utc) == [at(9)])
}

/// The alarm's time is worth showing only when it isn't the start's.
@Test func alarmLeadTellsWhetherTheAlarmNeedsItsOwnTime() {
    func lead(_ m: SnapshotMeeting, now: Date = at(9, 5)) -> Int? { content(snapshot([m]), now: now).rows.first?.alarmLeadMinutes }
    #expect(lead(meeting("a", at(10))) == 0)
    #expect(lead(meeting("a", at(10), alarm: at(9, 55))) == 5)
    #expect(lead(meeting("a", at(10), alarm: at(9, 55), later: [at(10)]), now: at(9, 56)) == 0, "The next alarm counts")
    #expect(lead(meeting("a", at(10), alarm: at(9, 55)), now: at(9, 56)) == nil, "No alarm ahead")
    #expect(lead(meeting("a", at(10), state: .off)) == nil)
    #expect(lead(meeting("a", at(10), state: .missing)) == nil)
}

/// The countdown runs by itself between entries, so entries mark changes only.
@Test func timelineHasNoCountdownSteps() {
    let s = snapshot([meeting("a", at(11), alarm: at(10, 50)), meeting("b", at(14))])
    let dates = WidgetContent.timelineDates(snapshot: s, now: at(9, 5), calendar: utc)
    #expect(dates == [at(9, 5), at(10), at(10, 50), at(11), at(13), at(14), at(15), at(0, day: 19)], "Starts, an hour before them, alarms")
}

@Test func eachMeetingStartMovesTheWidgetToTheNextMeeting() {
    let s = snapshot([meeting("a", at(11)), meeting("b", at(14)), meeting("c", at(14, 30))])
    let next = WidgetContent.timelineDates(snapshot: s, now: at(10, 55), calendar: utc).map { content(s, now: $0).rows.first?.id }
    #expect(next == ["a", "b", "b", "b", "c", nil, nil, nil], "10:55, 11:00, 13:00, 13:30, 14:00, 14:30, stale at 15:00, midnight")
}

// MARK: - Later days, shown when today has nothing left

@Test func laterDaysAreGroupedByDayAndKeptApartFromToday() {
    let c = content(snapshot([
        meeting("c", at(10, day: 21)), meeting("b", at(14, day: 19)), meeting("a", at(9, day: 19)), meeting("today", at(10)),
    ]))
    #expect(c.rows.map(\.id) == ["today"])
    #expect(c.laterDays.map(\.daysAhead) == [1, 3])
    #expect(c.laterDays.map(\.date) == [at(0, day: 19), at(0, day: 21)])
    #expect(c.laterDays.map { $0.rows.map(\.id) } == [["a", "b"], ["c"]])
    #expect(content(snapshot([meeting("today", at(10))])).laterDays.isEmpty)
}

@Test func aLaterDayBecomesTodayAtMidnight() {
    let s = snapshot([meeting("a", at(9, day: 19))])
    #expect(content(s, now: at(23, 59)).rows.isEmpty)
    let after = content(s, now: at(0, day: 19))
    #expect(after.rows.map(\.id) == ["a"])
    #expect(after.laterDays.isEmpty)
}

@Test func laterDaysKeepTheAlarmStateAndSharedRows() {
    let c = content(snapshot([
        meeting("a", at(9, day: 19), title: "A", group: "g"), meeting("b", at(9, day: 19), title: "B", group: "g"),
        meeting("off", at(11, day: 19), state: .off),
    ]))
    #expect(c.laterDays.first?.rows.map(\.title) == ["A · B", "Fictional"])
    #expect(c.laterDays.first?.rows.map(\.alarm) == [.verified(at(9, day: 19)), .off])
}

@Test func aSharedAlarmAcrossMidnightIsARowOnEachDay() {
    let c = content(snapshot([
        meeting("a", at(23, 58), alarm: at(23, 50), title: "A", group: "g"),
        meeting("b", at(0, day: 19), alarm: at(23, 50), title: "B", group: "g"),
    ]))
    #expect(c.rows.map(\.title) == ["A"])
    #expect(c.laterDays.flatMap(\.rows).map(\.title) == ["B"])
}

@Test func tomorrowsAlarmBeforeMidnightFlipsTheWidget() {
    let s = snapshot([meeting("a", at(0, 5, day: 19), alarm: at(23, 55))])
    #expect(WidgetContent.timelineDates(snapshot: s, now: at(22), calendar: utc).contains(at(23, 55)))
    #expect(content(s, now: at(23, 55)).laterDays.first?.rows.first?.alarm == .passed)
}

@Test func oldOrFailedDataNeverClaimsTheComingDaysAreFree() {
    #expect(content(snapshot([])).knowsComingDays)
    #expect(!content(snapshot([]), now: at(15)).knowsComingDays)
    #expect(!content(snapshot([], health: .needsAttention)).knowsComingDays)
    #expect(!content(snapshot([], health: .paused), now: at(15)).knowsComingDays, "The pause notice hides the age notice")
}

@Test func onlyAPauseThatStillRunsReadsAsPaused() throws {
    func alarms(_ until: Date?, now: Date = at(9, 5), isOffOnPhone: Bool = false) -> [WidgetContent.Alarm] {
        let meetings = [("paused", true), ("off", nil)].map {
            SnapshotMeeting(id: $0.0, title: nil, meetingStart: at(12), alarmDate: at(12), alarmVerified: false,
                            isFallbackToStart: false, alarmState: .off, isPaused: $0.1)
        }
        return WidgetContent(snapshot: snapshot(meetings, health: .paused, until: until), now: now, calendar: utc, isOffOnPhone: isOffOnPhone)
            .rows.sorted { $0.id > $1.id }.map(\.alarm)
    }
    #expect(alarms(nil) == [.paused, .off])
    #expect(alarms(at(11)) == [.paused, .off])
    #expect(alarms(at(11), now: at(11)) == [.off, .off], "The pause is over")
    #expect(alarms(nil, isOffOnPhone: true) == [.off, .off])
    // Survives being saved, and data from before the field still reads.
    let meeting = SnapshotMeeting(id: "a", title: nil, meetingStart: at(12), alarmDate: at(12), alarmVerified: false,
                                  isFallbackToStart: false, alarmState: .off, isPaused: true)
    let data = try JSONEncoder().encode(meeting)
    #expect(try JSONDecoder().decode(SnapshotMeeting.self, from: data).isPaused == true)
    let old = try #require(String(data: data, encoding: .utf8)).replacingOccurrences(of: "\"isPaused\"", with: "\"unknown\"")
    #expect(try JSONDecoder().decode(SnapshotMeeting.self, from: Data(old.utf8)).isPaused == nil)
}

/// Regression: a day that starts at 1:00 is only 23 hours before the next
/// one, so tomorrow counted as today.
@Test(arguments: daysWithoutMidnight)
func tomorrowIsOneDayAheadWhenTodayHasNoMidnight(zone: String, year: Int, month: Int, day: Int) {
    let calendar = gregorian(in: zone)
    func noon(_ ahead: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day + ahead, hour: 12))! }
    // Seen from the day itself, and from the day before.
    for from in [0, -1] {
        let c = WidgetContent(snapshot: snapshot([meeting("a", noon(from + 1)), meeting("b", noon(from + 2))]), now: noon(from), calendar: calendar)
        #expect(c.laterDays.map(\.daysAhead) == [1, 2])
    }
}
