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
        ringsOnPhone: Bool = true, problems: [String] = [], pause: PauseOverview? = nil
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
        let skipped = [("skipped", 7200.0, ExclusionReason.declinedInvitation), ("holiday", 3 * 86400, .allDay), ("free", 3600, .markedFree)].map { id, offset, reason in
            AgendaLine(id: id, title: title ?? "Meeting", startDate: now.addingTimeInterval(offset), decision: .excluded(reason), plannedAlarmDate: nil,
                       isFallbackToStart: false, isVerified: false, endDate: now.addingTimeInterval(offset + 3600))
        }
        let outcome = ReconciliationOutcome(
            lines: lines + skipped, unscheduledOccurrenceIDs: [], lastCalendarReadAt: checked, lastReconciliationAt: confirmed ? checked : nil,
            verifiedAlarmCount: meetings.count, unscheduledCount: 0, coverageEnd: nil, health: health, failures: problems)
        return WatchState(
            snapshot: snapshot, outcome: outcome, needsSetup: needsSetup, showsTitles: title != nil, ringsOnPhone: ringsOnPhone,
            pause: pause, now: now)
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
        let current = state(problems: ["Fictional problem"])
        try await show(current)
        for page in [WatchPage.upcoming, .status, .settings] {
            model.path = [page]
            try await Task.sleep(for: .milliseconds(700))
        }
        model.path = []
    }

    /// The iPhone's settings with something on every page.
    private func settings() -> WatchSettings {
        var phone = WatchSettings()
        phone.leadMinutes = 7 // no preset, so it must stay listed
        phone.extraLeadMinutes = [5]
        phone.sounds = [.init(id: "a", name: "Chime"), .init(id: "b", name: "Bells")]
        phone.soundID = "a"
        phone.volumes = [.init(id: "low", name: "Low"), .init(id: "high", name: "High")]
        phone.volumeID = "low"
        phone.snoozeChoices = [1, 5]
        phone.usesAllCalendars = false
        phone.calendars = [
            .init(id: "1", name: "Work", account: "iCloud", rings: true, leadMinutes: nil),
            .init(id: "2", name: "Home", account: "iCloud", rings: false, leadMinutes: 10),
            .init(id: "3", name: "Team", account: "Google", rings: false, leadMinutes: nil),
        ]
        phone.workingHours = WorkingHours(startMinute: 540, endMinute: 1020, weekdays: [2, 3, 4])
        phone.keywords = ["Lunch", "Focus"]
        phone.includesDeclined = true
        phone.includesAllDay = true
        phone.allDayMinute = 540
        return phone
    }

    /// Every page behind Settings, as the iPhone answers and while a change waits.
    @Test func theSettingsPagesAreDrawn() async throws {
        let current = state()
        try await show(current)
        var phone = settings()
        for step in 0..<3 {
            answer(WatchReply(result: .done, state: current, settings: phone))
            #expect(await model.loadSettings())
            for page in [WatchPage.settings, .calendars, .calendarTimes, .keywords, .alarmHours] {
                model.path = [page]
                try await Task.sleep(for: .milliseconds(700))
                #expect(model.path == [page])
            }
            #expect(model.settings == phone, "Opening a page changes nothing (step \(step))")
            // Then nothing chosen at all, which each page must explain.
            phone.calendars = phone.calendars.map { .init(id: $0.id, name: $0.name, account: $0.account, rings: false, leadMinutes: nil) }
            phone.workingHours = step == 0 ? WorkingHours(startMinute: 540, endMinute: 1020, weekdays: []) : nil
            phone.volumes = []
            phone.keywords = []
            phone.extraLeadMinutes = []
            phone.usesAllCalendars = step == 1
            // Off, then from an iPhone app that doesn't have them.
            phone.includesDeclined = step == 0 ? false : nil
            phone.includesAllDay = step == 0 ? false : nil
            phone.allDayMinute = step == 0 ? 540 : nil
        }
        model.path = []
    }

    /// The pages change settings through these bindings.
    @Test func aSettingsBindingAsksTheIPhone() async throws {
        let current = state(), phone = settings()
        answer(WatchReply(result: .done, state: current, settings: phone))
        #expect(await model.loadSettings())
        var asked: [WatchRequest] = []
        var changed = phone
        changed.workingHours = nil
        answer(WatchReply(result: .done, state: current, settings: changed)) { asked.append($0) }
        let hours = model.setting(\.workingHours) { .workingHours($0) }
        #expect(hours.wrappedValue == phone.workingHours)
        hours.wrappedValue = nil
        for _ in 0..<40 where asked.isEmpty || model.isChangingSettings { try await Task.sleep(for: .milliseconds(50)) }
        #expect(asked == [.change(.workingHours(nil))])
        #expect(hours.wrappedValue == nil && model.settings == changed)
    }

    @Test func alarmHoursAreSummedUp() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.firstWeekday = 1
        func text(_ days: Set<Int>) -> String {
            WorkingHoursPage.summary(WorkingHours(startMinute: 540, endMinute: 1020, weekdays: days), calendar: calendar)
        }
        #expect(WorkingHoursPage.summary(nil) == "Any time")
        #expect(text([]).hasPrefix("No days, "))
        #expect(text(Set(1...7)).hasPrefix("Every day, "))
        #expect(text([2, 3, 4, 5, 6]).hasPrefix("Mon–Fri, "))
        #expect(text([2, 4]).hasPrefix("Mon, Wed, "))
    }

    /// A shared pause lists every device, and warns about one that may ring.
    @Test func aSharedPauseListsTheDevices() async throws {
        let now = Date()
        let change = SharedPause(isPaused: true, until: nil, changedAt: now - 600, source: .iPhone)
        func device(_ kind: DeviceKind, _ confirmed: SharedPause?, watch: Bool = false) -> SharedDevice {
            SharedDevice(id: UUID(), kind: kind, hasWatch: watch, confirmed: confirmed, alarmsUntil: now + 86400, seenAt: now - 60)
        }
        var sharing = PauseSharingState()
        _ = sharing.receive(change, now: now)
        sharing.update(others: [device(.mac, change), device(.iPad, nil)])
        let overview = PauseOverview(state: sharing, own: device(.iPhone, change, watch: true), now: now)
        #expect(overview.devices.map(\.label) == ["iPhone, paused", "Apple Watch, paused", "iPad, may still ring", "Mac, paused"])
        model.path = []
        try await show(state(health: .paused, states: [.off], pause: overview))
        #expect(NoticeRow(notice: .paused(until: nil), ringingWarning: overview.ringingWarning).detail.contains("iPad"))
        #expect(ImageRenderer(content: DeviceRows(overview: overview).frame(width: 180)).cgImage != nil)
        try await show(state())
    }

    /// A change that waits for the iPhone says so on every screen.
    @Test func aWaitingChangeIsDrawn() async throws {
        let current = state(states: [.verified, .verified, .verified])
        try await show(current)
        model.send = { _ in
            try await Task.sleep(for: .milliseconds(900))
            return WatchReply(result: .done, state: current)
        }
        for path in [[], [WatchPage.meeting("0")]] {
            model.path = path
            try await Task.sleep(for: .milliseconds(500))
            async let first: Void = model.setAlarm(false, for: "0")
            async let second: Void = model.setAlarm(false, for: "1")
            async let pause: Void = model.pause(until: nil)
            try await Task.sleep(for: .milliseconds(400))
            #expect(model.pendingAlarms == ["0": false, "1": false] && model.isChangingPause)
            _ = await (first, second, pause)
            #expect(model.pendingAlarms.isEmpty && !model.isChangingPause)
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

    @Test func alarmTimesAndChecksGoToTheIPhone() async throws {
        let current = state()
        while model.isRefreshing { try await Task.sleep(for: .milliseconds(50)) }
        var asked: [WatchRequest] = []
        answer(WatchReply(result: .done, state: current)) { asked.append($0) }
        await model.setLeadTime(5, for: "0")
        await model.check()
        #expect(asked == [.setLeadTime(id: "0", minutes: 5), .refresh])
        #expect(model.pendingTimes.isEmpty && !model.isRefreshing)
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
        for id in ["0", "started", "skipped", "holiday", "free", "gone"] {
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
