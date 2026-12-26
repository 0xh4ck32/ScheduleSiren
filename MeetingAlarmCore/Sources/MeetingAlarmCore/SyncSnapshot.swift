import Foundation

/// One upcoming meeting as presented to widgets / health UI.
///
/// `title == nil` means the privacy-preserving generic-label mode is active
/// (FR-17, PR-04): the snapshot then carries NO sensitive content for this
/// meeting. `alarmVerified` may only ever be set from verified AlarmKit
/// state — never from local intent to schedule (FR-15).
public struct SnapshotMeeting: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String?
    public let meetingStart: Date
    /// The ALARM moment (group fire moment for grouped members — §15.4).
    public let alarmDate: Date
    public let alarmVerified: Bool
    public let isFallbackToStart: Bool
    /// §15.4 (snapshot v3): opaque correlation key — the GROUP alarm's
    /// UUID string when this meeting SHARES one alarm with other meetings
    /// (grouped alarms, G0); nil for a standalone alarm. Widgets group
    /// display rows by this key instead of duplicating badges/countdowns.
    /// Purpose-limited: an opaque key, never content — no new sensitive
    /// data (PR-05).
    public let alarmGroupKey: String?
    /// v4: the meeting's verified alarms after `alarmDate`.
    public let laterAlarmDates: [Date]
    /// v4: why `alarmVerified` is false, so widgets can say it.
    public let alarmState: SnapshotAlarmState
    /// When its snoozed alarm rings again. Such a meeting stays listed after
    /// its start. Optional, so older v4 data still decodes.
    public let snoozedUntil: Date?
    /// Only a pause keeps it from ringing. `alarmState` stays `off`, which
    /// older versions can read. nil in older data.
    public let isPaused: Bool?

    public init(
        id: String,
        title: String?,
        meetingStart: Date,
        alarmDate: Date,
        alarmVerified: Bool,
        isFallbackToStart: Bool,
        alarmGroupKey: String? = nil,
        laterAlarmDates: [Date] = [],
        alarmState: SnapshotAlarmState? = nil,
        snoozedUntil: Date? = nil,
        isPaused: Bool? = nil
    ) {
        self.isPaused = isPaused
        self.snoozedUntil = snoozedUntil
        self.id = id
        self.title = title
        self.meetingStart = meetingStart
        self.alarmDate = alarmDate
        self.alarmVerified = alarmVerified
        self.isFallbackToStart = isFallbackToStart
        self.alarmGroupKey = alarmGroupKey
        self.laterAlarmDates = laterAlarmDates
        self.alarmState = alarmState ?? (alarmVerified ? .verified : .missing)
    }

    /// v3 entries lack the v4 fields; they listed verified meetings only.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            title: try c.decodeIfPresent(String.self, forKey: .title),
            meetingStart: try c.decode(Date.self, forKey: .meetingStart),
            alarmDate: try c.decode(Date.self, forKey: .alarmDate),
            alarmVerified: try c.decode(Bool.self, forKey: .alarmVerified),
            isFallbackToStart: try c.decode(Bool.self, forKey: .isFallbackToStart),
            alarmGroupKey: try c.decodeIfPresent(String.self, forKey: .alarmGroupKey),
            laterAlarmDates: try c.decodeIfPresent([Date].self, forKey: .laterAlarmDates) ?? [],
            alarmState: try c.decodeIfPresent(SnapshotAlarmState.self, forKey: .alarmState),
            snoozedUntil: try c.decodeIfPresent(Date.self, forKey: .snoozedUntil),
            isPaused: try c.decodeIfPresent(Bool.self, forKey: .isPaused)
        )
    }
}

/// A meeting's alarm as shown on widgets. `verified` only ever comes from
/// AlarmKit's own state (FR-15).
public enum SnapshotAlarmState: String, Sendable, Hashable, Codable {
    case verified
    /// Turned off, stopped or paused by the user.
    case off
    /// Wanted but not scheduled: a gap.
    case missing
}

/// Honest health state (FR-15, PRD §5): widgets must never imply fresh
/// verification merely because a countdown animates.
public enum SnapshotHealth: Sendable, Hashable, Codable {
    /// Last reconciliation verified recently; no known gaps.
    case healthy
    /// Data older than the presentation threshold — show age, not confidence.
    case stale
    /// Something needs user attention (permissions, unresolved cleanup,
    /// unscheduled gaps). Details live in the app's health screen; the
    /// snapshot only carries the flag (purpose-limited, PRD §6.3).
    case needsAttention
    /// User explicitly paused all alarms (§6.3.6 cleanup condition):
    /// owned alarms cancelled, agenda still readable. Wire-contract
    /// addition → snapshot version 2.
    case paused
}

/// Versioned, purpose-limited snapshot shared with widgets through the App
/// Group container (PRD §6.3, FR-16). Atomicity and stale-write protection
/// are the store's job (app target); this type defines the wire contract.
public struct SyncSnapshot: Sendable, Hashable, Codable {
    /// Bump on any incompatible contract change; readers must reject or
    /// migrate unknown versions rather than misinterpret fields.
    /// v2: added `SnapshotHealth.paused` (explicit-pause state, §6.3.6).
    /// v3: added `SnapshotMeeting.alarmGroupKey` (grouped alarms, §15.4)
    ///     — additive and purpose-limited; readers rejecting v2 show an
    ///     honest empty state rather than misgrouping standalone rows.
    /// v4: lists meetings without an alarm too (`alarmState`), later alarms
    ///     of the same meeting, and the end of a timed pause. Additive: v3
    ///     files still decode, so widgets keep working across the upgrade.
    public static let currentVersion = 4
    public static let oldestReadableVersion = 3

    public let version: Int
    public let generatedAt: Date
    /// Chronological, nearest-first; `first` is the next meeting.
    public let meetings: [SnapshotMeeting]
    /// Alarms confirmed present in AlarmKit state (FR-15).
    public let verifiedAlarmCount: Int
    /// Desired alarms that could not be scheduled (capacity/gaps, FR-11).
    public let unscheduledCount: Int
    /// End of the time range actually covered by verified alarms.
    public let coverageEnd: Date?
    /// Last successful calendar read (FR-15: reported SEPARATELY from…).
    public let lastCalendarReadAt: Date?
    /// …last successful alarm reconciliation (FR-15).
    public let lastReconciliationAt: Date?
    public let health: SnapshotHealth
    /// v4: end of a timed pause; nil when not paused or paused until resumed.
    public let pausedUntil: Date?

    public init(
        version: Int,
        generatedAt: Date,
        meetings: [SnapshotMeeting],
        verifiedAlarmCount: Int,
        unscheduledCount: Int,
        coverageEnd: Date?,
        lastCalendarReadAt: Date?,
        lastReconciliationAt: Date?,
        health: SnapshotHealth,
        pausedUntil: Date? = nil
    ) {
        self.version = version
        self.generatedAt = generatedAt
        self.meetings = meetings
        self.verifiedAlarmCount = verifiedAlarmCount
        self.unscheduledCount = unscheduledCount
        self.coverageEnd = coverageEnd
        self.lastCalendarReadAt = lastCalendarReadAt
        self.lastReconciliationAt = lastReconciliationAt
        self.health = health
        self.pausedUntil = pausedUntil
    }

    public var nextMeeting: SnapshotMeeting? { meetings.first }

    /// Staleness is computed against an injected reference time and an
    /// explicit threshold — the presentation policy (widget vs. app screen)
    /// decides, the snapshot does not.
    public func isStale(referenceNow: Date, maxAge: TimeInterval) -> Bool {
        referenceNow.timeIntervalSince(generatedAt) >= maxAge
    }

    /// The earliest meeting that has NOT started yet AND starts on the SAME
    /// calendar day as `referenceNow` — what the Home Screen widget presents
    /// as "the next meeting".
    ///
    /// Same-day scoping is an owner requirement: a meeting on another day
    /// (typically a future date inside the fetch horizon) must never appear
    /// on the widget as if it were current — owner-reported bug: a future
    /// 17:00 event surfaced on today's widget while the app's Today view
    /// (remaining-today meetings only) correctly showed nothing. Paired with
    /// the not-started condition this mirrors the Today view. The reference
    /// time and the calendar defining "the day" are injected by the
    /// presentation layer, mirroring `isStale(referenceNow:maxAge:)` — the
    /// snapshot itself stays policy-free.
    public func nextMeetingToday(
        referenceNow: Date,
        calendar: Calendar = .current
    ) -> SnapshotMeeting? {
        meetings
            .filter {
                $0.meetingStart > referenceNow
                    && calendar.isDate($0.meetingStart, inSameDayAs: referenceNow)
            }
            .min(by: { $0.meetingStart < $1.meetingStart })
    }
}