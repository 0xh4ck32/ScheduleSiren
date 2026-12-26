import Foundation
import Testing
@testable import MeetingAlarmCore

private let now = fixtureDate(2026, 12, 18, 10)
private let day: TimeInterval = 86400
private func code(_ title: String, _ start: Date) -> String { MeetingCode.code(title: title, start: start) }

private func line(_ title: String, _ start: Date) -> AgendaLine {
    AgendaLine(
        id: "\(title)\(start)", title: title, startDate: start, decision: .eligible, plannedAlarmDate: nil, isFallbackToStart: false,
        isVerified: false)
}

/// What counts as a change.
struct CalendarChangeRuleTests {
    private let review = line("Review", now + 3600)

    @Test func theFirstCheckAndTheSameAgainAnnounceNothing() {
        var state = PauseSharingState()
        let first = state.update(calendarOf: [review], now: now), second = state.update(calendarOf: [review], now: now + 60)
        #expect(first == nil && second == nil && !state.hasUnsentSwitches)
    }

    @Test func newMovedAndDeletedMeetingsAreAnnounced() throws {
        var state = PauseSharingState()
        _ = state.update(calendarOf: [review], now: now)
        let planning = line("Planning", now + 7200)
        let addedChange = state.update(calendarOf: [review, planning], now: now + 1)
        let added = try #require(addedChange)
        #expect(added.new == [code("Planning", now + 7200)] && added.gone.isEmpty && state.hasUnsentSwitches)
        #expect(state.newCalendarChange == nil, "Its own change means nothing to it")
        let movedChange = state.update(calendarOf: [review, line("Planning", now + 9000)], now: now + 2)
        let moved = try #require(movedChange)
        #expect(moved.new == [code("Planning", now + 9000)] && moved.gone == [code("Planning", now + 7200)])
        let deletedChange = state.update(calendarOf: [review], now: now + 3)
        let deleted = try #require(deletedChange)
        #expect(deleted.new.isEmpty && deleted.gone == [code("Planning", now + 9000)])
    }

    /// A day passed: one meeting began and another came into view.
    @Test func timeAloneChangesNothing() {
        var state = PauseSharingState()
        _ = state.update(calendarOf: [review], now: now)
        let later = state.update(calendarOf: [line("Next week", now + 7.5 * day)], now: now + day)
        #expect(later == nil)
        // But one that was added within the days both checks saw counts.
        let added = state.update(calendarOf: [line("Next week", now + 7.5 * day), line("Soon", now + 3 * day)], now: now + day)
        #expect(added?.new == [code("Soon", now + 3 * day)])
    }

    @Test func theLatestWinsInAnyOrderAndGoesAfterADay() {
        let old = CalendarChange(changedAt: now, new: ["a"], gone: []), new = CalendarChange(changedAt: now + 5, new: ["b"], gone: [])
        let a = MeetingSwitches(calendarChange: old), b = MeetingSwitches(calendarChange: new)
        for (mine, theirs) in [(a, b), (b, a)] {
            var merged = mine
            merged.merge(theirs, now: now + 6)
            #expect(merged.calendarChange == new)
        }
        #expect(b.addsTo(a) && b.addsTo(MeetingSwitches()) && !b.addsTo(b))
        // iCloud corrected the time of the same change.
        var corrected = b
        corrected.merge(b.received(at: now + 1), now: now + 6)
        #expect(corrected.calendarChange?.changedAt == now + 1)
        corrected.merge(MeetingSwitches(), now: now + 2 * day)
        #expect(corrected == MeetingSwitches())
    }

    /// Build 37 has no such field.
    @Test func olderDataStillDecodes() throws {
        let old = try JSONDecoder().decode(MeetingSwitches.self, from: Data(#"{"byCode":{}}"#.utf8))
        #expect(old.calendarChange == nil)
        #expect(!String(decoding: try JSONEncoder().encode(PauseSharingState()), as: UTF8.self).contains("alendar"))
        let new = MeetingSwitches(calendarChange: CalendarChange(changedAt: now, new: ["a"], gone: ["b"]))
        #expect(try JSONDecoder().decode(MeetingSwitches.self, from: JSONEncoder().encode(new)) == new)
    }
}

/// Real coordinators, each with a calendar of its own, sharing through an
/// iCloud in memory.
@MainActor
private final class CalendarDevice {
    let link: FakePauseCloud.Connection
    let calendar = FakeCalendar()
    let time = TestClock(now)
    var sharing: PauseSharing!
    var saved: Data?, isOn = true, checks = 0, asked = 0, history: [String] = [], outcome: ReconciliationOutcome?
    /// What the calendar account does when asked, by how often it was.
    var account: (Int) -> Void = { _ in }
    private var core: ReconciliationCoordinator!

    init(_ cloud: FakePauseCloud, _ kind: DeviceKind, _ titles: [String] = ["Review"], looks: [Duration] = Array(repeating: .milliseconds(5), count: 4)) {
        link = .init(cloud)
        set(titles)
        core = ReconciliationCoordinator(
            calendar: calendar, alarms: FakeAlarms(), permissions: FakePermissions(), ownership: FakeOwnershipStore(),
            overrides: FakeOverrideStore(), snapshots: FakeSnapshotWriter(), refresh: FakeRefreshScheduler(),
            clock: { [time] in time.now }, report: { _ in })
        var app = PauseSharing.App(
            kind: kind, isOn: { self.isOn }, setOn: { self.isOn = $0 }, load: { self.saved }, save: { self.saved = $0 },
            apply: { _ in }, check: { await self.check() })
        app.refreshCalendars = { self.asked += 1; self.account(self.asked) }
        app.log = { self.history.append($0.text) }
        sharing = PauseSharing(cloud: link, app: app, looks: looks, clock: { self.time.now })
    }

    func set(_ titles: [String]) {
        calendar.occurrences = titles.map {
            MeetingOccurrence(id: $0, title: $0, startDate: now + 3600, endDate: now + 5400, isAllDay: false)
        }
    }

    func check() async {
        checks += 1
        let result = await core.reconcile(config: .default)
        outcome = result
        sharing.read(result.lines)
        await sharing.sync()
    }

    /// A push arrived.
    func wake() async {
        await sharing.sync()
        await sharing.looked()
    }

    var titles: [String] { (outcome?.lines ?? []).map(\.title).sorted() }
}

@MainActor
struct CalendarChangeSharingTests {
    let cloud = FakePauseCloud()

    private func pair(looks: [Duration] = Array(repeating: .milliseconds(5), count: 4)) async -> (CalendarDevice, CalendarDevice) {
        let phone = CalendarDevice(cloud, .iPhone), pad = CalendarDevice(cloud, .iPad, looks: looks)
        await phone.check()
        await pad.check()
        #expect(cloud.switches == MeetingSwitches())
        return (phone, pad)
    }

    @Test func aNewMeetingShowsUpOnTheOtherDevice() async throws {
        let (phone, pad) = await pair()
        phone.set(["Review", "Planning"])
        await phone.check()
        // The calendar account is slower than the push.
        pad.account = { if $0 == 3 { pad.set(["Review", "Planning"]) } }
        let checks = pad.checks
        await pad.wake()
        #expect(pad.titles == ["Planning", "Review"] && pad.checks == checks + 3)
        #expect(pad.outcome?.verifiedAlarmCount == phone.outcome?.verifiedAlarmCount)
        // Nothing left to do on either side, and no echo.
        let saves = cloud.saves
        await phone.wake()
        await pad.wake()
        #expect(cloud.saves == saves && pad.checks == checks + 3 && phone.asked == 0)
        let id = try #require(cloud.switches.calendarChange).id.uuidString.prefix(8)
        let name = "sharing \(id) (calendar, 1 new, 0 gone): "
        #expect(phone.history == [name + "made here", name + "saved in iCloud"])
        #expect(pad.history.count == 2 && pad.history.last == name + "in this calendar too")
    }

    @Test func aDeletedMeetingGoesOnTheOtherDevice() async {
        let (phone, pad) = await pair()
        phone.set([])
        await phone.check()
        pad.account = { _ in pad.set([]) }
        await pad.wake()
        #expect(pad.titles.isEmpty)
    }

    /// The iPad's calendars never get it, for example a work account.
    @Test func itStopsLooking() async {
        let (phone, pad) = await pair()
        phone.set(["Review", "Planning"])
        await phone.check()
        let checks = pad.checks
        await pad.wake()
        await pad.wake()
        #expect(pad.checks == checks + 5 && pad.history.last?.hasSuffix("not in this calendar yet") == true)
    }

    @Test func aCalendarThatHasItAlreadyIsNotReadAgain() async {
        let (phone, pad) = await pair()
        for device in [phone, pad] { device.set(["Review", "Planning"]) }
        await phone.check()
        // Its own check comes first, so both announce it.
        pad.link.problem = .unavailable
        await pad.check()
        pad.link.problem = nil
        let checks = (phone.checks, pad.checks)
        await pad.wake()
        await phone.wake()
        #expect((phone.checks, pad.checks) == checks)
    }

    @Test func anOldChangeIsLookedForOnce() async {
        let (phone, pad) = await pair()
        phone.set(["Review", "Planning"])
        await phone.check()
        pad.time.now += 1200
        await pad.wake()
        #expect(pad.asked == 1)
    }

    /// Stop and Snooze must not wait while a device looks for a meeting.
    @Test func lookingDoesNotHoldUpOtherChanges() async {
        let (phone, pad) = await pair(looks: [.seconds(60)])
        phone.set(["Review", "Planning"])
        await phone.check()
        await pad.sharing.sync()
        phone.sharing.change(isPaused: true, until: nil)
        await phone.sharing.sync()
        await pad.sharing.sync()
        #expect(pad.sharing.state.current?.isPaused == true)
        // Found by an ordinary check meanwhile.
        pad.set(["Review", "Planning"])
        await pad.check()
        #expect(pad.titles.count == 2)
    }

    @Test func nothingIsSharedWhileSharingIsOff() async {
        let (phone, pad) = await pair()
        phone.isOn = false
        phone.set(["Review", "Planning"])
        await phone.check()
        await pad.wake()
        #expect(cloud.switches.calendarChange == nil && pad.asked == 0)
    }
}
