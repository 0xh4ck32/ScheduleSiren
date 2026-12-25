import Foundation
import MeetingAlarmCore
import UIKit
import WatchConnectivity

/// The iPhone's side of the Apple Watch app (PRD §13.1): sends its state
/// after every check and carries out what the Watch asks for. Data moves only
/// between the paired devices (WR-08).
final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()

    /// The Watch rings with this iPhone.
    var isWatchAppInstalled: Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return false }
        return WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
    }

    /// The state that last woke the Watch's complications.
    @MainActor private var lastComplicationState: WatchState?

    /// Must run at launch: iOS starts the app in the background to deliver a
    /// request from the Watch.
    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor
    func send(_ state: WatchState) {
        let session = WCSession.isSupported() ? WCSession.default : nil
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            let message = [WatchState.transferKey: try JSONEncoder().encode(state)]
            try session.updateApplicationContext(message)
            // Wakes the Watch, but only so many times a day.
            if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0,
               lastComplicationState.map({ !$0.showsSame(as: state) }) ?? true {
                session.transferCurrentComplicationUserInfo(message)
                lastComplicationState = state
            }
            AlarmLog.app.debug("watch: state sent")
        } catch {
            AlarmLog.app.error("watch: sending failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        if let error { AlarmLog.app.error("watch: activation failed: \(error.localizedDescription, privacy: .public)") }
        Task { @MainActor in AppCoordinator.shared.updateWatch() }
    }

    /// The Watch app was installed, or a complication was added.
    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in AppCoordinator.shared.updateWatch() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    /// The user switched to another Watch.
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
        let reply = ReplyBox(send: replyHandler)
        Task { @MainActor in
            // Keeps the app running until the alarms are changed and checked.
            let background = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(background) }
            let request = try? JSONDecoder().decode(WatchRequest.self, from: data)
            let answer = await AppCoordinator.shared.answer(request)
            if let encoded = try? JSONEncoder().encode(answer) { reply.send(encoded) }
        }
    }

    /// WatchConnectivity allows its reply handler on any thread.
    private struct ReplyBox: @unchecked Sendable {
        let send: (Data) -> Void
    }
}

extension AppCoordinator {
    var watchState: WatchState {
        WatchState(
            snapshot: PoCStores.snapshotStore?.read(), outcome: outcome, needsSetup: needsOnboarding,
            showsTitles: settings.snapshotShowsTitles, ringsOnPhone: settings.ringsOnThisDevice,
            pause: sharing?.overview(now: Date()), testAlarmAt: testAlarmFireDate, now: Date())
    }

    private var watchSettings: WatchSettings { WatchSettings(settings, calendars: CalendarService.calendarChoices()) }

    /// Nothing is sent before the first check after launch: until then the
    /// app doesn't know whether the alarms are still there.
    func updateWatch() {
        guard outcome != nil || needsOnboarding else { return }
        WatchLink.shared.send(watchState)
    }

    /// `nil` is a request this version doesn't know.
    func answer(_ request: WatchRequest?) async -> WatchReply {
        guard let request, !needsOnboarding else { return WatchReply(result: .failed, state: watchState) }
        var result = WatchReply.Result.done
        switch request {
        case .refresh: await reconcile(.watch)
        case .setAlarm(let id, let enabled): await setAlarmEnabled(enabled, for: id)
        case .pause(let until): await setPaused(true, until: until, source: .watch)
        case .resume: await setPaused(false, source: .watch)
        case .setLeadTime(let id, let minutes): await setLeadTime(minutes: minutes, for: id)
        case .testAlarm(let isOn):
            if outcome == nil { await reconcile(.watch) }
            if isOn { await scheduleTestAlarm() } else { cancelTestAlarm() }
            // Its own result: a problem with a meeting's alarm is another matter.
            return WatchReply(result: !isOn || testAlarmFireDate != nil ? .done : .failed, state: watchState)
        case .settings:
            if outcome == nil { await reconcile(.watch) }
            return WatchReply(result: .done, state: watchState, settings: watchSettings)
        case .change(let change):
            settings.apply(change, calendarIDs: CalendarService.calendarChoices().map(\.id))
            objectWillChange.send()
            await reconcile(.watch)
            return WatchReply(result: outcome?.failures.isEmpty == true ? .done : .failed, state: watchState, settings: watchSettings)
        case .join(let id):
            // Started just for this: without a check the state would be empty.
            if outcome == nil { await reconcile(.watch) }
            if UIApplication.shared.applicationState == .active {
                result = await joinFromAlarm(occurrenceIDs: [id]) ? .openedOnPhone : .linkGone
            } else {
                result = .phoneNotInUse
            }
            return WatchReply(result: result, state: watchState)
        case .details(let id):
            if outcome == nil { await reconcile(.watch) }
            let details = WatchDetails(line: outcome?.lines.first { $0.id == id }, showsTitles: settings.snapshotShowsTitles)
            return WatchReply(result: .done, state: watchState, details: details)
        }
        // The state carries any problem; the change itself is in it too.
        if outcome?.failures.isEmpty != true { result = .failed }
        return WatchReply(result: result, state: watchState)
    }
}
