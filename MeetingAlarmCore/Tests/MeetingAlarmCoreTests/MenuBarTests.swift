import Foundation
import Testing
@testable import MeetingAlarmCore

private let noon = fixtureDate(2026, 12, 18, 12)
private let zoom = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil)

private func line(
    _ id: String, _ minutes: Double, length: Double = 30, _ decision: EligibilityDecision = .eligible,
    link: MeetingLink? = zoom, snoozed: Double? = nil
) -> AgendaLine {
    let begin = noon + minutes * 60
    return AgendaLine(
        id: id, title: "Fictional \(id)", startDate: begin, decision: decision, plannedAlarmDate: nil,
        isFallbackToStart: false, isVerified: false, joinLink: link, endDate: begin + length * 60,
        snoozedUntil: snoozed.map { noon + $0 * 60 })
}

@Suite struct MenuBarTests {
    @Test func showsWhatTheUserChose() {
        let lines = [line("Standup", 12)]
        #expect(MenuBarText.text(for: lines, style: .title, now: noon) == "Fictional Standup · 12 min")
        #expect(MenuBarText.text(for: lines, style: .time, now: noon) == "12 min")
        #expect(MenuBarText.text(for: lines, style: .icon, now: noon) == nil)
    }

    @Test func roundsUpSoItNeverSaysZero() {
        #expect(MenuBarText.countdown(to: noon + 1, now: noon) == "1 min")
        #expect(MenuBarText.countdown(to: noon + 61, now: noon) == "2 min")
        #expect(MenuBarText.countdown(to: noon + 3600, now: noon) == "1 h")
        #expect(MenuBarText.countdown(to: noon + 3 * 3600 + 5 * 60, now: noon) == "3 h 5 min")
    }

    @Test func onlyTodaysMeetingsThatCanRing() {
        #expect(MenuBarText.text(for: [line("tomorrow", 20 * 60)], style: .title, now: noon) == nil)
        #expect(MenuBarText.text(for: [line("lunch", 5, .excluded(.markedFree))], style: .title, now: noon) == nil)
        #expect(MenuBarText.text(for: [line("started", -5), line("next", 60)], style: .time, now: noon) == "1 h")
    }

    @Test func aSnoozedMeetingCountsDownToItsNextRing() {
        #expect(MenuBarText.text(for: [line("Sync", -2, snoozed: 3), line("next", 60)], style: .title, now: noon)
            == "Fictional Sync · 3 min")
    }

    @Test func longTitlesAreShortened() {
        let text = MenuBarText.text(for: [line("Quarterly planning with everybody", 5)], style: .title, now: noon)
        #expect(text == "Fictional Quarterly pla… · 5 min")
    }

    @Test func severalAtOnceAreCounted() {
        let text = MenuBarText.text(for: [line("A", 5), line("B", 5)], style: .title, now: noon)
        #expect(text == "Fictional A +1 · 5 min")
    }
}

@Suite struct JoinNextTests {
    private func next(_ lines: AgendaLine...) -> String? { JoinNext.choice(from: lines, now: noon)?.id }

    @Test func picksTheMeetingNearestToNow() {
        #expect(next(line("running", -5), line("later", 55)) == "running")
        #expect(next(line("ending", -28), line("starting", 1)) == "starting")
        #expect(next(line("only", 180)) == "only")
    }

    @Test func skipsMeetingsThatCannotBeJoined() {
        #expect(next(line("over", -40), line("no link", 1, link: nil), line("declined", 2, .excluded(.declinedInvitation)),
                     line("ok", 30)) == "ok")
        #expect(next(line("tomorrow", 20 * 60)) == nil)
    }
}
