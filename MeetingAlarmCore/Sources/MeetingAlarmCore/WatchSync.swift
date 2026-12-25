import Foundation

// What the iPhone and the Apple Watch say to each other (PRD §13.1). The
// iPhone is the only scheduler: the Watch shows its state and asks for changes.

/// A meeting with a join link. The link itself never leaves the iPhone (FR-18).
public struct JoinableMeeting: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    /// nil when the user hides titles.
    public let title: String?
    public let start: Date
    public let end: Date

    public init(id: String, title: String?, start: Date, end: Date) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
    }
}

/// Everything the Watch knows, always sent whole.
public struct WatchState: Sendable, Hashable, Codable {
    public static let currentVersion = 1
    /// Only the next two days leave the iPhone (WR-08).
    public static let range: TimeInterval = 48 * 3600
    /// For a meeting whose calendar gives no end.
    static let assumedLength: TimeInterval = 3600

    public let version: Int
    public let sentAt: Date
    /// nil until the iPhone has checked the calendar once.
    public let snapshot: SyncSnapshot?
    /// False when the iPhone's last check failed, so `snapshot` is from an
    /// earlier one and its alarms may be gone.
    public let alarmsConfirmed: Bool
    public let needsSetup: Bool
    public let joinable: [JoinableMeeting]

    /// - Parameter outcome: the last check; nil when there was none yet.
    public init(snapshot: SyncSnapshot?, outcome: ReconciliationOutcome?, needsSetup: Bool, showsTitles: Bool, now: Date) {
        let end = now.addingTimeInterval(Self.range)
        version = Self.currentVersion
        sentAt = now
        self.snapshot = needsSetup ? nil : snapshot?.keepingMeetings(before: end)
        alarmsConfirmed = outcome.map { $0.lastReconciliationAt != nil } ?? false
        self.needsSetup = needsSetup
        joinable = needsSetup ? [] : (outcome?.lines ?? []).compactMap { line in
            let lineEnd = line.endDate ?? line.startDate.addingTimeInterval(Self.assumedLength)
            guard line.decision == .eligible, line.joinLink != nil, line.startDate < end, lineEnd > now else { return nil }
            return JoinableMeeting(id: line.id, title: showsTitles ? line.title : nil, start: line.startDate, end: lineEnd)
        }
    }

    public func canJoin(_ id: String) -> Bool { joinable.contains { $0.id == id } }

    /// Meetings going on now that can still be joined.
    public func inProgress(at now: Date) -> [JoinableMeeting] {
        joinable.filter { $0.start <= now && now < $0.end }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// Transfers can arrive out of order; the newest one counts. A date in
    /// the future means the clock was changed, so it doesn't block updates.
    public func replaces(_ old: WatchState?, now: Date) -> Bool {
        guard let old else { return true }
        return sentAt >= old.sentAt || old.sentAt > now.addingTimeInterval(60)
    }

    /// Whether something other than the time of the check is new. Updates
    /// that wake the Watch are limited per day.
    public func showsSame(as other: WatchState) -> Bool {
        func key(_ s: WatchState) -> [AnyHashable] {
            [s.snapshot?.meetings, s.snapshot?.health, s.snapshot?.unscheduledCount, s.snapshot?.pausedUntil,
             s.alarmsConfirmed, s.needsSetup, s.joinable]
        }
        return key(self) == key(other)
    }
}

extension SyncSnapshot {
    func keepingMeetings(before end: Date) -> SyncSnapshot {
        SyncSnapshot(
            version: version, generatedAt: generatedAt, meetings: meetings.filter { $0.meetingStart < end },
            verifiedAlarmCount: verifiedAlarmCount, unscheduledCount: unscheduledCount, coverageEnd: coverageEnd,
            lastCalendarReadAt: lastCalendarReadAt, lastReconciliationAt: lastReconciliationAt, health: health,
            pausedUntil: pausedUntil)
    }
}

extension WidgetContent {
    /// On the Watch an alarm counts as set only while the data is recent and
    /// the iPhone's last check worked (WR-07).
    public init?(state: WatchState, now: Date, calendar: Calendar = .current, groupsSharedAlarms: Bool = true) {
        guard let snapshot = state.snapshot else { return nil }
        self.init(
            snapshot: snapshot, now: now, calendar: calendar, groupsSharedAlarms: groupsSharedAlarms,
            alarmsConfirmed: state.alarmsConfirmed, trustsStaleAlarms: false)
    }
}

/// What the Watch can ask for. Sent only while the iPhone can answer, never
/// queued: a pause that arrives hours later would silence the wrong meetings.
public enum WatchRequest: Sendable, Hashable, Codable {
    case refresh
    case setAlarm(id: String, enabled: Bool)
    /// nil = until resumed.
    case pause(until: Date?)
    case resume
    case join(id: String)
    /// Asked when a meeting is opened, so that places, people and notes stay
    /// off the Watch until then. The Watch doesn't save them.
    case details(id: String)
}

/// What the Watch shows about an opened meeting besides its alarm.
public struct WatchDetails: Sendable, Hashable, Codable {
    public let end: Date?
    public let info: EventInfo

    /// nil when the user hides titles: these say more than a title.
    public init?(line: AgendaLine?, showsTitles: Bool) {
        guard let line, showsTitles else { return nil }
        end = line.endDate
        info = line.info.shortened
    }
}

public struct WatchReply: Sendable, Hashable, Codable {
    public enum Result: String, Sendable, Hashable, Codable {
        case done
        /// The iPhone app was open, so the meeting link is open there.
        case openedOnPhone
        /// iOS doesn't let an app in the background open a link.
        case phoneNotInUse
        case linkGone
        case failed
    }

    public let result: Result
    /// The iPhone's state after the request, checked against its alarms.
    public let state: WatchState
    /// Only in the answer to `WatchRequest.details`.
    public let details: WatchDetails?

    public init(result: Result, state: WatchState, details: WatchDetails? = nil) {
        self.result = result
        self.state = state
        self.details = details
    }
}

/// The last state received, shared by the Watch app and its complications.
public struct WatchStateStore: Sendable {
    private let url: URL

    public init(directoryURL: URL) {
        url = directoryURL.appendingPathComponent("watch-state.json")
    }

    public func write(_ state: WatchState) throws {
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    /// nil when absent, damaged or from a version this build can't read.
    public func read() -> WatchState? {
        (try? Data(contentsOf: url)).flatMap(WatchState.init(transferred:))
    }
}

extension WatchState {
    /// Key of the encoded state in a WatchConnectivity dictionary.
    public static let transferKey = "state"
    /// Handoff activity for Join, and its one value.
    public static let joinActivity = "com.0xh4ck32.schedulesiren.join"
    public static let joinActivityID = "id"

    public init?(transferred data: Data) {
        guard let state = try? JSONDecoder().decode(WatchState.self, from: data), state.isReadable else { return nil }
        self = state
    }

    var isReadable: Bool {
        version == Self.currentVersion && snapshot.map {
            (SyncSnapshot.oldestReadableVersion...SyncSnapshot.currentVersion).contains($0.version)
        } ?? true
    }
}
