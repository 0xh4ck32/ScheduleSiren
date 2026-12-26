import Foundation

// MARK: - Alarms the app raises itself (Mac, PRD §13.2)
//
// AlarmKit is iOS only, so on the Mac the app keeps its own alarms and shows
// its own alert. This type plays AlarmKit's part for the coordinator: the
// planning, stops and verification are the same code as on the iPhone.

/// Whether someone is at the Mac right now (PRD §13.2 active-use rule).
public struct MacPresence: Sendable, Hashable {
    /// Without keyboard or pointer input for this long, the Mac counts as
    /// unattended and the iPhone alarm does the job alone.
    public static let idleLimit: TimeInterval = 5 * 60

    public let isLocked: Bool
    public let isDisplayAsleep: Bool
    /// Time since the last keyboard or pointer input.
    public let idle: TimeInterval

    public init(isLocked: Bool, isDisplayAsleep: Bool, idle: TimeInterval) {
        self.isLocked = isLocked
        self.isDisplayAsleep = isDisplayAsleep
        self.idle = idle
    }

    public var isInUse: Bool { !isLocked && !isDisplayAsleep && idle < Self.idleLimit }
}

/// Alarms kept in memory while the app runs. After a restart the coordinator
/// finds its records without alarms and sets them again.
public final class InAppAlarmScheduler: AlarmScheduling, @unchecked Sendable {
    /// Later than this an alarm is skipped: the Mac was asleep at its time.
    public static let lateLimit: TimeInterval = 60

    /// What became due in one check.
    public struct Due: Sendable, Hashable {
        public var ringing: [AlarmRequest] = []
        /// Stayed silent: nobody at the Mac, or it was asleep.
        public var skipped: [AlarmRequest] = []

        public init(ringing: [AlarmRequest] = [], skipped: [AlarmRequest] = []) {
            self.ringing = ringing
            self.skipped = skipped
        }
    }

    private enum State {
        case scheduled, ringing, snoozed(until: Date)
    }

    private struct Entry {
        let request: AlarmRequest
        var state = State.scheduled

        var due: Date? {
            switch state {
            case .scheduled: request.alarmDate
            case .snoozed(let until): until
            case .ringing: nil
            }
        }
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var changeHandler: (@Sendable () -> Void)?
    private let clock: @Sendable () -> Date

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    /// Called after an alarm was set, snoozed or cancelled, on any thread.
    public var onChange: (@Sendable () -> Void)? {
        get { lock.withLock { changeHandler } }
        set { lock.withLock { changeHandler = newValue } }
    }

    /// When the app has to look again.
    public var nextDue: Date? { lock.withLock { entries.values.compactMap(\.due).min() } }

    public var ringingIDs: Set<String> {
        lock.withLock { Set(entries.filter { if case .ringing = $0.value.state { true } else { false } }.keys) }
    }

    /// Takes the alarms that are due now and either rings or skips them.
    public func fire(now: Date, presence: MacPresence) -> Due {
        lock.withLock {
            var result = Due()
            let due = entries.compactMap { id, entry in entry.due.map { (id: id, date: $0) } }
                .filter { $0.date <= now }
                .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
            for (id, date) in due {
                guard let request = entries[id]?.request else { continue }
                if presence.isInUse, now.timeIntervalSince(date) <= Self.lateLimit {
                    entries[id]?.state = .ringing
                    result.ringing.append(request)
                } else {
                    entries[id] = nil
                    result.skipped.append(request)
                }
            }
            return result
        }
    }

    /// Does nothing to an alarm that is still to come.
    public func snooze(alarmID: String, until: Date) {
        let now = clock()
        let changed = lock.withLock {
            guard let entry = entries[alarmID] else { return false }
            if case .scheduled = entry.state, entry.request.alarmDate > now { return false }
            entries[alarmID]?.state = .snoozed(until: until)
            return true
        }
        if changed { onChange?() }
    }

    // MARK: AlarmScheduling

    public func schedule(_ request: AlarmRequest) async throws -> UUID {
        let id = request.alarmID.uuidString
        lock.withLock {
            // A ringing or snoozed alarm belongs to the user.
            if case .scheduled = entries[id]?.state ?? .scheduled { entries[id] = Entry(request: request) }
        }
        onChange?()
        return request.alarmID
    }

    /// Also closes a ringing alert. Unknown alarms are already gone.
    public func cancel(alarmID: String) throws {
        if lock.withLock({ entries.removeValue(forKey: alarmID) }) != nil { onChange?() }
    }

    public func snooze(alarmID: String, until date: Date, replacement: AlarmRequest?) async throws -> String {
        snooze(alarmID: alarmID, until: date)
        return alarmID
    }

    /// An alarm that is due but not yet rung counts as active, so a check at
    /// that moment leaves it alone.
    public func registeredAlarms() throws -> [String: RegisteredAlarmState] {
        let now = clock()
        return lock.withLock {
            entries.mapValues { entry in
                if case .scheduled = entry.state, entry.request.alarmDate > now { .scheduled } else { .active }
            }
        }
    }

    public var observedCapacityLimit: Int? { nil }

    public func snoozeEnds() -> [String: Date] {
        lock.withLock { entries.compactMapValues { if case .snoozed(let until) = $0.state { until } else { nil } } }
    }
}
