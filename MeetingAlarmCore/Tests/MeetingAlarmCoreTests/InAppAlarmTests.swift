import Foundation
import Testing
@testable import MeetingAlarmCore

// The Mac app's own alarms (PRD §13.2): no AlarmKit there.

private let start = fixtureDate(2026, 12, 18, 14)

private func request(_ id: UUID = UUID(), at date: Date = start, members: [String] = ["a"]) -> AlarmRequest {
    AlarmRequest(alarmID: id, alarmDate: date, presentedTitle: "Fictional", memberIDs: members, presentation: nil)
}

private let inUse = MacPresence(isLocked: false, isDisplayAsleep: false, idle: 10)
private let away = MacPresence(isLocked: false, isDisplayAsleep: false, idle: MacPresence.idleLimit)

@Suite struct MacPresenceTests {
    @Test func alertsNeedAnUnlockedAwakeMacInUse() {
        #expect(inUse.isInUse)
        #expect(!away.isInUse)
        #expect(!MacPresence(isLocked: true, isDisplayAsleep: false, idle: 0).isInUse)
        #expect(!MacPresence(isLocked: false, isDisplayAsleep: true, idle: 0).isInUse)
    }
}

@Suite struct InAppAlarmSchedulerTests {
    @Test func ringsOnceWhenDue() async throws {
        let alarms = InAppAlarmScheduler()
        let alarm = request()
        #expect(try await alarms.schedule(alarm) == alarm.alarmID)
        #expect(alarms.nextDue == start)
        #expect(alarms.fire(now: start - 1, presence: inUse) == .init())
        #expect(alarms.fire(now: start, presence: inUse) == .init(ringing: [alarm]))
        #expect(try alarms.registeredAlarms() == [alarm.alarmID.uuidString: .active])
        #expect(alarms.ringingIDs == [alarm.alarmID.uuidString])
        #expect(alarms.fire(now: start + 5, presence: inUse) == .init())
        #expect(alarms.nextDue == nil)
    }

    @Test func staysSilentWhenTheMacIsNotInUse() async throws {
        let alarms = InAppAlarmScheduler()
        let alarm = request()
        _ = try await alarms.schedule(alarm)
        #expect(alarms.fire(now: start, presence: away) == .init(skipped: [alarm]))
        #expect(try alarms.registeredAlarms().isEmpty)
    }

    /// The Mac slept through it: no burst of old alerts on waking.
    @Test func doesNotRingLate() async throws {
        let alarms = InAppAlarmScheduler()
        let alarm = request()
        _ = try await alarms.schedule(alarm)
        #expect(alarms.fire(now: start + InAppAlarmScheduler.lateLimit + 1, presence: inUse) == .init(skipped: [alarm]))
    }

    @Test func snoozeRingsAgain() async throws {
        let alarms = InAppAlarmScheduler()
        let alarm = request()
        let id = alarm.alarmID.uuidString
        _ = try await alarms.schedule(alarm)
        _ = alarms.fire(now: start, presence: inUse)
        alarms.snooze(alarmID: id, until: start + 300)
        #expect(alarms.ringingIDs.isEmpty)
        #expect(alarms.snoozeEnds() == [id: start + 300])
        #expect(try alarms.registeredAlarms() == [id: .active])
        #expect(alarms.nextDue == start + 300)
        // A check in between must not turn the snooze back into its old time.
        _ = try await alarms.schedule(alarm)
        #expect(alarms.snoozeEnds() == [id: start + 300])
        #expect(alarms.fire(now: start + 300, presence: inUse) == .init(ringing: [alarm]))
        #expect(alarms.snoozeEnds().isEmpty)
    }

    /// Only a ringing alarm can be snoozed.
    @Test func snoozeIgnoresOtherAlarms() async throws {
        let alarms = InAppAlarmScheduler(clock: { start - 60 })
        let alarm = request()
        _ = try await alarms.schedule(alarm)
        alarms.snooze(alarmID: alarm.alarmID.uuidString, until: start + 300)
        #expect(alarms.nextDue == start)
    }

    /// Records can outlive the alarms: the app was closed in between.
    @Test func cancellingAnUnknownAlarmIsFine() async throws {
        let alarms = InAppAlarmScheduler()
        try alarms.cancel(alarmID: "gone")
        let alarm = request()
        _ = try await alarms.schedule(alarm)
        _ = alarms.fire(now: start, presence: inUse)
        try alarms.cancel(alarmID: alarm.alarmID.uuidString)
        #expect(alarms.ringingIDs.isEmpty)
    }

    @Test func tellsWhenAlarmsChange() async throws {
        let alarms = InAppAlarmScheduler()
        let changes = Counter()
        alarms.onChange = { changes.add() }
        let alarm = request()
        _ = try await alarms.schedule(alarm)
        #expect(changes.value == 1)
        try alarms.cancel(alarmID: alarm.alarmID.uuidString)
        #expect(changes.value == 2)
        try alarms.cancel(alarmID: alarm.alarmID.uuidString)
        #expect(changes.value == 2)
    }
}

private final class Counter: @unchecked Sendable {
    private(set) var value = 0
    func add() { value += 1 }
}

// MARK: - Together with the coordinator the iPhone uses

private final class Memory: CalendarReading, PermissionsProviding, OwnershipStoring, OverrideStoring, SnapshotWriting,
    RefreshScheduling, @unchecked Sendable {
    var now = start - 3600
    var meetings: [MeetingOccurrence] = []
    var owned: [OwnershipRecord] = []
    var overrides: [String: OccurrenceOverride] = [:]
    var stops: [DismissalRecord] = []
    let calendarAccess = CalendarAccess.granted
    let isAlarmAuthorized = true

    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) -> [MeetingOccurrence] {
        meetings.filter { $0.endDate > from && $0.startDate < to }
    }
    func loadOwnership() -> [OwnershipRecord] { owned }
    func saveOwnership(_ records: [OwnershipRecord]) { owned = records }
    func loadOverrides() -> [String: OccurrenceOverride] { overrides }
    func loadDismissals() -> [DismissalRecord] { stops }
    func saveDismissal(_ record: DismissalRecord) { stops.append(record) }
    func clearDismissals(for id: String) { stops.removeAll { $0.occurrenceID == id } }
    func saveOverride(_ override: OccurrenceOverride?, for id: String) { overrides[id] = override }
    func writeSnapshot(_ snapshot: SyncSnapshot) {}
    func requestNextRefresh() {}
}

@Suite struct InAppAlarmsWithCoordinatorTests {
    private let memory: Memory
    private let alarms: InAppAlarmScheduler
    private let coordinator: ReconciliationCoordinator
    private let tenBefore = ReconciliationConfiguration(lead: try! LeadTime(minutes: 10))

    init() {
        let memory = Memory()
        let alarms = InAppAlarmScheduler(clock: { memory.now })
        self.memory = memory
        self.alarms = alarms
        memory.meetings = [timedOccurrence(id: "a", title: "Fictional", start: start, end: start + 1800)]
        coordinator = ReconciliationCoordinator(
            calendar: memory, alarms: alarms, permissions: memory, ownership: memory, overrides: memory,
            snapshots: memory, refresh: memory, clock: { memory.now })
    }

    private func line(_ config: ReconciliationConfiguration) async throws -> AgendaLine {
        let outcome = await coordinator.reconcile(config: config)
        #expect(outcome.failures.isEmpty)
        return try #require(outcome.lines.first)
    }

    @Test func dismissedAlertNeverComesBack() async throws {
        #expect(try await line(tenBefore).isVerified)
        memory.now = start - 600
        let alarm = try #require(alarms.fire(now: memory.now, presence: inUse).ringing.first)
        #expect(try await line(tenBefore).isAlarmActive)
        try alarms.cancel(alarmID: alarm.alarmID.uuidString)
        #expect(await coordinator.alarmsDisappeared([alarm.alarmID.uuidString], selfCancelled: []) == 1)
        #expect(try await line(tenBefore).isAlarmOffByUser)
        #expect(alarms.nextDue == nil)
    }

    /// Nobody was at the Mac 10 minutes before, so it tries again at the start.
    @Test func skippedEarlyAlertRingsAtTheStart() async throws {
        _ = try await line(tenBefore)
        memory.now = start - 600
        #expect(alarms.fire(now: memory.now, presence: away).skipped.count == 1)
        let line = try await line(tenBefore)
        #expect(line.isVerified && line.isFallbackToStart)
        #expect(alarms.nextDue == start)
    }

    @Test func snoozedMeetingSaysWhenItRingsAgain() async throws {
        let atStart = ReconciliationConfiguration.default
        _ = try await line(atStart)
        memory.now = start
        let alarm = try #require(alarms.fire(now: memory.now, presence: inUse).ringing.first)
        alarms.snooze(alarmID: alarm.alarmID.uuidString, until: start + 300)
        memory.now = start + 60
        #expect(try await line(atStart).snoozedUntil == start + 300)
    }

    /// Closing the app loses its alarms; opening it sets them again.
    @Test func restartSetsAlarmsAgain() async throws {
        _ = try await line(tenBefore)
        let memory = memory
        let afterRestart = InAppAlarmScheduler(clock: { memory.now })
        let second = ReconciliationCoordinator(
            calendar: memory, alarms: afterRestart, permissions: memory, ownership: memory, overrides: memory,
            snapshots: memory, refresh: memory, clock: { memory.now })
        let outcome = await second.reconcile(config: tenBefore)
        #expect(outcome.verifiedAlarmCount == 1)
        #expect(afterRestart.nextDue == start - 600)
    }

    /// A check at the very moment an alarm is due must not cancel it.
    @Test func checkJustBeforeItRingsKeepsTheAlarm() async throws {
        _ = try await line(tenBefore)
        memory.now = start - 600
        _ = try await line(tenBefore)
        #expect(alarms.fire(now: memory.now, presence: inUse).ringing.count == 1)
    }

    @Test func pausingClosesARingingAlert() async throws {
        _ = try await line(tenBefore)
        memory.now = start - 600
        _ = alarms.fire(now: memory.now, presence: inUse)
        var paused = tenBefore
        paused.paused = true
        _ = await coordinator.reconcile(config: paused)
        #expect(alarms.ringingIDs.isEmpty)
        #expect(memory.stops.isEmpty)
    }
}
