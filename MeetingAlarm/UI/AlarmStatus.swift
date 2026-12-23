import MeetingAlarmCore
import SwiftUI

// Wording and colours that the iPhone and Mac apps share.

/// FR-04/§5: exclusions are explainable, not silent.
extension ExclusionReason {
    var displayText: String {
        switch self {
        case .allDay: "All-day"
        case .canceled: "Canceled"
        case .keywordExcluded(let keyword): "Keyword \"\(keyword)\""
        case .declinedInvitation: "Declined invitation"
        case .tentativeInvitation: "Tentative invitation"
        case .unansweredInvitation: "No response yet"
        case .markedFree: "Marked Free"
        case .noOtherAttendees: "No other attendees"
        case .outsideWorkingHours: "Outside your hours"
        case .nonWorkingDay: "Not on your \(alarmNoun) days"
        }
    }
}

extension ExclusionReason {
    /// Short enough for a one-line row; the details name the keyword.
    var rowText: String {
        if case .keywordExcluded = self { return "Skipped by keyword" }
        return displayText
    }
}

// MARK: - Alarm status

/// The one place that decides what a meeting's alarm status is called.
/// Rows, the next-meeting card and the details sheet all read from here so
/// they can never disagree about whether an alarm is set.
enum AlarmStatus: Equatable {
    case snoozed(until: Date)
    case verified, active, offByUser, paused, planned, alreadyStarted, gap
    case excluded(ExclusionReason)

    init(line: AgendaLine, now: Date = Date()) {
        switch line.decision {
        case .excluded(let reason):
            self = .excluded(reason)
        case .eligible:
            if let until = line.snoozedUntil, until > now {
                self = .snoozed(until: until)
            } else if line.isAlarmActive {
                self = .active
            } else if line.startDate <= now {
                // FR-13 skips a started meeting rather than firing late.
                // That is not a capacity gap, so it is not a warning.
                self = .alreadyStarted
            } else if line.isSilencedByPause {
                self = .paused
            } else if line.isVerified {
                self = .verified
            } else if line.isAlarmOffByUser {
                self = .offByUser
            } else if line.plannedAlarmDate != nil {
                self = .planned
            } else {
                self = .gap
            }
        }
    }

    var text: String {
        switch self {
        case .verified: "\(alarmNoun.capitalized) set"
        case .snoozed(let until): "Snoozed until \(until.formatted(.dateTime.hour().minute()))"
        case .active: wording("Ringing or snoozed", mac: "Showing or snoozed")
        case .offByUser: "\(alarmNoun.capitalized) off"
        case .paused: "Paused"
        case .planned: "Not confirmed yet"
        case .alreadyStarted: "In progress"
        case .gap: "\(alarmNoun.capitalized) not set"
        case .excluded(let reason): reason.displayText
        }
    }

    var symbol: String {
        switch self {
        case .verified: "checkmark.circle.fill"
        case .snoozed: "zzz"
        case .active: "bell.and.waves.left.and.right.fill"
        case .offByUser: "bell.slash"
        case .paused: "pause.circle"
        case .planned: "clock"
        case .alreadyStarted: "clock.arrow.circlepath"
        case .gap: "exclamationmark.triangle.fill"
        case .excluded: "minus.circle"
        }
    }

    var color: Color {
        switch self {
        case .verified, .active, .snoozed: Theme.verified
        case .gap: Theme.warning
        case .offByUser, .paused, .planned, .alreadyStarted, .excluded: Theme.secondaryText
        }
    }

    /// A confirmed alarm exists for the meeting.
    var willRing: Bool { self == .verified || self == .active || isSnoozed }

    var isSnoozed: Bool { if case .snoozed = self { true } else { false } }
}

extension AgendaLine {
    var ringsAtStart: Bool {
        plannedAlarmDate.map { abs($0.timeIntervalSince(startDate)) < 1 } ?? false
    }

    /// When it rings. Only a verified alarm gets a time (FR-15). nil when it
    /// just rings at the start: the row already shows that time and a bell.
    func ringText(_ status: AlarmStatus, calendar: Calendar = .current) -> String? {
        guard status == .verified, let alarm = plannedAlarmDate else { return status.text }
        let more = verifiedAlarmDates.count - 1
        let suffix = more > 0 ? " and \(more) more" : ""
        if ringsAtStart { return more > 0 ? "At start" + suffix : nil }
        let isSameDay = calendar.isDate(alarm, inSameDayAs: startDate)
        let format: Date.FormatStyle = isSameDay ? .dateTime.hour().minute() : .dateTime.weekday().hour().minute()
        return alarm.formatted(format) + suffix
    }
}

extension MeetingLink.Provider {
    var name: String {
        switch self {
        case .zoom: "Zoom"
        case .googleMeet: "Google Meet"
        case .teams: "Teams"
        case .webex: "Webex"
        }
    }
}

/// The next meeting as Shortcuts and Siri say it.
enum NextMeeting {
    static func next(in lines: [AgendaLine], now: Date) -> AgendaLine? {
        lines.filter { $0.decision == .eligible && $0.startDate > now }.min { $0.startDate < $1.startDate }
    }

    /// Siri can speak on a locked device, so this follows the title setting.
    static func describe(_ line: AgendaLine, showsTitle: Bool, now: Date, calendar: Calendar = .current) -> String {
        let time = line.startDate.formatted(.dateTime.hour().minute())
        let when = calendar.isDate(line.startDate, inSameDayAs: now)
            ? "at \(time)" : "on \(line.startDate.formatted(.dateTime.weekday(.wide))) at \(time)"
        return showsTitle ? "\(line.title) starts \(when)." : "Your next meeting starts \(when)."
    }
}

/// A calendar in a checklist: its colour, name and upcoming meetings.
struct CalendarChoiceLabel: View {
    let choice: CalendarService.CalendarChoice

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(choice.color.map { Color(cgColor: $0) } ?? .secondary)
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.title)
                Text(choice.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
