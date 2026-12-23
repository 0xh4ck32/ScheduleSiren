import Foundation

/// What to tell the user while the app is closed, after a check.
public struct CheckWarnings: Sendable, Hashable {
    public enum Overdue: Sendable, Hashable {
        /// Warn at this moment, unless another check happens first.
        case at(Date)
        /// The check didn't get through, so an earlier warning still stands.
        case unchanged
        /// No checks are expected.
        case none
    }

    /// Longer than a normal night without background refreshes.
    public static let overdueAfter: TimeInterval = 12 * 3600
    /// No warning from 10 PM to 8 AM.
    static let quietHours = (from: 22, to: 8)

    /// What a check couldn't repair, as one text.
    public let problem: String?
    public let overdue: Overdue

    init(problem: String?, overdue: Overdue) {
        self.problem = problem
        self.overdue = overdue
    }

    public init(outcome: ReconciliationOutcome, pausedOpenEnded: Bool, calendar: Calendar = .current) {
        problem = outcome.failures.isEmpty ? nil : outcome.failures.joined(separator: " ")
        overdue = if pausedOpenEnded {
            .none
        } else if let checked = outcome.lastReconciliationAt {
            .at(Self.overdueDate(lastCheck: checked, calendar: calendar))
        } else {
            .unchanged
        }
    }

    static func overdueDate(lastCheck: Date, calendar: Calendar) -> Date {
        let date = lastCheck.addingTimeInterval(overdueAfter)
        let hour = calendar.component(.hour, from: date)
        guard hour >= quietHours.from || hour < quietHours.to else { return date }
        return calendar.nextDate(after: date, matching: DateComponents(hour: quietHours.to), matchingPolicy: .nextTime) ?? date
    }
}
