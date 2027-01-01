import Foundation

/// A normalized, single occurrence of a calendar event, produced by the
/// app-target EventKit adapter. The core never sees EKEvent (PRD §6.2:
/// calendar adapter → normalized occurrences → rules).
///
/// Identity/matching fields for recurring-event robustness (PRD §6.3.3) are
/// added test-first when the matching slice lands.
public struct MeetingOccurrence: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let status: EventStatus
    /// The user's participation status when the provider exposes it
    /// (nil = unknown/ambiguous; never assumed to mean declined, FR-04).
    public let participation: ParticipationStatus?
    /// Whether anyone besides the user is invited (nil = unknown).
    public let hasOtherAttendees: Bool?
    /// Shown as Free in the calendar, so it doesn't take up the user's time.
    /// False when the calendar doesn't say.
    public let isMarkedFree: Bool
    /// Calendar identifier, for per-calendar lead times (FR-02).
    public let calendarID: String?
    /// The event's own alerts, in minutes before its start.
    public let alertMinutes: [Int]
    /// Validated join link (FR-18). In memory only.
    public let joinLink: MeetingLink?
    /// Place, people and notes. In memory only.
    public let info: EventInfo

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        status: EventStatus = .confirmed,
        participation: ParticipationStatus? = nil,
        hasOtherAttendees: Bool? = nil,
        isMarkedFree: Bool = false,
        calendarID: String? = nil,
        alertMinutes: [Int] = [],
        joinLink: MeetingLink? = nil,
        info: EventInfo = EventInfo()
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.status = status
        self.participation = participation
        self.hasOtherAttendees = hasOtherAttendees
        self.isMarkedFree = isMarkedFree
        self.calendarID = calendarID
        self.alertMinutes = alertMinutes
        self.joinLink = joinLink
        self.info = info
    }
}

/// Normalized event lifecycle status from the calendar adapter.
public enum EventStatus: Sendable, Hashable {
    case confirmed
    case canceled
}

/// Normalized current-user participation status (from provider metadata
/// where identifiable; nil on the occurrence means unknown).
public enum ParticipationStatus: Sendable, Hashable {
    case accepted
    case declined
    case tentative
    case notYetResponded
}

/// Why an occurrence is not eligible (FR-04 requires the policy to be
/// displayable, so exclusions carry a reason).
public enum ExclusionReason: Sendable, Hashable, Codable {
    case allDay
    case canceled
    /// Matched a user-configured exclusion keyword (FR-04); carries the
    /// configured keyword for display.
    case keywordExcluded(String)
    case declinedInvitation
    case tentativeInvitation
    case unansweredInvitation
    case markedFree
    /// Nobody else is invited, and the user only wants real meetings.
    case noOtherAttendees
    case outsideWorkingHours
    case nonWorkingDay
}

/// When the user wants alarms. Minutes count from midnight; an end at or
/// before the start runs past midnight and belongs to the day it starts on.
public struct WorkingHours: Sendable, Hashable, Codable {
    public var startMinute: Int
    public var endMinute: Int
    /// `Calendar` weekday numbers: 1 = Sunday … 7 = Saturday.
    public var weekdays: Set<Int>

    public init(startMinute: Int, endMinute: Int, weekdays: Set<Int>) {
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.weekdays = weekdays
    }

    func exclusion(for date: Date, calendar: Calendar) -> ExclusionReason? {
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        var weekday = parts.weekday ?? 1
        if startMinute < endMinute {
            guard (startMinute..<endMinute).contains(minute) else { return .outsideWorkingHours }
        } else if minute < startMinute {
            guard minute < endMinute else { return .outsideWorkingHours }
            weekday = weekday == 1 ? 7 : weekday - 1 // last night's hours
        }
        return weekdays.contains(weekday) ? nil : .nonWorkingDay
    }
}

public enum EligibilityDecision: Sendable, Hashable {
    case eligible
    case excluded(ExclusionReason)
}

/// Default eligibility policy (FR-04): excludes all-day, canceled, and
/// declined events and events marked Free by default; keyword exclusions user-configurable. Slices land
/// test-first; see docs/IMPLEMENTATION_PLAN.md Phase 2.
public struct EligibilityPolicy: Sendable {
    /// Alarm on tentative/unanswered invitations (FR-04). On by default by
    /// owner decision 2026-12-18; the user can opt out.
    /// Declined invitations are never included by this flag.
    public let includesTentativeAndUnanswered: Bool
    /// Alarm on events marked Free. Off by default (owner decision
    /// 2026-12-19).
    public let includesFreeEvents: Bool
    /// User-configured title keywords to exclude, e.g. "Focus Time",
    /// "Lunch", "PTO" (FR-04). Matched case-insensitively as substrings.
    public let excludedKeywords: [String]
    /// Only meetings known to have nobody else invited are excluded.
    public let requiresOtherAttendees: Bool
    /// nil = any time, any day.
    public let workingHours: WorkingHours?
    /// Defines local time for `workingHours`.
    public let calendar: Calendar

    public init(
        includesTentativeAndUnanswered: Bool = true,
        includesFreeEvents: Bool = false,
        excludedKeywords: [String] = [],
        requiresOtherAttendees: Bool = false,
        workingHours: WorkingHours? = nil,
        calendar: Calendar = .current
    ) {
        self.includesTentativeAndUnanswered = includesTentativeAndUnanswered
        self.includesFreeEvents = includesFreeEvents
        self.excludedKeywords = excludedKeywords
        self.requiresOtherAttendees = requiresOtherAttendees
        self.workingHours = workingHours
        self.calendar = calendar
    }

    /// `choice` is the user's for this occurrence. It matters only for an
    /// event marked Free: turned on, it rings at any hour and without others.
    public func evaluation(for occurrence: MeetingOccurrence, choice: OccurrenceOverride? = nil) -> EligibilityDecision {
        if occurrence.isAllDay {
            return .excluded(.allDay)
        }
        if occurrence.status == .canceled {
            return .excluded(.canceled)
        }
        if let keyword = matchedKeyword(for: occurrence.title) {
            return .excluded(.keywordExcluded(keyword))
        }
        switch occurrence.participation {
        case .declined:
            return .excluded(.declinedInvitation)
        case .tentative:
            if !includesTentativeAndUnanswered {
                return .excluded(.tentativeInvitation)
            }
        case .notYetResponded:
            if !includesTentativeAndUnanswered {
                return .excluded(.unansweredInvitation)
            }
        case .accepted, nil:
            break
        }
        if occurrence.isMarkedFree, case .enabled = choice {
            return .eligible
        }
        if !includesFreeEvents, occurrence.isMarkedFree {
            return .excluded(.markedFree)
        }
        if requiresOtherAttendees, occurrence.hasOtherAttendees == false {
            return .excluded(.noOtherAttendees)
        }
        if let reason = workingHours?.exclusion(for: occurrence.startDate, calendar: calendar) {
            return .excluded(reason)
        }
        return .eligible
    }

    /// Returns the first configured keyword matched case-insensitively
    /// as a substring of the title, preserving the configured spelling.
    private func matchedKeyword(for title: String) -> String? {
        let haystack = title.lowercased()
        return excludedKeywords.first { haystack.contains($0.lowercased()) }
    }
}