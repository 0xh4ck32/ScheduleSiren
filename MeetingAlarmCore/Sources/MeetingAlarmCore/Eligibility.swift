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

    /// The same meeting, starting at another moment.
    func starting(at date: Date) -> MeetingOccurrence {
        MeetingOccurrence(
            id: id, title: title, startDate: date, endDate: endDate, isAllDay: isAllDay, status: status, participation: participation,
            hasOtherAttendees: hasOtherAttendees, isMarkedFree: isMarkedFree, calendarID: calendarID, alertMinutes: alertMinutes,
            joinLink: joinLink, info: info)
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
/// declined events and events marked Free by default; the user can include all but canceled ones.
/// Keyword exclusions are user-configurable. Slices land
/// test-first; see docs/IMPLEMENTATION_PLAN.md Phase 2.
public struct EligibilityPolicy: Sendable {
    /// Alarm on tentative/unanswered invitations (FR-04). On by default by
    /// owner decision 2026-12-18; the user can opt out.
    /// Declined invitations are never included by this flag.
    public let includesTentativeAndUnanswered: Bool
    /// Alarm on events marked Free. Off by default (owner decision
    /// 2026-12-19).
    public let includesFreeEvents: Bool
    /// Alarm on invitations the user declined. Off by default.
    public let includesDeclined: Bool
    /// When all-day events ring, in minutes from midnight on their first day.
    /// nil, the default, leaves them out. Calendars mark most all-day events
    /// Free, so that doesn't count for them, and neither do hours, because
    /// this time was chosen for them. The days do.
    public let allDayMinute: Int?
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
        includesDeclined: Bool = false,
        allDayMinute: Int? = nil,
        excludedKeywords: [String] = [],
        requiresOtherAttendees: Bool = false,
        workingHours: WorkingHours? = nil,
        calendar: Calendar = .current
    ) {
        self.includesTentativeAndUnanswered = includesTentativeAndUnanswered
        self.includesFreeEvents = includesFreeEvents
        self.includesDeclined = includesDeclined
        self.allDayMinute = allDayMinute
        self.excludedKeywords = excludedKeywords
        self.requiresOtherAttendees = requiresOtherAttendees
        self.workingHours = workingHours
        self.calendar = calendar
    }

    /// `choice` is the user's for this occurrence. It matters only for an
    /// event marked Free: turned on, it rings at any hour and without others.
    public func evaluation(for occurrence: MeetingOccurrence, choice: OccurrenceOverride? = nil) -> EligibilityDecision {
        if occurrence.isAllDay, allDayMinute == nil {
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
            if !includesDeclined {
                return .excluded(.declinedInvitation)
            }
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
        if !includesFreeEvents, occurrence.isMarkedFree, !occurrence.isAllDay {
            return .excluded(.markedFree)
        }
        if requiresOtherAttendees, occurrence.hasOtherAttendees == false {
            return .excluded(.noOtherAttendees)
        }
        if let workingHours {
            if occurrence.isAllDay {
                let weekday = calendar.component(.weekday, from: occurrence.startDate)
                return workingHours.weekdays.contains(weekday) ? .eligible : .excluded(.nonWorkingDay)
            }
            if let reason = workingHours.exclusion(for: occurrence.startDate, calendar: calendar) {
                return .excluded(reason)
            }
        }
        return .eligible
    }

    /// An all-day event starts at midnight, when nobody wants an alarm. From
    /// here on it starts at the chosen time instead.
    func placed(_ occurrence: MeetingOccurrence) -> MeetingOccurrence {
        guard occurrence.isAllDay, let allDayMinute else { return occurrence }
        let day = calendar.startOfDay(for: occurrence.startDate)
        let time = calendar.date(bySettingHour: allDayMinute / 60 % 24, minute: allDayMinute % 60, second: 0, of: day)
        return occurrence.starting(at: time ?? day)
    }

    /// Returns the first configured keyword matched case-insensitively
    /// as a substring of the title, preserving the configured spelling.
    private func matchedKeyword(for title: String) -> String? {
        let haystack = title.lowercased()
        return excludedKeywords.first { haystack.contains($0.lowercased()) }
    }
}