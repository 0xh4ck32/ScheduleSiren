import Foundation
import Testing
@testable import MeetingAlarmCore

// The alarm of a single event marked Free. Fictional fixtures only.

private let now = fixtureDate(2027, 1, 4, 9) // a Monday
private let start = now.addingTimeInterval(3600)
private let lead = try! LeadTime(minutes: 5)
private let onlyAfternoons = WorkingHours(startMinute: 13 * 60, endMinute: 17 * 60, weekdays: Set(1...7))

private func event(
    _ id: String = "free", title: String = "Fictional On-Call Standup", free: Bool = true, allDay: Bool = false,
    status: EventStatus = .confirmed, participation: ParticipationStatus? = nil, others: Bool? = nil
) -> MeetingOccurrence {
    MeetingOccurrence(
        id: id, title: title, startDate: start, endDate: start + 1800, isAllDay: allDay, status: status,
        participation: participation, hasOtherAttendees: others, isMarkedFree: free)
}

private final class Rig {
    let calendar = FakeCalendar(), alarms = FakeAlarms(), overrides = FakeOverrideStore(), ownership = FakeOwnershipStore()
    let coordinator: ReconciliationCoordinator

    init(_ events: [MeetingOccurrence] = [event()]) {
        calendar.occurrences = events
        coordinator = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: FakePermissions(), ownership: ownership,
            overrides: overrides, snapshots: FakeSnapshotWriter(), refresh: FakeRefreshScheduler(), clock: { now })
    }

    func check(_ config: ReconciliationConfiguration = .default) async -> ReconciliationOutcome { await coordinator.reconcile(config: config) }
    var ringing: [Date] { ownership.records.map(\.alarmDate).sorted() }
}

// MARK: - Rules

@Test func onlyTurningItOnMakesAFreeEventRing() {
    let policy = EligibilityPolicy()
    #expect(policy.evaluation(for: event(), choice: nil) == .excluded(.markedFree))
    #expect(policy.evaluation(for: event(), choice: .disabled) == .excluded(.markedFree))
    // A time set before the event was marked Free.
    #expect(policy.evaluation(for: event(), choice: .leadTime(lead)) == .excluded(.markedFree))
    #expect(policy.evaluation(for: event(), choice: .enabled(nil)) == .eligible)
    #expect(policy.evaluation(for: event(), choice: .enabled(lead)) == .eligible)
}

@Test(arguments: [false, true]) func aFreeEventTurnedOnRingsAtAnyHourAndAlone(includesFree: Bool) {
    let policy = EligibilityPolicy(
        includesFreeEvents: includesFree, requiresOtherAttendees: true, workingHours: onlyAfternoons, calendar: Calendar(identifier: .gregorian))
    #expect(policy.evaluation(for: event(others: false), choice: .enabled(nil)) == .eligible)
    // Other meetings keep to the filters, whatever was stored for them.
    #expect(policy.evaluation(for: event(free: false, others: false), choice: .enabled(nil)) == .excluded(.noOtherAttendees))
    #expect(policy.evaluation(for: event(free: false), choice: .enabled(nil)) == .excluded(.outsideWorkingHours))
}

@Test func whatNeverRingsCantBeTurnedOn() {
    let policy = EligibilityPolicy(excludedKeywords: ["Lunch"])
    #expect(policy.evaluation(for: event(allDay: true), choice: .enabled(nil)) == .excluded(.allDay))
    #expect(policy.evaluation(for: event(status: .canceled), choice: .enabled(nil)) == .excluded(.canceled))
    #expect(policy.evaluation(for: event(participation: .declined), choice: .enabled(nil)) == .excluded(.declinedInvitation))
    #expect(policy.evaluation(for: event(title: "Fictional Lunch"), choice: .enabled(nil)) == .excluded(.keywordExcluded("Lunch")))
}

// MARK: - The whole way

@Test func aFreeEventIsTurnedOnAndOffAgain() async throws {
    let rig = Rig()
    var line = try #require(await rig.check().lines.first)
    #expect(line.canBeTurnedOn(at: now) && !line.canBeTurnedOn(at: start))
    #expect(!line.isAlarmOffByUser, "Nobody turned it off")
    #expect(rig.ringing.isEmpty)

    try await rig.coordinator.setOverride(.on(line), for: line.id)
    line = try #require(await rig.check().lines.first)
    #expect(line.decision == .eligible && line.isVerified && !line.canBeTurnedOn(at: now))
    #expect(rig.ringing == [start])

    // A time of its own, and back to the usual one: it stays on.
    try await rig.coordinator.setOverride(.on(line, lead: lead), for: line.id)
    line = try #require(await rig.check().lines.first)
    #expect(line.leadOverride == lead)
    #expect(rig.ringing == [start - 300])
    try await rig.coordinator.setOverride(.on(line), for: line.id)
    line = try #require(await rig.check().lines.first)
    #expect(line.leadOverride == nil)
    #expect(rig.ringing == [start])

    try await rig.coordinator.setOverride(.disabled, for: line.id)
    line = try #require(await rig.check().lines.first)
    #expect(line.canBeTurnedOn(at: now))
    #expect(rig.ringing.isEmpty)
}

@Test func otherMeetingsNeedNoChoiceToBeOn() async throws {
    let line = try #require(await Rig([event(free: false)]).check().lines.first)
    #expect(OccurrenceOverride.on(line) == nil)
    #expect(OccurrenceOverride.on(line, lead: lead) == .leadTime(lead))
    #expect(!line.canBeTurnedOn(at: now))
}

@Test func aSnoozedFreeEventKeepsItsAlarm() async throws {
    let rig = Rig()
    rig.overrides.overrides["free"] = .enabled(nil)
    _ = await rig.check()
    let alarm = try #require(rig.ownership.records.first?.alarmID)
    rig.alarms.snoozedUntil[alarm] = start + 300
    _ = await rig.check()
    #expect(rig.ownership.records.map(\.alarmID) == [alarm])
}

@Test func aPauseSilencesAFreeEventThatIsOn() async throws {
    let rig = Rig()
    rig.overrides.overrides["free"] = .enabled(nil)
    _ = await rig.check()
    let line = try #require(await rig.check(ReconciliationConfiguration(leads: LeadPolicy(defaults: [.atStart]), paused: true)).lines.first)
    #expect(rig.ringing.isEmpty)
    #expect(line.isSilencedByPause && line.decision == .eligible)
    _ = await rig.check()
    #expect(rig.ringing == [start], "The choice is still there after the pause")
}

// MARK: - From another device

private func choice(_ isOn: Bool, for event: MeetingOccurrence) -> [String: MeetingSwitch] {
    [MeetingCode.code(title: event.title, start: event.startDate): MeetingSwitch(isOn: isOn, changedAt: now)]
}

@Test func anotherDeviceTurnsAFreeEventOnAndOff() async {
    let rig = Rig()
    var config = ReconciliationConfiguration.default
    config.sharedSwitches = choice(true, for: event())
    _ = await rig.check(config)
    #expect(rig.overrides.overrides["free"] == .enabled(nil))
    #expect(rig.ringing == [start])
    config.sharedSwitches = choice(false, for: event())
    _ = await rig.check(config)
    #expect(rig.ringing.isEmpty)
}

@Test func anotherDevicesChoiceKeepsTheTimeSetHere() async {
    let rig = Rig()
    rig.overrides.overrides["free"] = .enabled(lead)
    var config = ReconciliationConfiguration.default
    config.sharedSwitches = choice(true, for: event())
    _ = await rig.check(config)
    #expect(rig.overrides.overrides["free"] == .enabled(lead))
}

/// The devices can have different settings.
@Test func anotherDevicesChoiceWinsOverTheHoursHere() async {
    let rig = Rig()
    var config = ReconciliationConfiguration(
        lead: .atStart, eligibility: EligibilityPolicy(
            includesFreeEvents: true, workingHours: onlyAfternoons, calendar: Calendar(identifier: .gregorian)))
    config.sharedSwitches = choice(true, for: event())
    _ = await rig.check(config)
    #expect(rig.ringing == [start])
}

/// The same meeting in two calendars, once marked Free.
@Test func theFreeCopyOfAMeetingStaysQuiet() async throws {
    let rig = Rig([event("busy", free: false), event("free")])
    var config = ReconciliationConfiguration.default
    config.sharedSwitches = choice(true, for: event())
    let lines = await rig.check(config).lines
    #expect(rig.overrides.overrides.isEmpty)
    // The quiet copy doesn't keep the other devices from hearing "off".
    let busy = try #require(lines.first { $0.id == "busy" })
    #expect(lines.sharedChoice(for: busy, isOn: false)?.isOn == false)
}
