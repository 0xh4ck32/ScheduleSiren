import AlarmKit
import Foundation
import MeetingAlarmCore

// MARK: - Alarm adapter

/// AlarmKit scheduler implementing the core protocol. Also owns:
/// - the OBSERVED capacity limit (FR-11): recorded only from a real
///   `maximumLimitReached` condition, never a hardcoded guess;
/// - self-cancelled alarm IDs: `DismissalDetector` needs these so our own
///   reconciler cancels never create FR-07 dismissal records.
final class AlarmKitAlarmScheduler: AlarmScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var _observedCapacityLimit: Int?
    private var _recentlyCancelled: Set<String> = []

    var observedCapacityLimit: Int? {
        lock.lock(); defer { lock.unlock() }
        return _observedCapacityLimit
    }

    var recentlyCancelledIDs: Set<String> {
        lock.lock(); defer { lock.unlock() }
        return _recentlyCancelled
    }

    func schedule(_ request: AlarmRequest) async throws -> UUID {
        do {
            let id = try await AlarmService.schedule(request)
            // Alarm IDs are deterministic, so one we cancelled can return.
            // From here on its disappearance means the user stopped it.
            forgetCancellation(of: id.uuidString)
            // Sanitized (PR-05): opaque alarm UUID + member COUNT +
            // moment — never titles or member content.
            AlarmLog.alarmkit.debug("scheduled alarm \(id.uuidString, privacy: .public) members=\(request.memberIDs.count, privacy: .public) at \(request.alarmDate.ISO8601Format(), privacy: .public)")
            return id
        } catch {
            if let alarmError = error as? AlarmManager.AlarmError,
               alarmError == .maximumLimitReached {
                // Observed, not guessed (FR-11): record what AlarmKit
                // actually holds right now.
                let observed = try? AlarmService.registeredAlarms().count
                recordObservedCapacity(observed)
                AlarmLog.alarmkit.warning("maximumLimitReached observed; capacity now recorded as \(observed.map(String.init) ?? "unknown", privacy: .public)")
            }
            throw error
        }
    }

    private func recordObservedCapacity(_ value: Int?) {
        lock.lock(); defer { lock.unlock() }
        _observedCapacityLimit = value
    }

    private func forgetCancellation(of alarmID: String) {
        lock.lock(); defer { lock.unlock() }
        _recentlyCancelled.remove(alarmID)
    }

    func cancel(alarmID: String) throws {
        // Recorded first: the update stream can report the disappearance
        // before `cancel` returns.
        lock.lock(); _recentlyCancelled.insert(alarmID); lock.unlock()
        do {
            try AlarmService.cancel(alarmID: alarmID)
        } catch {
            forgetCancellation(of: alarmID)
            throw error
        }
        AlarmLog.alarmkit.debug("cancelled alarm \(alarmID, privacy: .public)")
    }

    private static let snoozesKey = "snoozes.v1"

    /// Kept on disk: iOS may start the app only for the tap on Snooze.
    func recordSnooze(alarmID: String, until: Date) {
        let defaults = UserDefaults(suiteName: MeetingAlarmShared.appGroupID)
        var ends = storedSnoozeEnds().filter { $0.value > Date() }
        ends[alarmID] = until
        defaults?.set(ends, forKey: Self.snoozesKey)
    }

    private func storedSnoozeEnds() -> [String: Date] {
        UserDefaults(suiteName: MeetingAlarmShared.appGroupID)?.dictionary(forKey: Self.snoozesKey) as? [String: Date] ?? [:]
    }

    /// The countdown is exact, but may not have started when Snooze is tapped.
    func snoozeEnds() -> [String: Date] {
        storedSnoozeEnds().merging(AlarmService.countdownEnds()) { _, countdown in countdown }
    }

    func registeredAlarms() throws -> [String: RegisteredAlarmState] {
        Dictionary(try AlarmService.registeredAlarms().map {
            ($0.id.uuidString, $0.state == .scheduled ? .scheduled : .active)
        }, uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - Permissions adapter

/// Platform-observed permission states (never assumed, PRD §3.1).
struct AppPermissionsProvider: PermissionsProviding {
    var isCalendarAccessGranted: Bool { CalendarService.authorizationStatus == .fullAccess }
    var isAlarmAuthorized: Bool { AlarmService.authorizationState == .authorized }
}

// MARK: - Snapshot adapter

/// Widget/health snapshot persistence into the App Group container.
/// Atomic writes + stale-write protection are core `SnapshotStore`'s job
/// (host-tested); this adapter only locates the container honestly.
enum SnapshotWriteError: Error { case noContainer }

struct AppSnapshotWriter: SnapshotWriting {
    func writeSnapshot(_ snapshot: SyncSnapshot) throws {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: MeetingAlarmShared.appGroupID
        ) else {
            throw SnapshotWriteError.noContainer
        }
        try SnapshotStore(directoryURL: container).write(snapshot)
    }
}

// MARK: - Refresh adapter

struct BGRefreshAdapter: RefreshScheduling {
    let onFailure: @Sendable (String) -> Void

    func requestNextRefresh() {
        if let issue = BGRefreshManager.submitRefreshRequest() {
            onFailure(issue)
        }
    }
}
