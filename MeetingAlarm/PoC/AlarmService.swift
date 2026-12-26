import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import MeetingAlarmCore
import SwiftUI

/// AlarmKit adapter (FR-06): the only file in the app target that touches
/// AlarmKit. Thin glue over `AlarmManager`; all planning/ownership/grouping
/// logic lives in MeetingAlarmCore and the coordinator.
///
/// Alarm identity is deterministic (core `AlarmIdentity` — v1 for
/// singletons, v2 group identity for overlapping blocks, §15.2), so a
/// crashed or interrupted reconcile re-schedules the SAME id instead of
/// duplicating (FR-12). The adapter registers under the identity core
/// DERIVED — it never computes one itself.
enum AlarmService {
    /// `-MASimulatedAlarms`: the screens work as usual, but no alarm is set.
    /// For App Store screenshots on the iOS 27 simulators, which refuse alarm
    /// permission without asking.
    static let keepsAlarmsInMemory: Bool = {
        #if DEBUG && targetEnvironment(simulator)
        CommandLine.arguments.contains("-MASimulatedAlarms")
        #else
        false
        #endif
    }()

    static var authorizationState: AlarmManager.AuthorizationState {
        if keepsAlarmsInMemory { return .authorized }
        return AlarmManager.shared.authorizationState
    }

    static func requestAuthorization() async throws -> AlarmManager.AuthorizationState {
        try await AlarmManager.shared.requestAuthorization()
    }

    /// Schedule a one-time system alarm at `alarmDate` (verified SDK API:
    /// `Alarm.Schedule.fixed(Date)`, `schedule(id:configuration:)`).
    ///
    /// Registers under EXACTLY `request.alarmID`, the identity core derived.
    /// AlarmKit offers one button beside Stop: Snooze (a system countdown
    /// that rings again) or Join (our intent), as core decided.
    /// - Parameter countsDown: starts as a snoozed alarm does, with the
    ///   countdown on the Lock Screen, and rings at `alarmDate`.
    @discardableResult
    static func schedule(_ request: AlarmRequest, countsDown: Bool = false) async throws -> UUID {
        let presentation = request.presentation
        var countdown: Alarm.CountdownDuration?
        var button: AlarmButton?
        var behavior: AlarmPresentation.Alert.SecondaryButtonBehavior?
        var intent: (any LiveActivityIntent)?
        switch presentation?.secondary {
        case .snooze(let minutes):
            countdown = .init(preAlert: nil, postAlert: TimeInterval(minutes * 60))
            button = AlarmButton(text: "Snooze", textColor: .white, systemImageName: "zzz")
            behavior = .countdown
            intent = SnoozeAlarmIntent(alarmID: request.alarmID, minutes: minutes)
        case .join:
            button = AlarmButton(text: "Join", textColor: .white, systemImageName: "video.fill")
            behavior = .custom
            intent = JoinMeetingIntent(alarmID: request.alarmID, memberIDs: request.memberIDs)
        case nil:
            break
        }

        let title = LocalizedStringResource(stringLiteral: request.presentedTitle)
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = .init(title: title, secondaryButton: button, secondaryButtonBehavior: behavior)
        } else {
            // iOS 26.0 only has the initializer that names the stop button.
            alert = .init(
                title: title,
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                secondaryButton: button, secondaryButtonBehavior: behavior)
        }
        if countsDown {
            countdown = .init(preAlert: max(1, request.alarmDate.timeIntervalSinceNow), postAlert: countdown?.postAlert)
        }
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(
                alert: alert,
                countdown: countdown == nil ? nil : .init(
                    title: LocalizedStringResource(stringLiteral: presentation?.lockScreenTitle ?? "Meeting"))),
            metadata: MeetingAlarmMetadata(memberIDs: request.memberIDs, canJoin: presentation?.canJoin ?? false),
            tintColor: Theme.amber)
        let alarm = try await AlarmManager.shared.schedule(
            id: request.alarmID,
            configuration: .init(
                countdownDuration: countdown, schedule: countsDown ? nil : .fixed(request.alarmDate), attributes: attributes,
                stopIntent: AlarmStoppedIntent(alarmID: request.alarmID), secondaryIntent: intent, sound: presentation.map { AlarmSound.alertSound(id: $0.soundID) } ?? .default))
        return alarm.id
    }

    /// When snoozed alarms ring again, as their countdowns show it.
    static func countdownEnds() -> [String: Date] {
        var ends: [String: Date] = [:]
        for activity in Activity<AlarmAttributes<MeetingAlarmMetadata>>.activities {
            if case .countdown(let countdown) = activity.content.state.mode {
                ends[activity.content.state.alarmID.uuidString] = countdown.fireDate
            }
        }
        return ends
    }

    static func cancel(alarmID: String) throws {
        guard let uuid = UUID(uuidString: alarmID) else { return }
        try AlarmManager.shared.cancel(id: uuid)
    }

    /// Current AlarmKit registrations (all apps'). The `alarms` getter
    /// throws (verified SDK); callers distinguish "read failed" from
    /// "no alarms" — a failed read must never look like an empty store
    /// (PRD §6.3.2/§6.3.6).
    static func registeredAlarms() throws -> [Alarm] {
        try AlarmManager.shared.alarms
    }

    /// Alarms that ring right now, with the minutes Snooze would give.
    static func ringing(in alarms: [Alarm]) -> [(id: UUID, snoozeMinutes: Int?)] {
        alarms.filter { $0.state == .alerting }.map { alarm in
            (alarm.id, alarm.countdownDuration?.postAlert.map { Int($0 / 60) })
        }
    }

    /// The same as the Snooze button of the system's own alarm.
    static func snooze(_ id: UUID) throws {
        try AlarmManager.shared.countdown(id: id)
    }

    static func stop(_ id: UUID) throws { try AlarmManager.shared.stop(id: id) }

    /// Every change of the registered alarms. Alarm exposes no metadata, so
    /// meetings are found through ownership records.
    static func updates() -> some AsyncSequence<[Alarm], Never> {
        AlarmManager.shared.alarmUpdates
    }
}
