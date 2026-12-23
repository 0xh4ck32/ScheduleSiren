import Foundation
import Testing
@testable import MeetingAlarmCore

final class HistoryTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
    private let launch = HistoryEvent.launched(build: "21", backgroundRefresh: "on")

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func texts(_ history: History) -> [String] {
        history.lines.map { String($0.drop { $0 != " " }.dropFirst()) }
    }

    @Test func eachLineHasATimeAndSaysWhatHappened() throws {
        let history = History(directoryURL: directory)
        history.add(.check(.background, succeeded: true), at: Date(timeIntervalSince1970: 1_798_000_000))
        history.add(.check(.watch, succeeded: false))
        #expect(texts(history) == ["check (by iOS in the background)", "check (watch) failed"])
        let time = try #require(history.lines.first?.split(separator: " ").first)
        #expect(try Date(String(time), strategy: .iso8601) == Date(timeIntervalSince1970: 1_798_000_000))
    }

    @Test func itSurvivesALaunchAndKeepsOnlyTheNewestLines() {
        History(directoryURL: directory, limit: 2).add(launch)
        History(directoryURL: directory, limit: 2).add(.leftScreen)
        let history = History(directoryURL: directory, limit: 2)
        history.add(.backgroundCheckCutShort)
        #expect(texts(history) == ["left the screen", "background check cut short by iOS"])
    }

    @Test func aSwipeReportedOnlyAtTheNextLaunchIsRecorded() {
        let history = History(directoryURL: directory)
        [launch, .leftScreen, launch, .swipedAwayBeforeLaunch].forEach { history.add($0) }
        #expect(texts(history).last == "swiped away before this launch")
    }

    @Test func aSwipeTheAppSawItselfIsRecordedOnce() {
        let history = History(directoryURL: directory)
        [launch, .leftScreen, .swipedAway, launch, .swipedAwayBeforeLaunch].forEach { history.add($0) }
        #expect(texts(history).filter { $0.contains("swiped") } == ["swiped away"])
    }

    @Test func anOlderSwipeDoesNotHideANewOne() {
        let history = History(directoryURL: directory)
        [launch, .swipedAway, launch, .leftScreen, launch, .swipedAwayBeforeLaunch].forEach { history.add($0) }
        #expect(texts(history).filter { $0.contains("swiped") } == ["swiped away", "swiped away before this launch"])
    }

    /// Regression: on a real phone iOS reported the earlier swipe after the app
    /// was on screen, and the log gave it the time of the launch.
    @Test(arguments: [
        (["old"], ["new"], 0.5, HistoryEvent.swipedAwayBeforeLaunch),
        (["new"], ["new"], 0.5, .swipedAway),
        (["new"], ["new"], 600, .swipedAway),
        (["old"], [], 0.5, .swipedAwayBeforeLaunch),
        (["old"], [], 600, .swipedAway)
    ] as [([String], [String], TimeInterval, HistoryEvent)])
    func aSwipeBelongsToTheRunWhoseScreenItClosed(closed: [String], opened: [String], sinceLaunch: TimeInterval, expected: HistoryEvent) {
        #expect(HistoryEvent.swipe(closed: Set(closed), openedInThisRun: Set(opened), sinceLaunch: sinceLaunch) == expected)
    }
}
