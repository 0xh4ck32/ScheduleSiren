import BackgroundTasks
import Foundation
import MeetingAlarmCore

/// BGTask is not marked Sendable, but Apple's documented flow completes it
/// from async contexts (expiration handler OR normal completion, exactly
/// once). This box crosses isolation boundaries solely to invoke the
/// completion API safely and exactly once.
private final class BGTaskCompletion: @unchecked Sendable {
    private let task: BGTask
    private let lock = NSLock()
    private var completed = false

    init(_ task: BGTask) {
        self.task = task
    }

    func complete(success: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return }
        completed = true
        task.setTaskCompleted(success: success)
    }
}

/// BGAppRefreshTask wiring (FR-10, PRD §6.4).
///
/// Honest constraints (verified against Apple docs): the system decides
/// WHEN (if ever) a refresh runs and grants ~30 seconds; earliestBeginDate
/// is only a hint. Nothing here promises a polling interval. PoC T5 measures
/// the real cadence on device.
enum BGRefreshManager {
    static let taskIdentifier = "com.0xh4ck32.schedulesiren.refresh"

    /// Must be called at app launch (before any background delivery).
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            AlarmLog.bg.info("BG task started by system")
            let completion = BGTaskCompletion(task)
            // Expiration first: whatever happens, complete within the OS budget.
            task.expirationHandler = {
                AlarmLog.bg.warning("BG task expired — completing as failure")
                History.shared.add(.backgroundCheckCutShort)
                completion.complete(success: false)
            }
            // The handler runs off the main actor; hop into the serialized
            // coordinator domain, then report completion.
            Task { @MainActor in
                await AppCoordinator.shared.reconcile(.background)
                // A push may have been lost.
                await AppCoordinator.shared.sharing?.sync()
                completion.complete(success: true)
                AlarmLog.bg.info("BG task completed successfully")
            }
        }
        AlarmLog.bg.info("BG task registered: \(taskIdentifier, privacy: .public)")
    }

    /// Opportunistic re-arm after each foreground reconcile. Returns a
    /// sanitized failure description (shown in the UI), nil on success.
    ///
    /// Not MainActor-isolated: `BGTaskScheduler.submit` is a lightweight
    /// thread-safe queue insertion (Apple docs prohibit main-thread use
    /// only for performance, and the core coordinator calls this from its
    /// own actor context).
    static func submitRefreshRequest() -> String? {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        // Hint only — the OS decides actual timing (PRD §6.4).
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        do {
            // Swift name for the iOS 13+ `submitTaskRequest:error:` ObjC API.
            try BGTaskScheduler.shared.submit(request)
            AlarmLog.bg.debug("BG refresh requested (hint: +15min; OS decides actual timing)")
            return nil
        } catch {
            AlarmLog.bg.error("BG refresh submit failed: \(error.localizedDescription, privacy: .public)")
            // "Unavailable" also means that the user turned background refresh off.
            if (error as? BGTaskScheduler.Error)?.code != .unavailable {
                FieldReports.send(ProblemReport(.backgroundRefreshRefused, error: error))
            }
            // PR-05: the raw NSError stays in the os_log line above — the UI
            // only ever sees a human sentence.
            return "Background refresh couldn't complete. Alarms already set will still ring."
        }
    }
}