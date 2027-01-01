import Foundation
import os

/// Something that can keep an alarm from ringing, or an old one from going
/// away. The app sends these to its developer (PRD PR-09). Missing
/// permissions are not among them: the user chose those.
public enum AlarmProblem: String, CaseIterable, Sendable {
    case calendarNotRead = "Calendar could not be read"
    case choicesNotRead = "Choices for single meetings could not be read"
    case alarmsNotRead = "Alarms could not be read"
    case recordsNotRead = "Alarm records could not be read"
    case recordsNotSaved = "Alarm records could not be saved"
    case alarmsNotSet = "Alarms are missing after a check"
    case alarmsNotRemoved = "Old alarms are left after a check"
    case alarmsVanished = "Alarms vanished before they were due"
    case stopNotSaved = "A stopped alarm could not be saved"
    case widgetsNotUpdated = "Widget information could not be saved"
    case backgroundRefreshRefused = "Background refresh was refused"
}

/// A problem without any calendar content (PR-05): fixed words, numbers, and
/// the kind of system error. Never `localizedDescription`, which can quote
/// file names or titles.
public struct ProblemReport: Sendable, Hashable {
    public enum AlarmReadback: Sendable, Hashable {
        case missing(Int)
        case unavailable
    }

    public let problem: AlarmProblem
    public let count: Int?
    public let errorDomain: String?
    public let errorCode: Int?
    public let alarmReadback: AlarmReadback?

    public init(_ problem: AlarmProblem, count: Int? = nil, error: (any Error)? = nil, alarmReadback: AlarmReadback? = nil) {
        self.problem = problem
        self.count = count
        self.alarmReadback = alarmReadback
        let error = error.map { $0 as NSError }
        errorDomain = error?.domain
        errorCode = error?.code
    }
}

/// Where problems and the steps before them go. Silent until the app connects
/// it, so tests, widgets and the Watch app send nothing.
public enum FieldReports {
    public struct Receiver: Sendable {
        let problem: @Sendable (ProblemReport) -> Void
        let step: @Sendable (String) -> Void

        public init(problem: @escaping @Sendable (ProblemReport) -> Void, step: @escaping @Sendable (String) -> Void) {
            self.problem = problem
            self.step = step
        }
    }

    private static let receiver = OSAllocatedUnfairLock<Receiver?>(initialState: nil)

    public static func connect(_ new: Receiver?) { receiver.withLock { $0 = new } }

    public static func send(_ report: ProblemReport) { receiver.withLock { $0 }?.problem(report) }

    /// Sent only together with a later problem or crash. Text that isn't one
    /// of ours is left out (`ReportStep`).
    static func addStep(_ text: String) {
        guard ReportStep.isKnown(text) else { return }
        receiver.withLock { $0 }?.step(text)
    }
}

/// The only texts about earlier steps that a problem report may hold: fixed
/// words with whole numbers. Anything else could quote a meeting (PR-09).
public enum ReportStep {
    private static let patterns = [
        #"launched, build [0-9?]{1,9}(, background refresh (on|off|restricted|unknown))?"#,
        "left the screen", "background check cut short by iOS", "swiped away( before this launch)?",
        "check \\((\(triggers))\\)( failed)?(, [0-9]{1,5} alarms set)?",
        "check: verified=[0-9]{1,5} gaps=[0-9]{1,5} failures=[0-9]{1,5} health=(healthy|paused|stale|needsAttention) elapsedMs=-?[0-9]{1,9}",
        "(a meeting|pause) changed in iCloud(, app not on screen)?",
        "sharing: (contact with iCloud again|no contact with iCloud \\((noAccount|deletedByPerson|conflict|unavailable)\\))",
        "sharing \\((pause|resume|alarm stopped|alarm snoozed|calendar|one meeting on|one meeting off)\\): (\(outcomes))",
    ].map { "^(?:\($0))$" }

    private static let triggers = "by iOS in the background|app opened|widget|shortcut|watch|change from another device|calendar changed|in the app"
    private static let outcomes = [
        "made here", "saved in iCloud", "received from (iPhone|iPad|Apple Watch|Mac|another device), (after a push|asked by itself)",
        "applied, [0-9]{1,5} alarms set", "no alarm for this meeting here", "its alarm isn't ringing here",
        "rings on, for another meeting or another time", "snoozed here", "silenced here", "failed, rings on",
        "couldn't be applied, tries again", "no such meeting here yet", "in this calendar too", "not in this calendar yet",
    ].joined(separator: "|")

    public static func isKnown(_ text: String) -> Bool {
        // `$` alone would allow a line break at the end.
        !text.contains(where: \.isNewline) && patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }
}
