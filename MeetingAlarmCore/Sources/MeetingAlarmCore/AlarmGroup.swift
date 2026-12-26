import Foundation

// MARK: - Meetings that ring together (docs/widget-design.md §15)
//
// Owner decision 2026-12-19: meetings share an alarm only when they are due
// to ring at the same moment, and that alarm names all of them. Meetings
// that merely overlap each keep their own. Pure, no platform imports: the
// app's AlarmKit adapter only renders what these types produce.

/// One desired ALARM: possibly a single meeting (singleton, v1 identity,
/// current behavior) or 2+ meetings due at the same moment sharing one
/// alarm (grouped, v2 identity). Downstream is uniform: the planner,
/// coordinator, ownership records, and snapshot all operate on groups.
public struct PlannedAlarmGroup: Sendable, Hashable, Identifiable {
    /// Member alarms in chronological order — sorted by
    /// (startDate, endDate, occurrence id) (§15.1
    /// determinism). Single-member groups carry the occurrence alone.
    public let members: [PlannedAlarm]
    /// When it rings: the moment every member asked for (§15.1).
    public let alarmDate: Date
    /// Title the alarm presents (§15.3): singleton = the occurrence's own
    /// title; group = joined/capped member names; the generic label for
    /// both in privacy mode. Sensitive content — never log it (PR-05).
    public let presentedTitle: String
    /// Deterministic identity: v1 `alarmID(occurrenceID:alarmDate:)` for
    /// singletons (§15.2.3 — unchanged, device ownership continuity);
    /// v2 `groupAlarmID(...)` for multi-member groups (membership + fire
    /// date + title fingerprint, §15.2.2).
    public let identity: UUID
    /// Buttons, sound and countdown title; nil when no options were given.
    public let presentation: AlarmPresentationSpec?

    public var id: UUID { identity }

    /// Sorted member occurrence IDs — the ownership/metadata correlation
    /// key. Opaque identifiers only; metadata never carries titles
    /// (PR-04/PR-05, §15.3).
    public var occurrenceIDs: [String] { members.map(\.occurrence.id).sorted() }

    var memberCodes: [String: String] {
        Dictionary(members.map { ($0.occurrence.id, MeetingCode.code(title: $0.occurrence.title, start: $0.occurrence.startDate)) }) { first, _ in first }
    }

    /// True when 2+ meetings share this alarm (grouped presentation).
    public var isGrouped: Bool { members.count > 1 }

    public init(members: [PlannedAlarm], alarmDate: Date, presentedTitle: String, identity: UUID,
                presentation: AlarmPresentationSpec? = nil) {
        self.members = members
        self.alarmDate = alarmDate
        self.presentedTitle = presentedTitle
        self.identity = identity
        self.presentation = presentation
    }
}

/// Puts alarms due at the same moment into one group (§15.1). Pure and
/// deterministic: the same alarms in ANY order yield the same groups → same
/// identities → idempotent reconciles (FR-12).
public struct AlarmGroupBuilder: Sendable {
    public init() {}

    /// - Parameter showsTitles: privacy mode (§15.3, `snapshotShowsTitles
    ///   == false`): alarms then say "Meeting" instead of names. It is part
    ///   of the identity, so toggling it re-arms the alarms.
    public func group(desired: [PlannedAlarm], showsTitles: Bool = true, options: AlarmOptions? = nil) -> [PlannedAlarmGroup] {
        let groups = Dictionary(grouping: desired, by: \.alarmDate).map { date, alarms in
            // Two of a meeting's own alarms can land on the same moment;
            // it is still one member.
            var seen: Set<String> = []
            let members = alarms.sorted(by: Self.isChronological).filter { seen.insert($0.occurrence.id).inserted }
            return Self.makeGroup(members: members, alarmDate: date, showsTitles: showsTitles, options: options)
        }

        // Nearest-first, deterministic tie-break (§15.1).
        return groups.sorted { lhs, rhs in
            if lhs.alarmDate != rhs.alarmDate { return lhs.alarmDate < rhs.alarmDate }
            return lhs.occurrenceIDs.joined(separator: ",") < rhs.occurrenceIDs.joined(separator: ",")
        }
    }

    private static func isChronological(_ lhs: PlannedAlarm, _ rhs: PlannedAlarm) -> Bool {
        let a = lhs.occurrence
        let b = rhs.occurrence
        if a.startDate != b.startDate { return a.startDate < b.startDate }
        if a.endDate != b.endDate { return a.endDate < b.endDate }
        return a.id < b.id
    }

    private static func makeGroup(
        members: [PlannedAlarm], alarmDate: Date, showsTitles: Bool, options: AlarmOptions?
    ) -> PlannedAlarmGroup {
        let presentedTitle: String
        var identity: UUID
        if members.count == 1 {
            // Singleton: v1 identity, unchanged (§15.2.3).
            presentedTitle = showsTitles ? members[0].occurrence.title : AlarmTitleComposer.genericTitle
            identity = AlarmIdentity.alarmID(occurrenceID: members[0].occurrence.id, alarmDate: alarmDate)
        } else {
            presentedTitle = showsTitles
                ? AlarmTitleComposer.compose(memberTitles: members.map { $0.occurrence.title })
                : AlarmTitleComposer.genericTitle
            identity = AlarmIdentity.groupAlarmID(
                memberIDs: members.map { $0.occurrence.id },
                alarmDate: alarmDate,
                titleFingerprint: presentedTitle
            )
        }
        let presentation = options.map {
            AlarmPresentationSpec(
                options: $0, presentedTitle: presentedTitle,
                canJoin: members.contains { $0.occurrence.joinLink != nil }, showsTitles: showsTitles)
        }
        if let presentation {
            identity = AlarmIdentity.alarmID(base: identity, presentation: presentation)
        }
        return PlannedAlarmGroup(
            members: members, alarmDate: alarmDate, presentedTitle: presentedTitle,
            identity: identity, presentation: presentation)
    }
}

/// Pure presented-title composition for group alarms (§15.3, caps
/// owner-confirmed in §12.10). Lives in core so `swift test` covers the
/// caps and the app adapter only renders a ready-made title. Fictional
/// fixtures only — titles never reach logs (PR-05).
public enum AlarmTitleComposer {
    /// Generic label for privacy mode (§15.3) — no names.
    public static let genericTitle = "Meeting"
    /// Each member title is truncated to this many characters (ellipsis
    /// included). AlarmKit documents no title limit; capping keeps the
    /// banner/full-screen presentation sane without mid-name garbage.
    public static let maxNameLength = 24
    /// At most this many names are joined; the rest fold into "+N more".
    public static let maxJoinedNames = 4
    public static let separator = " · "

    /// Joins member titles in the given (chronological) order:
    /// `Design Sync · 1:1 with Alex · Roadmap Review`, each name capped,
    /// at most 4 names, then `" +N more"`.
    public static func compose(memberTitles: [String]) -> String {
        guard !memberTitles.isEmpty else { return genericTitle }
        let shown = memberTitles.prefix(maxJoinedNames).map(truncate)
        var joined = shown.joined(separator: separator)
        let overflow = memberTitles.count - shown.count
        if overflow > 0 {
            joined += " +\(overflow) more"
        }
        return joined
    }

    /// Truncates to at most `maxNameLength` characters; the ellipsis
    /// counts toward the cap (23 content chars + "…" = 24).
    static func truncate(_ title: String) -> String {
        guard title.count > maxNameLength else { return title }
        let cut = title.index(title.startIndex, offsetBy: maxNameLength - 1)
        return String(title[..<cut]) + "…"
    }
}