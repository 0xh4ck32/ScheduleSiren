import Foundation
import Testing
@testable import MeetingAlarmCore

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
private let code = MeetingCode.code(title: "Review", start: start)

private func line(_ id: String, _ title: String = "Review", isOff: Bool = false, pause: Bool = false) -> AgendaLine {
    AgendaLine(
        id: id, title: title, startDate: start, decision: .eligible, plannedAlarmDate: nil, isFallbackToStart: false,
        isVerified: false, isAlarmOffByUser: isOff || pause, isSilencedByPause: pause)
}

struct MeetingSwitchTests {
    /// Published devices rely on it: a change would separate them.
    @Test func theCodeIsTheSameOnEveryDeviceAndStaysThatWay() {
        #expect(code == MeetingCode.code(title: " Review\n", start: start.addingTimeInterval(0.2)))
        #expect(MeetingCode.code(title: "Caf\u{e9}", start: start) == MeetingCode.code(title: "Cafe\u{301}", start: start))
        #expect(code != MeetingCode.code(title: "Review", start: start + 60) && code != MeetingCode.code(title: "Reviews", start: start))
        #expect(code.count == 12)
    }

    @Test func mergingGivesTheSameInAnyOrderAndTheLatestWins() {
        let old = MeetingSwitch(isOn: false, changedAt: start), new = MeetingSwitch(isOn: true, changedAt: start + 5)
        let other = MeetingSwitch(isOn: false, changedAt: start + 1)
        let a = MeetingSwitches(["x": old, "y": other]), b = MeetingSwitches(["x": new])
        var ab = a, ba = b
        ab.merge(b, now: start)
        ba.merge(a, now: start)
        #expect(ab == ba && ab.byCode == ["x": new, "y": other])
        #expect(ab.addsTo(b) && !ab.addsTo(ab))
        ab.merge(MeetingSwitches(), now: start + MeetingSwitches.keeps + 2)
        #expect(ab.byCode == ["x": new], "choices about past meetings go")
    }

    @Test func meetingsThatLookTheSameGoSilentElsewhereOnlyTogether() {
        let one = line("1"), two = line("2")
        #expect([one, two].sharedChoice(for: one, isOn: false) == nil)
        #expect([one, line("2", pause: true)].sharedChoice(for: one, isOn: false) == nil)
        #expect([one, line("2", isOff: true)].sharedChoice(for: one, isOn: false)?.isOn == false)
        #expect([one, line("2", "Other")].sharedChoice(for: one, isOn: false)?.code == code)
        #expect([one, two].sharedChoice(for: one, isOn: true)?.isOn == true)
    }

    /// Saved by build 26, which had asked iCloud only about pauses.
    @Test func olderStateDecodesAndPreparesAgain() throws {
        var state = PauseSharingState()
        state.prepared()
        #expect(state.isPrepared)
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        saved["preparedVersion"] = nil
        saved["isPrepared"] = true
        let old = try JSONDecoder().decode(PauseSharingState.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(!old.isPrepared && old.switches == MeetingSwitches() && !old.hasUnsentSwitches && old.deviceID == state.deviceID)
    }
}

/// Two real coordinators that share through an iCloud held in memory.
@MainActor
private final class SwitchDevice {
    let link: FakePauseCloud.Connection
    let calendar = FakeCalendar(), alarms = FakeAlarms(), overrides = FakeOverrideStore()
    var sharing: PauseSharing!
    var isOn = true
    var saved: Data?
    var outcome: ReconciliationOutcome?
    var now = start - 3600
    var checks = 0
    var history: [String] = []
    var config = ReconciliationConfiguration.default
    private var core: ReconciliationCoordinator!

    init(_ cloud: FakePauseCloud, _ kind: DeviceKind, id: String, titles: [String] = ["Review"]) {
        link = .init(cloud)
        calendar.occurrences = titles.enumerated().map { index, title in
            MeetingOccurrence(id: "\(id)\(index)", title: title, startDate: start, endDate: start + 1800, isAllDay: false)
        }
        core = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: FakePermissions(), ownership: FakeOwnershipStore(), overrides: overrides,
            snapshots: FakeSnapshotWriter(), refresh: FakeRefreshScheduler(), clock: { start - 3600 }, report: { _ in })
        var app = PauseSharing.App(
            kind: kind, isOn: { self.isOn }, setOn: { self.isOn = $0 }, load: { self.saved }, save: { self.saved = $0 },
            apply: { _ in }, check: { await self.check() })
        app.log = { self.history.append($0.text) }
        sharing = PauseSharing(cloud: link, app: app, clock: { self.now })
    }

    func check() async {
        checks += 1
        let pause = sharing.state.current
        config.sharedSwitches = sharing.pendingSwitches
        let result = await core.reconcile(config: config)
        outcome = result
        sharing.applied(result.appliedSwitches, alarms: result.verifiedAlarmCount)
        sharing.checked(with: pause, alarms: result.verifiedAlarmCount)
        await sharing.sync()
    }

    func turn(_ index: Int = 0, on isOn: Bool) async throws {
        let line = outcome!.lines[index]
        sharing.turned(line, on: isOn, among: outcome!.lines)
        try await core.setOverride(isOn ? nil : .disabled, for: line.id)
        now += 1
        await check()
    }

    func setLead(_ minutes: Int) async throws { try await core.setOverride(.leadTime(LeadTime(minutes: minutes)), for: outcome!.lines[0].id) }

    /// Which meetings will ring.
    var rings: [Bool] { outcome!.lines.map(\.isVerified) }
}

@MainActor
struct SharedSwitchTests {
    let cloud = FakePauseCloud()
    private let phone: SwitchDevice, pad: SwitchDevice

    init() async {
        phone = SwitchDevice(cloud, .iPhone, id: "phone")
        pad = SwitchDevice(cloud, .iPad, id: "pad")
        await phone.check()
        await pad.check()
    }

    @Test func aMeetingTurnedOffAndOnFollowsOnTheOtherDevice() async throws {
        #expect(phone.rings == [true] && pad.rings == [true])
        try await pad.turn(on: false)
        await phone.sharing.sync()
        #expect(phone.rings == [false] && phone.outcome!.lines[0].isAlarmOffByUser)
        try await phone.turn(on: true)
        await pad.sharing.sync()
        #expect(phone.rings == [true] && pad.rings == [true])
        // Nothing left to do: no saves and no checks at the next contact.
        let saves = cloud.saves, checks = pad.checks
        await phone.sharing.sync()
        await pad.sharing.sync()
        #expect(cloud.saves == saves && pad.checks == checks && !pad.sharing.state.hasUnsentSwitches)
    }

    @Test func aPausedDeviceTakesTheChoiceOverToo() async throws {
        phone.config.paused = true
        try await pad.turn(on: false)
        await phone.sharing.sync()
        phone.config.paused = false
        await phone.check()
        #expect(phone.rings == [false])
    }

    @Test func aChoiceWaitsForItsMeeting() async throws {
        let meeting = phone.calendar.occurrences
        phone.calendar.occurrences = []
        await phone.check()
        try await pad.turn(on: false)
        await phone.sharing.sync()
        #expect(phone.sharing.pendingSwitches.count == 1)
        phone.calendar.occurrences = meeting
        await phone.check()
        #expect(phone.rings == [false] && phone.sharing.pendingSwitches.isEmpty)
    }

    @Test func choicesMadeOffAndAtTheSameTimeAllCount() async throws {
        let one = SwitchDevice(cloud, .iPhone, id: "a", titles: ["A", "B"]), two = SwitchDevice(cloud, .iPad, id: "b", titles: ["A", "B"])
        await one.check()
        await two.check()
        one.link.problem = .unavailable
        try await one.turn(0, on: false)
        #expect(one.rings == [false, true] && one.sharing.state.hasUnsentSwitches)
        one.link.problem = nil
        // The other device saves between this one's fetch and save.
        let between = MeetingSwitch(isOn: false, changedAt: one.now)
        one.link.beforeSavingSwitches = { [cloud] in cloud.switches = MeetingSwitches([MeetingCode.code(title: "B", start: start): between]) }
        await one.sharing.sync()
        await two.sharing.sync()
        #expect(one.rings == [false, false] && two.rings == [false, false])
        #expect(!one.sharing.state.hasUnsentSwitches)
    }

    @Test func turnedOnElsewhereKeepsThisDevicesOwnTime() async throws {
        try await phone.setLead(5)
        try await pad.turn(on: true)
        await phone.sharing.sync()
        #expect(phone.outcome!.lines[0].leadOverride?.minutes == 5)
    }

    @Test func aStoppedAlarmStaysStopped() async throws {
        try phone.overrides.saveDismissal(DismissalRecord(occurrenceID: "phone0", dismissedAt: start, kind: .stopped))
        try await pad.turn(on: false)
        await phone.sharing.sync()
        try await pad.turn(on: true)
        await phone.sharing.sync()
        #expect(phone.rings == [false] && pad.rings == [true])
    }

    @Test func nothingIsSharedWhileSharingIsOff() async throws {
        phone.sharing.turn(on: false)
        await phone.sharing.sync()
        try await phone.turn(on: false)
        await pad.sharing.sync()
        #expect(cloud.switches == MeetingSwitches() && pad.rings == [true])
        try await pad.turn(on: false)
        #expect(phone.sharing.pendingSwitches.isEmpty)
        // On again: it takes over what the others share.
        phone.sharing.turn(on: true)
        try await pad.turn(on: true)
        await phone.sharing.sync()
        #expect(phone.rings == [true])
    }

    /// One ID leads from the first device to the last, and no line names the
    /// meeting or its code (PR-05).
    @Test func theHistoriesOfTwoDevicesTellWhatHappened() async throws {
        try await pad.turn(on: false)
        await phone.sharing.sync()
        let made = try #require(cloud.switches.byCode[code])
        let id = "sharing \(made.id.uuidString.prefix(8)) (one meeting off): "
        #expect(pad.history == [id + "made here", id + "applied, 0 alarms set", id + "saved in iCloud"])
        #expect(phone.history == [id + "received from another device, made at \(History.time(made.changedAt)), asked by itself", id + "applied, 0 alarms set"])
        await phone.sharing.sync()
        #expect(phone.history.count == 2, "nothing new, nothing written")
        phone.link.problem = .unavailable
        await phone.sharing.sync()
        await phone.sharing.sync()
        phone.link.problem = nil
        phone.calendar.occurrences = []
        try await pad.turn(on: true)
        await phone.sharing.sync()
        #expect(phone.history.dropFirst(2).map { $0.components(separatedBy: ": ").last } == [
            "no contact with iCloud (unavailable)", "contact with iCloud again",
            "received from another device, made at \(History.time(try #require(cloud.switches.byCode[code]).changedAt)), asked by itself", "no such meeting here yet"])
        #expect((phone.history + pad.history).allSatisfy { !$0.contains(code) && !$0.contains("Review") })
        pad.history = []
        pad.sharing.change(isPaused: true, until: nil)
        await pad.check()
        phone.history = []
        await phone.sharing.sync()
        #expect(pad.history.map { $0.components(separatedBy: ": ").last } == ["made here", "applied, 1 alarms set", "saved in iCloud"])
        #expect(phone.history.count == 2 && phone.history.allSatisfy { $0.contains("(pause)") })
    }

    /// A clock that is ahead must not win for hours.
    @Test func aWrongClockDoesNotWinForLong() async throws {
        cloud.now = start - 3600
        pad.now = start + 86400
        try await pad.turn(on: false)
        cloud.now += 10
        phone.now = cloud.now
        await phone.sharing.sync()
        #expect(phone.rings == [false])
        try await phone.turn(on: true)
        await pad.sharing.sync()
        #expect(pad.rings == [true])
    }
}
