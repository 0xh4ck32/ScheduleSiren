import Foundation

// Sharing a pause between a person's devices: the rules. Plain values, so
// every rule can be tested without iCloud. `PauseSharing` runs them.

public enum DeviceKind: String, Sendable, Hashable, Codable, CaseIterable {
    case iPhone, watch, iPad, mac

    public var name: String {
        switch self {
        case .iPhone: "iPhone"
        case .watch: "Apple Watch"
        case .iPad: "iPad"
        case .mac: "Mac"
        }
    }
}

/// The latest pause or resume a person made, on any device.
public struct SharedPause: Sendable, Hashable, Codable {
    public let id: UUID
    public let isPaused: Bool
    /// The end of a timed pause; nil = until resumed. For a resume, the end of
    /// the pause it cut short: a device that missed the resume is silent
    /// until then.
    public let until: Date?
    public let changedAt: Date
    public let source: DeviceKind

    public init(id: UUID = UUID(), isPaused: Bool, until: Date?, changedAt: Date, source: DeviceKind) {
        self.id = id
        self.isPaused = isPaused
        self.until = until
        self.changedAt = changedAt
        self.source = source
    }

    /// Whether alarms are silent at `now`. A timed pause ends by itself.
    public func isActive(at now: Date) -> Bool { isPaused && (until.map { $0 > now } ?? true) }

    /// A clock that is ahead must not make a change win for hours, so a
    /// change counts as made at the latest when iCloud received it.
    public func received(at date: Date) -> SharedPause {
        SharedPause(id: id, isPaused: isPaused, until: until, changedAt: min(changedAt, date), source: source)
    }

    /// The same order on every device, also for two changes at one moment.
    func isNewer(than other: SharedPause) -> Bool {
        (changedAt, id.uuidString) > (other.changedAt, other.id.uuidString)
    }

    /// Whether a device that only knows this pause is silent for at least as
    /// long as `other` asks for.
    func covers(_ other: SharedPause) -> Bool {
        guard isPaused else { return false }
        guard let until else { return true }
        return other.until.map { until >= $0 } ?? false
    }
}

/// What a device tells the others about itself.
public struct SharedDevice: Sendable, Hashable, Codable, Identifiable {
    /// Random, made by the app.
    public let id: UUID
    public let kind: DeviceKind
    /// An iPhone whose Watch has the app. The Watch rings only with it.
    public let hasWatch: Bool
    /// The last change this device applied and checked.
    public let confirmed: SharedPause?
    /// Its alarms are set up to here at most.
    public let alarmsUntil: Date
    public let seenAt: Date
    /// The meetings it has alarms for. nil from a Mac and from older versions.
    public let alarms: SharedAlarms?

    public init(
        id: UUID, kind: DeviceKind, hasWatch: Bool = false, confirmed: SharedPause?, alarmsUntil: Date, seenAt: Date,
        alarms: SharedAlarms? = nil
    ) {
        self.alarms = alarms
        self.id = id
        self.kind = kind
        self.hasWatch = hasWatch
        self.confirmed = confirmed
        self.alarmsUntil = alarmsUntil
        self.seenAt = seenAt
    }

    /// Unchanged devices don't write again at every check.
    static let renewsAfter: TimeInterval = 12 * 3600

    func isWorthSaving(over old: SharedDevice?) -> Bool {
        guard let old else { return true }
        return old.confirmed != confirmed || old.hasWatch != hasWatch || old.kind != kind || old.alarms != alarms
            || seenAt.timeIntervalSince(old.seenAt) >= Self.renewsAfter
    }
}

/// What this device knows about the shared pause. Kept between launches.
public struct PauseSharingState: Sendable, Hashable, Codable {
    public let deviceID: UUID
    /// The device this was saved on. A backup carries it to a new one, which
    /// must not pass for the old one.
    private var installation: String?
    /// The iCloud account the rest belongs to.
    public private(set) var account: String?
    public private(set) var current: SharedPause?
    /// `current` was made here and iCloud doesn't have it yet.
    public private(set) var isUnsent = false
    /// The last change that a successful check applied here.
    public private(set) var confirmed: SharedPause?
    /// iCloud has the place for our records and will tell us about changes.
    public var isPrepared: Bool { preparedVersion == Self.preparation }
    /// Goes up when iCloud has to tell us about more than before.
    private static let preparation = 2
    private var preparedVersion: Int?
    /// Sharing is off, but iCloud may still list this device.
    public private(set) var mustLeave = false
    /// Every other device, as last fetched.
    public private(set) var others: [SharedDevice] = []
    // Optional, so that what older versions saved still decodes.
    private var alarmRecord: AlarmRecord?
    private var meetingSwitches: MeetingSwitches?
    private var appliedSwitches: Set<UUID>?
    private var switchesUnsent: Bool?
    private var appliedAnswers: Set<UUID>?
    private var calendarRecord: CalendarRecord?
    private var followedCalendarChange: UUID?

    public init(deviceID: UUID = UUID(), installation: String? = nil) {
        self.deviceID = deviceID
        self.installation = installation
    }

    /// `nil` when the system can't say yet.
    public mutating func use(installation new: String?) {
        guard let new, new != installation else { return }
        if installation == nil { installation = new } else { self = PauseSharingState(installation: new) }
    }

    /// The person paused or resumed on this device.
    public mutating func change(isPaused: Bool, until: Date?, source: DeviceKind, now: Date) {
        // Later than everything this device knows, even if its clock is behind.
        let date = max(now, current.map { $0.changedAt.addingTimeInterval(0.001) } ?? now)
        let end = isPaused ? until : (current?.isPaused == true ? current?.until : nil)
        current = SharedPause(isPaused: isPaused, until: end, changedAt: date, source: source)
        isUnsent = true
    }

    public enum Next: Sendable, Hashable {
        case nothing
        /// Another device's change is newer: apply it here.
        case apply(SharedPause)
        case send(SharedPause)
    }

    /// `remote` is the pause iCloud has, with `received(at:)` applied.
    public mutating func receive(_ remote: SharedPause?, now: Date) -> Next {
        guard let remote else { return isUnsent ? current.map(Next.send) ?? .nothing : .nothing }
        guard let mine = current else { return adopt(remote) }
        if mine.id == remote.id {
            // Sent earlier, but the answer got lost.
            isUnsent = false
            current = remote
            return .nothing
        }
        guard isUnsent else { return adopt(remote) }
        guard mine.isNewer(than: remote) else { return adopt(remote) }
        // A pause that is over has nothing left to say, unless the others
        // are still in an older pause that it replaced.
        if mine.isPaused, !mine.isActive(at: now), !remote.isActive(at: now) { return adopt(remote) }
        return .send(mine)
    }

    private mutating func adopt(_ remote: SharedPause) -> Next {
        current = remote
        isUnsent = false
        return .apply(remote)
    }

    /// iCloud took `pause`. The person may have made another change meanwhile.
    public mutating func sent(_ pause: SharedPause, receivedAt: Date) {
        guard current?.id == pause.id else { return }
        current = pause.received(at: receivedAt)
        isUnsent = false
    }

    public mutating func prepared() { preparedVersion = Self.preparation }
    public mutating func left() { mustLeave = false }
    public mutating func confirm(_ pause: SharedPause) { confirmed = pause }

    /// A check found these meetings and their alarms on this device.
    public mutating func update(alarmsOf lines: [AgendaLine], now: Date) {
        var record = alarmRecord ?? AlarmRecord(since: now)
        record.update(with: lines, now: now)
        alarmRecord = record
    }

    var alarms: SharedAlarms? { alarmRecord?.shared }

    public mutating func update(others new: [SharedDevice]) { others = new.filter { $0.id != deviceID } }

    // MARK: Single meetings

    public var switches: MeetingSwitches { meetingSwitches ?? MeetingSwitches() }
    /// iCloud lacks a choice made here.
    public var hasUnsentSwitches: Bool { switchesUnsent ?? false }
    /// Choices that no meeting on this device has taken over yet, by code. A
    /// meeting may appear in this device's calendar later than elsewhere.
    public var pendingSwitches: [String: MeetingSwitch] {
        switches.byCode.filter { !(appliedSwitches ?? []).contains($0.value.id) }
    }

    /// The person turned one meeting's alarm off or on here.
    public mutating func setSwitch(_ code: String, isOn: Bool, now: Date) {
        var new = switches
        _ = new.set(code, isOn: isOn, now: now)
        meetingSwitches = new
        switchesUnsent = true
    }

    /// Answers from other devices that this one hasn't followed yet.
    public var hasNewAnswers: Bool { switches.answers.contains { !(appliedAnswers ?? []).contains($0.value.id) } }

    func hasFollowed(_ answer: AlarmAnswer) -> Bool { appliedAnswers?.contains(answer.id) ?? false }

    /// The person stopped or snoozed an alarm here.
    public mutating func answer(_ alarm: AnsweredAlarm, snoozedUntil: Date?, source: DeviceKind, now: Date) -> AlarmAnswer {
        var new = switches
        let answer = new.answer(alarm, snoozedUntil: snoozedUntil, source: source, now: now)
        meetingSwitches = new
        switchesUnsent = true
        followed([answer.id])
        return answer
    }

    /// These answers need nothing more here.
    public mutating func followed(_ ids: Set<UUID>) { appliedAnswers = (appliedAnswers ?? []).union(ids) }

    /// Returns whether another device's choice is new here.
    public mutating func receive(_ remote: MeetingSwitches, now: Date) -> Bool {
        let known = pendingSwitches
        var new = switches
        new.merge(remote, now: now)
        meetingSwitches = new
        appliedSwitches = appliedSwitches?.intersection(new.byCode.values.map(\.id))
        appliedAnswers = appliedAnswers?.intersection(new.answers.values.map(\.id))
        switchesUnsent = new.addsTo(remote)
        return pendingSwitches.contains { known[$0.key]?.id != $0.value.id }
    }

    /// iCloud took `sent`. The person may have made another change meanwhile.
    public mutating func sentSwitches(_ sent: MeetingSwitches, receivedAt: Date) {
        var new = switches
        // Only the next fetch drops old choices, by this device's clock.
        new.merge(sent.received(at: receivedAt), now: .distantPast)
        meetingSwitches = new
        switchesUnsent = new.addsTo(sent)
    }
    public mutating func applied(_ ids: Set<UUID>) { appliedSwitches = (appliedSwitches ?? []).union(ids) }

    // MARK: The calendar

    /// A check read these meetings. Returns what the other devices should
    /// look for; the first check has nothing to compare with.
    public mutating func update(calendarOf lines: [AgendaLine], now: Date) -> CalendarChange? {
        let record = CalendarRecord(lines, now: now)
        defer { calendarRecord = record }
        guard let found = calendarRecord.map({ record.changes(since: $0, now: now) }) else { return nil }
        var new = switches
        guard let change = new.announce(new: found.new, gone: found.gone, now: now) else { return nil }
        meetingSwitches = new
        switchesUnsent = true
        followedCalendarChange = change.id
        return change
    }

    /// Another device's, until `followed`.
    public var newCalendarChange: CalendarChange? { switches.calendarChange.flatMap { $0.id == followedCalendarChange ? nil : $0 } }
    public mutating func followed(_ change: CalendarChange) { followedCalendarChange = change.id }
    /// Whether this device's calendar, as last read, differs from it.
    public func lacks(_ change: CalendarChange) -> Bool { calendarRecord?.lacks(change) ?? true }

    /// The pause of one account never goes to another. This device stays as
    /// it is until the new account says something.
    public mutating func use(account new: String) {
        guard account != new else { return }
        // Changes made before the first contact belong to the first account.
        if account != nil { self = PauseSharingState(deviceID: deviceID, installation: installation) }
        account = new
    }

    /// Sharing was switched off or on again: the next contact starts afresh
    /// and takes over what the other devices share.
    public mutating func forget(mustLeave: Bool) {
        self = PauseSharingState(deviceID: deviceID, installation: installation)
        self.mustLeave = mustLeave
    }
}
