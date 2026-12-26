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
    /// the pause or a meeting's switch.
    func prepare() async throws
    /// The pause and the choices for single meetings with `received(at:)`
    /// applied, and every device.
    func fetch() async throws -> (pause: SharedPause?, devices: [SharedDevice], switches: MeetingSwitches)
    /// Returns when iCloud received it. Throws `.conflict` if the pause isn't
    /// the one last fetched any more.
    func save(_ pause: SharedPause) async throws -> Date
    func save(_ device: SharedDevice) async throws
    /// Returns when iCloud received them. Throws `.conflict` if they aren't
    /// the ones last fetched any more.
    func save(_ switches: MeetingSwitches) async throws -> Date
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
        /// Stops or snoozes the alarms that these answers, by `MeetingCode`,
        /// are about. Returns what each did, or nil to be asked again.
        public var follow: @MainActor ([String: AlarmAnswer]) async -> [String: AnswerResponse]? = { _ in [:] }
        /// Asks the calendar accounts for news. They answer later, if at all.
        public var refreshCalendars: @MainActor () -> Void = {}
        /// The app is on screen, so it asks more often for missing answers.
        public var isVisible: @MainActor () -> Bool = { false }
        /// Something on screen may be different.
        public var changed: @MainActor () -> Void = {}
        /// For the history: each step of a change, and lost contact.
        public var log: @MainActor (HistoryEvent) -> Void = { _ in }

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
    nonisolated static let alarmRange: TimeInterval = 7 * 86400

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
    /// For the history: a push asked for the next contact, or for this one.
    private var hasNewPush = false, isAfterPush = false
    /// Answers that couldn't be applied, so that the history says it once.
    private var notFollowed: Set<UUID> = []
    private var contactProblem: PauseCloudError?
    private var followUp: Task<Void, Never>?
    /// While devices may answer any moment, and later.
    private let pace: (soon: Duration, later: Duration)
    private var lookingForChange: Task<Void, Never>?
    /// Between looks at a calendar that lacks another device's change. Less
    /// than the 30 seconds that a push gives the app.
    private let looks: [Duration]

    public init(
        cloud: any PauseCloud, app: App, pace: (soon: Duration, later: Duration) = (.seconds(5), .seconds(30)),
        looks: [Duration] = [.seconds(2), .seconds(3), .seconds(5), .seconds(10)],
        clock: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.pace = pace
        self.looks = looks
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
        if let pause = state.current { log(pause, .madeHere) }
        mustRunAgain = true
        store()
    }

    /// The person turned the alarm of `line` off or on here, or on the Watch.
    /// `lines` are all meetings of the last check.
    public func turned(_ line: AgendaLine, on isOn: Bool, among lines: [AgendaLine]) {
        guard app.isOn(), let choice = lines.sharedChoice(for: line, isOn: isOn) else { return }
        state.setSwitch(choice.code, isOn: choice.isOn, now: clock())
        if let new = state.switches.byCode[choice.code] { log(new, .madeHere) }
        mustRunAgain = true
        store()
    }

    /// The person stopped an alarm here, or snoozed it until `snoozedUntil`.
    /// Only for what the person did: an alarm that ends by itself has to go on
    /// elsewhere.
    public func answered(_ alarm: AnsweredAlarm, snoozedUntil: Date? = nil) {
        guard app.isOn() else { return }
        log(state.answer(alarm, snoozedUntil: snoozedUntil, source: app.kind, now: clock()), .madeHere)
        mustRunAgain = true
        store()
    }

    /// A check took over these choices for single meetings, and `alarms` are
    /// set after it.
    public func applied(_ switches: Set<UUID>, alarms: Int) {
        guard app.isOn(), !switches.isEmpty else { return }
        for new in state.switches.byCode.values where switches.contains(new.id) { log(new, .applied(alarms: alarms)) }
        state.applied(switches)
        store()
    }

    /// For the check: choices for single meetings still to take over.
    public var pendingSwitches: [String: MeetingSwitch] { app.isOn() ? state.pendingSwitches : [:] }

    /// A check succeeded. `pause` is the shared pause from before it began:
    /// a change that came later isn't confirmed by it.
    public func checked(with pause: SharedPause?, alarms: Int = 0) {
        lastCheck = clock()
        guard let pause, pause.id == state.current?.id, state.confirmed != state.current else { return }
        state.confirm(state.current!)
        log(pause, .applied(alarms: alarms))
        store()
    }

    /// A check read the calendar and the alarms, even if some couldn't be set.
    /// Only iPhone and iPad report this: the Mac asks what they cover.
    public func found(_ lines: [AgendaLine]) {
        guard app.isOn() else { return }
        state.update(alarmsOf: lines, now: clock())
        store()
    }

    /// A check read these meetings from the calendar. All devices report this.
    public func read(_ lines: [AgendaLine]) {
        guard app.isOn() else { return }
        if let change = state.update(calendarOf: lines, now: clock()) {
            log(change, .madeHere)
            mustRunAgain = true
        }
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

    private func log(_ pause: SharedPause, _ step: SharedChange.Step) { app.log(.shared(SharedChange(pause, step))) }
    private func log(_ answer: AlarmAnswer, _ step: SharedChange.Step) { app.log(.shared(SharedChange(answer, step))) }
    private func log(_ change: CalendarChange, _ step: SharedChange.Step) { app.log(.shared(SharedChange(change, step))) }
    private func log(_ meeting: MeetingSwitch, _ step: SharedChange.Step) { app.log(.shared(SharedChange(meeting, step))) }

    private func note(contact problem: PauseCloudError?) {
        if problem != contactProblem { app.log(.iCloudContact(problem: problem)) }
        contactProblem = problem
    }

    // MARK: Contact with iCloud

    /// Fetches, applies, sends and confirms. Returns when all of it is done.
    /// `afterPush`: iCloud said that something changed.
    public func sync(afterPush: Bool = false) async {
        if afterPush { hasNewPush = true }
        // `app.check` below may lead here again; the run goes on after it.
        guard !isApplying else { return }
        if let running {
            mustRunAgain = true
            return await running.value
        }
        let task = Task {
            repeat {
                mustRunAgain = false
                isAfterPush = hasNewPush
                hasNewPush = false
                await run()
            } while mustRunAgain
            running = nil
            followCalendarChange()
            scheduleFollowUp()
        }
        running = task
        await task.value
    }

    /// Checks until this device's calendar has what another device found, or
    /// for about 20 seconds. Outside `run`, so that a Stop doesn't wait for it.
    private func followCalendarChange() {
        guard app.isOn(), app.isReady(), let change = state.newCalendarChange else { return }
        state.followed(change)
        store()
        lookingForChange?.cancel()
        let isFresh = clock().timeIntervalSince(change.changedAt) < CalendarChange.isFresh
        lookingForChange = Task { [looks] in
            for wait in [.zero] + (isFresh ? looks : []) where state.lacks(change) {
                if wait > .zero { try? await Task.sleep(for: wait) }
                // A newer change took over, or a check found it meanwhile.
                guard !Task.isCancelled, app.isOn() else { return }
                guard state.lacks(change) else { break }
                app.refreshCalendars()
                await app.check()
            }
            if !Task.isCancelled { log(change, .looked(found: !state.lacks(change))) }
        }
    }

    /// Returns when nothing more is done about another device's calendar
    /// change, for a push that has to say when the app is finished.
    public func looked() async { await lookingForChange?.value }

    private func scheduleFollowUp() {
        followUp?.cancel()
        guard app.isOn(), !needsAccount, app.isVisible() else { return }
        let shown = overview(now: clock())
        let isUnsent = state.isUnsent || state.hasUnsentSwitches
        guard isUnsent || shown.isUnsettled else { return }
        // A waiting device turns into one that may ring as time passes, also
        // when nothing arrived.
        app.changed()
        let wait = isUnsent || shown.waits ? pace.soon : pace.later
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
            // Before the pause, so that one check applies both.
            note(contact: nil)
            var mustCheck = receive(fetched.switches)
            // First of all: something may be ringing.
            await followAnswers()
            // Another device may save at the same moment, more than once.
            for _ in 0..<3 {
                guard app.isOn() else { return }
                let known = state.current
                switch state.receive(fetched.pause, now: clock()) {
                case .nothing: break
                case .apply(let pause):
                    if pause.id != known?.id { log(pause, .received(madeAt: pause.changedAt, from: pause.source, afterPush: isAfterPush)) }
                    app.apply(pause)
                    store()
                    mustCheck = false
                    await check()
                case .send(let pause):
                    do {
                        state.sent(pause, receivedAt: try await cloud.save(pause))
                        log(pause, .sent)
                    } catch PauseCloudError.conflict {
                        fetched = try await cloud.fetch()
                        mustCheck = receive(fetched.switches) || mustCheck
                        await followAnswers()
                        continue
                    }
                }
                break
            }
            if mustCheck { await checkSwitches() }
            try await sendSwitches(over: fetched.switches)
            guard app.isOn() else { return }
            state.update(others: fetched.devices)
            store()
            try await saveOwnDevice(listed: fetched.devices.first { $0.id == state.deviceID })
        } catch PauseCloudError.noAccount {
            note(contact: .noAccount)
            needsAccount = true
            store()
        } catch PauseCloudError.deletedByPerson {
            // Deleted on purpose, so it isn't put back.
            note(contact: .deletedByPerson)
            app.setOn(false)
            state.forget(mustLeave: false)
            store()
        } catch {
            note(contact: error as? PauseCloudError ?? .unavailable)
            store()
        }
    }

    private func check() async {
        isApplying = true
        await app.check()
        isApplying = false
    }

    /// Returns whether a check has something to take over.
    private func receive(_ switches: MeetingSwitches) -> Bool {
        let known = Set(state.switches.byCode.values.map(\.id)), knownAnswers = Set(state.switches.answers.values.map(\.id))
        let knownChange = state.switches.calendarChange?.id
        let isNew = state.receive(switches, now: clock())
        for new in state.switches.byCode.values where !known.contains(new.id) { log(new, .received(madeAt: new.changedAt, afterPush: isAfterPush)) }
        for new in Set(state.switches.answers.values) where !knownAnswers.contains(new.id) { log(new, .received(madeAt: new.answeredAt, from: new.source, afterPush: isAfterPush)) }
        if let new = state.switches.calendarChange, new.id != knownChange { log(new, .received(madeAt: new.changedAt, afterPush: isAfterPush)) }
        store()
        return isNew
    }

    private func followAnswers() async {
        guard state.hasNewAnswers else { return }
        let answers = state.switches.answers
        let responses = await app.follow(answers)
        // One answer can be for several meetings that share an alarm.
        let new = Dictionary(grouping: answers.filter { !state.hasFollowed($0.value) }, by: \.value)
        guard let responses else {
            for answer in new.keys where notFollowed.insert(answer.id).inserted { log(answer, .notFollowed) }
            return
        }
        state.followed(Set(new.keys.map(\.id)))
        for (answer, meetings) in new { log(answer, .followed(meetings.compactMap { responses[$0.key] }.max() ?? .noAlarm)) }
        store()
        if responses.values.contains(.done) { await check() }
    }

    private func checkSwitches() async {
        await check()
        for waiting in state.pendingSwitches.values { log(waiting, .noMeeting) }
    }

    private func sendSwitches(over fetched: MeetingSwitches) async throws {
        var fetched = fetched
        for _ in 0..<3 {
            guard app.isOn(), state.switches.addsTo(fetched) else { return }
            let mine = state.switches
            do {
                let date = try await cloud.save(mine)
                guard app.isOn() else { return }
                for new in mine.byCode where fetched.byCode[new.key]?.id != new.value.id { log(new.value, .sent) }
                for new in Set(mine.answers.values) where !fetched.answers.values.contains(where: { $0.id == new.id }) { log(new, .sent) }
                if let new = mine.calendarChange, new.id != fetched.calendarChange?.id { log(new, .sent) }
                state.sentSwitches(mine, receivedAt: date)
                return store()
            } catch PauseCloudError.conflict {
                fetched = try await cloud.fetch().switches
                let mustCheck = receive(fetched)
                await followAnswers()
                if mustCheck { await checkSwitches() }
            }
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
