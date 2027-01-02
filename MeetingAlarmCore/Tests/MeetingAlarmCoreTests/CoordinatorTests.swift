import Testing
import Foundation
@testable import MeetingAlarmCore

// MARK: - Fakes (PRD §9: mockable calendar, alarm, persistence, refresh;
// time is injected, never read from the system)

enum FakeError: Error { case calendarRead, registeredRead, schedule, cancel }

final class FakeCalendar: CalendarReading, @unchecked Sendable {
    var occurrences: [MeetingOccurrence] = []
    var fetchError: Error?
    var lacksChosenCalendar = false
    private(set) var fetchCount = 0
    private(set) var lastCalendarIDs: [String]?

    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence] {
        fetchCount += 1
        lastCalendarIDs = calendarIDs
        if let fetchError { throw fetchError }
        // As EventKit does, also all-day events that began at midnight.
        return occurrences.filter { ($0.startDate >= from || $0.isAllDay && $0.endDate > from) && $0.startDate <= to }
    }

    func lacksCalendar(in ids: [String]) -> Bool { lacksChosenCalendar }
}

final class FakeAlarms: AlarmScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var _registered: [String: Date] = [:]
    var cancelFailures: Set<String> = []
    /// Alarms whose next cancel fails once, then works.
    var cancelFailuresOnce: Set<String> = []
    /// Scheduling reports success this many times without an alarm being set.
    var silentlyDropped = 0
    var onSchedule: (() -> Void)?
    /// Keys: MEMBER occurrence IDs — a schedule fails when ANY member ID
    /// is listed (a group alarm fails as a whole block, §15.2.5).
    var scheduleFailures: Set<String> = []
    var observedCapacityLimit: Int?
    private(set) var scheduleCount = 0
    private(set) var cancelled: [String] = []
    /// Ordered mutation log for FR-12 ordering assertions (§15.7):
    /// "schedule:<id>" / "cancel:<id>" — opaque IDs only (PR-05).
    private(set) var events: [String] = []
    /// Presented titles per scheduled alarm ID (fictional fixtures only).
    private(set) var presentedTitles: [String: String] = [:]

    /// Simulates AlarmKit's hidden limit: exceeding it throws and only then
    /// becomes observable, like the real adapter.
    var hiddenLimit: Int?
    var activeIDs: Set<String> = []
    var snoozedUntil: [String: Date] = [:]
    func snoozeEnds() -> [String: Date] { snoozedUntil }
    var snoozeFails = false
    /// Like AlarmKit when the wanted time isn't the alarm's own Snooze.
    var replacesOnSnooze = false
    private(set) var snoozes = 0

    func snooze(alarmID: String, until date: Date, replacement: AlarmRequest?) async throws -> String {
        if snoozeFails { throw FakeError.schedule }
        snoozes += 1
        guard replacesOnSnooze, let replacement else {
            snoozedUntil[alarmID] = date
            return alarmID
        }
        let id = try await schedule(replacement).uuidString
        activeIDs.insert(id)
        snoozedUntil = [id: date]
        return id
    }

    func schedule(_ request: AlarmRequest) async throws -> UUID {
        await Task.yield() // a real suspension point, like AlarmKit's
        if request.memberIDs.contains(where: { scheduleFailures.contains($0) }) { throw FakeError.schedule }
        if let hiddenLimit, try registeredAlarmIDs().count >= hiddenLimit {
            observedCapacityLimit = hiddenLimit
            throw FakeError.schedule
        }
        register(id: request.alarmID, date: request.alarmDate, presentedTitle: request.presentedTitle)
        onSchedule?()
        if silentlyDropped > 0 {
            silentlyDropped -= 1
            loseAlarm(request.alarmID.uuidString)
        }
        return request.alarmID
    }

    private func register(id: UUID, date: Date, presentedTitle: String) {
        lock.lock(); defer { lock.unlock() }
        _registered[id.uuidString] = date
        scheduleCount += 1
        events.append("schedule:\(id.uuidString)")
        presentedTitles[id.uuidString] = presentedTitle
    }

    /// Test seeding: pretend an alarm was already registered (e.g. by a
    /// pre-G0 build) without going through schedule().
    func seedRegistered(id: UUID, date: Date) {
        lock.lock(); defer { lock.unlock() }
        _registered[id.uuidString] = date
    }

    func cancel(alarmID: String) throws {
        lock.lock(); defer { lock.unlock() }
        if cancelFailuresOnce.remove(alarmID) != nil { throw FakeError.cancel }
        if cancelFailures.contains(alarmID) { throw FakeError.cancel }
        _registered.removeValue(forKey: alarmID)
        cancelled.append(alarmID)
        events.append("cancel:\(alarmID)")
    }

    var registeredReadError: FakeError?

    func registeredAlarms() throws -> [String: RegisteredAlarmState] {
        lock.lock(); defer { lock.unlock() }
        if let registeredReadError { throw registeredReadError }
        return Dictionary(uniqueKeysWithValues: _registered.keys.map {
            ($0, activeIDs.contains($0) ? .active : .scheduled)
        })
    }

    /// Simulates AlarmKit losing an alarm (system cleanup, crash window):
    /// ownership records survive, registration does not.
    func loseAlarm(_ alarmID: String) {
        lock.lock(); defer { lock.unlock() }
        _registered.removeValue(forKey: alarmID)
    }
}

final class FakePermissions: PermissionsProviding, @unchecked Sendable {
    var calendarAccess = CalendarAccess.granted
    var isAlarmAuthorized = true
}

final class FakeOwnershipStore: OwnershipStoring, @unchecked Sendable {
    var records: [OwnershipRecord] = []
    var saveError: Error?

    func loadOwnership() throws -> [OwnershipRecord] { records }

    func saveOwnership(_ records: [OwnershipRecord]) throws {
        if let saveError { throw saveError }
        self.records = records
    }
}

final class FakeOverrideStore: OverrideStoring, @unchecked Sendable {
    var overrides: [String: OccurrenceOverride] = [:]
    var dismissals: [DismissalRecord] = []

    func loadOverrides() throws -> [String: OccurrenceOverride] { overrides }
    func loadDismissals() throws -> [DismissalRecord] { dismissals }

    func saveDismissal(_ record: DismissalRecord) throws {
        dismissals.removeAll { $0.occurrenceID == record.occurrenceID }
        dismissals.append(record)
    }

    func clearDismissals(for occurrenceID: String) throws {
        dismissals.removeAll { $0.occurrenceID == occurrenceID }
    }

    func saveOverride(_ override: OccurrenceOverride?, for occurrenceID: String) throws {
        overrides[occurrenceID] = override // nil subscript removes
    }
}

final class FakeSnapshotWriter: SnapshotWriting, @unchecked Sendable {
    private(set) var written: [SyncSnapshot] = []

    func writeSnapshot(_ snapshot: SyncSnapshot) throws { written.append(snapshot) }
}

final class FakeRefreshScheduler: RefreshScheduling, @unchecked Sendable {
    private(set) var requestCount = 0
    func requestNextRefresh() { requestCount += 1 }
}

// MARK: - Fixtures

private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    fixtureDate(year, month, day, hour, minute)
}

private func event(id: String = "occ-1", title: String = "Standup", start: Date) -> MeetingOccurrence {
    MeetingOccurrence(
        id: id, title: title, startDate: start,
        endDate: start.addingTimeInterval(30 * 60), isAllDay: false
    )
}

private func makeCoordinator(
    calendar: FakeCalendar = FakeCalendar(),
    alarms: FakeAlarms = FakeAlarms(),
    permissions: FakePermissions = FakePermissions(),
    ownership: FakeOwnershipStore = FakeOwnershipStore(),
    overrides: FakeOverrideStore = FakeOverrideStore(),
    snapshots: FakeSnapshotWriter = FakeSnapshotWriter(),
    refresh: FakeRefreshScheduler = FakeRefreshScheduler(),
    now: @escaping @Sendable () -> Date = { at(2026, 12, 18, 9, 0) }
) -> (
    ReconciliationCoordinator, FakeCalendar, FakeAlarms, FakePermissions,
    FakeOwnershipStore, FakeOverrideStore, FakeSnapshotWriter, FakeRefreshScheduler
) {
    let coordinator = ReconciliationCoordinator(
        calendar: calendar, alarms: alarms, permissions: permissions,
        ownership: ownership, overrides: overrides, snapshots: snapshots,
        refresh: refresh, clock: now
    )
    return (coordinator, calendar, alarms, permissions, ownership, overrides, snapshots, refresh)
}

private let zeroLead = try! LeadTime(minutes: 0)
private let tenLead = try! LeadTime(minutes: 10)

private func config(
    lead: LeadTime = zeroLead, horizonDays: Int = 7, showsTitles: Bool = true
) -> ReconciliationConfiguration {
    ReconciliationConfiguration(
        lead: lead, eligibility: EligibilityPolicy(), horizonDays: horizonDays,
        snapshotShowsTitles: showsTitles
    )
}

// MARK: - Tests

@Test func happyPathSchedulesVerifiedAlarmsAndWritesSnapshot() async {
    let (c, calendar, alarms, _, ownership, _, snapshots, refresh) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]

    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 1)
    #expect(ownership.records.count == 1)
    #expect(outcome.health == .healthy)
    #expect(outcome.verifiedAlarmCount == 1)
    #expect(outcome.failures.isEmpty)
    #expect(outcome.lines.first?.isVerified == true)
    #expect(outcome.lines.first?.plannedAlarmDate == start)
    let snapshot = snapshots.written.last
    #expect(snapshot?.meetings.count == 1)
    #expect(snapshot?.meetings.first?.title == "Standup")
    #expect(snapshot?.health == .healthy)
    #expect(refresh.requestCount == 1)
    #expect(outcome.lastCalendarReadAt != nil)
    #expect(outcome.lastReconciliationAt != nil)
}

@Test func secondReconcileIsIdempotent() async {
    let (c, calendar, alarms, _, _, _, _, _) = makeCoordinator()
    calendar.occurrences = [event(start: at(2026, 12, 18, 14))]

    _ = await c.reconcile(config: config())
    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 1, "Idempotent reconcile must not re-schedule")
    #expect(outcome.health == .healthy)
    #expect(outcome.verifiedAlarmCount == 1)
    #expect(outcome.failures.isEmpty)
}

@Test func calendarReadFailureAbortsWithoutMutations() async {
    let (c, calendar, alarms, _, ownership, _, snapshots, _) = makeCoordinator()
    calendar.occurrences = [event(start: at(2026, 12, 18, 14))]
    calendar.fetchError = FakeError.calendarRead

    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 0)
    #expect(ownership.records.isEmpty)
    #expect(snapshots.written.isEmpty)
    #expect(outcome.failures.count == 1)
    #expect(outcome.health == .needsAttention)
    #expect(outcome.lastReconciliationAt == nil)
}

@Test func registeredReadFailureAbortsAndNeverWipesAlarms() async {
    // §6.3.6: a failed read of AlarmKit state is NOT an empty store.
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    calendar.occurrences = [event(start: at(2026, 12, 18, 14))]
    // Pre-seed: one owned+registered alarm from an earlier successful run.
    let existing = AlarmIdentity.alarmID(occurrenceID: "occ-1", alarmDate: at(2026, 12, 18, 14))
    ownership.records = [OwnershipRecord(alarmID: existing.uuidString, occurrenceID: "occ-1", alarmDate: at(2026, 12, 18, 14))]
    _ = alarms
    // Simulate the registered-read failure by making the FIRST read fail:
    // FakeAlarms has no read-error injection, so use a dedicated wrapper.
    let failing = FailingReadAlarms(wrapping: alarms)
    let coordinator2 = ReconciliationCoordinator(
        calendar: calendar, alarms: failing, permissions: FakePermissions(),
        ownership: ownership, overrides: FakeOverrideStore(), snapshots: FakeSnapshotWriter(),
        refresh: FakeRefreshScheduler(), clock: { at(2026, 12, 18, 9, 0) }
    )

    let outcome = await coordinator2.reconcile(config: config())

    #expect(outcome.failures.count == 1)
    #expect(ownership.records.count == 1, "Ownership must survive a failed state read")
    #expect(outcome.health == .needsAttention)
}

private final class FailingReadAlarms: AlarmScheduling, @unchecked Sendable {
    let inner: AlarmScheduling
    var failReads = true
    init(wrapping: AlarmScheduling) { inner = wrapping }
    var observedCapacityLimit: Int? { inner.observedCapacityLimit }
    func schedule(_ request: AlarmRequest) async throws -> UUID {
        try await inner.schedule(request)
    }
    func cancel(alarmID: String) throws { try inner.cancel(alarmID: alarmID) }
    func registeredAlarms() throws -> [String: RegisteredAlarmState] {
        if failReads { throw FakeError.registeredRead }
        return try inner.registeredAlarms()
    }
}

@Test func canceledEventAlarmIsCancelledOnNextReconcile() async {
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    _ = await c.reconcile(config: config())
    #expect(ownership.records.count == 1)

    // Event gets canceled in the calendar.
    var canceled = event(start: start)
    canceled = MeetingOccurrence(
        id: canceled.id, title: canceled.title, startDate: canceled.startDate,
        endDate: canceled.endDate, isAllDay: false, status: .canceled
    )
    calendar.occurrences = [canceled]

    let outcome = await c.reconcile(config: config())

    #expect(alarms.cancelled.count == 1, "Canceled event's alarm must be cancelled")
    #expect(ownership.records.isEmpty)
    #expect(outcome.lines.first?.decision == .excluded(.canceled))
    #expect(outcome.health == .healthy)
}

@Test func lostAlarmIsRearmedOnNextReconcile() async {
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    let first = await c.reconcile(config: config())
    let ownedID = ownership.records.first!.alarmID

    // AlarmKit loses the alarm; ownership survives.
    alarms.loseAlarm(ownedID)
    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 2, "Lost alarm must be re-armed (deterministic id)")
    #expect(outcome.verifiedAlarmCount == 1)
    #expect(first.failures.isEmpty)
    #expect(outcome.health == .healthy)
}

@Test func capacityOverflowIsReportedHonestly() async {
    let (c, calendar, alarms, _, ownership, _, snapshots, _) = makeCoordinator()
    alarms.observedCapacityLimit = 1
    calendar.occurrences = [
        event(id: "a", start: at(2026, 12, 18, 11)),
        event(id: "b", start: at(2026, 12, 18, 15)),
    ]

    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 1, "Only the nearest alarm fits")
    #expect(outcome.unscheduledCount == 1)
    #expect(outcome.unscheduledOccurrenceIDs == ["b"], "Nearest-first priority (FR-11)")
    #expect(outcome.health == .needsAttention)
    #expect(snapshots.written.last?.unscheduledCount == 1)
    // The unscheduled event must NOT be marked verified anywhere (FR-15).
    let lineB = outcome.lines.first { $0.id == "b" }
    #expect(lineB?.isVerified == false)
    #expect(lineB?.plannedAlarmDate == nil)
}

@Test func stoppedDismissalPreventsRearm() async throws {
    let (c, calendar, alarms, _, ownership, overrides, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    _ = await c.reconcile(config: config())
    #expect(ownership.records.count == 1)

    // User stopped the alarm (observed via AlarmKit updates by the app).
    let ownedID = ownership.records.first!.alarmID
    try await c.recordDismissal(occurrenceID: "occ-1", kind: .stopped)

    let outcome = await c.reconcile(config: config())

    #expect(ownership.records.isEmpty, "Stopped occurrence must be removed from ownership")
    #expect(alarms.cancelled.contains(ownedID), "Stopped alarm must be cancelled, not left registered")
    #expect(outcome.verifiedAlarmCount == 0)
    #expect(outcome.health == .healthy)
    #expect(outcome.lines.first?.isAlarmOffByUser == true, "FR-07 stop also reads as user-off")
}

@Test func leadTimeOverrideReschedulesTheAlarm() async {
    let (c, calendar, _, _, ownership, overrides, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    _ = await c.reconcile(config: config(lead: zeroLead))
    let originalID = ownership.records.first!.alarmID

    // User sets a 10-minute advance for this occurrence.
    overrides.overrides["occ-1"] = .leadTime(tenLead)

    let outcome = await c.reconcile(config: config(lead: zeroLead))

    #expect(outcome.health == .healthy)
    // Replacement: new alarm at start-10min, old one cancelled.
    let newExpected = AlarmIdentity.alarmID(occurrenceID: "occ-1", alarmDate: start.addingTimeInterval(-600))
    #expect(ownership.records.map(\.alarmID) == [newExpected.uuidString])
    #expect(ownership.records.count == 1)
    _ = originalID
    #expect(outcome.lines.first?.plannedAlarmDate == start.addingTimeInterval(-600))
}

@Test func failedReplaceCancelConvergesOnNextReconcile() async {
    // §6.3.6/7: replacement schedules first, cancels after; a failed cancel
    // must converge deterministically on the next pass (stale-duplicate rule).
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start1 = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start1)]
    _ = await c.reconcile(config: config())
    let oldID = ownership.records.first!.alarmID

    // Event moves to 15:00; the cancel of the old alarm will fail.
    let start2 = at(2026, 12, 18, 15)
    calendar.occurrences = [event(start: start2)]
    alarms.cancelFailures = [oldID]

    let second = await c.reconcile(config: config())
    #expect(second.failures.count == 1)
    #expect(ownership.records.count == 2, "Old record kept after failed cancel")

    // Next pass converges: extra stale record cancelled.
    alarms.cancelFailures = []
    let third = await c.reconcile(config: config())
    #expect(third.failures.isEmpty)
    #expect(ownership.records.count == 1)
    #expect(third.health == .healthy)
    let expectedNew = AlarmIdentity.alarmID(occurrenceID: "occ-1", alarmDate: start2)
    #expect(ownership.records.first?.alarmID == expectedNew.uuidString)
}

@Test func snapshotTitlesCanBeSuppressedForPrivacy() async {
    let (c, calendar, _, _, _, _, snapshots, _) = makeCoordinator()
    calendar.occurrences = [event(title: "Confidential 1:1", start: at(2026, 12, 18, 14))]

    let outcome = await c.reconcile(config: config(showsTitles: false))

    #expect(outcome.health == .healthy)
    #expect(snapshots.written.last?.meetings.first?.title == nil, "FR-17 generic-label mode: snapshot carries no title")
    #expect(outcome.lines.first?.title == "Confidential 1:1", "In-app agenda still shows the title")
}

/// Not asked yet, or iOS can't say. A real refusal: `CalendarAccessTests`.
@Test func unauthorizedAbortsHonestlyWithoutTouchingAlarms() async {
    let (c, _, alarms, permissions, ownership, _, snapshots, _) = makeCoordinator()
    permissions.calendarAccess = .undetermined

    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 0)
    #expect(ownership.records.isEmpty)
    #expect(snapshots.written.isEmpty)
    #expect(outcome.failures.count == 1)
    #expect(outcome.failures.first?.lowercased().contains("calendar") == true)
}

@Test func cancelOfAlreadyGoneAlarmIsIdempotentCleanup() async {
    // Real-device evidence (device test 2026-12-18): a fired one-time alarm
    // auto-dismisses and vanishes from AlarmKit; our cancel attempt then
    // throws "not found". The goal state (not registered) is ALREADY
    // achieved — this must be silent cleanup, not a permanent failure.
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    _ = await c.reconcile(config: config())
    let ownedID = ownership.records.first!.alarmID

    alarms.loseAlarm(ownedID)
    alarms.cancelFailures = [ownedID]
    calendar.occurrences = [] // occurrence left the horizon

    let outcome = await c.reconcile(config: config())

    #expect(outcome.failures.isEmpty, "Confirmed-gone cancel must not fail the reconcile")
    #expect(ownership.records.isEmpty, "Ownership record cleaned up (goal achieved)")
    #expect(outcome.health == .healthy)
}

@Test func cancelFailureWithAlarmStillRegisteredIsARealFailure() async {
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    _ = await c.reconcile(config: config())
    let ownedID = ownership.records.first!.alarmID

    // Cancel throws but the alarm is STILL registered → genuine failure,
    // record kept for retry (no silent data loss).
    alarms.cancelFailures = [ownedID]
    calendar.occurrences = []

    let outcome = await c.reconcile(config: config())

    #expect(outcome.failures.count == 1)
    #expect(ownership.records.count == 1)
    #expect(outcome.health == .needsAttention)
}

@Test func replaceWithGoneOldAlarmConvergesWithoutFailure() async {
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start1 = at(2026, 12, 18, 14)
    let start2 = at(2026, 12, 18, 15)
    calendar.occurrences = [event(start: start1)]
    _ = await c.reconcile(config: config())
    let oldID = ownership.records.first!.alarmID

    // Event moves; the old alarm already vanished from AlarmKit; the
    // replace's cancel phase throws.
    alarms.loseAlarm(oldID)
    alarms.cancelFailures = [oldID]
    calendar.occurrences = [event(start: start2)]

    let outcome = await c.reconcile(config: config())

    #expect(outcome.failures.isEmpty)
    #expect(outcome.health == .healthy)
    #expect(ownership.records.count == 1, "Only the new alarm remains owned")
    let expectedNew = AlarmIdentity.alarmID(occurrenceID: "occ-1", alarmDate: start2)
    #expect(ownership.records.first?.alarmID == expectedNew.uuidString)
}

@Test func perOccurrenceDisableExcludesFromNextReconcile() async throws {
    // FR-08 per-meeting toggle: disabling an alarm removes the occurrence
    // from the desired plan; the next reconcile cancels its alarm.
    let (c, calendar, alarms, _, ownership, overrides, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    _ = await c.reconcile(config: config())
    #expect(ownership.records.count == 1)

    try await c.setOverride(.disabled, for: "occ-1")
    let outcome = await c.reconcile(config: config())

    #expect(alarms.cancelled.count == 1)
    #expect(ownership.records.isEmpty)
    #expect(outcome.verifiedAlarmCount == 0)
    #expect(outcome.health == .healthy)
    #expect(overrides.overrides["occ-1"] == .disabled, "Override is durable (FR-08)")
    #expect(outcome.lines.first?.isAlarmOffByUser == true, "UI can distinguish user-off from gap")
}

@Test func reEnablingClearedOverrideRearmsTheAlarm() async throws {
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    _ = await c.reconcile(config: config())
    let firstID = ownership.records.first!.alarmID

    try await c.setOverride(.disabled, for: "occ-1")
    _ = await c.reconcile(config: config())
    #expect(ownership.records.isEmpty)

    // User re-enables: clearing the override puts it back in the plan.
    try await c.setOverride(nil, for: "occ-1")
    let outcome = await c.reconcile(config: config())

    #expect(outcome.verifiedAlarmCount == 1)
    #expect(outcome.health == .healthy)
    // Deterministic identity re-arms the SAME id (no duplicate possible).
    #expect(ownership.records.first?.alarmID == firstID)
}

@Test func pausedReconcileCancelsAllOwnedAlarmsAndWritesPausedSnapshot() async {
    // §6.3.6: explicit pause is a cleanup condition — desired stays empty,
    // the diff cancels every owned alarm, and the snapshot says "paused".
    let (c, calendar, alarms, _, ownership, _, snapshots, refresh) = makeCoordinator()
    calendar.occurrences = [
        event(id: "a", start: at(2026, 12, 18, 11)),
        event(id: "b", start: at(2026, 12, 18, 15)),
    ]
    _ = await c.reconcile(config: config())
    #expect(ownership.records.count == 2)
    #expect(refresh.requestCount == 1)

    var pausedConfig = config()
    pausedConfig.paused = true
    let outcome = await c.reconcile(config: pausedConfig)

    #expect(ownership.records.isEmpty, "Pause cancels all owned alarms")
    #expect(alarms.cancelled.count == 2)
    #expect(outcome.verifiedAlarmCount == 0)
    #expect(outcome.health == .paused)
    #expect(snapshots.written.last?.health == .paused)
    #expect(snapshots.written.last?.meetings.map(\.alarmState) == [.off, .off])
    #expect(snapshots.written.last?.meetings.map(\.isPaused) == [true, true])
    #expect(refresh.requestCount == 1, "Paused app must not keep the refresh loop busy")

    var turnedOff = pausedConfig
    turnedOff.isTurnedOff = true
    _ = await c.reconcile(config: turnedOff)
    #expect(snapshots.written.last?.meetings.map(\.isPaused) == [nil, nil], "Off on this device isn't a pause")

    pausedConfig.refreshesWhilePaused = true
    _ = await c.reconcile(config: pausedConfig)
    #expect(refresh.requestCount == 2, "Another device may resume, so checks go on")
}

@Test func pausedStillReadsCalendarForAnInformativeAgenda() async {
    let (c, calendar, _, _, _, _, _, _) = makeCoordinator()
    calendar.occurrences = [event(start: at(2026, 12, 18, 14))]
    _ = await c.reconcile(config: config())

    var pausedConfig = config()
    pausedConfig.paused = true
    let outcome = await c.reconcile(config: pausedConfig)

    #expect(calendar.fetchCount == 2, "Calendar is still read while paused")
    #expect(outcome.lines.count == 1, "Agenda stays informative while paused")
    #expect(outcome.lines.first?.isAlarmOffByUser == true, "Paused state reads as alarm-off, not as a gap")
    #expect(outcome.lines.first?.isSilencedByPause == true, "The UI can say the pause is why")
}

@Test func resumeAfterPauseRearmsTheSameAlarms() async {
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [event(start: start)]
    let first = await c.reconcile(config: config())
    let firstID = ownership.records.first!.alarmID
    #expect(first.verifiedAlarmCount == 1)

    var pausedConfig = config()
    pausedConfig.paused = true
    _ = await c.reconcile(config: pausedConfig)
    #expect(ownership.records.isEmpty)

    let resumed = await c.reconcile(config: config())
    #expect(resumed.verifiedAlarmCount == 1)
    #expect(ownership.records.first?.alarmID == firstID, "Deterministic identity re-arms the same alarm")
    #expect(alarms.scheduleCount == 2)
}

@Test func calendarSelectionIsPassedThroughToTheAdapter() async {
    let (c, calendar, _, _, _, _, _, _) = makeCoordinator()
    calendar.occurrences = [event(start: at(2026, 12, 18, 14))]

    _ = await c.reconcile(config: config())
    #expect(calendar.lastCalendarIDs == nil, "nil selection = all calendars")

    var filtered = config()
    filtered.calendarIDs = ["cal-1", "cal-2"]
    _ = await c.reconcile(config: filtered)
    #expect(calendar.lastCalendarIDs == ["cal-1", "cal-2"])
}

@Test func emptyCalendarWritesHealthyEmptySnapshot() async {
    let (c, _, _, _, _, _, snapshots, _) = makeCoordinator()

    let outcome = await c.reconcile(config: config())

    #expect(outcome.health == .healthy)
    #expect(outcome.verifiedAlarmCount == 0)
    #expect(snapshots.written.last?.meetings.isEmpty == true)
    #expect(snapshots.written.last?.coverageEnd == nil)
}

// MARK: - G0 slice: grouped alarms (widget-design §15)
//
// Meetings due at the same moment share ONE alarm (§15.1). These
// scenarios drive the full coordinator pipeline with DI fakes: one group
// alarm per block, group-identity verification, schedule-first replacement
// ordering, whole-block stop dismissal, privacy re-arm, and capacity
// overflow mapped to ALL member occurrence IDs. Fictional fixtures only.

/// Two meetings that start together, so they ring together.
private func meetingsDueTogether(prefix: String = "occ") -> [MeetingOccurrence] {
    let start = at(2026, 12, 18, 14)
    return [
        MeetingOccurrence(id: "\(prefix)-a", title: "Fictional A", startDate: start, endDate: start.addingTimeInterval(3600), isAllDay: false),
        MeetingOccurrence(id: "\(prefix)-b", title: "Fictional B", startDate: start, endDate: start.addingTimeInterval(5400), isAllDay: false),
    ]
}

@Test func meetingsDueTogetherShareOneAlarm() async {
    // ONE alarm fires for both meetings, presenting both names, verified once (§15.2.6:
    // a group counts once), with both members carried in ONE ownership
    // record and correlated in the snapshot via the v3 group key.
    let (c, calendar, alarms, _, ownership, _, snapshots, _) = makeCoordinator()
    let block = meetingsDueTogether()
    calendar.occurrences = block
    let start = block[0].startDate

    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 1, "ONE alarm fires for both")
    #expect(ownership.records.count == 1)
    #expect(ownership.records.first?.occurrenceIDs == ["occ-a", "occ-b"], "Ownership maps one alarm → many occurrences")
    #expect(outcome.verifiedAlarmCount == 1, "A group counts once (§15.2.6)")
    #expect(outcome.health == .healthy)
    // Presented title: joined member names, chronological (§15.3).
    let groupID = ownership.records.first!.alarmID
    #expect(alarms.presentedTitles[groupID] == "Fictional A · Fictional B")
    // The identity is the deterministic v2 group identity.
    #expect(groupID == AlarmIdentity.groupAlarmID(memberIDs: ["occ-a", "occ-b"], alarmDate: start, titleFingerprint: "Fictional A · Fictional B").uuidString)
    // Snapshot: both members, correlated by the opaque group key (v3).
    let snapshot = snapshots.written.last
    #expect(snapshot?.meetings.count == 2)
    #expect(snapshot?.meetings.allSatisfy { $0.alarmGroupKey == groupID } == true)
    #expect(snapshot?.meetings.allSatisfy { $0.alarmDate == start } == true, "Grouped entries show the group fire moment")
    #expect(snapshot?.verifiedAlarmCount == 1)
    // Agenda stays per-occurrence (FR-14); both lines verify via the group.
    #expect(outcome.lines.allSatisfy { $0.isVerified } == true)
    #expect(outcome.lines.allSatisfy { $0.plannedAlarmDate == start } == true)

    // Idempotent under grouping: the second reconcile keeps, never re-schedules.
    let second = await c.reconcile(config: config())
    #expect(alarms.scheduleCount == 1, "Idempotent reconcile must not re-schedule the group")
    #expect(second.health == .healthy)
    #expect(second.verifiedAlarmCount == 1)
}

@Test func memberCancelledReplacesTheGroupAlarmScheduleFirst() async {
    // §15.7: member cancelled → group replaced, with FR-12 ordering
    // asserted: the new singleton alarm is scheduled BEFORE the old group
    // alarm is cancelled (a failed replacement must not lose coverage).
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let block = meetingsDueTogether()
    calendar.occurrences = block
    _ = await c.reconcile(config: config())
    let groupID = ownership.records.first!.alarmID

    // B gets canceled in the calendar; A remains (now a singleton).
    calendar.occurrences = [
        block[0],
        MeetingOccurrence(id: "occ-b", title: "Fictional B", startDate: block[1].startDate, endDate: block[1].endDate, isAllDay: false, status: .canceled),
    ]

    let outcome = await c.reconcile(config: config())

    #expect(outcome.health == .healthy)
    let singletonID = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: block[0].startDate).uuidString
    // The events log is cumulative (the first reconcile scheduled the
    // group alarm); assert the LAST reconcile's ordering: schedule-first,
    // cancel-after (FR-12).
    #expect(Array(alarms.events.suffix(2)) == ["schedule:\(singletonID)", "cancel:\(groupID)"], "Schedule-first, cancel-after (FR-12)")
    #expect(ownership.records.count == 1)
    #expect(ownership.records.first?.occurrenceIDs == ["occ-a"])
    #expect(ownership.records.first?.alarmID == singletonID, "The singleton reverts to its v1 identity (§15.2.3)")
}

@Test func memberMovedToAnotherTimeGetsItsOwnAlarm() async {
    // §15.7: a member moved to another time → the group splits into
    // two alarms; the old group alarm is cancelled exactly once.
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let block = meetingsDueTogether()
    calendar.occurrences = block
    _ = await c.reconcile(config: config())

    // B moves to 18:00.
    calendar.occurrences = [
        block[0],
        MeetingOccurrence(id: "occ-b", title: "Fictional B", startDate: at(2026, 12, 18, 18), endDate: at(2026, 12, 18, 19), isAllDay: false),
    ]

    let outcome = await c.reconcile(config: config())

    #expect(outcome.health == .healthy)
    #expect(ownership.records.count == 2, "The block splits into two alarms")
    let idA = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: block[0].startDate).uuidString
    let idB = AlarmIdentity.alarmID(occurrenceID: "occ-b", alarmDate: at(2026, 12, 18, 18)).uuidString
    #expect(Set(ownership.records.map(\.alarmID)) == [idA, idB])
    #expect(alarms.cancelled.count == 1, "The old group alarm is cancelled exactly once")
}

@Test func disabledMemberRegroupsTheBlockToASingleton() async throws {
    // §15.2.8 / §15.7: turning one member's alarm off (FR-08) removes it
    // before grouping; the block re-forms around the remaining member.
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let block = meetingsDueTogether()
    calendar.occurrences = block
    _ = await c.reconcile(config: config())
    let groupID = ownership.records.first!.alarmID

    try await c.setOverride(.disabled, for: "occ-b")
    let outcome = await c.reconcile(config: config())

    #expect(outcome.health == .healthy)
    let singletonID = AlarmIdentity.alarmID(occurrenceID: "occ-a", alarmDate: block[0].startDate).uuidString
    #expect(ownership.records.count == 1)
    #expect(ownership.records.first?.alarmID == singletonID)
    #expect(ownership.records.first?.occurrenceIDs == ["occ-a"])
    // Last reconcile only (the log is cumulative): regroup = replace the
    // group alarm with the surviving singleton, schedule-first (FR-12).
    #expect(Array(alarms.events.suffix(2)) == ["schedule:\(singletonID)", "cancel:\(groupID)"])
    #expect(outcome.lines.first { $0.id == "occ-b" }?.isAlarmOffByUser == true, "The UI distinguishes user-off from gap")
}

@Test func stoppedGroupAlarmRecordsDismissalsForEveryMember() async throws {
    // §15.2.7 whole-block stop: the group alarm is the ONLY alarm its
    // members have, so a stop must dismiss EVERY member occurrence —
    // otherwise the next reconcile would re-arm the block for the
    // remaining members, violating "stopped ⇒ never rearm" (FR-07).
    final class Clock: @unchecked Sendable { var now = at(2026, 12, 18, 9) }
    let clock = Clock()
    let (c, calendar, alarms, _, ownership, overrides, _, _) = makeCoordinator(now: { clock.now })
    let block = meetingsDueTogether()
    calendar.occurrences = block
    _ = await c.reconcile(config: config(lead: tenLead))
    let groupID = ownership.records.first!.alarmID

    // Stopped when it rang, 10 minutes before the meetings.
    clock.now = at(2026, 12, 18, 13, 50).addingTimeInterval(5)
    // A stop surfaces as the alarm DISAPPEARING (no .stopped state in
    // AlarmKit); the observer maps alarmID → ownership → members.
    alarms.loseAlarm(groupID)
    try await c.recordDismissals(forStoppedAlarm: groupID, kind: .stopped)

    #expect(Set(overrides.dismissals.map(\.occurrenceID)) == ["occ-a", "occ-b"])
    #expect(overrides.dismissals.allSatisfy { $0.kind == .stopped } == true)

    // Never re-arm: with both members dismissed the desired plan is
    // empty; the stale group record is cleaned up, and further passes
    // schedule nothing.
    let outcome = await c.reconcile(config: config(lead: tenLead))
    #expect(outcome.health == .healthy)
    #expect(outcome.verifiedAlarmCount == 0)
    #expect(ownership.records.isEmpty)

    let again = await c.reconcile(config: config(lead: tenLead))
    #expect(alarms.scheduleCount == 1, "A stopped block is never rearmed (FR-07)")
    #expect(again.health == .healthy)
}

@Test func privacyToggleRearmsGroupAlarmsWithTheGenericTitle() async {
    // §15.3: the generic-title option flows through the title fingerprint
    // into the group identity → new identity → the group alarm re-arms
    // with the generic label "Meeting" (the Settings toggle already
    // triggers an immediate reconcile).
    let (c, calendar, alarms, _, ownership, _, snapshots, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    calendar.occurrences = [
        MeetingOccurrence(id: "occ-a", title: "Confidential A", startDate: start, endDate: start.addingTimeInterval(3600), isAllDay: false),
        MeetingOccurrence(id: "occ-b", title: "Confidential B", startDate: start, endDate: start.addingTimeInterval(5400), isAllDay: false),
    ]
    _ = await c.reconcile(config: config())
    let namedGroupID = ownership.records.first!.alarmID

    let outcome = await c.reconcile(config: config(showsTitles: false))

    #expect(outcome.health == .healthy)
    let genericID = AlarmIdentity.groupAlarmID(
        memberIDs: ["occ-a", "occ-b"], alarmDate: start, titleFingerprint: AlarmTitleComposer.genericTitle
    ).uuidString
    #expect(namedGroupID != genericID, "The privacy toggle changes the group identity")
    #expect(ownership.records.first?.alarmID == genericID)
    #expect(alarms.presentedTitles[genericID] == AlarmTitleComposer.genericTitle, "The re-armed alarm presents no names")
    #expect(alarms.cancelled.contains(namedGroupID), "The named-title alarm is replaced")
    // Snapshot stays title-free in privacy mode; the opaque key remains
    // (it carries no content — PR-05).
    #expect(snapshots.written.last?.meetings.allSatisfy { $0.title == nil } == true)
    #expect(snapshots.written.last?.meetings.allSatisfy { $0.alarmGroupKey == genericID } == true)
}

@Test func groupAlarmLostFromAlarmKitIsRearmedViaGroupIdentity() async {
    // §15.7 snapshot verification via group identity: the member is
    // verified iff the GROUP alarm's identity is registered; a lost group
    // alarm re-arms with the SAME deterministic ID.
    let (c, calendar, alarms, _, ownership, _, snapshots, _) = makeCoordinator()
    calendar.occurrences = meetingsDueTogether()
    let first = await c.reconcile(config: config())
    let groupID = ownership.records.first!.alarmID
    #expect(first.verifiedAlarmCount == 1)

    // AlarmKit loses the group alarm; ownership survives.
    alarms.loseAlarm(groupID)
    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 2, "Lost group alarm is re-armed (same deterministic ID)")
    #expect(ownership.records.first?.alarmID == groupID)
    #expect(outcome.verifiedAlarmCount == 1)
    #expect(snapshots.written.last?.meetings.allSatisfy { $0.alarmGroupKey == groupID } == true)
}

@Test func capacityOverflowUnschedulesWholeGroupsToAllMemberIDs() async {
    // §15.2.5: one slot per GROUP. Overflow unschedules the WHOLE group
    // and maps it to ALL member occurrence IDs — a partial group is never
    // presented as armed (FR-11/FR-15).
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    alarms.observedCapacityLimit = 1
    let later = at(2026, 12, 18, 18)
    calendar.occurrences = meetingsDueTogether() + [
        MeetingOccurrence(id: "occ-c", title: "Fictional C", startDate: later, endDate: later.addingTimeInterval(3600), isAllDay: false),
        MeetingOccurrence(id: "occ-d", title: "Fictional D", startDate: later, endDate: later.addingTimeInterval(5400), isAllDay: false),
    ]

    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 1, "Only the nearest GROUP fits (one slot per group)")
    #expect(outcome.unscheduledCount == 1)
    #expect(outcome.unscheduledOccurrenceIDs == ["occ-c", "occ-d"], "Overflow maps to ALL member IDs (honest gaps)")
    #expect(outcome.health == .needsAttention)
    for id in ["occ-c", "occ-d"] {
        let line = outcome.lines.first { $0.id == id }
        #expect(line?.isVerified == false)
        #expect(line?.plannedAlarmDate == nil, "An unscheduled member shows no planned alarm")
    }
}

@Test func singletonAlarmsSurviveTheUpgradeUntouched() async {
    // §15.2.9 upgrade continuity: a pre-G0 singleton alarm (v1 identity,
    // legacy single-occurrence record) keeps its alarm — no mass re-arm.
    let (c, calendar, alarms, _, ownership, _, _, _) = makeCoordinator()
    let start = at(2026, 12, 18, 14)
    let legacyID = AlarmIdentity.alarmID(occurrenceID: "occ-1", alarmDate: start)
    ownership.records = [OwnershipRecord(alarmID: legacyID.uuidString, occurrenceID: "occ-1", alarmDate: start)]
    alarms.seedRegistered(id: legacyID, date: start)
    calendar.occurrences = [event(start: start)]

    let outcome = await c.reconcile(config: config())

    #expect(alarms.scheduleCount == 0, "No re-arm: the owned alarm still matches (v1 identity)")
    #expect(ownership.records.count == 1)
    #expect(ownership.records.first?.alarmID == legacyID.uuidString)
    #expect(outcome.verifiedAlarmCount == 1)
    #expect(outcome.health == .healthy)
}

/// An event without a time zone keeps its hour on the wall, so its moment
/// moves when the device travels.
@Test func aNewStartAfterATimeZoneChangeMovesTheAlarm() async throws {
    func nine(in zone: String) -> Date {
        gregorian(in: zone).date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
    }
    let calendar = FakeCalendar()
    calendar.occurrences = [event(start: nine(in: "Europe/Berlin"))]
    let (c, _, alarms, _, ownership, _, _, _) = makeCoordinator(calendar: calendar)
    _ = await c.reconcile(config: config())
    let old = try #require(try alarms.registeredAlarmIDs().first)

    calendar.occurrences = [event(start: nine(in: "America/New_York"))]
    let outcome = await c.reconcile(config: config())

    #expect(alarms.cancelled == [old])
    #expect(try alarms.registeredAlarmIDs().count == 1)
    #expect(ownership.records.map(\.alarmDate) == [nine(in: "America/New_York")])
    #expect(outcome.verifiedAlarmCount == 1)
}
