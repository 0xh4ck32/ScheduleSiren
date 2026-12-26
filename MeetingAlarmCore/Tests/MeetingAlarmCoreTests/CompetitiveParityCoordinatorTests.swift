import Foundation
import Testing
@testable import MeetingAlarmCore

// Coordinator scenarios for snooze, several alarms per meeting, capacity,
// timed pause, preview and the v4 snapshot. Fakes live in CoordinatorTests.

private func m(_ minutes: Int) -> LeadTime { try! LeadTime(minutes: minutes) }
private let start = fixtureDate(2026, 12, 18, 14)

private final class Clock: @unchecked Sendable {
    var now = start.addingTimeInterval(-7200)
}

private struct Rig {
    let clock = Clock()
    let calendar = FakeCalendar()
    let alarms = FakeAlarms()
    let permissions = FakePermissions()
    let ownership = FakeOwnershipStore()
    let overrides = FakeOverrideStore()
    let snapshots = FakeSnapshotWriter()
    let refresh = FakeRefreshScheduler()
    let coordinator: ReconciliationCoordinator

    init(_ occurrences: [MeetingOccurrence]) {
        calendar.occurrences = occurrences
        coordinator = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: permissions, ownership: ownership,
            overrides: overrides, snapshots: snapshots, refresh: refresh, clock: { [clock] in clock.now })
    }

    func run(_ leads: [LeadTime] = [.atStart], paused: Bool = false, until: Date? = nil) async -> ReconciliationOutcome {
        await coordinator.reconcile(config: config(leads, paused: paused, until: until))
    }

    func config(_ leads: [LeadTime] = [.atStart], paused: Bool = false, until: Date? = nil) -> ReconciliationConfiguration {
        ReconciliationConfiguration(leads: LeadPolicy(defaults: leads), paused: paused, pausedUntil: until)
    }

    var alarmDates: [Date] { ownership.records.map(\.alarmDate).sorted() }
    func id(at date: Date) -> String { ownership.records.first { $0.alarmDate == date }!.alarmID }
}

private func meeting(_ id: String = "a", at date: Date = start) -> MeetingOccurrence {
    timedOccurrence(id: id, title: "Fictional \(id)", start: date, end: date.addingTimeInterval(1800))
}

private let early = start.addingTimeInterval(-600)

// MARK: Snooze

@Test func snoozedAlarmSurvivesReconcileAfterTheMeetingStarted() async {
    let rig = Rig([meeting()])
    _ = await rig.run()
    let id = rig.id(at: start)
    rig.alarms.activeIDs = [id]
    rig.clock.now = start.addingTimeInterval(120)
    rig.calendar.occurrences = [] // even when the meeting left the read window

    let outcome = await rig.run()

    #expect(rig.alarms.cancelled.isEmpty, "Reconciling must not silence a snoozed alarm")
    #expect(rig.alarms.scheduleCount == 1)
    #expect(rig.ownership.records.map(\.alarmID) == [id])
    #expect(outcome.failures.isEmpty)
}

@Test func aSnoozedMeetingStaysOnWidgetsAfterItStarts() async throws {
    let rig = Rig([meeting("a"), meeting("b"), meeting("next", at: start.addingTimeInterval(1800))])
    _ = await rig.run()
    let id = rig.id(at: start), until = start.addingTimeInterval(540)
    rig.alarms.activeIDs = [id]
    rig.clock.now = start
    _ = await rig.run()
    #expect(rig.snapshots.written.last?.meetings.map(\.id) == ["next"], "Ringing, not snoozed")

    rig.alarms.snoozedUntil = [id: until]
    let outcome = await rig.run()
    #expect(outcome.lines.filter { $0.snoozedUntil == until }.map(\.id).sorted() == ["a", "b"], "The app shows the same")
    let listed = try #require(rig.snapshots.written.last?.meetings)
    #expect(listed.map(\.id).sorted() == ["a", "b", "next"])
    #expect(listed.filter { $0.id != "next" }.allSatisfy { $0.snoozedUntil == until && $0.alarmGroupKey == id })
    #expect(listed.first { $0.id == "next" }?.snoozedUntil == nil)

    rig.alarms.snoozedUntil = [id: start]
    _ = await rig.run()
    #expect(rig.snapshots.written.last?.meetings.map(\.id) == ["next"], "The snooze is over")
}

@Test func snoozingAnEarlyAlarmDoesNotAddASecondOne() async {
    let rig = Rig([meeting()])
    _ = await rig.run([m(10)])
    rig.alarms.activeIDs = [rig.id(at: early)]
    rig.clock.now = start.addingTimeInterval(-8 * 60)

    let outcome = await rig.run([m(10)])

    #expect(rig.alarms.scheduleCount == 1, "No duplicate at the meeting start")
    #expect(rig.alarms.cancelled.isEmpty)
    #expect(outcome.lines.first?.isAlarmActive == true)
    #expect(outcome.health == .healthy)
}

@Test func snoozingKeepsTheMeetingsLaterAlarm() async {
    let rig = Rig([meeting()])
    _ = await rig.run([m(10), m(0)])
    rig.alarms.activeIDs = [rig.id(at: early)]
    rig.clock.now = start.addingTimeInterval(-8 * 60)
    _ = await rig.run([m(10), m(0)])
    #expect(rig.alarms.scheduleCount == 2)
    #expect(rig.alarms.cancelled.isEmpty)
    #expect(rig.alarmDates == [early, start])
}

@Test func pausingOrTurningOffSilencesASnoozedAlarm() async throws {
    for turnOff in [true, false] {
        let rig = Rig([meeting()])
        _ = await rig.run()
        let id = rig.id(at: start)
        rig.alarms.activeIDs = [id]
        if turnOff { try await rig.coordinator.setOverride(.disabled, for: "a") }
        _ = await rig.run(paused: !turnOff)
        #expect(rig.alarms.cancelled == [id])
    }
}

@Test func stoppingAfterASnoozeIsFinal() async throws {
    let rig = Rig([meeting()])
    _ = await rig.run([m(10)])
    let id = rig.id(at: early)
    rig.clock.now = start.addingTimeInterval(-240)
    rig.alarms.loseAlarm(id)
    let stopped = await rig.coordinator.alarmsDisappeared([id], selfCancelled: [])
    #expect(stopped == 1)
    #expect(rig.ownership.records.isEmpty)
    let outcome = await rig.run([m(10)])
    #expect(rig.alarms.scheduleCount == 1)
    #expect(outcome.lines.first?.isAlarmOffByUser == true)
}

// Owner's phone, 2026-12-19: every alarm vanished at once, and the app took
// that as the user stopping a week of meetings.
@Test func alarmsThatVanishBeforeTheyAreDueAreSetAgain() async {
    let later = start.addingTimeInterval(86400)
    let rig = Rig([meeting("a"), meeting("b", at: later)])
    _ = await rig.run()
    let ids = Set(rig.ownership.records.map(\.alarmID))
    rig.clock.now = start.addingTimeInterval(5)
    ids.forEach(rig.alarms.loseAlarm)

    #expect(await rig.coordinator.alarmsDisappeared(ids, selfCancelled: []) == 2)
    #expect(rig.overrides.dismissals.map(\.occurrenceID) == ["a"], "Only the alarm that rang can have been stopped")

    let outcome = await rig.run()
    #expect(rig.alarmDates == [later])
    let line = outcome.lines.first { $0.id == "b" }
    #expect(line?.isVerified == true)
    #expect(line?.isAlarmOffByUser == false)
}

@Test func vanishingWithNothingDueStillAsksForAReconcile() async {
    let rig = Rig([meeting()])
    _ = await rig.run()
    let id = rig.id(at: start)
    rig.alarms.loseAlarm(id)
    #expect(await rig.coordinator.alarmsDisappeared([id], selfCancelled: []) == 1)
    #expect(rig.overrides.dismissals.isEmpty)
    #expect(await rig.run().verifiedAlarmCount == 1)
}

@Test func stopsSavedBeforeTheAlarmWasDueAreIgnored() async {
    let rig = Rig([meeting("false"), meeting("real"), meeting("old"), meeting("off")])
    rig.overrides.overrides = ["off": .disabled]
    rig.overrides.dismissals = [
        DismissalRecord(occurrenceID: "false", dismissedAt: start.addingTimeInterval(-86400), kind: .stopped, alarmDate: start),
        DismissalRecord(occurrenceID: "real", dismissedAt: early.addingTimeInterval(5), kind: .stopped, alarmDate: early),
        DismissalRecord(occurrenceID: "old", dismissedAt: start.addingTimeInterval(-86400), kind: .stopped),
    ]
    rig.clock.now = early.addingTimeInterval(60)
    let outcome = await rig.run([m(10)])
    #expect(outcome.lines.filter(\.isVerified).map(\.id) == ["false"])
    #expect(Set(outcome.lines.filter(\.isAlarmOffByUser).map(\.id)) == ["real", "old", "off"])
}

@Test func ourOwnCancellationsAreNotStops() async {
    let rig = Rig([meeting()])
    _ = await rig.run()
    let id = rig.id(at: start)
    #expect(await rig.coordinator.alarmsDisappeared([id], selfCancelled: [id]) == 0)
    #expect(await rig.coordinator.alarmsDisappeared(["other-app"], selfCancelled: []) == 0)
    #expect(rig.overrides.dismissals.isEmpty)
    #expect(rig.ownership.records.count == 1)
}

// MARK: Several alarms per meeting

@Test func twoLeadTimesArmTwoVerifiedAlarms() async {
    let rig = Rig([meeting()])
    let outcome = await rig.run([m(10), m(0)])
    #expect(rig.alarmDates == [early, start])
    #expect(outcome.verifiedAlarmCount == 2)
    #expect(outcome.lines.first?.plannedAlarmDate == early)
    #expect(outcome.lines.first?.verifiedAlarmDates == [early, start])
    #expect(outcome.lines.count == 1)
    let snapshot = rig.snapshots.written.last
    #expect(snapshot?.meetings.count == 1)
    #expect(snapshot?.meetings.first?.laterAlarmDates == [start])
}

@Test func addingASecondAlarmLeavesTheFirstAlone() async {
    let rig = Rig([meeting()])
    _ = await rig.run([m(0)])
    let first = rig.id(at: start)
    _ = await rig.run([m(10), m(0)])
    #expect(rig.alarms.cancelled.isEmpty)
    #expect(rig.alarms.scheduleCount == 2)
    #expect(rig.id(at: start) == first)
    _ = await rig.run([m(0)])
    #expect(rig.alarmDates == [start])
    #expect(rig.alarms.scheduleCount == 2)
}

@Test func stoppingTheEarlyAlarmLeavesTheStartAlarmArmed() async {
    let rig = Rig([meeting()])
    _ = await rig.run([m(10), m(0)])
    let id = rig.id(at: early)
    rig.clock.now = early.addingTimeInterval(30)
    rig.alarms.loseAlarm(id)
    _ = await rig.coordinator.alarmsDisappeared([id], selfCancelled: [])
    let outcome = await rig.run([m(10), m(0)])
    #expect(rig.alarmDates == [start])
    #expect(rig.alarms.scheduleCount == 2)
    #expect(outcome.lines.first?.isVerified == true)
    #expect(outcome.lines.first?.isAlarmOffByUser == false)
}

@Test func stoppingASharedEarlyAlarmDismissesEveryMembersOwnEarlyMoment() async {
    let rig = Rig([meeting("a"), meeting("b")])
    _ = await rig.run([m(10), m(0)])
    #expect(rig.alarmDates == [early, start])
    let id = rig.id(at: early)
    rig.clock.now = early.addingTimeInterval(5)
    rig.alarms.loseAlarm(id)
    _ = await rig.coordinator.alarmsDisappeared([id], selfCancelled: [])
    rig.clock.now = start.addingTimeInterval(-300)
    _ = await rig.run([m(10), m(0)])
    #expect(rig.alarmDates == [start], "Neither meeting's early alarm comes back")
}

@Test func stoppingOneMeetingsAlarmLeavesAnOverlappingMeetingArmed() async {
    let later = start.addingTimeInterval(900)
    let rig = Rig([meeting("a"), meeting("b", at: later)])
    _ = await rig.run()
    #expect(rig.alarmDates == [start, later])
    let id = rig.id(at: start)
    rig.clock.now = start.addingTimeInterval(5)
    rig.alarms.loseAlarm(id)
    _ = await rig.coordinator.alarmsDisappeared([id], selfCancelled: [])
    rig.clock.now = start.addingTimeInterval(60)
    _ = await rig.run()
    #expect(rig.alarmDates == [later])
}

@Test func meetingsThatShareOnlyALaterAlarmStaySeparateInTheWidget() async {
    // a rings at -10 and 0; b, 10 minutes later, at 0 and +10.
    let rig = Rig([meeting("a"), meeting("b", at: start.addingTimeInterval(600))])
    _ = await rig.run([m(10), m(0)])
    #expect(rig.alarmDates == [early, start, start.addingTimeInterval(600)])
    let content = WidgetContent(snapshot: rig.snapshots.written.last!, now: rig.clock.now, calendar: Calendar(identifier: .gregorian))
    #expect(content.rows.map(\.title) == ["Fictional a", "Fictional b"])
}

@Test func anAlarmSharedByAnOlderBuildIsReplacedByOnePerMeeting() async {
    let later = start.addingTimeInterval(1800)
    let rig = Rig([meeting("a"), meeting("b", at: later)])
    let old = AlarmIdentity.groupAlarmID(memberIDs: ["a", "b"], alarmDate: start, titleFingerprint: "Fictional a · Fictional b")
    rig.ownership.records = [OwnershipRecord(
        alarmID: old.uuidString, occurrenceIDs: ["a", "b"], alarmDate: start, memberAlarmDates: ["a": start, "b": later])]
    rig.alarms.seedRegistered(id: old, date: start)
    let outcome = await rig.run()
    #expect(rig.alarmDates == [start, later])
    #expect(rig.alarms.cancelled == [old.uuidString])
    #expect(outcome.health == .healthy)
}

@Test func turningAStoppedMeetingBackOnRearmsIt() async throws {
    let rig = Rig([meeting()])
    _ = await rig.run([m(10)])
    let id = rig.id(at: early)
    rig.clock.now = early.addingTimeInterval(5)
    rig.alarms.loseAlarm(id)
    _ = await rig.coordinator.alarmsDisappeared([id], selfCancelled: [])
    rig.clock.now = start.addingTimeInterval(-240)
    try await rig.coordinator.setOverride(nil, for: "a")
    _ = await rig.run([m(10)])
    #expect(rig.alarmDates == [start])
}

@Test func linesCarryTheMeetingsOwnLeadTime() async throws {
    let rig = Rig([meeting()])
    try await rig.coordinator.setOverride(.leadTime(m(30)), for: "a")
    let outcome = await rig.run([m(10), m(0)])
    #expect(outcome.lines.first?.leadOverride == m(30))
    #expect(rig.alarmDates == [start.addingTimeInterval(-1800)])
}

// MARK: Capacity

@Test func nearerMeetingsTakeSlotsFromFartherOnes() async {
    let far = start.addingTimeInterval(86400)
    let rig = Rig([meeting("far", at: far)])
    rig.alarms.observedCapacityLimit = 1
    _ = await rig.run()
    rig.calendar.occurrences.append(meeting("near"))
    let outcome = await rig.run()
    #expect(rig.alarmDates == [start])
    #expect(outcome.unscheduledOccurrenceIDs == ["far"])
    #expect(outcome.failures.isEmpty)
    let again = await rig.run()
    #expect(again.unscheduledOccurrenceIDs == ["far"])
    #expect(rig.alarms.scheduleCount == 2, "Stable: no thrashing")
}

@Test func hittingTheLimitIsReportedAsGapsInTheSamePass() async {
    let rig = Rig((0..<4).map { meeting("m\($0)", at: start.addingTimeInterval(Double($0) * 7200)) })
    rig.alarms.hiddenLimit = 2
    let outcome = await rig.run()
    #expect(outcome.verifiedAlarmCount == 2)
    #expect(outcome.unscheduledOccurrenceIDs == ["m2", "m3"])
    #expect(outcome.failures.isEmpty)
    #expect(outcome.health == .needsAttention)
}

@Test func aFullAlarmStoreStillAcceptsChangedAlarms() async {
    let rig = Rig([meeting()])
    rig.alarms.hiddenLimit = 1
    rig.alarms.observedCapacityLimit = 1
    _ = await rig.run([m(0)])
    let outcome = await rig.run([m(10)])
    #expect(rig.alarmDates == [early])
    #expect(outcome.failures.isEmpty)
    #expect(outcome.verifiedAlarmCount == 1)
}

// MARK: Serialization

@Test func overlappingReconcilesRunOneAfterAnother() async {
    let rig = Rig((0..<5).map { meeting("m\($0)", at: start.addingTimeInterval(Double($0) * 7200)) })
    await withTaskGroup(of: Void.self) { group in
        for _ in 0..<6 { group.addTask { _ = await rig.run() } }
    }
    #expect(rig.alarms.scheduleCount == 5)
    #expect(rig.ownership.records.count == 5)
}

// MARK: Timed pause

@Test func timedPauseKeepsAlarmsAfterItArmed() async {
    let later = start.addingTimeInterval(7200)
    let rig = Rig([meeting("a"), meeting("b", at: later)])
    _ = await rig.run()
    let until = start.addingTimeInterval(600)
    let outcome = await rig.run(until: until)
    #expect(rig.alarmDates == [later])
    #expect(outcome.health == .paused)
    #expect(outcome.lines.map(\.isAlarmOffByUser) == [true, false])
    #expect(outcome.lines.map(\.isSilencedByPause) == [true, false])
    #expect(rig.snapshots.written.last?.meetings.map(\.isPaused) == [true, nil])
    #expect(rig.snapshots.written.last?.pausedUntil == until)
    #expect(rig.refresh.requestCount == 2, "A timed pause ends, so refreshes continue")

    rig.clock.now = until
    #expect(await rig.run(until: until).health == .healthy, "An expired pause is no pause")
    #expect(rig.snapshots.written.last?.pausedUntil == nil)
}

// MARK: Preview (onboarding)

@Test func previewShowsThePlanWithoutArmingAnything() async throws {
    let rig = Rig([meeting(), timedOccurrence(id: "day", start: start, end: start, isAllDay: true)])
    rig.permissions.isAlarmAuthorized = false
    let lines = try await rig.coordinator.preview(config: rig.config([m(10)]))
    #expect(lines.first { $0.id == "a" }?.plannedAlarmDate == early)
    #expect(lines.allSatisfy { !$0.isVerified })
    #expect(lines.first { $0.id == "day" }?.decision == .excluded(.allDay))
    #expect(rig.alarms.scheduleCount == 0)
    #expect(rig.ownership.records.isEmpty)
    #expect(rig.snapshots.written.isEmpty)
}

// MARK: Snapshot v4

@Test func snapshotListsMeetingsWithoutAnAlarmHonestly() async throws {
    let rig = Rig([meeting("a"), meeting("b", at: start.addingTimeInterval(7200))])
    try await rig.coordinator.setOverride(.disabled, for: "a")
    _ = await rig.run()
    let meetings = try #require(rig.snapshots.written.last?.meetings)
    #expect(meetings.map(\.id) == ["a", "b"])
    #expect(meetings.map(\.alarmVerified) == [false, true])
    #expect(meetings.map(\.alarmState) == [.off, .verified])
}

@Test func linksAndDetailsReachTheAgendaButNeverTheSnapshot() async throws {
    let link = try #require(MeetingLinkDetector.link(eventURL: "https://zoom.us/j/99887766", location: nil, notes: nil))
    let info = EventInfo(place: EventPlace(location: "99887766 Example Street"), people: [.init(name: "99887766")], notes: "99887766")
    let rig = Rig([MeetingOccurrence(id: "a", title: "F", startDate: start, endDate: start.addingTimeInterval(60),
                                     isAllDay: false, joinLink: link, info: info)])
    let outcome = await rig.run()
    #expect(outcome.lines.first?.joinLink == link)
    #expect(outcome.lines.first?.info == info)
    let json = String(decoding: try JSONEncoder().encode(rig.snapshots.written.last), as: UTF8.self)
    #expect(!json.contains("99887766"))
    let owned = String(decoding: try JSONEncoder().encode(rig.ownership.records), as: UTF8.self)
    #expect(!owned.contains("99887766"))
}
