import Foundation

// MARK: - Injected platform capabilities (PRD §9: mockable interfaces;
// time and time zone are injected, never read from the system)

/// Read-only calendar access. The app target implements this over EventKit;
/// tests use fakes. Returns normalized occurrences (core never sees EKEvent).
public protocol CalendarReading: Sendable {
    /// - Parameter calendarIDs: nil = all calendars; otherwise restrict
    ///   the read to these calendar identifiers (PRD §5 Settings:
    ///   calendar selection).
    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence]
    /// Whether one of these calendars is gone, or has a new ID.
    func lacksCalendar(in ids: [String]) -> Bool
}

extension CalendarReading {
    public func lacksCalendar(in ids: [String]) -> Bool { false }
}

/// AlarmKit scheduling with VERIFIED state reads (FR-15: the platform's
/// observation API is the only source of truth for "armed").
public protocol AlarmScheduling: Sendable {
    /// Register ONE alarm (singleton or group, §15.2) under EXACTLY
    /// `request.alarmID`, the deterministic identity core derived (FR-12).
    /// Returns the confirmed AlarmKit ID.
    func schedule(_ request: AlarmRequest) async throws -> UUID
    func cancel(alarmID: String) throws
    /// Currently registered alarms as observed by AlarmKit right now.
    func registeredAlarms() throws -> [String: RegisteredAlarmState]
    /// Capacity limit observed from a real `maximumLimitReached` condition.
    /// `nil` = unknown/unlimited (never a hardcoded guess, FR-11).
    var observedCapacityLimit: Int? { get }
    /// When each snoozed alarm rings again, by alarm ID.
    func snoozeEnds() -> [String: Date]
    /// Ends an alarm that rings or is snoozed.
    func stop(alarmID: String) throws
    /// Silences an alarm that rings or is snoozed until `date`. Returns the ID
    /// of the alarm that rings then. Usually it is the same; if it is a new one
    /// made from `replacement`, the old one still has to be stopped.
    func snooze(alarmID: String, until date: Date, replacement: AlarmRequest?) async throws -> String
}

extension AlarmScheduling {
    public func stop(alarmID: String) throws { try cancel(alarmID: alarmID) }
    public func snooze(alarmID: String, until date: Date, replacement: AlarmRequest?) async throws -> String {
        throw CocoaError(.featureUnsupported)
    }
    public func snoozeEnds() -> [String: Date] { [:] }
    func registeredAlarmIDs() throws -> Set<String> { Set(try registeredAlarms().keys) }
}

public enum RegisteredAlarmState: Sendable, Hashable {
    /// Waiting for its moment.
    case scheduled
    /// Ringing, or counting down after a snooze.
    case active
}

/// Everything the adapter needs to register one alarm.
public struct AlarmRequest: Sendable, Hashable {
    public let alarmID: UUID
    public let alarmDate: Date
    /// Already composed and capped by core (§15.3). Sensitive: never log it.
    public let presentedTitle: String
    /// Opaque metadata; must NEVER carry titles (PR-04/PR-05).
    public let memberIDs: [String]
    public let presentation: AlarmPresentationSpec?

    public init(alarmID: UUID, alarmDate: Date, presentedTitle: String, memberIDs: [String], presentation: AlarmPresentationSpec?) {
        self.alarmID = alarmID
        self.alarmDate = alarmDate
        self.presentedTitle = presentedTitle
        self.memberIDs = memberIDs
        self.presentation = presentation
    }

    init(_ group: PlannedAlarmGroup) {
        self.init(
            alarmID: group.identity, alarmDate: group.alarmDate, presentedTitle: group.presentedTitle,
            memberIDs: group.occurrenceIDs, presentation: group.presentation)
    }
}

/// Permission states, observed from the platforms (EventKit authorization
/// status, AlarmKit authorization state) — never assumed.
public protocol PermissionsProviding: Sendable {
    var calendarAccess: CalendarAccess { get }
    var isAlarmAuthorized: Bool { get }
}

extension PermissionsProviding {
    public var isCalendarAccessGranted: Bool { calendarAccess == .granted }
}

/// Durable alarm-ownership records (FR-09/FR-12).
public protocol OwnershipStoring: Sendable {
    func loadOwnership() throws -> [OwnershipRecord]
    func saveOwnership(_ records: [OwnershipRecord]) throws
}

/// Durable user choices (FR-07/FR-08): overrides and dismissal history.
public protocol OverrideStoring: Sendable {
    func loadOverrides() throws -> [String: OccurrenceOverride]
    func loadDismissals() throws -> [DismissalRecord]
    func saveDismissal(_ record: DismissalRecord) throws
    /// Forget that this occurrence's alarm was stopped.
    func clearDismissals(for occurrenceID: String) throws
    /// Persist (or clear, with nil) a per-occurrence override (FR-08).
    func saveOverride(_ override: OccurrenceOverride?, for occurrenceID: String) throws
}

/// Widget/health snapshot persistence (App Group, atomic — FR-16).
public protocol SnapshotWriting: Sendable {
    func writeSnapshot(_ snapshot: SyncSnapshot) throws
}

/// Opportunistic background-refresh scheduling (FR-10).
public protocol RefreshScheduling: Sendable {
    func requestNextRefresh()
}

// MARK: - Configuration & outcome (UI-facing values; in-memory only)

/// Everything user- or device-configurable that affects planning. Passed
/// per-reconcile so repeated runs are reproducible and testable.
public struct ReconciliationConfiguration: Sendable {
    public var leads: LeadPolicy
    public var eligibility: EligibilityPolicy
    public var horizonDays: Int
    /// FR-17 / PR-04: when false, the snapshot carries NO meeting titles
    /// (generic-label mode for widgets/lock screen). In-app agenda always
    /// shows titles.
    public var snapshotShowsTitles: Bool
    /// Explicit pause (§6.3.6 cleanup condition): desired plan stays empty
    /// (all owned alarms cancelled); calendar still read for an
    /// informative agenda; see `refreshesWhilePaused`.
    public var paused: Bool
    /// `paused` because alarms are turned off on this device, which widgets
    /// must not call a pause.
    public var isTurnedOff = false
    /// Timed pause: alarms before this moment are cancelled, later ones stay
    /// scheduled. Ignored once it has passed.
    public var pausedUntil: Date?
    /// Background checks go on during a pause without an end, so that a
    /// device notices when another one resumed. Off for a device that
    /// pauses alone.
    public var refreshesWhilePaused = false
    /// Choices for single meetings made on the person's other devices, by
    /// `MeetingCode`. They become this device's own (PR-10).
    public var sharedSwitches: [String: MeetingSwitch] = [:]
    /// nil = all calendars; otherwise restrict reads to these calendar
    /// identifiers (PRD §5 Settings: calendar selection).
    public var calendarIDs: [String]?
    /// Snooze, sound and join button. nil = AlarmKit defaults.
    public var alarmOptions: AlarmOptions?

    public init(
        lead: LeadTime,
        eligibility: EligibilityPolicy = EligibilityPolicy(),
        horizonDays: Int = 7,
        snapshotShowsTitles: Bool = true
    ) {
        self.init(
            leads: LeadPolicy(defaults: [lead]), eligibility: eligibility,
            horizonDays: horizonDays, snapshotShowsTitles: snapshotShowsTitles)
    }

    public init(
        leads: LeadPolicy,
        eligibility: EligibilityPolicy = EligibilityPolicy(),
        horizonDays: Int = 7,
        snapshotShowsTitles: Bool = true,
        paused: Bool = false,
        pausedUntil: Date? = nil,
        calendarIDs: [String]? = nil,
        alarmOptions: AlarmOptions? = nil
    ) {
        self.leads = leads
        self.eligibility = eligibility
        self.horizonDays = horizonDays
        self.snapshotShowsTitles = snapshotShowsTitles
        self.paused = paused
        self.pausedUntil = pausedUntil
        self.calendarIDs = calendarIDs
        self.alarmOptions = alarmOptions
    }

    /// Default: alarm at meeting start (FR-03 default).
    public static let `default` = ReconciliationConfiguration(lead: .atStart)
}

/// One agenda line for the product UI. Titles live here and in the app's
/// agenda only — never in logs, exports, or (when suppressed) snapshots.
public struct AgendaLine: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let startDate: Date
    /// nil when the source gave no end.
    public let endDate: Date?
    public let decision: EligibilityDecision
    public let plannedAlarmDate: Date?
    public let isFallbackToStart: Bool
    /// True only when AlarmKit state VERIFIES the alarm exists (FR-15).
    public let isVerified: Bool
    /// True when the USER turned this occurrence's alarm off — a durable
    /// `.disabled` override (FR-08), a `.stopped` dismissal (FR-07), or a
    /// global pause (§6.3.6). Distinguishes "user off" from "no alarm
    /// planned" in UI.
    public let isAlarmOffByUser: Bool
    /// The global pause, not the user's choice for this meeting, is why it
    /// has no alarm. `isAlarmOffByUser` is true then too.
    public let isSilencedByPause: Bool
    /// Every alarm of this meeting that AlarmKit confirms, earliest first.
    public let verifiedAlarmDates: [Date]
    /// Its alarm is ringing or snoozed right now.
    public let isAlarmActive: Bool
    /// When its snoozed alarm rings again.
    public let snoozedUntil: Date?
    /// The user's own lead time for this meeting, if they set one.
    public let leadOverride: LeadTime?
    /// Validated join link (FR-18); never logged or stored.
    public let joinLink: MeetingLink?
    /// Place, people and notes; never logged or stored.
    public let info: EventInfo
    public let isMarkedFree: Bool
    /// `startDate` is then when it rings, or midnight if it can't.
    public let isAllDay: Bool

    public init(
        id: String, title: String, startDate: Date, decision: EligibilityDecision,
        plannedAlarmDate: Date?, isFallbackToStart: Bool, isVerified: Bool,
        isAlarmOffByUser: Bool = false, verifiedAlarmDates: [Date] = [],
        isAlarmActive: Bool = false, leadOverride: LeadTime? = nil, joinLink: MeetingLink? = nil,
        endDate: Date? = nil, isSilencedByPause: Bool = false, snoozedUntil: Date? = nil,
        info: EventInfo = EventInfo(), isMarkedFree: Bool = false, isAllDay: Bool = false
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.decision = decision
        self.plannedAlarmDate = plannedAlarmDate
        self.isFallbackToStart = isFallbackToStart
        self.isVerified = isVerified
        self.isAlarmOffByUser = isAlarmOffByUser
        self.verifiedAlarmDates = verifiedAlarmDates
        self.isAlarmActive = isAlarmActive
        self.leadOverride = leadOverride
        self.joinLink = joinLink
        self.endDate = endDate
        self.isSilencedByPause = isSilencedByPause
        self.snoozedUntil = snoozedUntil
        self.info = info
        self.isMarkedFree = isMarkedFree
        self.isAllDay = isAllDay || decision == .excluded(.allDay)
    }

    /// Whether its bell is on.
    public var wantsAlarm: Bool { decision == .eligible && !isAlarmOffByUser }

    /// It won't ring because it is marked Free, and the user can change that
    /// for this one.
    public func canBeTurnedOn(at now: Date) -> Bool { decision == .excluded(.markedFree) && startDate > now }
}

/// The result of one reconciliation pass, ready for the UI and the health
/// screen. `failures` are sanitized framework-error strings only (PR-05).
public struct ReconciliationOutcome: Sendable, Hashable {
    public let lines: [AgendaLine]
    /// Occurrences desired but not scheduled (capacity/gaps, FR-11) — the
    /// UI must present these as gaps, never as armed. Nearest-first order.
    public let unscheduledOccurrenceIDs: [String]
    public let lastCalendarReadAt: Date?
    public let lastReconciliationAt: Date?
    public let verifiedAlarmCount: Int
    public let unscheduledCount: Int
    public let coverageEnd: Date?
    public let health: SnapshotHealth
    public let failures: [String]
    /// Which of `sharedSwitches` a meeting here has taken over.
    public internal(set) var appliedSwitches: Set<UUID> = []

    public init(
        lines: [AgendaLine], unscheduledOccurrenceIDs: [String],
        lastCalendarReadAt: Date?, lastReconciliationAt: Date?,
        verifiedAlarmCount: Int, unscheduledCount: Int, coverageEnd: Date?,
        health: SnapshotHealth, failures: [String]
    ) {
        self.lines = lines
        self.unscheduledOccurrenceIDs = unscheduledOccurrenceIDs
        self.lastCalendarReadAt = lastCalendarReadAt
        self.lastReconciliationAt = lastReconciliationAt
        self.verifiedAlarmCount = verifiedAlarmCount
        self.unscheduledCount = unscheduledCount
        self.coverageEnd = coverageEnd
        self.health = health
        self.failures = failures
    }
}

// MARK: - Coordinator (PRD §6.2–6.3 pipeline, serialized)

/// Serialized reconciliation coordinator. An actor gives the whole app a
/// single execution domain for alarm mutations (FR-12); the background
/// refresh handler and the UI both go through here.
///
/// Pipeline (PRD §6.3): permissions → fresh read → plan → overrides →
/// diff → execute with checkpoints → verify → snapshot → request refresh.
/// Every failure mode aborts honestly and never wipes valid state.
public actor ReconciliationCoordinator {
    private let calendar: any CalendarReading
    private let alarms: any AlarmScheduling
    private let permissions: any PermissionsProviding
    private let ownership: any OwnershipStoring
    private let overrides: any OverrideStoring
    private let snapshots: any SnapshotWriting
    private let refresh: any RefreshScheduling
    private let clock: @Sendable () -> Date
    private let report: @Sendable (ProblemReport) -> Void
    /// Why the last change in this check failed. Most such failures are
    /// repaired at once, so it is reported only with an alarm that stays wrong.
    private var lastChangeError: (any Error)?
    /// Stopped alarms have no record any more. iOS reports a stop in two ways,
    /// and the second one still needs to know which meetings it was for.
    private var lastStopped: [OwnershipRecord] = []

    private let overrideApplicator = OverrideApplicator()
    private let groupBuilder = AlarmGroupBuilder()
    private let reconciler = ReconciliationPlanner()
    /// The operation queued last. `reconcile` suspends while AlarmKit works,
    /// and an actor lets other calls in meanwhile, so operations that touch
    /// alarms or their records wait for the previous one explicitly.
    private var lastOperation: Task<Void, Never>?

    public init(
        calendar: any CalendarReading,
        alarms: any AlarmScheduling,
        permissions: any PermissionsProviding,
        ownership: any OwnershipStoring,
        overrides: any OverrideStoring,
        snapshots: any SnapshotWriting,
        refresh: any RefreshScheduling,
        clock: @escaping @Sendable () -> Date,
        report: @escaping @Sendable (ProblemReport) -> Void = FieldReports.send
    ) {
        self.calendar = calendar
        self.alarms = alarms
        self.permissions = permissions
        self.ownership = ownership
        self.overrides = overrides
        self.snapshots = snapshots
        self.refresh = refresh
        self.clock = clock
        self.report = report
    }

    /// Records a user stop/snooze observed from AlarmKit state (FR-07).
    /// The app target calls this from its `alarmUpdates` subscription;
    /// a `.stopped` dismissal permanently removes the occurrence from
    /// future desired plans until the user explicitly re-enables it.
    public func recordDismissal(occurrenceID: String, kind: DismissalRecord.Kind) throws {
        try overrides.saveDismissal(
            DismissalRecord(occurrenceID: occurrenceID, dismissedAt: clock(), kind: kind)
        )
    }

    /// FR-07 whole-block stop (§15.2.7): when a GROUP alarm disappears
    /// without our cancel, the group alarm is the ONLY alarm its members
    /// have — record a dismissal for EVERY member occurrence so the next
    /// reconcile never re-arms the block ("stopped ⇒ never rearm",
    /// FR-07). Maps the alarmID through the ownership records to member
    /// occurrences; an unknown alarmID is a no-op (nothing owned, nothing
    /// to dismiss). Singleton alarms behave exactly like
    /// `recordDismissal(occurrenceID:)` for their one member.
    public func recordDismissals(forStoppedAlarm alarmID: String, kind: DismissalRecord.Kind) throws {
        let owned = try ownership.loadOwnership()
        guard let record = owned.first(where: { $0.alarmID == alarmID }) else { return }
        for stop in record.stops(at: clock(), kind: kind) { try overrides.saveDismissal(stop) }
    }

    /// Alarms vanished from AlarmKit. Of those that were ours and that we did
    /// not cancel (see `DismissalDetector`), the ones already due were stopped
    /// by the user: record that, then drop their ownership. The rest were
    /// lost, and the next reconcile sets them again. Returns how many of
    /// either there were; reconcile unless it is 0.
    public func alarmsDisappeared(_ ids: Set<String>, selfCancelled: Set<String>) async -> Int {
        await serialized { await self.recordStops(ids, selfCancelled: selfCancelled) }
    }

    private func recordStops(_ ids: Set<String>, selfCancelled: Set<String>) -> Int {
        do {
            let owned = try ownership.loadOwnership()
            let vanished = DismissalDetector.stoppedAlarmIDs(
                previous: ids, current: [], owned: Set(owned.map(\.alarmID)), selfCancelled: selfCancelled)
            let now = clock()
            let stopped = Set(owned.filter {
                vanished.contains($0.alarmID) && DismissalRecord.canBeStopped(alarmAt: $0.alarmDate, on: now)
            }.map(\.alarmID))
            let missingFromStream = vanished.subtracting(stopped)
            if !missingFromStream.isEmpty {
                // The update stream and a fresh registry read can disagree.
                // Diagnose that disagreement without changing recovery or stops.
                let readback: ProblemReport.AlarmReadback
                if let registered = try? alarms.registeredAlarmIDs() {
                    let missing = missingFromStream.subtracting(registered).count
                    readback = .missing(missing)
                    AlarmLog.reconcile.error("Alarm update omitted \(missingFromStream.count, privacy: .public) future alarm(s); \(missing, privacy: .public) missing on readback")
                } else {
                    readback = .unavailable
                    AlarmLog.reconcile.error("Alarm update omitted \(missingFromStream.count, privacy: .public) future alarm(s); registry readback failed")
                }
                report(ProblemReport(.alarmsVanished, count: missingFromStream.count, alarmReadback: readback))
            }
            guard !stopped.isEmpty else { return vanished.count }
            lastStopped = owned.filter { stopped.contains($0.alarmID) }
            for id in stopped { try recordDismissals(forStoppedAlarm: id, kind: .stopped) }
            try ownership.saveOwnership(owned.filter { !stopped.contains($0.alarmID) })
            return vanished.count
        } catch {
            AlarmLog.reconcile.error("recording stopped alarms failed: \(error.localizedDescription, privacy: .public)")
            report(ProblemReport(.stopNotSaved, error: error))
            return 0
        }
    }

    // MARK: - Answers shared between devices

    /// What the other devices need to know after the person answered this
    /// alarm. nil for alarms set by older builds.
    public func answeredAlarm(_ alarmID: String) async -> AnsweredAlarm? {
        await serialized { await self.findAnswered(alarmID) }
    }

    private func findAnswered(_ alarmID: String) -> AnsweredAlarm? {
        let records = ((try? ownership.loadOwnership()) ?? []) + lastStopped
        guard let record = records.first(where: { $0.alarmID == alarmID }), let codes = record.memberCodes, !codes.isEmpty else { return nil }
        return AnsweredAlarm(codes: codes.values.sorted(), alarmDate: record.memberAlarmDates?.values.max() ?? record.alarmDate)
    }

    /// Applies answers from other devices to the alarms that ring or are
    /// snoozed here. Alarms that are still to come stay as they are. Returns
    /// what each answer did here.
    public func follow(_ answers: [String: AlarmAnswer], config: ReconciliationConfiguration) async throws -> [String: AnswerResponse] {
        try await serialized { await self.followNow(answers, config: config) }.get()
    }

    private func followNow(_ answers: [String: AlarmAnswer], config: ReconciliationConfiguration) async -> Result<[String: AnswerResponse], any Error> {
        do {
            let active = Set(try alarms.registeredAlarms().filter { $0.value == .active }.keys)
            var owned = try ownership.loadOwnership()
            let now = clock()
            var responses: [String: AnswerResponse] = [:]
            func note(_ response: AnswerResponse, _ alarm: OwnershipRecord) {
                for code in (alarm.memberCodes ?? [:]).values where answers[code] != nil {
                    responses[code] = max(responses[code] ?? .noAlarm, response)
                }
            }
            for alarm in owned {
                guard active.contains(alarm.alarmID) else {
                    note(.notRinging, alarm)
                    continue
                }
                do {
                    switch answers.effect(on: alarm, now: now) {
                    case nil:
                        note(.ringsOn, alarm)
                        continue
                    case .stop:
                        // Remembered first, as for a stop on this device.
                        for stop in alarm.stops(at: now) { try overrides.saveDismissal(stop) }
                        owned.removeAll { $0.alarmID == alarm.alarmID }
                        try ownership.saveOwnership(owned)
                        try alarms.stop(alarmID: alarm.alarmID)
                    case .snooze(let until):
                        if let end = alarms.snoozeEnds()[alarm.alarmID], abs(end.timeIntervalSince(until)) < 30 { break }
                        try await snooze(alarm, until: until, owned: &owned, config: config, now: now)
                    }
                    note(.done, alarm)
                } catch {
                    note(.failed, alarm)
                    // It rings on, as it would without the answer.
                    AlarmLog.reconcile.error("another device's answer wasn't applied: \(error.localizedDescription, privacy: .public)")
                    report(ProblemReport(.alarmsNotRemoved, count: 1, error: error))
                }
            }
            return .success(responses)
        } catch {
            return .failure(error)
        }
    }

    private func snooze(
        _ alarm: OwnershipRecord, until: Date, owned: inout [OwnershipRecord], config: ReconciliationConfiguration, now: Date
    ) async throws {
        let day: TimeInterval = 86400
        let meetings = ((try? fetch(from: now - day, to: now + 8 * day, config)) ?? [])
            .filter { alarm.occurrenceIDs.contains($0.id) }
        let replacement = groupBuilder.group(
            desired: meetings.map { PlannedAlarm(occurrence: $0, alarmDate: alarm.alarmDate, isFallbackToStart: false) },
            showsTitles: config.snapshotShowsTitles, options: config.alarmOptions
        ).first.map {
            AlarmRequest(
                alarmID: UUID(), alarmDate: until, presentedTitle: $0.presentedTitle, memberIDs: $0.occurrenceIDs, presentation: $0.presentation)
        }
        let id = try await alarms.snooze(alarmID: alarm.alarmID, until: until, replacement: replacement)
        guard id != alarm.alarmID else { return }
        // The new alarm counts down before the old one ends, so a failure
        // can't lose the meeting.
        owned.removeAll { $0.alarmID == alarm.alarmID }
        owned.append(OwnershipRecord(
            alarmID: id, occurrenceIDs: alarm.occurrenceIDs, alarmDate: alarm.alarmDate, memberAlarmDates: alarm.memberAlarmDates,
            memberCodes: alarm.memberCodes))
        try ownership.saveOwnership(owned)
        try alarms.stop(alarmID: alarm.alarmID)
    }

    /// Alarms waiting to ring that belong to no record, for diagnosis. The
    /// next check gives them a record or removes them.
    public func unrecordedAlarms() async throws -> Set<String> {
        try await serialized { await self.findUnrecorded() }.get()
    }

    private func findUnrecorded() -> Result<Set<String>, any Error> {
        Result { leftovers(in: try alarms.registeredAlarms(), owned: try ownership.loadOwnership()) }
    }

    /// Ringing and snoozed alarms are left out: they are the user's.
    private func leftovers(in registered: [String: RegisteredAlarmState], owned: [OwnershipRecord]) -> Set<String> {
        Set(registered.filter { $0.value == .scheduled }.keys)
            .subtracting(owned.map(\.alarmID))
    }

    private func serialized<T: Sendable>(_ operation: @escaping @Sendable () async -> T) async -> T {
        let previous = lastOperation
        let task = Task {
            await previous?.value
            return await operation()
        }
        lastOperation = Task { _ = await task.value }
        return await task.value
    }

    /// Persists (or clears, with nil) a per-occurrence override (FR-08:
    /// alarm off, or a custom lead time for this occurrence). Durable
    /// across reconciles; the next reconcile applies it. Asking for an alarm
    /// also forgets an earlier stop, or the request would have no effect.
    public func setOverride(_ override: OccurrenceOverride?, for occurrenceID: String) throws {
        if override != .disabled { try overrides.clearDismissals(for: occurrenceID) }
        try overrides.saveOverride(override, for: occurrenceID)
    }

    /// What the plan would look like, without scheduling, storing or
    /// cancelling anything (onboarding preview). Nothing in it is verified.
    public func preview(config: ReconciliationConfiguration) throws -> [AgendaLine] {
        let now = clock()
        let occurrences = try fetch(from: now, to: now.addingTimeInterval(TimeInterval(config.horizonDays) * 86400), config)
        let overrides = try overrides.loadOverrides()
        let groups = resolve(occurrences, config: config, overrides: overrides, dismissals: [], now: now).groups
        return buildLines(
            occurrences: occurrences, groups: groups, verifiedIDs: [], eligibility: config.eligibility,
            overrides: overrides, offIDs: [], pausedIDs: [], activeIDs: [])
    }

    /// Eligibility → timing → user choices → pause → grouping. `silenced`
    /// holds meetings whose alarms a timed pause removed.
    private func resolve(
        _ occurrences: [MeetingOccurrence], config: ReconciliationConfiguration,
        overrides: [String: OccurrenceOverride], dismissals: [DismissalRecord], now: Date
    ) -> (groups: [PlannedAlarmGroup], silenced: Set<String>) {
        guard !config.paused else { return ([], []) }
        let builder = AlarmPlanBuilder(eligibility: config.eligibility, horizonDays: config.horizonDays)
        let planned = builder.plan(occurrences: occurrences, leads: config.leads, overrides: overrides, now: now)
        var desired = overrideApplicator.resolve(planned, overrides: overrides, dismissals: dismissals, now: now)
        var silenced: Set<String> = []
        if let until = config.pausedUntil, until > now {
            let before = Set(desired.map(\.occurrence.id))
            desired = PauseFilter.apply(desired, until: until)
            silenced = before.subtracting(desired.map(\.occurrence.id))
        }
        // §15.1: grouping runs last, so a removed member leaves the rest.
        return (groupBuilder.group(desired: desired, showsTitles: config.snapshotShowsTitles, options: config.alarmOptions), silenced)
    }

    /// An all-day event on the last day counts once its time is in range, like
    /// the other meetings of that day.
    private func fetch(from: Date, to: Date, _ config: ReconciliationConfiguration) throws -> [MeetingOccurrence] {
        try calendar.fetchOccurrences(from: from, to: to, calendarIDs: config.calendarIDs)
            .map(config.eligibility.placed).filter { !$0.isAllDay || $0.startDate <= to }
    }

    public func reconcile(config: ReconciliationConfiguration) async -> ReconciliationOutcome {
        await serialized { await self.performReconcile(config: config) }
    }

    private func performReconcile(config: ReconciliationConfiguration) async -> ReconciliationOutcome {
        let startedAt = Date()
        lastChangeError = nil
        AlarmLog.reconcile.debug(
            "start: paused=\(config.paused, privacy: .public) calendarFilter=\(config.calendarIDs?.count ?? -1, privacy: .public) horizonDays=\(config.horizonDays, privacy: .public) alarmsPerMeeting=\(config.leads.defaults.count, privacy: .public)"
        )
        // §6.3.1 — abort safely when unauthorized; never wipe alarms.
        switch permissions.calendarAccess {
        case .granted: break
        case .revoked: return withoutAccess(config)
        case .undetermined:
            AlarmLog.reconcile.warning("abort: calendar access not granted")
            return abort(failures: ["Calendar access isn't turned on, so no alarms are scheduled."])
        }
        guard permissions.isAlarmAuthorized else {
            AlarmLog.reconcile.warning("abort: alarm permission not granted")
            return abort(failures: ["Alarm access isn't turned on, so no alarms are scheduled."])
        }

        let now = clock()
        let horizonEnd = now.addingTimeInterval(TimeInterval(config.horizonDays) * 24 * 60 * 60)

        // §6.3.2 — fresh read; a failed read is distinct from an empty
        // calendar and must not wipe valid alarms (§6.3.6).
        let occurrences: [MeetingOccurrence]
        do {
            occurrences = try fetch(from: now, to: horizonEnd, config)
        } catch {
            // Turned off while it was being read.
            if permissions.calendarAccess == .revoked { return withoutAccess(config) }
            requestRefreshIfNeeded(config) // retry opportunistically later
            AlarmLog.reconcile.error("abort: calendar read failed: \(error.localizedDescription, privacy: .public)")
            let (kept, failures) = silenceWithoutCalendar(config, clearsWidgets: false)
            if let advice = (error as? CalendarReadError)?.advice {
                return abort(failures: [kept > 0 ? "\(advice) \(Self.alarmsStay)" : advice] + failures)
            }
            report(ProblemReport(.calendarNotRead, error: error))
            return abort(failures: ["We couldn't read your calendar. Please try again."] + failures)
        }
        let lastCalendarReadAt = clock()
        AlarmLog.eventkit.debug("fetched \(occurrences.count, privacy: .public) usable occurrences")

        let appliedSwitches = apply(config.sharedSwitches, to: occurrences, eligibility: config.eligibility)

        // §6.3.3–4 — eligibility, timing, durable overrides/dismissals.
        // Explicit pause (§6.3.6 cleanup condition): desired stays EMPTY so
        // the diff cancels every owned alarm; the calendar was still read
        // above so the agenda stays informative.
        let timedPause = config.paused ? nil : config.pausedUntil.flatMap { $0 > now ? $0 : nil }
        let isPaused = config.paused || timedPause != nil
        var userOverrides: [String: OccurrenceOverride] = [:]
        var dismissals: [DismissalRecord] = []
        if !config.paused {
            do {
                userOverrides = try overrides.loadOverrides()
                dismissals = try overrides.loadDismissals().filter { !$0.isFalseStop }
            } catch {
                requestRefreshIfNeeded(config)
                AlarmLog.reconcile.error("abort: user preferences read failed: \(error.localizedDescription, privacy: .public)")
                report(ProblemReport(.choicesNotRead, error: error))
                return abort(failures: ["We couldn't load your alarm settings. Please try again."])
            }
        }

        // §6.3.5 — observed registered alarms; a failed read ≠ empty store.
        let registered: [String: RegisteredAlarmState]
        do {
            registered = try alarms.registeredAlarms()
        } catch {
            requestRefreshIfNeeded(config)
            AlarmLog.reconcile.error("abort: alarm state read failed: \(error.localizedDescription, privacy: .public)")
            report(ProblemReport(.alarmsNotRead, error: error))
            return abort(failures: ["We couldn't check your alarms. Please try again."])
        }

        var owned: [OwnershipRecord]
        do {
            owned = try ownership.loadOwnership()
        } catch {
            requestRefreshIfNeeded(config)
            AlarmLog.reconcile.error("abort: ownership records read failed: \(error.localizedDescription, privacy: .public)")
            report(ProblemReport(.recordsNotRead, error: error))
            return abort(failures: ["We couldn't load your alarm records. Please try again."])
        }

        // Ringing and snoozed alarms belong to the user, not to the plan:
        // cancelling one would silence a snooze, and planning around it
        // would add a duplicate. Only pausing, or turning off or excluding
        // every meeting it is for, removes one.
        let excludedIDs = Set(occurrences.filter { config.eligibility.evaluation(for: $0, choice: userOverrides[$0.id]) != .eligible }.map(\.id))
        let disabledIDs = Set(userOverrides.filter { $0.value == .disabled }.keys)
        let activeRecords = isPaused ? [] : owned.filter { record in
            registered[record.alarmID] == .active
                && !record.occurrenceIDs.allSatisfy { excludedIDs.contains($0) || disabledIDs.contains($0) }
        }
        let activeAlarmIDs = Set(activeRecords.map(\.alarmID))
        let (groups, silencedIDs) = resolve(
            occurrences, config: config, overrides: userOverrides,
            dismissals: dismissals + activeRecords.flatMap { $0.stops(at: now) }, now: now)
        // Counts and opaque IDs only in logs (PR-05).
        AlarmLog.reconcile.debug(
            "desired: alarms=\(groups.count, privacy: .public) grouped=\(groups.filter(\.isGrouped).count, privacy: .public) active=\(activeAlarmIDs.count, privacy: .public) overrides=\(userOverrides.count, privacy: .public) dismissals=\(dismissals.count, privacy: .public)"
        )

        // §6.3.6/§15.2.5 — idempotent, serialized mutations with
        // checkpoints. The diff operates on GROUPS: one slot per group.
        // Then AlarmKit is read again and compared with the plan. What still
        // differs gets one more try, and another when AlarmKit has just
        // revealed its limit; the rest is reported.
        var failures: [String] = []
        // Nothing stored says which calendar an alarm came from, so those of
        // the missing one can't be kept. During a pause nothing is missed.
        if !isPaused, let chosen = config.calendarIDs, !chosen.isEmpty, calendar.lacksCalendar(in: chosen) {
            failures.append("A calendar you chose can't be found. Check your calendars in Settings.")
        }
        var observed = registered
        var isObservedCurrent = true
        var plan = makePlan(groups, owned: &owned, registered: observed, active: activeAlarmIDs, since: now)
        var triesLeft = 2
        for _ in 0..<3 where plan.openWork != (0, 0) && triesLeft > 0 {
            let knownLimit = alarms.observedCapacityLimit
            await execute(plan, ownership: &owned, knownLimit: knownLimit)
            if alarms.observedCapacityLimit == knownLimit { triesLeft -= 1 }
            do {
                observed = try alarms.registeredAlarms()
            } catch {
                isObservedCurrent = false
                AlarmLog.reconcile.error("verification read failed: \(error.localizedDescription, privacy: .public)")
                report(ProblemReport(.alarmsNotRead, error: error))
                failures.append("We couldn't verify your alarms. Please try again.")
                break
            }
            plan = makePlan(groups, owned: &owned, registered: observed, active: activeAlarmIDs, since: now)
        }
        checkpoint(&owned, into: &failures)

        // §6.3.7 — what AlarmKit confirms, and what couldn't be repaired.
        let verifiedIDs = isObservedCurrent ? Set(observed.keys) : []
        if isObservedCurrent {
            let (toSet, toRemove) = plan.openWork
            if toSet > 0 { report(ProblemReport(.alarmsNotSet, count: toSet, error: lastChangeError)) }
            if toRemove > 0 { report(ProblemReport(.alarmsNotRemoved, count: toRemove, error: lastChangeError)) }
            if toSet > 0 { failures.append(toSet == 1 ? "1 alarm couldn't be set." : "\(toSet) alarms couldn't be set.") }
            if toRemove > 0 { failures.append(Self.notRemoved(toRemove)) }
        }

        let lastReconciliationAt = clock()
        // §15.2.6: verifiedAlarmCount counts ALARMS — a group counts ONCE
        // (one ownership record per group), never per member.
        let verifiedCount = owned.filter { verifiedIDs.contains($0.alarmID) }.count

        // Coverage end (FR-11/FR-15): full horizon only when nothing is
        // missing; otherwise the latest verified alarm moment — honest gaps.
        let coverageEnd: Date?
        if failures.isEmpty, plan.unscheduled.isEmpty, !groups.isEmpty {
            coverageEnd = horizonEnd
        } else {
            coverageEnd = owned
                .filter { verifiedIDs.contains($0.alarmID) }
                .map(\.alarmDate)
                .max()
        }

        let health: SnapshotHealth
        if isPaused {
            health = .paused
        } else {
            health = (failures.isEmpty && plan.unscheduled.isEmpty) ? .healthy : .needsAttention
        }
        // Only meetings with no alarm left count as off: stopping the first
        // of two alarms leaves the meeting on.
        let armedIDs = Set(groups.flatMap(\.occurrenceIDs))
        let stoppedIDs = Set(dismissals.filter { $0.kind == .stopped }.map(\.occurrenceID)).subtracting(armedIDs)
        // A snoozed meeting stays listed after its start: it will ring again.
        let snoozeEnds = alarms.snoozeEnds()
        var snoozes: [String: (until: Date, alarm: OwnershipRecord)] = [:]
        for record in activeRecords where verifiedIDs.contains(record.alarmID) {
            guard let until = snoozeEnds[record.alarmID], until > now else { continue }
            for id in record.occurrenceIDs { snoozes[id] = (until, record) }
        }
        let lines = buildLines(
            occurrences: occurrences,
            groups: groups.filter { !plan.unscheduled.contains($0) },
            verifiedIDs: verifiedIDs,
            eligibility: config.eligibility,
            // Only to show which events marked Free are on.
            overrides: config.paused ? (try? overrides.loadOverrides()) ?? [:] : userOverrides,
            offIDs: config.paused ? Set(occurrences.map(\.id)) : disabledIDs.union(stoppedIDs).union(silencedIDs),
            // A meeting the user turned off stays their choice. During an
            // open-ended pause those choices are not read.
            pausedIDs: config.paused ? Set(occurrences.map(\.id)) : silencedIDs.subtracting(disabledIDs),
            activeIDs: Set(activeRecords.filter { verifiedIDs.contains($0.alarmID) }.flatMap(\.occurrenceIDs)),
            snoozedUntil: snoozes.mapValues(\.until)
        )

        // Snapshot: upcoming eligible meetings, titles per privacy config.
        // `alarmVerified` follows the registered alarm's identity (§15.2.6).
        // Meetings whose next alarm is shared carry its opaque key (§15.4).
        // Sharing only a later one doesn't make them one widget row.
        let nextAlarm = Dictionary(lines.map { ($0.id, $0.verifiedAlarmDates.first) }, uniquingKeysWith: { first, _ in first })
        let groupKeys = Dictionary(
            groups.filter { $0.isGrouped && verifiedIDs.contains($0.identity.uuidString) }
                .flatMap { group in
                    group.occurrenceIDs.filter { nextAlarm[$0] == group.alarmDate }.map { ($0, group.identity.uuidString) }
                },
            uniquingKeysWith: { first, _ in first })
        let snapshotMeetings = lines
            .filter { $0.decision == .eligible && ($0.startDate > now || snoozes[$0.id] != nil) }
            .map { line in
                let verified = line.isVerified || line.isAlarmActive
                let snooze = snoozes[line.id]
                return SnapshotMeeting(
                    id: line.id,
                    title: config.snapshotShowsTitles ? line.title : nil,
                    meetingStart: line.startDate,
                    alarmDate: line.verifiedAlarmDates.first ?? line.startDate,
                    alarmVerified: verified,
                    isFallbackToStart: line.isFallbackToStart,
                    alarmGroupKey: snooze.map { $0.alarm.occurrenceIDs.count > 1 ? $0.alarm.alarmID : nil } ?? groupKeys[line.id],
                    laterAlarmDates: Array(line.verifiedAlarmDates.dropFirst()),
                    alarmState: verified ? .verified : line.isAlarmOffByUser ? .off : .missing,
                    snoozedUntil: snooze?.until,
                    isPaused: !verified && line.isSilencedByPause && !config.isTurnedOff ? true : nil
                )
            }
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion,
            generatedAt: lastReconciliationAt,
            meetings: snapshotMeetings,
            verifiedAlarmCount: verifiedCount,
            unscheduledCount: plan.unscheduled.count,
            coverageEnd: coverageEnd,
            lastCalendarReadAt: lastCalendarReadAt,
            lastReconciliationAt: lastReconciliationAt,
            health: health,
            pausedUntil: timedPause
        )
        do {
            try snapshots.writeSnapshot(snapshot)
        } catch {
            AlarmLog.reconcile.error("snapshot write failed: \(error.localizedDescription, privacy: .public)")
            report(ProblemReport(.widgetsNotUpdated, error: error))
            failures.append("We couldn't update your widget's information. Please try again.")
        }

        forgetOldChoices(userOverrides, dismissals, except: Set(occurrences.map(\.id)), now: now)

        // FR-10: request the next opportunistic background refresh.
        requestRefreshIfNeeded(config)

        let elapsedMillis = Int(Date().timeIntervalSince(startedAt) * 1000)
        AlarmLog.reconcile.info(
            "done: verified=\(verifiedCount, privacy: .public) gaps=\(plan.unscheduled.count, privacy: .public) failures=\(failures.count, privacy: .public) health=\(String(describing: health), privacy: .public) elapsedMs=\(elapsedMillis, privacy: .public)"
        )
        FieldReports.addStep(
            "check: verified=\(verifiedCount) gaps=\(plan.unscheduled.count) failures=\(failures.count) health=\(health) elapsedMs=\(elapsedMillis)")

        var outcome = ReconciliationOutcome(
            lines: lines,
            unscheduledOccurrenceIDs: plan.unscheduledOccurrenceIDs,
            lastCalendarReadAt: lastCalendarReadAt,
            lastReconciliationAt: lastReconciliationAt,
            verifiedAlarmCount: verifiedCount,
            unscheduledCount: plan.unscheduled.count,
            coverageEnd: coverageEnd,
            health: health,
            failures: failures
        )
        outcome.appliedSwitches = appliedSwitches
        return outcome
    }

    // MARK: - Without the calendar

    private static let alarmsStay = "Alarms already set will still ring, but won't be updated."

    /// The person took the permission back, so widgets and the Watch stop
    /// showing meetings. Alarms stay: a missed meeting is worse.
    private func withoutAccess(_ config: ReconciliationConfiguration) -> ReconciliationOutcome {
        AlarmLog.reconcile.warning("calendar access was taken back")
        // Notices without the app being opened when it is given again.
        requestRefreshIfNeeded(config)
        let (kept, failures) = silenceWithoutCalendar(config, clearsWidgets: true)
        return abort(failures: [
            kept > 0 ? "Calendar access isn't turned on. \(Self.alarmsStay)" : "Calendar access isn't turned on, so no alarms are scheduled.",
        ] + failures)
    }

    /// A pause, or turning alarms off here, needs no calendar: it removes the
    /// alarms before its end, or all. Otherwise nothing is touched. Returns how
    /// many alarms are still to ring.
    private func silenceWithoutCalendar(_ config: ReconciliationConfiguration, clearsWidgets: Bool) -> (kept: Int, failures: [String]) {
        var failures: [String] = [], owned: [OwnershipRecord] = [], hasChanged = false
        let now = clock()
        do {
            owned = try ownership.loadOwnership()
            let end = config.paused ? .distantFuture : config.pausedUntil.flatMap { $0 > now ? $0 : nil }
            if let end {
                var unwanted = Set(owned.filter { $0.alarmDate < end }.map(\.alarmID))
                if config.paused { unwanted.formUnion(leftovers(in: try alarms.registeredAlarms(), owned: owned)) }
                hasChanged = !unwanted.isEmpty
                var remaining = 0, lastError: (any Error)?
                for id in unwanted {
                    do {
                        try alarms.cancel(alarmID: id)
                    } catch {
                        // Gone already is as good as removed.
                        guard let registered = try? alarms.registeredAlarmIDs(), !registered.contains(id) else {
                            remaining += 1
                            lastError = error
                            continue
                        }
                    }
                    owned.removeAll { $0.alarmID == id }
                }
                if hasChanged { checkpoint(&owned, into: &failures) }
                if remaining > 0 {
                    report(ProblemReport(.alarmsNotRemoved, count: remaining, error: lastError))
                    failures.append(Self.notRemoved(remaining))
                }
            }
        } catch {
            AlarmLog.reconcile.error("alarms not checked: \(error.localizedDescription, privacy: .public)")
            report(ProblemReport(.alarmsNotRead, error: error))
            failures.append("We couldn't check your alarms. Please try again.")
        }
        // Also after a pause: they must not promise alarms that are gone.
        if clearsWidgets || hasChanged {
            do {
                try snapshots.writeSnapshot(SyncSnapshot(
                    version: SyncSnapshot.currentVersion, generatedAt: now, meetings: [], verifiedAlarmCount: 0, unscheduledCount: 0,
                    coverageEnd: nil, lastCalendarReadAt: nil, lastReconciliationAt: nil, health: .needsAttention))
            } catch {
                report(ProblemReport(.widgetsNotUpdated, error: error))
                failures.append("We couldn't update your widget's information. Please try again.")
            }
        }
        let registered = try? alarms.registeredAlarms()
        let kept = owned.filter { record in registered.map { $0[record.alarmID] != nil } ?? (record.alarmDate > now) }.count
        return (kept, failures)
    }

    private static func notRemoved(_ count: Int) -> String {
        count == 1 ? "1 old alarm couldn't be removed and may still ring." : "\(count) old alarms couldn't be removed and may still ring."
    }

    /// Choices and stops of meetings long past. A meeting that was moved to
    /// these days keeps its old ID, so those just read are left alone.
    private func forgetOldChoices(_ choices: [String: OccurrenceOverride], _ stops: [DismissalRecord], except current: Set<String>, now: Date) {
        let limit = now.addingTimeInterval(-90 * 86400)
        do {
            for id in choices.keys where !current.contains(id) {
                if let date = OccurrenceID.anchor(of: id), date < limit { try overrides.saveOverride(nil, for: id) }
            }
            for stop in stops where stop.dismissedAt < limit && !current.contains(stop.occurrenceID) {
                try overrides.clearDismissals(for: stop.occurrenceID)
            }
        } catch {
            // The next check tries again.
            AlarmLog.reconcile.error("old choices not removed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A meeting turned on elsewhere keeps its own lead time here, and an
    /// alarm that was stopped here stays stopped.
    private func apply(
        _ switches: [String: MeetingSwitch], to occurrences: [MeetingOccurrence], eligibility: EligibilityPolicy
    ) -> Set<UUID> {
        guard !switches.isEmpty else { return [] }
        var applied: Set<UUID> = []
        do {
            let current = try overrides.loadOverrides()
            let coded = occurrences.map { ($0, $0.code) }
            // Meetings that ring without being marked Free.
            let ringing = Set(coded.filter { !$0.0.isMarkedFree && eligibility.evaluation(for: $0.0) == .eligible }.map(\.1))
            for (occurrence, code) in coded {
                guard let choice = switches[code] else { continue }
                applied.insert(choice.id)
                let own = current[occurrence.id]
                if !choice.isOn {
                    if own != .disabled { try overrides.saveOverride(.disabled, for: occurrence.id) }
                } else if occurrence.isMarkedFree, !ringing.contains(code) {
                    if case .enabled = own { continue }
                    try overrides.saveOverride(.enabled(own?.lead), for: occurrence.id)
                } else if own == .disabled {
                    // Also the free copy of a meeting that rings anyway.
                    try overrides.saveOverride(nil, for: occurrence.id)
                }
            }
            return applied
        } catch {
            // Tried again at the next check.
            AlarmLog.reconcile.error("another device's choice wasn't saved: \(error.localizedDescription, privacy: .public)")
            report(ProblemReport(.choicesNotRead, error: error))
            return []
        }
    }

    // MARK: - Execution (FR-12 ordering, ownership checkpoints)

    /// Compares the plan with what AlarmKit holds. `start` is when this check
    /// began: an alarm that became due since then is left to the user, whether
    /// it still rings or was stopped already.
    private func makePlan(
        _ groups: [PlannedAlarmGroup], owned: inout [OwnershipRecord], registered: [String: RegisteredAlarmState],
        active: Set<String>, since start: Date
    ) -> ReconciliationPlan {
        // A right alarm that lost its record only needs the record: alarm
        // identities follow from the meeting, the time and the options.
        let ownedIDs = Set(owned.map(\.alarmID))
        let adopted = groups.filter {
            registered[$0.identity.uuidString] != nil && !ownedIDs.contains($0.identity.uuidString)
        }
        owned += adopted.map(OwnershipRecord.init(group:))
        // A renamed meeting has a new code, but may keep its alarm.
        let codes = Dictionary(groups.map { ($0.identity.uuidString, $0.memberCodes) }) { first, _ in first }
        for index in owned.indices {
            if let new = codes[owned[index].alarmID] { owned[index].memberCodes = new }
        }
        let leftover = leftovers(in: registered, owned: owned)
        if !adopted.isEmpty || !leftover.isEmpty {
            AlarmLog.reconcile.warning(
                "repair: adopted=\(adopted.count, privacy: .public) leftover=\(leftover.count, privacy: .public)")
        }
        let now = clock()
        let becameDue = owned.filter { $0.alarmDate > start && $0.alarmDate <= now }.map(\.alarmID)
        let limit = alarms.observedCapacityLimit
        let plan = reconciler.plan(
            desired: groups.filter { $0.alarmDate > now || $0.alarmDate <= start }, owned: owned,
            registeredAlarmIDs: Set(registered.keys), capacityLimit: limit,
            activeAlarmIDs: active.union(becameDue), leftoverAlarmIDs: leftover)
        let summary = Self.summarize(plan.actions), ownedCount = owned.count
        AlarmLog.reconcile.debug(
            "plan: owned=\(ownedCount, privacy: .public) schedule=\(summary.schedule, privacy: .public) cancel=\(summary.cancel, privacy: .public) replace=\(summary.replace, privacy: .public) keep=\(summary.keep, privacy: .public) unscheduled=\(plan.unscheduled.count, privacy: .public) capacity=\(limit.map(String.init) ?? "unobserved", privacy: .public)"
        )
        return plan
    }

    /// Runs the plan. A failed action is not the last word: the caller
    /// compares AlarmKit with the plan afterwards. Stops early when AlarmKit
    /// reveals a capacity limit, which makes the rest of the plan wrong.
    private func execute(
        _ plan: ReconciliationPlan, ownership owned: inout [OwnershipRecord], knownLimit: Int?
    ) async {
        for action in plan.actions {
            do {
                AlarmLog.reconcile.debug("action: \(Self.describe(action), privacy: .public)")
                try await execute(action, ownership: &owned)
            } catch {
                if alarms.observedCapacityLimit != knownLimit { return }
                AlarmLog.reconcile.error("action failed: \(error.localizedDescription, privacy: .public)")
                lastChangeError = error
                // Idempotent-cleanup recovery (real-device evidence,
                // device test 2026-12-18): when cancelling fails, re-read
                // AlarmKit — if an alarm is CONFIRMED GONE (a fired
                // one-time alarm auto-dismisses and vanishes), the goal
                // state is already achieved: drop the stale ownership
                // records. A failed read or a still-registered alarm keeps
                // its record. A replace can carry SEVERAL stale IDs (group
                // split / duplicate convergence, §15.2.5); each is resolved
                // independently.
                let cancelledIDs: [String]
                switch action {
                case .cancel(let id): cancelledIDs = [id]
                case .replace(let ids, _): cancelledIDs = ids
                case .schedule, .keep: cancelledIDs = []
                }
                if !cancelledIDs.isEmpty, let registered = try? alarms.registeredAlarmIDs() {
                    owned.removeAll { cancelledIDs.contains($0.alarmID) && !registered.contains($0.alarmID) }
                }
                // Partial outcome survives (§6.3.7).
                var ignored: [String] = []
                checkpoint(&owned, into: &ignored)
            }
        }
    }

    private func execute(_ action: ReconciliationAction, ownership: inout [OwnershipRecord]) async throws {
        switch action {
        case .schedule(let group):
            _ = try await alarms.schedule(AlarmRequest(group))
            // Idempotent refresh: a re-arm (owned but lost) replaces its
            // own record; stale records for OTHER memberships are handled
            // by the diff's stale-record path, not here.
            ownership.removeAll { $0.alarmID == group.identity.uuidString }
            ownership.append(OwnershipRecord(group: group))

        case .cancel(let alarmID):
            try alarms.cancel(alarmID: alarmID)
            ownership.removeAll { $0.alarmID == alarmID }

        case .replace(let cancelling, let group):
            // FR-12 ordering: schedule the replacement FIRST (a failed
            // replacement must not lose the earlier alarm), cancel the old
            // ones AFTER. If a cancel fails, the old ownership records are
            // kept so the next pass's stale-record rule converges
            // deterministically (tested in core and at coordinator level).
            // Several stale IDs are possible (group split, duplicate
            // convergence, §15.2.5).
            _ = try await alarms.schedule(AlarmRequest(group))
            ownership.removeAll { $0.alarmID == group.identity.uuidString }
            ownership.append(OwnershipRecord(group: group))
            for oldID in cancelling {
                try alarms.cancel(alarmID: oldID)
                ownership.removeAll { $0.alarmID == oldID }
            }

        case .keep:
            break // verified present and unchanged; ownership carried over
        }
    }

    private func checkpoint(_ owned: inout [OwnershipRecord], into failures: inout [String]) {
        do {
            try ownership.saveOwnership(owned)
        } catch {
            AlarmLog.reconcile.error("ownership checkpoint save failed: \(error.localizedDescription, privacy: .public)")
            report(ProblemReport(.recordsNotSaved, error: error))
            failures.append("We couldn't save your alarm records. Please try again.")
        }
    }

    private func abort(failures: [String]) -> ReconciliationOutcome {
        ReconciliationOutcome(
            lines: [], unscheduledOccurrenceIDs: [],
            lastCalendarReadAt: nil, lastReconciliationAt: nil,
            verifiedAlarmCount: 0, unscheduledCount: 0, coverageEnd: nil,
            health: .needsAttention, failures: failures
        )
    }

    /// FR-10: never keep the background loop busy while the user has
    /// explicitly paused alarms (§6.3.6) — pausing means stop working.
    private func requestRefreshIfNeeded(_ config: ReconciliationConfiguration) {
        if !config.paused || config.refreshesWhilePaused { refresh.requestNextRefresh() }
    }

    private struct ActionSummary {
        var schedule = 0
        var cancel = 0
        var replace = 0
        var keep = 0
    }

    private static func summarize(_ actions: [ReconciliationAction]) -> ActionSummary {
        var summary = ActionSummary()
        for action in actions {
            switch action {
            case .schedule: summary.schedule += 1
            case .cancel: summary.cancel += 1
            case .replace: summary.replace += 1
            case .keep: summary.keep += 1
            }
        }
        return summary
    }

    /// Sanitized action description (PR-05): opaque IDs, member COUNTS and
    /// timestamps only — never titles or user content.
    private static func describe(_ action: ReconciliationAction) -> String {
        switch action {
        case .schedule(let group):
            return "schedule id=\(group.identity.uuidString) members=\(group.members.count) at=\(Self.timestamp(group.alarmDate))"
        case .cancel(let alarmID):
            return "cancel \(alarmID)"
        case .replace(let cancelling, let group):
            return "replace \(cancelling.joined(separator: ",")) -> id=\(group.identity.uuidString) members=\(group.members.count) at=\(Self.timestamp(group.alarmDate))"
        case .keep:
            return "keep"
        }
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private func buildLines(
        occurrences: [MeetingOccurrence],
        groups: [PlannedAlarmGroup],
        verifiedIDs: Set<String>,
        eligibility: EligibilityPolicy,
        overrides: [String: OccurrenceOverride],
        offIDs: Set<String>,
        pausedIDs: Set<String>,
        activeIDs: Set<String>,
        snoozedUntil: [String: Date] = [:]
    ) -> [AgendaLine] {
        // The agenda stays per-occurrence (FR-14); each line resolves through
        // its GROUPS, earliest alarm first. Verified (§15.2.6) means that
        // group's identity is registered. Groups that did not fit are not
        // passed in, so a gap shows no planned alarm (FR-11/FR-15).
        var groupsByOccurrence: [String: [PlannedAlarmGroup]] = [:]
        for group in groups.sorted(by: { $0.alarmDate < $1.alarmDate }) {
            for id in group.occurrenceIDs { groupsByOccurrence[id, default: []].append(group) }
        }
        return occurrences.map { occurrence in
            let own = groupsByOccurrence[occurrence.id] ?? []
            let verified = own.filter { verifiedIDs.contains($0.identity.uuidString) }
            let next = own.first
            return AgendaLine(
                id: occurrence.id,
                title: occurrence.title,
                startDate: occurrence.startDate,
                decision: eligibility.evaluation(for: occurrence, choice: overrides[occurrence.id]),
                plannedAlarmDate: next?.alarmDate,
                isFallbackToStart: next?.members.first { $0.occurrence.id == occurrence.id }?.isFallbackToStart ?? false,
                isVerified: next != nil && verified.first == next,
                isAlarmOffByUser: offIDs.contains(occurrence.id),
                verifiedAlarmDates: verified.map(\.alarmDate),
                isAlarmActive: activeIDs.contains(occurrence.id),
                leadOverride: overrides[occurrence.id]?.lead,
                joinLink: occurrence.joinLink,
                endDate: occurrence.endDate,
                isSilencedByPause: pausedIDs.contains(occurrence.id),
                snoozedUntil: snoozedUntil[occurrence.id],
                info: occurrence.info,
                isMarkedFree: occurrence.isMarkedFree,
                isAllDay: occurrence.isAllDay
            )
        }
        .sorted { $0.startDate < $1.startDate }
    }
}
