import Foundation
import MeetingAlarmCore

/// The iPhone and the Watch ring an alarm; the Mac shows an alert.
func wording(_ alarm: String, mac alert: String) -> String {
    #if os(macOS)
    alert
    #else
    alarm
    #endif
}

let alarmNoun = wording("alarm", mac: "alert")

/// The device in texts that name it. iPadOS picks the iPad values in
/// Info.plist, which also works outside the main actor.
#if os(macOS)
let deviceName = "Mac"
#elseif os(iOS)
let deviceName = Bundle.main.object(forInfoDictionaryKey: "MADeviceName") as? String ?? "iPhone"
#endif

let problemReportsNote = "\(ProblemReportText.sent) \(ProblemReportText.neverSent)"

/// The question about problem reports, in setup and once after an update.
enum ProblemReportText {
    static let title = "Send problem reports?"
    static let purpose = "If Schedule Siren crashes, stops responding or can't set an \(alarmNoun), a report helps us fix it. It goes to Sentry, the service that stores reports for us."
    static let sent = "A report says what went wrong, the app's latest steps, your device model and the system version."
    static let neverSent = "It never includes your meetings, calendars, places, people or links."
    static let choice = "Nothing is sent unless you agree. You can change this in Settings at any time."
    static let agree = "Send reports"
    static let decline = "Don't send"
}

/// Also the address in the App Store listing, which App Review requires in the app too.
let privacyPolicyURL = URL(string: "https://softwaredevelopment.io/schedule-siren/privacy/")!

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

extension SnapshotHealth {
    /// The last check in a word or two.
    var text: String {
        switch self {
        case .healthy: "Ready"
        case .paused: "Paused"
        case .stale: "May be out of date"
        case .needsAttention: "Needs attention"
        }
    }
}

/// "Design Review starts on Monday at 10:00 AM."
/// - Parameter title: nil when the user hides titles.
func spokenStart(title: String?, start: Date, now: Date, calendar: Calendar = .current) -> String {
    let time = start.formatted(.dateTime.hour().minute())
    let when = calendar.isDate(start, inSameDayAs: now) ? "at \(time)" : "on \(start.formatted(.dateTime.weekday(.wide))) at \(time)"
    return "\(title ?? "Your next meeting") starts \(when)."
}

/// Texts about the meeting filters.
enum FilterText {
    static let events = "All-day, canceled and declined events never \(wording("ring", mac: "alert")). Tentative and unanswered are invitations you answered Maybe or haven't answered. Free is how an event shows your time in your calendar."
    static let keywords = "Meetings with one of these words in the title never \(wording("ring", mac: "alert"))."
    static let noCalendars = "No calendars selected, so " + wording("no meeting will ring.", mac: "there are no alerts.")
}

/// What every device says about a pause.
enum PauseText {
    static func title(until end: Date?) -> String {
        wording("Alarms", mac: "Alerts") + " are paused" + (end.map { " until \(PauseEnd.text($0))" } ?? "")
    }

    static func detail(until end: Date?) -> String {
        end == nil
            ? wording("No meeting will ring until you resume.", mac: "There are no alerts until you resume.")
            : "Later \(alarmNoun)s stay set."
    }
}
