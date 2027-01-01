import Foundation
import Testing
@testable import MeetingAlarmCore

// Every check compares the alarms iOS holds with the meetings and repairs the
// difference. Fakes live in CoordinatorTests.

private let start = fixtureDate(2026, 12, 18, 14)

private final class Clock: @unchecked Sendable {
    var now = start.addingTimeInterval(-7200)
}

private final class SentReports: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [ProblemReport] = []
    func add(_ report: ProblemReport) { lock.withLock { reports.append(report) } }
    var all: [ProblemReport] { lock.withLock { reports } }
}

private struct Rig {
    let clock = Clock()
    let calendar = FakeCalendar()
    let alarms = FakeAlarms()
    let ownership = FakeOwnershipStore()
    let overrides = FakeOverrideStore()
    let snapshots = FakeSnapshotWriter()
    let reports = SentReports()
    let coordinator: ReconciliationCoordinator

    init(_ occurrences: [MeetingOccurrence] = [meeting()]) {
        calendar.occurrences = occurrences
        coordinator = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: FakePermissions(), ownership: ownership,
            overrides: overrides, snapshots: snapshots, refresh: FakeRefreshScheduler(),
            clock: { [clock] in clock.now },
            report: { [reports] in reports.add($0) })
    }

    func run(paused: Bool = false) async -> ReconciliationOutcome {
        await coordinator.reconcile(config: ReconciliationConfiguration(leads: LeadPolicy(defaults: [.atStart]), paused: paused))
    }

    var held: Set<String> { Set(((try? alarms.registeredAlarms()) ?? [:]).keys) }
}

private func meeting(_ id: String = "a", at date: Date = start) -> MeetingOccurrence {
    timedOccurrence(id: id, title: "Fictional \(id)", start: date, end: date.addingTimeInterval(1800))
}

// Owner's phone, 2026-12-22: meetings rang twice, because 29 alarms from before
// 2026-12-19 were still set beside the new ones.
@Test func leftoverAlarmsAreRemovedAtTheNextCheck() async throws {
    let rig = Rig()
    _ = await rig.run()
    let own = rig.held
    rig.alarms.seedRegistered(id: UUID(), date: start)
    rig.alarms.seedRegistered(id: UUID(), date: start.addingTimeInterval(3600))

    let outcome = await rig.run()

    #expect(rig.held == own)
    #expect(outcome.health == .healthy)
    #expect(outcome.failures.isEmpty)
    #expect(outcome.verifiedAlarmCount == 1)
    #expect(rig.alarms.scheduleCount == 1, "The right alarm is left alone")
    #expect(rig.overrides.dismissals.isEmpty, "Removing a leftover is not a stop")
}

@Test func leftoversAreRemovedEvenWithoutAnyRecords() async {
    let rig = Rig([])
    rig.alarms.seedRegistered(id: UUID(), date: start)
    _ = await rig.run()
    #expect(rig.held.isEmpty)
}

@Test func ringingAndSnoozedAlarmsAreNeverLeftovers() async {
    let rig = Rig([])
    let snoozed = UUID()
    rig.alarms.seedRegistered(id: snoozed, date: start)
    rig.alarms.activeIDs = [snoozed.uuidString]
    for paused in [false, true] {
        _ = await rig.run(paused: paused)
        #expect(rig.held == [snoozed.uuidString])
    }
}

/// The records were lost, but the alarm is right: it only needs its record.
@Test func aRightAlarmWithoutARecordIsAdopted() async throws {
    let rig = Rig()
    _ = await rig.run()
    let id = try #require(rig.held.first)
    rig.ownership.records = []

    let outcome = await rig.run()

    #expect(rig.alarms.scheduleCount == 1)
    #expect(rig.alarms.cancelled.isEmpty)
    #expect(rig.ownership.records.map(\.alarmID) == [id])
    #expect(outcome.verifiedAlarmCount == 1)

    // Its stop counts again, too.
    rig.clock.now = start
    rig.alarms.loseAlarm(id)
    #expect(await rig.coordinator.alarmsDisappeared([id], selfCancelled: []) == 1)
    #expect(rig.overrides.dismissals.map(\.occurrenceID) == ["a"])
}

@Test func leftoversDontTakeSlotsFromMeetings() async {
    let rig = Rig()
    rig.alarms.hiddenLimit = 2
    rig.alarms.observedCapacityLimit = 2
    for _ in 0..<2 { rig.alarms.seedRegistered(id: UUID(), date: start) }
    let outcome = await rig.run()
    #expect(outcome.unscheduledCount == 0)
    #expect(outcome.verifiedAlarmCount == 1)
    #expect(rig.held.count == 1)
}

@Test func anAlarmIOSDidNotKeepIsSetAgainInTheSameCheck() async {
    let rig = Rig()
    rig.alarms.silentlyDropped = 1
    let outcome = await rig.run()
    #expect(outcome.lines.first?.isVerified == true)
    #expect(outcome.health == .healthy)
    #expect(outcome.failures.isEmpty)
}

@Test func anAlarmThatCannotBeSetIsAWarning() async {
    let rig = Rig()
    rig.alarms.silentlyDropped = .max
    let outcome = await rig.run()
    #expect(outcome.health == .needsAttention)
    #expect(outcome.failures == ["1 alarm couldn't be set."])
    #expect(outcome.verifiedAlarmCount == 0)
    #expect(rig.snapshots.written.last?.health == .needsAttention)
}

@Test func aFailureThatPassesIsRepairedQuietly() async {
    let rig = Rig()
    let leftover = UUID()
    rig.alarms.seedRegistered(id: leftover, date: start)
    rig.alarms.cancelFailuresOnce = [leftover.uuidString]
    let outcome = await rig.run()
    #expect(outcome.failures.isEmpty)
    #expect(!rig.held.contains(leftover.uuidString))
}

@Test func aLeftoverThatCannotBeRemovedIsAWarning() async {
    let rig = Rig()
    let leftover = UUID()
    rig.alarms.seedRegistered(id: leftover, date: start)
    rig.alarms.cancelFailures = [leftover.uuidString]
    let outcome = await rig.run()
    #expect(outcome.failures == ["1 old alarm couldn't be removed and may still ring."])
    #expect(outcome.lines.first?.isVerified == true)
}

/// Time passes while alarms are set. One that rang and was stopped meanwhile
/// must not come back in the second try.
@Test func theSecondTryLeavesAlarmsAloneThatBecameDue() async {
    let rig = Rig([meeting("a"), meeting("b", at: start.addingTimeInterval(3600))])
    rig.clock.now = start.addingTimeInterval(-1)
    rig.alarms.silentlyDropped = 2
    rig.alarms.onSchedule = { [clock = rig.clock] in clock.now = start.addingTimeInterval(1) }
    let outcome = await rig.run()
    #expect(rig.alarms.scheduleCount == 3, "Only the later one is set again")
    #expect(outcome.failures.isEmpty)
    #expect(rig.ownership.records.count == 2, "Still known, so its stop can be recorded")
}

// MARK: Warnings

private var berlin: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}

private func local(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Test(arguments: [
    (local(18, 9), local(18, 21)), // 12 hours later
    (local(18, 9, 59), local(18, 21, 59)),
    (local(18, 10), local(19, 8)), // not at night
    (local(18, 14), local(19, 8)),
    (local(18, 20, 30), local(19, 8, 30)),
    (local(18, 23), local(19, 11)),
    (local(31, 14), berlin.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 8))!),
])
func aMissedCheckIsReportedAfterTwelveHoursButNotAtNight(checked: Date, warned: Date) {
    #expect(CheckWarnings.overdueDate(lastCheck: checked, calendar: berlin) == warned)
}

private func outcome(_ health: SnapshotHealth = .healthy, checked: Date? = local(18, 9), failures: [String] = []) -> ReconciliationOutcome {
    ReconciliationOutcome(
        lines: [], unscheduledOccurrenceIDs: [], lastCalendarReadAt: checked, lastReconciliationAt: checked,
        verifiedAlarmCount: 0, unscheduledCount: 0, coverageEnd: nil, health: health, failures: failures)
}

@Test func warningsFollowTheResultOfACheck() {
    let healthy = CheckWarnings(outcome: outcome(), pausedOpenEnded: false, calendar: berlin)
    #expect(healthy == CheckWarnings(problem: nil, overdue: .at(local(18, 21))))

    let failed = CheckWarnings(outcome: outcome(.needsAttention, failures: ["A.", "B."]), pausedOpenEnded: false, calendar: berlin)
    #expect(failed == CheckWarnings(problem: "A. B.", overdue: .at(local(18, 21))))

    // A check that couldn't read the calendar must not postpone the warning.
    let aborted = CheckWarnings(outcome: outcome(.needsAttention, checked: nil, failures: ["A."]), pausedOpenEnded: false, calendar: berlin)
    #expect(aborted == CheckWarnings(problem: "A.", overdue: .unchanged))

    // Nothing is expected to ring, and no checks run, until alarms resume.
    let paused = CheckWarnings(outcome: outcome(.paused), pausedOpenEnded: true, calendar: berlin)
    #expect(paused == CheckWarnings(problem: nil, overdue: .none))
}

// MARK: - Problem reports (PR-09)

@Test(arguments: [false, true])
func disappearanceReportDistinguishesStreamFromRegistry(removed: Bool) async throws {
    let rig = Rig()
    _ = await rig.run()
    let id = try #require(rig.held.first)
    if removed { rig.alarms.loseAlarm(id) }
    #expect(await rig.coordinator.alarmsDisappeared([id], selfCancelled: []) == 1)
    let report = try #require(rig.reports.all.first)
    #expect(report.problem == .alarmsVanished)
    #expect(report.count == 1)
    #expect(report.alarmReadback == .missing(removed ? 1 : 0))
    let result = await rig.run()
    #expect(result.verifiedAlarmCount == 1)
    #expect(rig.overrides.dismissals.isEmpty)
}

@Test func aFailedDisappearanceReadbackIsNotCountedAsLoss() async throws {
    let rig = Rig()
    _ = await rig.run()
    let id = try #require(rig.held.first)
    rig.alarms.registeredReadError = .registeredRead
    #expect(await rig.coordinator.alarmsDisappeared([id], selfCancelled: []) == 1)
    let report = try #require(rig.reports.all.first)
    #expect(report.problem == .alarmsVanished)
    #expect(report.alarmReadback == .unavailable)
}

@Test func alarmsThatStayWrongAreReportedWithTheCause() async {
    let rig = Rig()
    let leftover = UUID()
    rig.alarms.seedRegistered(id: leftover, date: start)
    rig.alarms.cancelFailures = [leftover.uuidString]
    _ = await rig.run()
    #expect(rig.reports.all == [ProblemReport(.alarmsNotRemoved, count: 1, error: FakeError.cancel)])
}

@Test func anAlarmTheSystemDropsIsReported() async {
    let rig = Rig()
    rig.alarms.silentlyDropped = .max
    _ = await rig.run()
    #expect(rig.reports.all == [ProblemReport(.alarmsNotSet, count: 1)])
}

@Test func anUnreadableCalendarIsReported() async {
    let rig = Rig()
    rig.calendar.fetchError = FakeError.calendarRead
    _ = await rig.run()
    #expect(rig.reports.all == [ProblemReport(.calendarNotRead, error: FakeError.calendarRead)])
}

@Test func goodAndRepairedChecksReportNothing() async {
    let rig = Rig()
    let leftover = UUID()
    rig.alarms.seedRegistered(id: leftover, date: start)
    rig.alarms.cancelFailuresOnce = [leftover.uuidString]
    _ = await rig.run()
    _ = await rig.run()
    #expect(rig.reports.all.isEmpty)
}

@Test func aReportNeverQuotesTheError() {
    let error = NSError(domain: "Fictional", code: 7, userInfo: [NSLocalizedDescriptionKey: "Salary talk with Alex"])
    let report = ProblemReport(.alarmsNotSet, count: 2, error: error)
    #expect(report.errorDomain == "Fictional")
    #expect(report.errorCode == 7)
    #expect(!String(describing: report).contains("Alex"))
}
