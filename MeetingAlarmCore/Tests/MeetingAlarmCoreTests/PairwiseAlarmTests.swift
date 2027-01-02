import Foundation
import Testing
@testable import MeetingAlarmCore

// Combinations of meeting types, overlaps, lead times, settings and user
// choices, run through the whole coordinator. Rows come from `Pairwise`; the
// expected alarms are worked out separately below, one meeting at a time.
// Fictional fixtures only.

private let start = fixtureDate(2026, 12, 18, 14) // a Friday
private let gregorian = Calendar(identifier: .gregorian)
private func minutes(_ count: Int) -> TimeInterval { TimeInterval(count) * 60 }
private func m(_ count: Int) -> LeadTime { try! LeadTime(minutes: count) }

// MARK: - Factors

private enum Kind: CaseIterable {
    case plain, accepted, tentative, unanswered, declined, canceled, allDay, markedFree, keyword, alone
}

/// When a meeting runs, in minutes from A's 14:00 start. A lasts an hour.
private enum Position: CaseIterable {
    case sameTime, sameStartLonger, sameStartNoLength, startsInside, nested, noLengthInside, oneLeadLater
    case startsAsAEnds, endsAsAStarts, startsBeforeAndCovers, wellAfter, nextDay, beyondHorizon

    var range: (from: Int, to: Int) {
        switch self {
        case .sameTime: (0, 60)
        case .sameStartLonger: (0, 90)
        case .sameStartNoLength: (0, 0)
        case .startsInside: (30, 90)
        case .nested: (15, 45)
        case .noLengthInside: (30, 30)
        case .oneLeadLater: (10, 40)
        case .startsAsAEnds: (60, 120)
        case .endsAsAStarts: (-30, 0)
        case .startsBeforeAndCovers: (-30, 90)
        case .wellAfter: (120, 150)
        case .nextDay: (1440, 1470)
        case .beyondHorizon: (8 * 1440, 8 * 1440 + 30)
        }
    }
}

private enum Choice: CaseIterable {
    case none, off, fiveMinutes, halfHour, on, onWithFiveMinutes

    var override: OccurrenceOverride? {
        switch self {
        case .none: nil
        case .off: .disabled
        case .fiveMinutes: .leadTime(m(5))
        case .halfHour: .leadTime(m(30))
        case .on: .enabled(nil)
        case .onWithFiveMinutes: .enabled(m(5))
        }
    }
}

private enum Hours: CaseIterable {
    case any, fromHalfPastTwo, notOnFridays

    var workingHours: WorkingHours? {
        switch self {
        case .any: nil
        case .fromHalfPastTwo: WorkingHours(startMinute: 14 * 60 + 30, endMinute: 20 * 60, weekdays: Set(1...7))
        case .notOnFridays: WorkingHours(startMinute: 0, endMinute: 24 * 60, weekdays: [1, 2, 3, 4, 5, 7])
        }
    }
}

private struct Scenario: CustomStringConvertible {
    static let leads = [[0], [10], [10, 0], [30, 10, 0]]
    static let alerts = [[], [10], [30, 0]]
    /// Minutes from A's start: well before, between A's alarms, at its
    /// start, and while it runs.
    static let nows = [-120, -5, 0, 20]

    static let sizes = [
        Kind.allCases.count, Kind.allCases.count, Position.allCases.count, Position.allCases.count,
        leads.count, Choice.allCases.count, Choice.allCases.count, 2, alerts.count, 2,
        2, 2, 2, Hours.allCases.count, nows.count, 2, 2, 2, 2, 2,
    ]

    /// Every value of every factor.
    static let everything = sizes.map { Array(0..<$0) }
    /// Only values that let a meeting ring. In `everything`, one exclusion
    /// is enough to silence a row and hide how the meetings interact.
    static let everyoneRings: [[Int]] = {
        var values = everything
        let ringing = Kind.allCases.indices.filter { [.plain, .accepted, .tentative, .unanswered, .markedFree, .alone, .declined, .allDay].contains(Kind.allCases[$0]) }
        values[0] = ringing
        values[1] = ringing
        for position in [2, 3] { values[position].removeAll { Position.allCases[$0] == .beyondHorizon } }
        for choice in [5, 6] { values[choice].removeAll { Choice.allCases[$0] == .off } }
        values[10] = [1] // tentative and free meetings ring
        values[11] = [1]
        values[12] = [0] // no need for others, any hour, before the start
        values[13] = [0]
        values[14] = [0, 1]
        values[15] = [0] // nothing stopped or paused
        values[16] = [0]
        values[18] = [1] // declined and all-day events ring
        values[19] = [1]
        return values
    }()

    static let all = rows(everything) + rows(everyoneRings)

    static func rows(_ values: [[Int]]) -> [Scenario] {
        Pairwise.rows(values.map(\.count)).map { row in Scenario(row: zip(values, row).map { $0[$1] }) }
    }

    let row: [Int]

    var aKind: Kind { Kind.allCases[row[0]] }
    var bKind: Kind { Kind.allCases[row[1]] }
    var bPosition: Position { Position.allCases[row[2]] }
    /// C is always a plain meeting, so chains of three come up too.
    var cPosition: Position { Position.allCases[row[3]] }
    var defaultLeads: [Int] { Self.leads[row[4]] }
    var aChoice: Choice { Choice.allCases[row[5]] }
    var bChoice: Choice { Choice.allCases[row[6]] }
    var bCalendarHasOwnLead: Bool { row[7] == 1 }
    var bAlerts: [Int] { Self.alerts[row[8]] }
    var usesEventAlerts: Bool { row[9] == 1 }
    var includesTentative: Bool { row[10] == 1 }
    var includesFree: Bool { row[11] == 1 }
    var requiresOthers: Bool { row[12] == 1 }
    var hours: Hours { Hours.allCases[row[13]] }
    var now: Date { start + minutes(Self.nows[row[14]]) }
    /// The user stopped A's 10-minutes-before alarm.
    var aWasStopped: Bool { row[15] == 1 }
    var pausedUntil: Date? { row[16] == 1 ? start + minutes(5) : nil }
    var showsTitles: Bool { row[17] == 1 }
    var includesDeclined: Bool { row[18] == 1 }
    /// 14:10, ten minutes after A's start.
    var allDayMinute: Int? { row[19] == 1 ? 14 * 60 + 10 : nil }

    var description: String {
        "a \(aKind) \(aChoice), b \(bKind) \(bPosition) \(bChoice) ownLead=\(bCalendarHasOwnLead) alerts=\(bAlerts), c \(cPosition); "
            + "leads=\(defaultLeads) eventAlerts=\(usesEventAlerts) tentative=\(includesTentative) free=\(includesFree) declined=\(includesDeclined) allDay=\(allDayMinute != nil) "
            + "others=\(requiresOthers) hours=\(hours) now=\(Self.nows[row[14]]) stopped=\(aWasStopped) paused=\(pausedUntil != nil) titles=\(showsTitles)"
    }

    // MARK: Input

    var meetings: [MeetingOccurrence] {
        [
            meeting("a", aKind, .sameTime),
            meeting("b", bKind, bPosition, calendarID: "own", alerts: bAlerts),
            meeting("c", .plain, cPosition),
        ]
    }

    private func meeting(
        _ id: String, _ kind: Kind, _ position: Position, calendarID: String = "other", alerts: [Int] = []
    ) -> MeetingOccurrence {
        let participation: ParticipationStatus? = switch kind {
        case .accepted: .accepted
        case .tentative: .tentative
        case .unanswered: .notYetResponded
        case .declined: .declined
        default: nil
        }
        let begins = start + minutes(position.range.from), midnight = gregorian.startOfDay(for: begins)
        return MeetingOccurrence(
            id: id, title: kind == .keyword ? "Lunch \(id)" : "Fictional \(id)",
            startDate: kind == .allDay ? midnight : begins,
            endDate: kind == .allDay ? midnight + minutes(1440) - 1 : start + minutes(position.range.to),
            isAllDay: kind == .allDay, status: kind == .canceled ? .canceled : .confirmed,
            participation: participation, hasOtherAttendees: kind != .alone, isMarkedFree: kind == .markedFree,
            calendarID: calendarID, alertMinutes: alerts)
    }

    var config: ReconciliationConfiguration {
        ReconciliationConfiguration(
            leads: LeadPolicy(
                defaults: defaultLeads.map(m), usesEventAlerts: usesEventAlerts,
                perCalendar: bCalendarHasOwnLead ? ["own": m(15)] : [:]),
            eligibility: EligibilityPolicy(
                includesTentativeAndUnanswered: includesTentative, includesFreeEvents: includesFree,
                includesDeclined: includesDeclined, allDayMinute: allDayMinute,
                excludedKeywords: ["lunch"], requiresOtherAttendees: requiresOthers,
                workingHours: hours.workingHours, calendar: gregorian),
            snapshotShowsTitles: showsTitles, pausedUntil: pausedUntil)
    }

    // MARK: Expected

    /// When each meeting should ring. Looks at one meeting at a time: the
    /// others must never matter.
    var expectedMoments: [String: Set<Date>] {
        [
            // A stop from before the alarm was due is a false one and ignored.
            "a": moments(aKind, .sameTime, aChoice, leads: defaultLeads, stopped: aWasStopped && now >= start - minutes(10)),
            "b": moments(bKind, bPosition, bChoice, leads: bLeads, stopped: false),
            "c": moments(.plain, cPosition, .none, leads: defaultLeads, stopped: false),
        ]
    }

    private var bLeads: [Int] {
        if usesEventAlerts, !bAlerts.isEmpty { return bAlerts }
        return bCalendarHasOwnLead ? [15] : defaultLeads
    }

    private func moments(_ kind: Kind, _ position: Position, _ choice: Choice, leads: [Int], stopped: Bool) -> Set<Date> {
        // An all-day event has its own moment, and no lead times.
        let begins = start + minutes(kind == .allDay ? position.range.from / 1440 * 1440 + 10 : position.range.from)
        guard mayRing(kind, position, choice), choice != .off, position != .beyondHorizon, begins > now else { return [] }
        let leads = switch choice {
        case _ where kind == .allDay: [0]
        case .fiveMinutes, .onWithFiveMinutes: [5]
        case .halfHour: [30]
        case .none, .off, .on: leads
        }
        var result = Set(leads.map { begins - minutes($0) }.filter { $0 > now })
        if result.isEmpty {
            // Every early moment has passed: ring at the start, unless the
            // user already stopped this meeting's alarm.
            result = stopped ? [] : [begins]
        } else if stopped {
            result = result.filter { $0 > start - minutes(10) }
        }
        if let pausedUntil, pausedUntil > now, !result.isEmpty {
            result = result.filter { $0 >= pausedUntil }
            if result.isEmpty, begins >= pausedUntil { result = [begins] }
        }
        return result
    }

    private func mayRing(_ kind: Kind, _ position: Position, _ choice: Choice) -> Bool {
        // Turned on by hand, an event marked Free rings at any hour.
        if kind == .markedFree, choice == .on || choice == .onWithFiveMinutes { return true }
        let kindRings = switch kind {
        case .plain, .accepted: true
        case .tentative, .unanswered: includesTentative
        case .markedFree: includesFree
        case .alone: !requiresOthers
        case .declined: includesDeclined
        case .allDay: allDayMinute != nil
        case .canceled, .keyword: false
        }
        let hoursAllow = switch hours {
        case .any: true
        case .fromHalfPastTwo: kind == .allDay || position.range.from % 1440 >= 30
        case .notOnFridays: position == .nextDay || position == .beyondHorizon
        }
        return kindRings && hoursAllow
    }
}

// MARK: - Running one

private struct Result {
    let alarms: FakeAlarms
    let records: [OwnershipRecord]
    let outcome: ReconciliationOutcome
    let scheduledAgain: Int

    func moments(of id: String) -> Set<Date> {
        Set(records.filter { $0.occurrenceIDs.contains(id) }.map(\.alarmDate))
    }
}

private func run(_ scenario: Scenario, only ids: Set<String> = ["a", "b", "c"]) async -> Result {
    let calendar = FakeCalendar(), alarms = FakeAlarms(), ownership = FakeOwnershipStore(), overrides = FakeOverrideStore()
    calendar.occurrences = scenario.meetings.filter { ids.contains($0.id) }
    overrides.overrides["a"] = scenario.aChoice.override
    overrides.overrides["b"] = scenario.bChoice.override
    if scenario.aWasStopped {
        overrides.dismissals = [DismissalRecord(
            occurrenceID: "a", dismissedAt: scenario.now, kind: .stopped, alarmDate: start - minutes(10))]
    }
    let now = scenario.now
    let coordinator = ReconciliationCoordinator(
        calendar: calendar, alarms: alarms, permissions: FakePermissions(), ownership: ownership,
        overrides: overrides, snapshots: FakeSnapshotWriter(), refresh: FakeRefreshScheduler(), clock: { now })
    let outcome = await coordinator.reconcile(config: scenario.config)
    let scheduled = alarms.scheduleCount
    _ = await coordinator.reconcile(config: scenario.config)
    return Result(
        alarms: alarms, records: ownership.records, outcome: outcome, scheduledAgain: alarms.scheduleCount - scheduled)
}

// MARK: - Tests

@Test func pairwiseRowsCoverEveryPair() {
    for values in [Scenario.everything, Scenario.everyoneRings] {
        let sizes = values.map(\.count)
        let rows = Pairwise.rows(sizes)
        #expect(Set(rows.flatMap(Pairwise.pairs(in:))) == Set(Pairwise.allPairs(sizes)))
        #expect(rows.allSatisfy { row in zip(row, sizes).allSatisfy { $0 >= 0 && $0 < $1 } })
    }
}

@Test func everyCombinationRingsExactlyWhenItShould() async throws {
    var rang = 0, shared = 0
    for scenario in Scenario.all {
        let expected = scenario.expectedMoments
        let result = await run(scenario)

        for (id, moments) in expected {
            #expect(result.moments(of: id) == moments, "\(id): \(scenario)")
            let shown = result.outcome.lines.first { $0.id == id }?.verifiedAlarmDates ?? []
            #expect(shown == moments.sorted(), "Shown for \(id): \(scenario)")
        }
        // One alarm per moment, and AlarmKit holds exactly those.
        let dates = result.records.map(\.alarmDate)
        #expect(Set(dates).count == dates.count, "Two alarms at once: \(scenario)")
        #expect(try result.alarms.registeredAlarmIDs() == Set(result.records.map(\.alarmID)), "\(scenario)")
        #expect(result.scheduledAgain == 0, "A second check changed something: \(scenario)")

        for record in result.records where record.occurrenceIDs.count > 1 {
            shared += 1
            let title = result.alarms.presentedTitles[record.alarmID] ?? ""
            for id in record.occurrenceIDs {
                #expect(title.contains("Fictional \(id)") == scenario.showsTitles, "\(scenario)")
            }
        }
        rang += result.records.count
    }
    // The rows must exercise the interesting cases, not only silent ones.
    #expect(rang > 500, "\(rang) alarms")
    #expect(shared > 50, "\(shared) shared")
}

/// The bug this guards against: an overlapping meeting swallowed another
/// meeting's alarm. Doesn't rely on the expected values above.
@Test func otherMeetingsNeverChangeWhenAMeetingRings() async {
    for scenario in Scenario.all {
        let together = await run(scenario)
        for id in ["a", "b", "c"] {
            let alone = await run(scenario, only: [id])
            #expect(together.moments(of: id) == alone.moments(of: id), "\(id): \(scenario)")
        }
    }
}

/// Which meetings may ring is cheap to check, so this one is the full
/// product of event properties and settings rather than pairs.
@Test func everyMeetingTypeAndFilterSettingDecidesCorrectly() {
    let participations: [ParticipationStatus?] = [nil, .accepted, .tentative, .notYetResponded, .declined]
    let attendees: [Bool?] = [nil, true, false]
    let sizes = [2, 2, 2, participations.count, 2, attendees.count, 2, 2, 2, Hours.allCases.count, 2, 2]
    for number in 0..<sizes.reduce(1, *) {
        var rest = number
        let v = sizes.map { size in
            defer { rest /= size }
            return rest % size
        }
        let participation = participations[v[3]], others = attendees[v[5]], hours = Hours.allCases[v[9]]
        let meeting = MeetingOccurrence(
            id: "x", title: v[2] == 1 ? "Team LUNCH" : "Fictional", startDate: start, endDate: start + minutes(30),
            isAllDay: v[0] == 1, status: v[1] == 1 ? .canceled : .confirmed, participation: participation,
            hasOtherAttendees: others, isMarkedFree: v[4] == 1)
        let policy = EligibilityPolicy(
            includesTentativeAndUnanswered: v[6] == 1, includesFreeEvents: v[7] == 1, includesDeclined: v[10] == 1,
            allDayMinute: v[11] == 1 ? 540 : nil, excludedKeywords: ["Lunch"],
            requiresOtherAttendees: v[8] == 1, workingHours: hours.workingHours, calendar: gregorian)

        // Every reason that applies, in the order they are reported.
        let reasons: [(Bool, ExclusionReason)] = [
            (v[0] == 1 && v[11] == 0, .allDay),
            (v[1] == 1, .canceled),
            (v[2] == 1, .keywordExcluded("Lunch")),
            (participation == .declined && v[10] == 0, .declinedInvitation),
            (participation == .tentative && v[6] == 0, .tentativeInvitation),
            (participation == .notYetResponded && v[6] == 0, .unansweredInvitation),
            (v[4] == 1 && v[7] == 0 && v[0] == 0, .markedFree),
            (others == false && v[8] == 1, .noOtherAttendees),
            (hours == .fromHalfPastTwo && v[0] == 0, .outsideWorkingHours),
            (hours == .notOnFridays, .nonWorkingDay),
        ]
        let expected = reasons.first { $0.0 }.map { EligibilityDecision.excluded($0.1) } ?? .eligible
        #expect(policy.evaluation(for: meeting) == expected, "values \(v)")
    }
}
