import Foundation

public enum PauseCloudError: Error, Sendable, Hashable {
    /// Nobody is signed in to iCloud on this device.
    case noAccount
    /// The person deleted the app's data in the iCloud settings.
    case deletedByPerson
    /// Another device saved a pause since the last fetch.
    case conflict
    /// No connection, full storage, or anything else that may pass.
    case unavailable
}

/// The person's private iCloud database, or a stand-in for tests.
public protocol PauseCloud: Sendable {
    /// Identifies the signed-in account on this device.
    func account() async throws -> String
    /// Makes the place for the records and asks for a push at each change of
    /// the pause.
    func prepare() async throws
    /// The pause with `received(at:)` applied, and every device.
    func fetch() async throws -> (pause: SharedPause?, devices: [SharedDevice])
    /// Returns when iCloud received it. Throws `.conflict` if the pause isn't
    /// the one last fetched any more.
    func save(_ pause: SharedPause) async throws -> Date
    func save(_ device: SharedDevice) async throws
    func remove(deviceID: UUID) async throws
}

/// Shares the pause of this device with the person's others. The app applies
/// a local change first and calls this afterwards, so nothing waits for iCloud.
@MainActor
public final class PauseSharing {
    /// What this needs from the app.
    public struct App {
        public var kind: DeviceKind
        /// Different on every device; nil while the system can't say.
        public var installation: @MainActor () -> String? = { nil }
        /// The Apple Watch rings with this iPhone.
        public var hasWatch: @MainActor () -> Bool = { false }
        /// False before setup: there are no alarms to pause yet.
        public var isReady: @MainActor () -> Bool = { true }
        /// False for a Mac whose alerts are switched off.
        public var isListed: @MainActor () -> Bool = { true }
        public var isOn: @MainActor () -> Bool
        public var setOn: @MainActor (Bool) -> Void
        public var load: @MainActor () -> Data?
        public var save: @MainActor (Data) -> Void
        /// Saves a pause from another device as this one's.
        public var apply: @MainActor (SharedPause) -> Void
        /// Checks the calendar and sets or cancels alarms. Has to report
        /// back through `checked`.
        public var check: @MainActor () async -> Void
        /// The app is on screen, so it asks more often for missing answers.
        public var isVisible: @MainActor () -> Bool = { false }
        /// Something on screen may be different.
        public var changed: @MainActor () -> Void = {}

        public init(
            kind: DeviceKind, isOn: @escaping @MainActor () -> Bool, setOn: @escaping @MainActor (Bool) -> Void,
            load: @escaping @MainActor () -> Data?, save: @escaping @MainActor (Data) -> Void,
            apply: @escaping @MainActor (SharedPause) -> Void, check: @escaping @MainActor () async -> Void
        ) {
            self.kind = kind
            self.isOn = isOn
            self.setOn = setOn
            self.load = load
            self.save = save
            self.apply = apply
            self.check = check
        }
    }

    /// How far ahead alarms are set.
    static let alarmRange: TimeInterval = 7 * 86400

    public private(set) var state: PauseSharingState
    /// The switch can't work until the person signs in.
    public private(set) var needsAccount = false

    private let cloud: any PauseCloud
    private let app: App
    private let clock: @MainActor () -> Date
    private var lastCheck: Date?
    private var running: Task<Void, Never>?
    private var mustRunAgain = false
    private var isApplying = false
    private var followUp: Task<Void, Never>?
    /// While devices may answer any moment, and later.
    private let pace: (soon: Duration, later: Duration)

    public init(
        cloud: any PauseCloud, app: App, pace: (soon: Duration, later: Duration) = (.seconds(5), .seconds(30)),
        clock: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.pace = pace
        self.cloud = cloud
        self.app = app
        self.clock = clock
        state = app.load().flatMap { try? JSONDecoder().decode(PauseSharingState.self, from: $0) } ?? PauseSharingState()
        state.use(installation: app.installation())
        // Keeps the ID of a new device.
        store()
    }

    private func store() {
        if let data = try? JSONEncoder().encode(state) { app.save(data) }
        app.changed()
    }

    // MARK: What the app reports

    /// The person paused or resumed here, or on the Watch.
    public func change(isPaused: Bool, until: Date?, source: DeviceKind? = nil) {
        guard app.isOn() else { return }
        state.change(isPaused: isPaused, until: until, source: source ?? app.kind, now: clock())
        mustRunAgain = true
        store()
    }

    /// A check succeeded. `pause` is the shared pause from before it began:
    /// a change that came later isn't confirmed by it.
    public func checked(with pause: SharedPause?) {
        lastCheck = clock()
        guard let pause, pause.id == state.current?.id, state.confirmed != state.current else { return }
        state.confirm(state.current!)
        store()
    }

    /// A check read the calendar and the alarms, even if some couldn't be set.
    /// Only iPhone and iPad report this: the Mac asks what they cover.
    public func found(_ lines: [AgendaLine]) {
        guard app.isOn() else { return }
        state.update(alarmsOf: lines, now: clock())
        store()
    }

    /// The switch in Settings.
    public func turn(on isOn: Bool) {
        guard app.isOn() != isOn else { return }
        app.setOn(isOn)
        state.forget(mustLeave: !isOn)
        mustRunAgain = true
        store()
    }

    // MARK: Contact with iCloud

    /// Fetches, applies, sends and confirms. Returns when all of it is done.
    public func sync() async {
        // `app.check` below may lead here again; the run goes on after it.
        guard !isApplying else { return }
        if let running {
            mustRunAgain = true
            return await running.value
        }
        let task = Task {
            repeat {
                mustRunAgain = false
                await run()
            } while mustRunAgain
            running = nil
            scheduleFollowUp()
        }
        running = task
        await task.value
    }

    private func scheduleFollowUp() {
        followUp?.cancel()
        guard app.isOn(), !needsAccount, app.isVisible() else { return }
        let shown = overview(now: clock())
        guard state.isUnsent || shown.isUnsettled else { return }
        // A waiting device turns into one that may ring as time passes, also
        // when nothing arrived.
        app.changed()
        let wait = state.isUnsent || shown.waits ? pace.soon : pace.later
        followUp = Task { [weak self] in
            try? await Task.sleep(for: wait)
            if !Task.isCancelled { await self?.sync() }
        }
    }

    private func run() async {
        guard app.isReady(), app.isOn() || state.mustLeave else { return }
        do {
            let account = try await cloud.account()
            if needsAccount {
                needsAccount = false
                app.changed()
            }
            guard app.isOn() else {
                try await cloud.remove(deviceID: state.deviceID)
                if !app.isOn() { state.left() }
                return store()
            }
            state.use(account: account)
            if !state.isPrepared {
                try await cloud.prepare()
                state.prepared()
            }
            var fetched = try await cloud.fetch()
            // Another device may save at the same moment, more than once.
            for _ in 0..<3 {
                guard app.isOn() else { return }
                switch state.receive(fetched.pause, now: clock()) {
                case .nothing: break
                case .apply(let pause):
                    AlarmLog.app.info("pause sharing: applying a change from another device, paused=\(pause.isPaused, privacy: .public)")
                    app.apply(pause)
                    store()
                    isApplying = true
                    await app.check()
                    isApplying = false
                case .send(let pause):
                    do {
                        state.sent(pause, receivedAt: try await cloud.save(pause))
                    } catch PauseCloudError.conflict {
                        fetched = try await cloud.fetch()
                        continue
                    }
                }
                break
            }
            guard app.isOn() else { return }
            state.update(others: fetched.devices)
            store()
            try await saveOwnDevice(listed: fetched.devices.first { $0.id == state.deviceID })
        } catch PauseCloudError.noAccount {
            needsAccount = true
            store()
        } catch PauseCloudError.deletedByPerson {
            // Deleted on purpose, so it isn't put back.
            AlarmLog.app.info("pause sharing: data deleted in iCloud settings, turned off")
            app.setOn(false)
            state.forget(mustLeave: false)
            store()
        } catch {
            AlarmLog.app.info("pause sharing: no contact with iCloud")
            store()
        }
    }

    private func saveOwnDevice(listed: SharedDevice?) async throws {
        guard app.isListed() else {
            if listed != nil { try await cloud.remove(deviceID: state.deviceID) }
            return
        }
        // Without a successful check this device has nothing to say.
        guard lastCheck != nil, own.isWorthSaving(over: listed) else { return }
        try await cloud.save(own)
    }

    private var own: SharedDevice {
        let seen = lastCheck ?? clock()
        return SharedDevice(
            id: state.deviceID, kind: app.kind, hasWatch: app.hasWatch(), confirmed: state.confirmed,
            alarmsUntil: seen.addingTimeInterval(Self.alarmRange), seenAt: seen,
            alarms: state.alarms)
    }

    // MARK: On screen

    public func overview(now: Date) -> PauseOverview { PauseOverview(state: state, own: own, now: now) }
}
