import Foundation
import MeetingAlarmCore
import os
import SwiftUI
import WatchConnectivity
import WidgetKit

/// The screens behind Today, and those behind Settings.
enum WatchPage: Hashable { case meeting(String), upcoming, status, settings, calendars, calendarTimes, keywords, alarmHours }

/// The Watch's copy of the iPhone's state, and its requests to the iPhone.
/// A change shows as pending until the iPhone has answered (WR-04).
@MainActor
final class WatchModel: ObservableObject {
    static let shared = WatchModel()

    @Published private(set) var state: WatchState?
    /// Meetings whose alarm is being changed, with the value asked for.
    @Published private(set) var pendingAlarms: [String: Bool] = [:]
    @Published private(set) var isChangingPause = false
    @Published private(set) var isRefreshing = false
    /// Meetings whose own alarm time is being changed.
    @Published private(set) var pendingTimes: Set<String> = []
    @Published private(set) var isChangingTest = false
    /// The iPhone's settings while its page is open, with a change shown in
    /// advance. nil until the iPhone answers.
    @Published private(set) var settings: WatchSettings?
    @Published private(set) var isChangingSettings = false
    @Published var problem: String?
    @Published var path: [WatchPage] = []

    private let store = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: MeetingAlarmShared.appGroupID)
        .map(WatchStateStore.init(directoryURL:))
    private let link = PhoneLink()
    /// Replaced in tests, which must not change a real iPhone's alarms.
    lazy var send: (WatchRequest) async throws -> WatchReply = { [link] in try await link.ask($0) }

    private init() {
        #if DEBUG
        if ShowcaseState.isWanted {
            state = ShowcaseState.make()
            send = { _ in throw CancellationError() } // there is no iPhone
            return
        }
        #endif
        state = store?.read()
        link.activate()
    }

    func receive(_ new: WatchState) {
        guard new.replaces(state, now: Date()) else { return }
        let isNews = state.map { !$0.showsSame(as: new) || $0.snapshot?.generatedAt != new.snapshot?.generatedAt } ?? true
        state = new
        do {
            try store?.write(new)
        } catch {
            AlarmLog.app.error("watch: saving failed: \(error.localizedDescription, privacy: .public)")
        }
        if isNews { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Runs whenever the app appears; says nothing when the iPhone is away,
    /// because the age of the data is on screen.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        _ = try? await ask(.refresh)
    }

    func setAlarm(_ enabled: Bool, for id: String) async {
        guard pendingAlarms[id] == nil else { return }
        pendingAlarms[id] = enabled
        await change(.setAlarm(id: id, enabled: enabled))
        pendingAlarms[id] = nil
    }

    func setLeadTime(_ minutes: Int?, for id: String) async {
        guard pendingTimes.insert(id).inserted else { return }
        await change(.setLeadTime(id: id, minutes: minutes))
        pendingTimes.remove(id)
    }

    /// Asked for by the user, so unlike `refresh` it reports a failure.
    func check() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        await change(.refresh)
        isRefreshing = false
    }

    func setTestAlarm(_ isOn: Bool) async {
        guard !isChangingTest else { return }
        isChangingTest = true
        await change(.testAlarm(isOn))
        isChangingTest = false
    }

    /// False when the iPhone didn't answer.
    func loadSettings() async -> Bool {
        guard let new = try? await ask(.settings).settings else { return false }
        if !isChangingSettings { settings = new }
        return true
    }

    func changeSetting(_ change: WatchSettingChange) async {
        guard !isChangingSettings else { return }
        isChangingSettings = true
        let old = settings
        settings = old?.applying(change)
        settings = await self.change(.change(change))?.settings ?? old
        isChangingSettings = false
    }

    /// Two-way access to one of the iPhone's settings.
    func setting<T>(_ key: KeyPath<WatchSettings, T>, _ change: @escaping (T) -> WatchSettingChange) -> Binding<T> {
        Binding(
            get: { (self.settings ?? WatchSettings())[keyPath: key] },
            set: { value in Task { await self.changeSetting(change(value)) } })
    }

    func pause(until: Date?) async { await changePause(.pause(until: until)) }
    func resume() async { await changePause(.resume) }

    private func changePause(_ request: WatchRequest) async {
        guard !isChangingPause else { return }
        isChangingPause = true
        await change(request)
        isChangingPause = false
    }

    @discardableResult
    private func change(_ request: WatchRequest) async -> WatchReply? {
        do {
            let reply = try await ask(request)
            if reply.result == .failed {
                problem = "Something went wrong on your iPhone. Open Schedule Siren there to check your alarms."
            }
            return reply
        } catch {
            problem = "Your iPhone didn't answer, so the change may not have been made. Bring it closer and try again."
            return nil
        }
    }

    /// nil when the iPhone didn't answer.
    func join(_ id: String) async -> WatchReply.Result? { try? await ask(.join(id: id)).result }

    /// nil when the iPhone didn't answer or titles are hidden. Not saved.
    func details(_ id: String) async -> WatchDetails? { try? await ask(.details(id: id)).details }

    func ask(_ request: WatchRequest) async throws -> WatchReply {
        let reply = try await send(request)
        receive(reply.state)
        return reply
    }
}

/// WatchConnectivity calls back on its own queue; this hands over to the model.
private final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let activation = OSAllocatedUnfairLock<(done: Bool, waiting: [CheckedContinuation<Void, Never>])>(initialState: (false, []))

    func activate() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func ask(_ request: WatchRequest) async throws -> WatchReply {
        await activated()
        let message = try JSONEncoder().encode(request)
        let reply: Data = try await withCheckedThrowingContinuation { continuation in
            WCSession.default.sendMessageData(message) { continuation.resume(returning: $0) }
                errorHandler: { continuation.resume(throwing: $0) }
        }
        return try JSONDecoder().decode(WatchReply.self, from: reply)
    }

    private func activated() async {
        await withCheckedContinuation { continuation in
            let isDone = activation.withLock { state in
                if !state.done { state.waiting.append(continuation) }
                return state.done
            }
            if isDone { continuation.resume() }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        receive(session.receivedApplicationContext)
        let waiting = activation.withLock { state in
            defer { state = (true, []) }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { receive(context) }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) { receive(userInfo) }

    private func receive(_ message: [String: Any]) {
        guard let data = message[WatchState.transferKey] as? Data, let state = WatchState(transferred: data) else { return }
        Task { @MainActor in WatchModel.shared.receive(state) }
    }
}
