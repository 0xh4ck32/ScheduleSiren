import Foundation
import MeetingAlarmCore
import Testing
@testable import MeetingAlarm

// Harness validation (not product logic): proves the iOS unit-test target
// runs under xcodebuild test and can import the app module + core package.
@Test func appTestHarnessIsWired() {
    #expect(Bundle.main.bundleIdentifier != nil)
}

// MARK: - Agenda presentation

private let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!

private func line(
    _ id: String, hours: Double, decision: EligibilityDecision = .eligible,
    planned: Bool = true, verified: Bool = true, off: Bool = false,
    paused: Bool = false, lead: Double = 0, length: Double = 1, snoozedFor: Double? = nil
) -> AgendaLine {
    let start = noon.addingTimeInterval(hours * 3600)
    return AgendaLine(
        id: id, title: id, startDate: start, decision: decision,
        plannedAlarmDate: planned ? start.addingTimeInterval(-lead * 60) : nil, isFallbackToStart: false,
        isVerified: verified, isAlarmOffByUser: off,
        endDate: start.addingTimeInterval(length * 3600), isSilencedByPause: paused,
        snoozedUntil: snoozedFor.map { noon.addingTimeInterval($0 * 60) })
}

/// Regression: the card moved on to the next meeting after Snooze.
@Test func aSnoozedMeetingStaysOnTheCardUntilItRingsAgain() {
    let lines = [line("snoozed", hours: -0.02, snoozedFor: 5), line("started", hours: -0.02), line("next", hours: 1)]
    let agenda = TodayAgenda(lines: lines, now: noon)
    #expect(agenda.next.map(\.id) == ["snoozed"])
    #expect(agenda.rest.map(\.id) == ["started", "next"])
    let until = noon.addingTimeInterval(300)
    #expect(AlarmStatus(line: lines[0], now: noon) == .snoozed(until: until))
    #expect(AlarmStatus(line: lines[0], now: noon).willRing)
    #expect(TodayAgenda(lines: lines, now: until).next.map(\.id) == ["next"])
}

@Test func nextMeetingSkipsExcludedEventsButKeepsThemListed() {
    let agenda = TodayAgenda(lines: [
        line("past", hours: -1),
        line("declined", hours: 1, decision: .excluded(.declinedInvitation), planned: false, verified: false),
        line("standup", hours: 2),
        line("review", hours: 3),
        line("tomorrow", hours: 24),
    ], now: noon)
    #expect(agenda.next.map(\.id) == ["standup"])
    #expect(agenda.rest.map(\.id) == ["declined", "review"])
}

@Test func runningMeetingsAreListedUntilTheyEnd() {
    let lines = [
        line("running", hours: -0.5), line("overnight", hours: -14, length: 20), line("over", hours: -2),
        line("declined", hours: -0.5, decision: .excluded(.declinedInvitation), planned: false, verified: false), line("next", hours: 1),
    ]
    let agenda = TodayAgenda(lines: lines, now: noon)
    #expect(agenda.next.map(\.id) == ["next"], "A running meeting never takes the card")
    #expect(agenda.rest.map(\.id) == ["overnight", "running"])
}

@Test func startingTimesReadTheSameOnEveryDevice() {
    #expect(StartText.text(noon + 600, now: noon) == "Starts in 10 min")
    #expect(StartText.text(noon + 20, now: noon) == "Starts in 20 s")
    #expect(StartText.text(noon - 5, now: noon) == "Starting now")
    #expect(StartText.text(noon - 180, now: noon) == "Started 3 min ago")
}

/// Regression: the card named one of two meetings at noon.
@Test func meetingsThatStartTogetherAreAllNext() {
    let agenda = TodayAgenda(lines: [
        line("Test 2", hours: 1),
        line("later", hours: 1.5),
        line("declined", hours: 1, decision: .excluded(.declinedInvitation), planned: false, verified: false),
        line("off", hours: 1, planned: false, verified: false, off: true),
        line("Test 1", hours: 1),
    ], now: noon)
    #expect(agenda.next.map(\.id) == ["Test 1", "Test 2", "off"])
    #expect(agenda.rest.map(\.id) == ["declined", "later"])
    #expect(TodayAgenda(lines: [], now: noon).next.isEmpty)
}

@Test func alarmStatusNeverClaimsAnAlarmThatIsNotVerified() {
    #expect(AlarmStatus(line: line("a", hours: 1), now: noon) == .verified)
    #expect(AlarmStatus(line: line("b", hours: 1, planned: false, verified: false, off: true), now: noon) == .offByUser)
    #expect(AlarmStatus(line: line("c", hours: 1, verified: false), now: noon) == .planned)
    #expect(AlarmStatus(line: line("d", hours: 1, planned: false, verified: false), now: noon) == .gap)
    #expect(AlarmStatus(line: line("e", hours: -1, planned: false, verified: false), now: noon) == .alreadyStarted)
}

@Test func pauseAndStartedMeetingsHaveTheirOwnStatus() {
    let paused = line("a", hours: 1, planned: false, verified: false, off: true, paused: true)
    #expect(AlarmStatus(line: paused, now: noon) == .paused)
    // An alarm that was verified before the meeting began can't ring later.
    #expect(AlarmStatus(line: line("b", hours: -0.5), now: noon) == .alreadyStarted)
}

@Test func rowsSayWhenTheAlarmRings() {
    func text(_ line: AgendaLine) -> String? { line.ringText(AlarmStatus(line: line, now: noon)) }
    #expect(text(line("a", hours: 2)) == nil, "The bell and the meeting time already say it")
    let early = line("b", hours: 2, lead: 10)
    #expect(text(early) == early.plannedAlarmDate!.formatted(.dateTime.hour().minute()))
    #expect(text(line("c", hours: 2, verified: false)) == "Not confirmed yet", "Only a verified alarm gets a time")
    let dayBefore = line("d", hours: 13, lead: 120)
    #expect(text(dayBefore) == dayBefore.plannedAlarmDate!.formatted(.dateTime.weekday().hour().minute()))
}

@Test func upcomingGroupsByDayAndNamesEmptyOnes() {
    let agenda = UpcomingAgenda(
        lines: [line("c", hours: 24), line("b", hours: 2), line("a", hours: 1), line("d", hours: 96)], now: noon)
    #expect(agenda.days.count == 7)
    #expect(agenda.days[0].lines.map(\.id) == ["a", "b"])
    #expect(agenda.days.prefix(2).map { $0.title(now: noon) } == ["Today", "Tomorrow"])
    let shape = agenda.entries.map { entry in
        switch entry {
        case .day(let day): day.lines.count
        case .empty(let dates): -dates.count
        }
    }
    #expect(shape == [2, 1, -2, 1, -2])
    let gap = [agenda.days[2].date, agenda.days[3].date]
    #expect(agenda.emptyText(gap) == "No meetings " + gap.map { $0.formatted(.dateTime.weekday(.wide)) }.joined(separator: " or "))
    #expect(agenda.entryID(for: gap[1]) == gap[0], "Both empty days lead to their shared row")
    #expect(agenda.summary == "4 meetings will ring in the next 7 days")
}

@Test func upcomingDropsEndedMeetingsAndListsOngoingOnesUnderToday() {
    let agenda = UpcomingAgenda(
        lines: [line("ended", hours: -3), line("overnight", hours: -14, length: 20)], now: noon)
    #expect(agenda.days[0].lines.map(\.id) == ["overnight"])
    #expect(agenda.ringingCount(agenda.days[0]) == 0)
}

@Test func upcomingCountsMissingAlarmsButNotSkippedEvents() {
    let agenda = UpcomingAgenda(lines: [
        line("gap", hours: 1, planned: false, verified: false),
        line("skipped", hours: 2, decision: .excluded(.allDay), planned: false, verified: false),
        line("off", hours: 3, planned: false, verified: false, off: true),
    ], now: noon)
    #expect(agenda.missingCount == 1)
    #expect(agenda.ringingCount(agenda.days[0]) == 0)
}

@MainActor @Test func countdownPartsSplitNumbersFromUnits() {
    func text(_ s: TimeInterval) -> String {
        NextMeetingCard.parts(s).map { "\($0.value) \($0.unit)" }.joined(separator: " ")
    }
    #expect(text(2 * 3600 + 28 * 60) == "2 h 28 min")
    #expect(text(30 * 60 + 5) == "30 min")
    #expect(text(45) == "45 s")
    #expect(text(-5) == "")
}

/// Regression: one row leaving the screen dropped its whole day, so the week
/// strip's highlight flickered and vanished while scrolling.
@MainActor @Test func theTopDayLastsUntilItsLastRowIsBehindTheStrip() {
    let monday = noon, tuesday = noon.addingTimeInterval(86400)
    let top = TopDay()
    top.stripBottom = 200
    func scroll(by offset: CGFloat) {
        top.moved("a", of: monday, bottom: 300 - offset)
        top.moved("b", of: monday, bottom: 350 - offset)
        top.moved("c", of: tuesday, bottom: 450 - offset)
    }
    scroll(by: 0)
    #expect(top.date == monday)
    scroll(by: 120)
    #expect(top.date == monday, "b is still below the strip")
    scroll(by: 160)
    #expect(top.date == tuesday, "Monday is behind the strip, not off screen")
    scroll(by: 400)
    #expect(top.date == tuesday, "Never blank")
    scroll(by: 0)
    #expect(top.date == monday, "Scrolling back up")
    top.removed("a")
    top.removed("b")
    #expect(top.date == tuesday, "A refresh removed Monday's meetings")
}
