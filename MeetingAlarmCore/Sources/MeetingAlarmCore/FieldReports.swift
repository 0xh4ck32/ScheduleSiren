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
    case testAlarmNotSet = "Test alarm could not be set"
}

/// A problem without any calendar content (PR-05): fixed words, numbers, and
/// the kind of system error. Never `localizedDescription`, which can quote
/// file names or titles.
public struct ProblemReport: Sendable, Hashable {
    public let problem: AlarmProblem
    public let count: Int?
    public let errorDomain: String?
    public let errorCode: Int?

    public init(_ problem: AlarmProblem, count: Int? = nil, error: (any Error)? = nil) {
        self.problem = problem
        self.count = count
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

    /// Sent only together with a later problem or crash. No calendar content.
    static func addStep(_ text: String) { receiver.withLock { $0 }?.step(text) }
}
