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

/// The question about problem reports, on Today or in the Mac's menu after setup.
/// Short on purpose: the privacy policy, linked beside it, has the details.
enum ProblemReportText {
    static let title = "Send problem reports?"
    static let summary = "\(purpose) They go to Sentry, our error-tracking service, and never include your meetings."
    static let purpose = "Reports help us fix crashes and missed \(alarmNoun)s."
    static let question = "\(purpose) They say what went wrong, the app's latest steps and your device type, and go to Sentry, our error-tracking service. Your meetings and calendars are never included."
    static let choice = "You can change this in Settings."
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
    static let events = "Canceled events never \(wording("ring", mac: "alert")). Tentative and unanswered are invitations you answered Maybe or haven't answered. Free is how an event shows your time in your calendar; you can still turn on the \(alarmNoun) of a single one."
    static let allDay = "All-day events, such as birthdays and holidays, \(wording("ring", mac: "alert")) once, on their first day, even if they're marked Free."
    static let free = "This event is marked Free, so its \(alarmNoun) is off unless you turn it on."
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
