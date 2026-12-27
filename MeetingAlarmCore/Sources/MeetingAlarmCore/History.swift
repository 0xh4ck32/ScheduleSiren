import Foundation

/// What asked for a calendar check.
public enum CheckTrigger: String, Sendable {
    /// iOS, while the app was closed.
    case background = "by iOS in the background"
    case opened = "app opened"
    case widget, shortcut, watch
    case otherDevice = "change from another device"
    /// iOS said so while the app was running.
    case calendar = "calendar changed"
    /// A button, a changed setting or a stopped alarm.
    case app = "in the app"
}

/// A pause, a resume or one meeting's switch on its way between devices. The
/// ID is random and the same on every device, so the histories of two devices
/// can be laid side by side. It says nothing about which meeting it was.
public struct SharedChange: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// The person made it on this device.
        case madeHere
        /// iCloud has it, so the other devices can get it.
        case sent
        /// Fetched for the first time.
        /// `from` is only the kind of device, and nil if nobody said.
        /// `afterPush`: iCloud woke this device; otherwise it asked by itself.
        case received(madeAt: Date, from: DeviceKind? = nil, afterPush: Bool)
        /// A check took it over; this many alarms are set now.
        case applied(alarms: Int)
        /// No meeting in this device's calendars matches it so far.
        case noMeeting
        /// What it did to the alarm here.
        case followed(AnswerResponse)
        /// The alarms couldn't be read; the next contact tries again.
        case notFollowed
        /// Whether this device's calendar has the other device's change now.
        case looked(found: Bool)
    }

    let id: String
    let what: String
    let step: Step
    private var isSnooze = false
    /// `what` without a time or a count.
    private let kind: String

    init(_ pause: SharedPause, _ step: Step) {
        id = String(pause.id.uuidString.prefix(8))
        what = pause.isPaused ? "pause" : "resume"
        kind = what
        self.step = step
    }

    init(_ answer: AlarmAnswer, _ step: Step) {
        id = String(answer.id.uuidString.prefix(8))
        what = answer.snoozedUntil.map { "alarm snoozed until \(History.time($0))" } ?? "alarm stopped"
        isSnooze = answer.snoozedUntil != nil
        kind = answer.snoozedUntil == nil ? "alarm stopped" : "alarm snoozed"
        self.step = step
    }

    init(_ change: CalendarChange, _ step: Step) {
        id = String(change.id.uuidString.prefix(8))
        what = "calendar, \(change.new.count) new, \(change.gone.count) gone"
        kind = "calendar"
        self.step = step
    }

    init(_ meeting: MeetingSwitch, _ step: Step) {
        id = String(meeting.id.uuidString.prefix(8))
        what = "one meeting \(meeting.isOn ? "on" : "off")"
        kind = what
        self.step = step
    }

    var text: String {
        "sharing \(id) (\(what)): \(happened(withTimes: true))"
    }

    /// For a problem report: without the times, which follow the meetings, and
    /// without the ID, which is the same in the reports of all the person's devices.
    var reportText: String { "sharing (\(kind)): \(happened(withTimes: false))" }

    private func happened(withTimes: Bool) -> String {
        switch step {
        case .madeHere: "made here"
        case .sent: "saved in iCloud"
        case .received(let date, let source, let afterPush):
            "received from \(source?.name ?? "another device")\(withTimes ? ", made at \(History.time(date))" : ""), \(afterPush ? "after a push" : "asked by itself")"
        case .applied(let alarms): "applied, \(alarms) alarms set"
        case .followed(.noAlarm): "no alarm for this meeting here"
        case .followed(.notRinging): "its alarm isn't ringing here"
        case .followed(.ringsOn): "rings on, for another meeting or another time"
        case .followed(.done): isSnooze ? "snoozed here" : "silenced here"
        case .followed(.failed): "failed, rings on"
        case .notFollowed: "couldn't be applied, tries again"
        case .noMeeting: "no such meeting here yet"
        case .looked(let found): found ? "in this calendar too" : "not in this calendar yet"
        }
    }
}

public enum HistoryEvent: Equatable, Sendable {
    /// The Mac has no background refresh to report.
    case launched(build: String, backgroundRefresh: String?)
    case leftScreen
    case check(CheckTrigger, succeeded: Bool, alarms: Int? = nil)
    case backgroundCheckCutShort
    /// A silent push from iCloud.
    case wokenByICloud(inBackground: Bool, aboutMeeting: Bool = false)
    case shared(SharedChange)
    /// Written when it starts and when it ends, not at each try. nil = works.
    case iCloudContact(problem: PauseCloudError?)
    /// Closed in the app switcher: iOS runs no background checks until the
    /// app is opened again.
    case swipedAway
    /// iOS reported the swipe only at this launch; it happened earlier.
    case swipedAwayBeforeLaunch

    var text: String {
        switch self {
        case .launched(let build, let refresh): "launched, build \(build)" + (refresh.map { ", background refresh \($0)" } ?? "")
        case .leftScreen: "left the screen"
        case .check(let trigger, let succeeded, let alarms):
            "check (\(trigger.rawValue))\(succeeded ? "" : " failed")" + (alarms.map { ", \($0) alarms set" } ?? "")
        case .backgroundCheckCutShort: "background check cut short by iOS"
        case .wokenByICloud(let inBackground, let aboutMeeting):
            "\(aboutMeeting ? "a meeting" : "pause") changed in iCloud\(inBackground ? ", app not on screen" : "")"
        case .shared(let change): change.text
        case .iCloudContact(let problem): problem.map { "sharing: no contact with iCloud (\($0))" } ?? "sharing: contact with iCloud again"
        case .swipedAway: Self.swipe
        case .swipedAwayBeforeLaunch: "\(Self.swipe) before this launch"
        }
    }

    /// What a problem report may say about it (`ReportStep`).
    var reportText: String {
        if case .shared(let change) = self { change.reportText } else { text }
    }

    static let swipe = "swiped away"

    /// iOS reports a swipe that ended the last run a moment after this launch,
    /// and not always before the app is on screen. It names the screen that was
    /// closed: one that opened in this run was closed in this run. An app that
    /// iOS started in the background has no screen, so there the time decides.
    public static func swipe(closed: Set<String>, openedInThisRun: Set<String>, sinceLaunch: TimeInterval) -> HistoryEvent {
        closed.isDisjoint(with: openedInThisRun) && sinceLaunch < 5 ? .swipedAwayBeforeLaunch : .swipedAway
    }
}

/// A short text file of checks, launches, swipes and shared changes, so that a
/// late check or a change that didn't arrive can be explained afterwards. The file stays on the device and holds no calendar
/// content (PR-05); a problem report carries the latest events without their times and IDs (`FieldReports`). docs/TESTING.md says how to read it from a phone.
public final class History: @unchecked Sendable {
    public static let fileName = "history.txt"

    private let url: URL
    private let limit: Int
    private let lock = NSLock()

    public init(directoryURL: URL, limit: Int = 500) {
        url = directoryURL.appendingPathComponent(Self.fileName)
        self.limit = limit
    }

    public func add(_ event: HistoryEvent, at date: Date = Date()) {
        FieldReports.addStep(event.reportText)
        // Notice: the system keeps it, so a live or collected log has it too.
        AlarmLog.app.notice("history: \(event.text, privacy: .public)")
        lock.lock()
        defer { lock.unlock() }
        var lines = read()
        // iOS reports a swipe at the next launch even if the app was still
        // running and wrote it down itself.
        if event == .swipedAwayBeforeLaunch, swipeIsRecorded(in: lines) { return }
        lines.append("\(Self.time(date)) \(event.text)")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((lines.suffix(limit).joined(separator: "\n") + "\n").utf8).writeOutsideBackups(to: url)
        } catch {
            AlarmLog.app.error("history: write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current))
    }

    public var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return read()
    }

    private func read() -> [String] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Whether the run before this launch ended with a swipe it recorded.
    private func swipeIsRecorded(in lines: [String]) -> Bool {
        guard let launch = lines.lastIndex(where: { $0.contains(" launched, ") }) else { return false }
        return lines[..<launch].last?.hasSuffix(" \(HistoryEvent.swipe)") == true
    }
}
