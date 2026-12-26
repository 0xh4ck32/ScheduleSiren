import Foundation
import MeetingAlarmCore
import SwiftUI
import Testing
@testable import MeetingAlarmWatch

/// Runs inside the Watch app: each state is handed to the model as if the
/// iPhone had sent it, and the app's own screens draw it. Meetings are
/// fictional, and no iPhone answers.
@Suite(.serialized) @MainActor
struct MeetingAlarmWatchTests {
    private let model = WatchModel.shared
    private struct NoPhone: Error {}

    init() { model.send = { _ in throw NoPhone() } }

    private func state(
        health: SnapshotHealth = .healthy, states: [SnapshotAlarmState] = [.verified], pausedUntil: Date? = nil,
        confirmed: Bool = true, needsSetup: Bool = false, title: String? = "Fictional Review", lead: Double = 0, age: TimeInterval = 0,
        ringsOnPhone: Bool = true, testAlarmAt: Date? = nil, problems: [String] = []
    ) -> WatchState {
        let now = Date()
        let meetings = states.enumerated().map { index, alarm in
            let start = now.addingTimeInterval(Double(index + 1) * 60)
            return SnapshotMeeting(
                id: "\(index)", title: title, meetingStart: start, alarmDate: start.addingTimeInterval(-lead * 60),
                alarmVerified: alarm == .verified, isFallbackToStart: false, alarmState: alarm)
        }
        let checked = now.addingTimeInterval(-age)
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: checked, meetings: meetings, verifiedAlarmCount: meetings.count,
            unscheduledCount: 0, coverageEnd: nil, lastCalendarReadAt: checked, lastReconciliationAt: checked, health: health,
            pausedUntil: pausedUntil)
        let link = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil)
        let lines = [("0", 60.0), ("started", -600)].map { id, offset in
            AgendaLine(id: id, title: title ?? "Meeting", startDate: now.addingTimeInterval(offset), decision: .eligible, plannedAlarmDate: nil,
                       isFallbackToStart: false, isVerified: false, joinLink: link, endDate: now.addingTimeInterval(3600))
        }
        let skipped = [("skipped", 7200.0, ExclusionReason.declinedInvitation), ("holiday", 3 * 86400, .allDay)].map { id, offset, reason in
            AgendaLine(id: id, title: title ?? "Meeting", startDate: now.addingTimeInterval(offset), decision: .excluded(reason), plannedAlarmDate: nil,
                       isFallbackToStart: false, isVerified: false, endDate: now.addingTimeInterval(offset + 3600))
        }
        let outcome = ReconciliationOutcome(
            lines: lines + skipped, unscheduledOccurrenceIDs: [], lastCalendarReadAt: checked, lastReconciliationAt: confirmed ? checked : nil,
            verifiedAlarmCount: meetings.count, unscheduledCount: 0, coverageEnd: nil, health: health, failures: problems)
        return WatchState(
            snapshot: snapshot, outcome: outcome, needsSetup: needsSetup, showsTitles: title != nil, ringsOnPhone: ringsOnPhone,
            testAlarmAt: testAlarmAt, now: now)
    }

    private func show(_ state: WatchState) async throws {
        model.receive(state)
        #expect(model.state == state)
        try await Task.sleep(for: .milliseconds(250)) // the app draws it
    }

    @Test func everyStateIsDrawn() async throws {
        model.path = []
        try await show(state(needsSetup: true))
        try await show(state(states: [.verified, .off, .missing], lead: 0.5))
        try await show(state(states: [], title: nil))
        try await show(state(health: .paused, states: [.off]))
        try await show(state(health: .paused, states: [.off], pausedUntil: Date().addingTimeInterval(3600)))
        try await show(state(health: .needsAttention, states: [.missing]))
        try await show(state(confirmed: false, age: 7 * 3600))
        try await show(state(ringsOnPhone: false))
    }

    @Test func theOtherPagesAreDrawn() async throws {
        let current = state(testAlarmAt: Date() + 100, problems: ["Fictional problem"])
        try await show(current)
        for page in [WatchPage.upcoming, .status, .settings] {
            model.path = [page]
            try await Task.sleep(for: .milliseconds(700))
        }
        model.path = []
    }

    private func answer(_ reply: WatchReply, asked: @escaping (WatchRequest) -> Void = { _ in }) {
        model.send = { asked($0); return reply }
    }

    @Test func aSettingIsChangedOnTheIPhone() async throws {
        var phone = WatchSettings()
        phone.keywords = ["Lunch"]
        let current = state()
        answer(WatchReply(result: .done, state: current, settings: phone))
        #expect(await model.loadSettings())
        #expect(model.settings == phone)
        var asked: [WatchRequest] = []
        phone.leadMinutes = 10
        answer(WatchReply(result: .done, state: current, settings: phone)) { [model] request in
            asked.append(request)
            #expect(model.settings?.leadMinutes == 10, "Shown in advance")
            #expect(model.isChangingSettings, "but as waiting")
        }
        await model.changeSetting(.leadMinutes(10))
        #expect(asked == [.change(.leadMinutes(10))])
        #expect(model.settings == phone && !model.isChangingSettings && model.problem == nil)
        model.send = { _ in throw NoPhone() }
        await model.changeSetting(.showsTitles(false))
        #expect(model.settings == phone, "Without an answer nothing looks changed")
        #expect(model.problem != nil)
        #expect(await model.loadSettings() == false)
        model.problem = nil
    }

    @Test func alarmTimesChecksAndTheTestAlarmGoToTheIPhone() async throws {
        let current = state()
        while model.isRefreshing { try await Task.sleep(for: .milliseconds(50)) }
        var asked: [WatchRequest] = []
        answer(WatchReply(result: .done, state: current)) { asked.append($0) }
        await model.setLeadTime(5, for: "0")
        await model.check()
        await model.setTestAlarm(true)
        #expect(asked == [.setLeadTime(id: "0", minutes: 5), .refresh, .testAlarm(true)])
        #expect(model.pendingTimes.isEmpty && !model.isRefreshing && !model.isChangingTest)
    }

    @Test func shortcutsAnswerForTheIPhone() async throws {
        #expect(WatchShortcuts.appShortcuts.count == 4)
        var asked: [WatchRequest] = []
        answer(WatchReply(result: .done, state: state())) { asked.append($0) }
        _ = try await SyncAlarmsIntent().perform()
        _ = try await NextMeetingIntent().perform()
        _ = try await PauseAlarmsIntent().perform()
        _ = try await ResumeAlarmsIntent().perform()
        #expect(asked == [.refresh, .refresh, .pause(until: nil), .resume])
        answer(WatchReply(result: .failed, state: state()))
        await #expect(throws: ShortcutError.failed) { _ = try await ResumeAlarmsIntent().perform() }
        model.send = { _ in throw NoPhone() }
        await #expect(throws: ShortcutError.noAnswer) { _ = try await SyncAlarmsIntent().perform() }
        answer(WatchReply(result: .failed, state: state(needsSetup: true)))
        await #expect(throws: ShortcutError.setupNeeded) { _ = try await SyncAlarmsIntent().perform() }
    }

    @Test func aMeetingOpensWithItsAlarmAndJoin() async throws {
        for id in ["0", "started", "skipped", "holiday", "gone"] {
            model.path = []
            try await show(state())
            model.path = [.meeting(id)]
            try await Task.sleep(for: .milliseconds(700))
        }
        try await show(state(health: .paused, states: [.off]))
        model.path = []
    }

    @Test func aMeetingShowsItsPlacePeopleAndNotes() async throws {
        let now = Date()
        let line = AgendaLine(
            id: "0", title: "Fictional Review", startDate: now + 60, decision: .eligible, plannedAlarmDate: nil, isFallbackToStart: false,
            isVerified: false, endDate: now + 3660,
            info: EventInfo(
                place: EventPlace(location: "Example Office\n200 Example Street, Springfield, IL 62701"),
                people: [.init(name: "Alex Example", isOrganizer: true), .init(name: "Sam Sample", reply: .tentative, isYou: true)],
                notes: "Bring the sketches."))
        let details = try #require(WatchDetails(line: line, showsTitles: true))
        let current = state()
        var asked: [WatchRequest] = []
        model.send = { request in
            asked.append(request)
            return WatchReply(result: .done, state: current, details: details)
        }
        model.path = []
        try await show(current)
        model.path = [.meeting("0")]
        try await Task.sleep(for: .milliseconds(700))
        #expect(asked.contains(.details(id: "0")))
        #expect(await model.details("0") == details)
        model.path = []
    }

    @Test func thePauseDatePickerAndTheStorePictureAreDrawn() async throws {
        #expect(ImageRenderer(content: PauseUntilDateView { _ in }.frame(width: 180, height: 200)).cgImage != nil)
        model.path = []
        let store = ShowcaseState.make()
        try await show(store)
        try await show(state())
    }

    /// Updates can arrive out of order.
    @Test func anOlderStateNeverReplacesANewerOne() async throws {
        let old = state(states: [.off])
        try await Task.sleep(for: .milliseconds(20))
        try await show(state())
        let newest = model.state
        model.receive(old)
        #expect(model.state == newest)
    }

    /// Nothing may look changed when the iPhone didn't confirm it.
    @Test func withoutAnIPhoneAChangeIsReportedAsNotMade() async throws {
        try await show(state())
        for change in [{ await model.setAlarm(false, for: "0") }, { await model.pause(until: nil) }, { await model.resume() }] {
            model.problem = nil
            await change()
            #expect(model.problem != nil)
            #expect(model.pendingAlarms.isEmpty && !model.isChangingPause)
        }
        model.problem = nil
        #expect(await model.join("0") == nil)
        while model.isRefreshing { try await Task.sleep(for: .milliseconds(50)) } // the app's own, at launch
        await model.refresh()
        #expect(!model.isRefreshing && model.problem == nil, "Refreshing says nothing: the data's age is on screen")
    }

    /// A change counts once the iPhone has answered, and shows its answer.
    @Test func theIPhonesAnswerIsShown() async throws {
        try await show(state())
        var asked: [WatchRequest] = []
        let off = state(states: [.off])
        model.send = { asked.append($0); return WatchReply(result: .done, state: off) }
        await model.setAlarm(false, for: "0")
        #expect(model.state == off && model.problem == nil)
        model.send = { asked.append($0); return WatchReply(result: .failed, state: off) }
        await model.pause(until: nil)
        #expect(model.problem?.contains("Something went wrong") == true)
        model.send = { asked.append($0); return WatchReply(result: .openedOnPhone, state: off) }
        #expect(await model.join("0") == .openedOnPhone)
        #expect(asked == [.setAlarm(id: "0", enabled: false), .pause(until: nil), .join(id: "0")])
        model.problem = nil
    }

    @Test func aPauseNeverPromisesSilenceWhileADeviceMayRing() {
        #expect(NoticeRow(notice: .paused(until: nil)).detail == "No meeting will ring until you resume.")
        #expect(NoticeRow(notice: .paused(until: nil), ringingWarning: "iPad may still ring.").detail == "iPad may still ring.")
    }

    @Test func theAgeOfTheDataIsSaid() {
        let now = Date()
        func age(_ seconds: TimeInterval) -> String? {
            WidgetContent(state: state(age: seconds), now: now)?.age(at: now)
        }
        #expect(age(300)?.contains("5") == true)
        #expect(age(-30) == age(0), "Never in the future")
    }
}
