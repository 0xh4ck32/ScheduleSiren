import Foundation
import Testing
@testable import MeetingAlarmCore

private let start = fixtureDate(2026, 12, 18, 10)

private func record(_ alarmAt: Date = start, codes: [String: String]? = ["1": "A"]) -> OwnershipRecord {
    OwnershipRecord(alarmID: "x", occurrenceIDs: codes?.keys.sorted() ?? ["1"], alarmDate: alarmAt, memberCodes: codes)
}

/// What an answer from another device means for one alarm.
struct AnswerEffectTests {
    private func answer(at date: Date, for alarmDate: Date = start, until: Date? = nil) -> AlarmAnswer {
        AlarmAnswer(alarmDate: alarmDate, answeredAt: date, snoozedUntil: until)
    }

    @Test func stopAndSnooze() {
        #expect(["A": answer(at: start + 5)].effect(on: record(), now: start + 8) == .stop)
        #expect(["A": answer(at: start + 5, until: start + 305)].effect(on: record(), now: start + 8) == .snooze(until: start + 305))
        #expect(["A": answer(at: start + 5, until: start + 305)].effect(on: record(), now: start + 306) == nil, "It rings again now")
    }

    @Test func onlyTheSameMeetingAndOnlyAlarmsThatWereDue() {
        #expect(["B": answer(at: start + 5)].effect(on: record(), now: start + 8) == nil)
        // The early alarm was stopped; the one at the start still rings.
        #expect(["A": answer(at: start - 590, for: start - 600)].effect(on: record(), now: start) == nil)
        // Another lead time here, but it rang when the person tapped Stop there.
        #expect(["A": answer(at: start + 60, for: start - 600)].effect(on: record(), now: start + 62) == .stop)
        // iCloud's clock is behind the devices'.
        #expect(["A": answer(at: start + 5).received(at: start - 3)].effect(on: record(), now: start + 8) == .stop)
        #expect(["A": answer(at: start + 5)].effect(on: record(codes: nil), now: start + 8) == nil, "Set by an older version")
    }

    @Test func aSharedAlarmNeedsAnAnswerForEachMeeting() {
        let both = record(codes: ["1": "A", "2": "B"])
        let stop = answer(at: start + 5), snooze = answer(at: start + 6, until: start + 300)
        #expect(["A": stop].effect(on: both, now: start + 8) == nil)
        #expect(["A": stop, "B": stop].effect(on: both, now: start + 8) == .stop)
        #expect(["A": stop, "B": snooze].effect(on: both, now: start + 8) == .snooze(until: start + 300))
    }
}

struct AnswerRecordTests {
    @Test func olderVersionsAndNewerOnesReadEachOther() throws {
        let old = try JSONDecoder().decode(MeetingSwitches.self, from: Data(#"{"byCode":{}}"#.utf8))
        #expect(old.answers.isEmpty && old == MeetingSwitches())
        let oldRecord = try JSONDecoder().decode(
            OwnershipRecord.self, from: Data(#"{"alarmID":"x","occurrenceIDs":["1"],"alarmDate":0}"#.utf8))
        #expect(oldRecord.memberCodes == nil)
        #expect(try JSONDecoder().decode(OwnershipRecord.self, from: JSONEncoder().encode(record())) == record())
    }

    /// An older version leaves out who answered.
    @Test func anAnswerWithoutADeviceIsStillRead() throws {
        let old = #"{"id":"6F599BD5-3F7D-455A-BE9B-859B088AB8D2","alarmDate":0,"answeredAt":1}"#
        let answer = try JSONDecoder().decode(AlarmAnswer.self, from: Data(old.utf8))
        #expect(answer.source == nil)
        #expect(SharedChange(answer, .received(madeAt: answer.answeredAt, from: answer.source, afterPush: false)).text.contains("received from another device, made at "))
        let new = AlarmAnswer(alarmDate: start, answeredAt: start, source: .mac)
        #expect(try JSONDecoder().decode(AlarmAnswer.self, from: JSONEncoder().encode(new)).received(at: start - 1).source == .mac)
    }

    @Test func mergingKeepsTheLatestAnswerAndForgetsOldOnes() {
        let first = AlarmAnswer(alarmDate: start, answeredAt: start + 1), second = AlarmAnswer(alarmDate: start, answeredAt: start + 2)
        let a = MeetingSwitches(answers: ["A": first]), b = MeetingSwitches(answers: ["A": second])
        for (mine, theirs) in [(a, b), (b, a)] {
            var merged = mine
            merged.merge(theirs, now: start + 3)
            #expect(merged.answers == ["A": second])
        }
        #expect(b.addsTo(a) && !a.addsTo(a))
        var late = a
        late.merge(MeetingSwitches(), now: start + 2 * 86400)
        #expect(late == MeetingSwitches())
    }
}

/// Real coordinators whose alarms ring, sharing through an iCloud in memory.
@MainActor
private final class RingingDevice {
    let link: FakePauseCloud.Connection
    let calendar = FakeCalendar(), alarms = FakeAlarms(), overrides = FakeOverrideStore(), ownership = FakeOwnershipStore()
    let time = TestClock(start - 60)
    var sharing: PauseSharing!
    var saved: Data?, isOn = true, canFollow = true, outcome: ReconciliationOutcome?, history: [String] = []
    /// What the history says last about an answer from elsewhere.
    var response: String? { history.last { $0.contains("(alarm ") }?.components(separatedBy: "): ").last }
    private var core: ReconciliationCoordinator!

    init(_ cloud: FakePauseCloud, _ kind: DeviceKind, titles: [String] = ["Review"]) {
        link = .init(cloud)
        calendar.occurrences = titles.map {
            MeetingOccurrence(id: "\(kind.rawValue)-\($0)", title: $0, startDate: start, endDate: start + 1800, isAllDay: false)
        }
        core = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: FakePermissions(), ownership: ownership, overrides: overrides,
            snapshots: FakeSnapshotWriter(), refresh: FakeRefreshScheduler(), clock: { [time] in time.now }, report: { _ in })
        var app = PauseSharing.App(
            kind: kind, isOn: { self.isOn }, setOn: { self.isOn = $0 }, load: { self.saved }, save: { self.saved = $0 },
            apply: { _ in }, check: { await self.check() })
        app.follow = { self.canFollow ? try? await self.core.follow($0, config: .default) : nil }
        app.log = { self.history.append($0.text) }
        sharing = PauseSharing(cloud: link, app: app, clock: { self.time.now })
    }

    func check() async {
        outcome = await core.reconcile(config: .default)
        await sharing.sync()
    }

    func ring(at date: Date = start + 2) {
        time.now = date
        alarms.activeIDs = Set(ownership.records.map(\.alarmID))
        alarms.snoozedUntil = [:]
    }

    /// Stop, as iOS reports it: the alarm is gone, then the button's action
    /// runs. `twice`: the app noticed by itself before that.
    func stop(twice: Bool = false) async {
        let id = ownership.records[0].alarmID
        alarms.loseAlarm(id)
        if twice { _ = await core.alarmsDisappeared([id], selfCancelled: []) }
        if let answered = await core.answeredAlarm(id) { sharing.answered(answered) }
        _ = await core.alarmsDisappeared([id], selfCancelled: [])
        await check()
    }

    func snooze(until: Date) async {
        let id = ownership.records[0].alarmID
        alarms.snoozedUntil = [id: until]
        if let answered = await core.answeredAlarm(id) { sharing.answered(answered, snoozedUntil: until) }
        await sharing.sync()
    }

    func disappear() async { _ = await core.alarmsDisappeared([ownership.records[0].alarmID], selfCancelled: []); await check() }
}

final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor
struct SharedAnswerTests {
    let cloud = FakePauseCloud()

    private func pair(_ titles: [String] = ["Review"], _ padTitles: [String]? = nil) async -> (RingingDevice, RingingDevice) {
        let phone = RingingDevice(cloud, .iPhone, titles: titles), pad = RingingDevice(cloud, .iPad, titles: padTitles ?? titles)
        await phone.check()
        await pad.check()
        return (phone, pad)
    }

    @Test(arguments: [false, true]) func stopSilencesTheOtherDevice(twice: Bool) async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        await phone.stop(twice: twice)
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().isEmpty && pad.ownership.records.isEmpty)
        #expect(pad.outcome?.verifiedAlarmCount == 0, "It doesn't come back at the next check")
        // Nothing left to do at the next contact, on either side.
        let saves = cloud.saves, stops = pad.alarms.cancelled.count
        await phone.sharing.sync()
        await pad.sharing.sync()
        #expect(cloud.saves == saves && pad.alarms.cancelled.count == stops)
        let id = try #require(cloud.switches.answers.values.first).id.uuidString.prefix(8)
        #expect(phone.history == ["sharing \(id) (alarm stopped): made here", "sharing \(id) (alarm stopped): saved in iCloud"])
        let made = History.time(phone.time.now)
        #expect(pad.history == [
            "sharing \(id) (alarm stopped): received from iPhone, made at \(made), asked by itself",
            "sharing \(id) (alarm stopped): silenced here"])
    }

    @Test func anAlarmStillToComeRings() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        await phone.stop()
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().count == 1)
        #expect(pad.response == "its alarm isn't ringing here")
    }

    @Test func snoozeAndThenStop() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        await phone.snooze(until: start + 302)
        await pad.sharing.sync()
        #expect(pad.alarms.snoozedUntil.values.map(\.self) == [start + 302])
        #expect(phone.alarms.snoozes == 0, "Its own answer means nothing to it")
        #expect(pad.response == "snoozed here")
        #expect(pad.history.allSatisfy { $0.contains("(alarm snoozed until \(History.time(start + 302)))") })
        // The other device ends the snooze for both.
        pad.time.now = start + 60
        await pad.stop()
        phone.time.now = start + 62
        await phone.sharing.sync()
        #expect(try phone.alarms.registeredAlarms().isEmpty)
    }

    /// The other device rings again at the same time although its own Snooze
    /// is shorter, by means of a new alarm.
    @Test func aSnoozeOfAnotherLengthReplacesTheAlarm() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring(at: start)
        pad.alarms.replacesOnSnooze = true
        let old = pad.ownership.records[0].alarmID
        await phone.snooze(until: start + 902)
        await pad.sharing.sync()
        let new = try #require(pad.ownership.records.first)
        #expect(pad.ownership.records.count == 1 && new.alarmID != old && new.memberCodes != nil)
        #expect(try Set(pad.alarms.registeredAlarms().keys) == [new.alarmID])
        #expect(pad.alarms.snoozedUntil == [new.alarmID: start + 902])
        #expect(pad.outcome?.lines.first?.snoozedUntil == start + 902)
    }

    @Test func aFailedSnoozeLeavesTheAlarmRinging() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        pad.alarms.snoozeFails = true
        await phone.snooze(until: start + 302)
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().count == 1 && pad.ownership.records.count == 1)
        #expect(pad.response == "failed, rings on")
    }

    @Test func anotherMeetingInTheSameAlarmKeepsItRinging() async throws {
        let (phone, pad) = await pair(["Review"], ["Review", "Planning"])
        phone.ring()
        pad.ring()
        await phone.stop()
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().count == 1)
        #expect(pad.response == "rings on, for another meeting or another time")
    }

    @Test func theHistorySaysThatADeviceHasNoAlarmForTheMeeting() async throws {
        let (phone, pad) = await pair(["Review"], ["Planning"])
        phone.ring()
        pad.ring()
        await phone.stop()
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().count == 1)
        #expect(pad.response == "no alarm for this meeting here")
    }

    @Test func theHistorySaysWhetherAPushBroughtIt() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        await phone.stop()
        await pad.sharing.sync(afterPush: true)
        #expect(pad.history.first?.hasSuffix(", after a push") == true)
        // Only the contact that the push asked for.
        pad.ring()
        await pad.check()
        phone.sharing.change(isPaused: true, until: nil)
        await phone.sharing.sync()
        pad.history = []
        await pad.sharing.sync()
        #expect(pad.history.first?.contains("(pause): received from iPhone, made at ") == true)
        #expect(pad.history.first?.hasSuffix(", asked by itself") == true)
    }

    /// Asked again at each contact, but written once.
    @Test func anAnswerThatCantBeAppliedYetIsInTheHistoryOnce() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        pad.canFollow = false
        await phone.stop()
        await pad.sharing.sync()
        await pad.sharing.sync()
        #expect(pad.history.filter { $0.hasSuffix(": couldn't be applied, tries again") }.count == 1)
        pad.canFollow = true
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().isEmpty && pad.response == "silenced here")
    }

    /// Titles stay on the device, and nothing tells which device or meeting
    /// it was beyond the kind of device (PR-05).
    @Test func theHistoryNamesNoMeetingAndNoDevice() async throws {
        let (phone, pad) = await pair(["Dentist"])
        phone.ring()
        pad.ring()
        await phone.stop()
        await pad.sharing.sync()
        let secrets = ["Dentist", MeetingCode.code(title: "Dentist", start: start), phone.sharing.state.deviceID.uuidString.prefix(8).description]
        for line in phone.history + pad.history { #expect(!secrets.contains { line.contains($0) }, "\(line)") }
    }

    /// Nobody tapped anything, so the others have to go on.
    @Test func anAlarmThatEndsByItselfIsNotShared() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        await phone.disappear()
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().count == 1 && cloud.switches.answers.isEmpty)
    }

    @Test func nothingIsSharedWhileSharingIsOff() async throws {
        let (phone, pad) = await pair()
        phone.isOn = false
        phone.ring()
        pad.ring()
        await phone.stop()
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().count == 1 && cloud.switches.answers.isEmpty)
    }

    @Test func offlineAnswersFollowLater() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        phone.link.problem = .unavailable
        await phone.stop()
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().count == 1)
        phone.link.problem = nil
        await phone.sharing.sync()
        await pad.sharing.sync()
        #expect(try pad.alarms.registeredAlarms().isEmpty)
    }

    /// The other device saves its pause between this one's fetch and save.
    @Test func aConflictLosesNoAnswer() async throws {
        let (phone, pad) = await pair()
        phone.ring()
        pad.ring()
        let code = MeetingCode.code(title: "Other", start: start)
        let other = AlarmAnswer(alarmDate: start, answeredAt: start + 1)
        phone.link.beforeSavingSwitches = { [cloud] in cloud.switches = MeetingSwitches(answers: [code: other]) }
        await phone.stop()
        #expect(cloud.switches.answers.count == 2)
        phone.link.beforeSave = { [cloud] in
            cloud.pause = SharedPause(isPaused: false, until: nil, changedAt: start - 90, source: .mac)
            cloud.switches = MeetingSwitches(answers: ["Z": other])
        }
        phone.sharing.change(isPaused: true, until: nil)
        await phone.sharing.sync()
        #expect(cloud.switches.answers.count == 3)
    }
}
