import MeetingAlarmCore
import SwiftUI

// Wording and colours that the iPhone and Mac apps share.

/// When a meeting starts, on the screen of a ringing alarm.
enum StartText {
    static func text(_ start: Date, now: Date) -> String {
        let seconds = start.timeIntervalSince(now)
        if seconds > 60 { return "Starts in \(MenuBarText.countdown(to: start, now: now))" }
        if seconds > 0 { return "Starts in \(Int(seconds.rounded(.up))) s" }
        if seconds > -60 { return "Starting now" }
        return "Started \(Int(-seconds / 60)) min ago"
    }
}

/// The last check in a word or two.
/// - Parameter isOff: the user turned alarms off on this device.
func statusText(_ health: SnapshotHealth?, isOff: Bool) -> String {
    if isOff { return "Off on this \(deviceName)" }
    return health?.text ?? "Not checked yet"
}

// MARK: - Alarm status

extension EnvironmentValues {
    /// The user turned alarms off on this device.
    @Entry var alarmsAreOff = false
}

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

    /// - Parameter isOff: the user turned alarms off on this device, which
    /// silences them like a pause does.
    func text(isOff: Bool = false) -> String {
        switch self {
        case .verified: "\(alarmNoun.capitalized) set"
        case .snoozed(let until): "Snoozed until \(until.formatted(.dateTime.hour().minute()))"
        case .active: wording("Ringing or snoozed", mac: "Showing or snoozed")
        case .offByUser: "\(alarmNoun.capitalized) off"
        case .paused: isOff ? "\(alarmNoun.capitalized) off" : "Paused"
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
    /// An all-day event has no time of its own.
    var startText: String { isAllDay ? "All-day" : startDate.formatted(.dateTime.hour().minute()) }

    var ringsAtStart: Bool {
        !isAllDay && (plannedAlarmDate.map { abs($0.timeIntervalSince(startDate)) < 1 } ?? false)
    }

    /// When it rings. Only a verified alarm gets a time (FR-15). nil when it
    /// just rings at the start: the row already shows that time and a bell.
    func ringText(_ status: AlarmStatus, isOff: Bool = false, calendar: Calendar = .current) -> String? {
        guard status == .verified, let alarm = plannedAlarmDate else { return status.text(isOff: isOff) }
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
        spokenStart(title: showsTitle ? line.title : nil, start: line.startDate, now: now, calendar: calendar)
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
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }
}
