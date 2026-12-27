import AppKit
import EventKit
import MeetingAlarmCore
import SwiftUI
import UserNotifications

/// One alert on screen: a meeting, or several due at the same moment.
struct ActiveAlert: Identifiable, Equatable {
    struct Meeting: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        var end: Date?
        var link: MeetingLink?
    }

    /// Nobody answered for this long: the alert closes by itself.
    static let longest: TimeInterval = 30 * 60

    let id: String
    let meetings: [Meeting]
    let shownAt: Date
    let closesAt: Date

    init(id: String, meetings: [Meeting], now: Date) {
        self.id = id
        self.meetings = meetings
        shownAt = now
        // Leaves a minute even for a meeting that is nearly over.
        let end = meetings.compactMap(\.end).max() ?? .distantFuture
        closesAt = max(now + 60, min(end, now + Self.longest))
    }
}

/// The Mac app (PRD §13.2). Planning, stops and verification are the core
/// coordinator's job, as on the iPhone; this type runs the clock, shows
/// alerts and passes on what the user does.
@MainActor
final class MacCoordinator: MeetingChoices, SettingsEditing {
    static let shared = MacCoordinator()
    nonisolated static let testAlertID = AlarmIdentity.alarmID(occurrenceID: "mac-test-alert", alarmDate: .distantPast)
    /// Calendars can change without macOS telling the app.
    private static let checkInterval: TimeInterval = 5 * 60

    @Published private(set) var outcome: ReconciliationOutcome?
    @Published private(set) var isChecking = false
    @Published private(set) var needsSetup: Bool
    @Published private(set) var calendarAccess = false
    @Published private(set) var opensAtLogin = false
    /// The shortcut belongs to another app.
    @Published private(set) var shortcutTaken = false
    /// Whether macOS shows our notifications.
    @Published private(set) var notificationPermission = UNAuthorizationStatus.authorized
    @Published private(set) var problem: String?
    /// Goes up each time the user opens the app although it runs already.
    @Published private(set) var windowRequests = 0
    /// The meeting whose details the window should show; it clears this.
    @Published var requestedMeetingID: String?
    @Published var settingsPage = SettingsPage.general
    @Published private(set) var alerts: [ActiveAlert] = []
    /// Moves on every minute, for the countdowns.
    @Published private(set) var now = Date()

    let settings: SettingsStore

    private let alarms = InAppAlarmScheduler()
    private let core: ReconciliationCoordinator
    private let presence: () -> MacPresence
    private let permissions: MacPermissions
    // Replaced in tests, which must not change or open anything on the Mac.
    var openLink: @MainActor (URL) -> Void = { if !MacEnvironment.isDemo { NSWorkspace.shared.open($0) } }
    var changeLoginItem: @MainActor (Bool) -> Bool = LoginItem.set
    var readLoginItem: @MainActor () -> Bool = { LoginItem.isOn }
    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
    }
    var askAccountsForNews: @MainActor () -> Void = {}
    var openCalendarPrivacy: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
    /// nil in tests, which must not cover the screen.
    private let presenter: AlertPresenter?
    private let notifications: AlertNotifications?
    /// Tells about problems while no window is open; nil in tests and demos.
    private lazy var warnings = warningCenter().map { WarningNotifications(center: $0, settings: settings) }
    /// Asked only when needed: a test bundle has no notification center.
    private let warningCenter: () -> (any WarningCenter)?
    private let snapshots: MacSnapshots?
    private lazy var hotKey = HotKey { [weak self] in self?.joinNext() }
    private let eventStore = EKEventStore()
    private var activity: (any NSObjectProtocol)?
    private var clockTask: Task<Void, Never>?
    private var changeTask: Task<Void, Never>?
    private(set) var lastCheck = Date.distantPast
    /// nil while this build can't use iCloud.
    private(set) var sharing: PauseSharing?
    /// Only the real app writes one, not tests or the demo.
    var history: History?
    private var lastSharing = Date.distantPast
    private var isWaitingForICloud = false

    private convenience init() {
        MacEnvironment.resetDemo()
        self.init(
            defaults: .alarmRecords, calendar: MacEnvironment.calendar, permissions: MacPermissions(),
            presence: { .current }, presenter: AlertPresenter(), notifications: AlertNotifications(),
            snapshots: MacEnvironment.isDemo ? nil : MacSnapshots(),
            warnings: MacEnvironment.isDemo ? nil : UNUserNotificationCenter.current())
        if !MacEnvironment.isDemo { askAccountsForNews = { [eventStore] in eventStore.refreshSourcesIfNecessary() } }
        if let cloud = PauseClouds.forThisApp() { sharePauses(through: cloud) }
    }

    init(
        defaults: UserDefaults, calendar: any CalendarReading, permissions: MacPermissions,
        presence: @escaping () -> MacPresence, presenter: AlertPresenter? = nil, notifications: AlertNotifications? = nil,
        snapshots: MacSnapshots? = nil, warnings: @autoclosure @escaping () -> (any WarningCenter)? = nil
    ) {
        self.snapshots = snapshots
        settings = SettingsStore(defaults: defaults)
        warningCenter = warnings
        needsSetup = !settings.onboardingCompleted
        self.presence = presence
        self.permissions = permissions
        self.presenter = presenter
        self.notifications = notifications
        core = ReconciliationCoordinator(
            calendar: calendar, alarms: alarms, permissions: permissions,
            ownership: AppOwnershipStore(defaults: defaults), overrides: AppOverrideStore(defaults: defaults),
            snapshots: snapshots ?? NoSnapshots(), refresh: NoBackgroundRefresh(),
            otherAlarmIDs: { [Self.testAlertID.uuidString] }, clock: { Date() })
        alarms.onChange = { [weak self] in Task { @MainActor in self?.alarmsChanged() } }
    }

    // MARK: - Sharing pauses with the person's other devices

    /// Tests pass a stand-in.
    func sharePauses(through cloud: any PauseCloud) {
        var app = PauseSharing.App(
            kind: .mac, isOn: { [settings] in settings.sharesPauses }, setOn: { [settings] in settings.sharesPauses = $0 },
            load: { [settings] in settings.pauseSharing }, save: { [settings] in settings.pauseSharing = $0 },
            apply: { [weak self] in self?.save(paused: $0.isPaused, until: $0.until) },
            check: { [weak self] in await self?.check() })
        app.isReady = { [weak self] in self?.needsSetup == false }
        app.isListed = { [settings] in settings.alertsOnMac }
        app.isVisible = { Self.isWindowOpen }
        app.changed = { [weak self] in self?.objectWillChange.send() }
        app.follow = { [weak self] answers in
            guard let self else { return nil }
            return try? await self.core.follow(answers, config: self.settings.currentConfiguration())
        }
        app.log = { [weak self] in self?.history?.add($0) }
        app.refreshCalendars = { [weak self] in self?.askAccountsForNews() }
        sharing = PauseSharing(cloud: cloud, app: app)
    }

    private static var isWindowOpen: Bool {
        NSApp?.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) } == true
    }

    /// Asks iCloud shortly before an alert is due, so that a pause whose push
    /// got lost still counts. After sleep there was no such moment: then the
    /// alert waits for the answer, for 2 seconds at most.
    private func mayAlert(at date: Date) -> Bool {
        guard let sharing, settings.sharesPauses, !sharing.needsAccount, let due = alarms.nextDue else { return true }
        if isWaitingForICloud { return false }
        if due > date {
            if due.timeIntervalSince(date) <= 12, date.timeIntervalSince(lastSharing) > 20 { startSharing() }
            return true
        }
        guard date.timeIntervalSince(lastSharing) > 60 else { return true }
        isWaitingForICloud = true
        startSharing()
        Task {
            for _ in 0..<20 where isWaitingForICloud { try? await Task.sleep(for: .milliseconds(100)) }
            isWaitingForICloud = false
            runClock()
        }
        return false
    }

    /// How often to ask iCloud while an alert is open; nil = not at all.
    private func waitWhileAlerting(at date: Date) -> TimeInterval? {
        guard sharing != nil, settings.sharesPauses, let last = alerts.map(\.shownAt).max() else { return nil }
        return date.timeIntervalSince(last) < 120 ? 5 : 30
    }

    func startSharing(afterPush: Bool = false) {
        guard let sharing else { return }
        lastSharing = Date()
        Task {
            await sharing.sync(afterPush: afterPush)
            isWaitingForICloud = false
        }
    }

    // MARK: - Running

    func start() {
        // Otherwise macOS slows the timers of an app without windows, and
        // alerts come late. The Mac may still go to sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Meeting alerts")
        notifications?.onAction = { [weak self] action, id in self?.notificationAnswered(action, alertID: id) }
        notifications?.start()
        updateShortcut()
        refreshAccess()
        observe(.default, .EKEventStoreChanged) { $0.calendarChanged() }
        observe(.default, .NSSystemClockDidChange) { $0.calendarChanged() }
        // Events without a time zone and alarm hours move with the clock.
        observe(.default, .NSSystemTimeZoneDidChange) { $0.calendarChanged() }
        observe(.default, .NSCalendarDayChanged) { $0.calendarChanged() }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.showAlerts() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { $0.calendarChanged() }
        runClock()
        Task { await check() }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (MacCoordinator) -> Void) {
        center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action(MacCoordinator.shared) }
        }
    }

    /// Sleeps until the next alarm or the next full minute, whichever comes
    /// first. Short sleeps also notice when the Mac's clock was changed.
    private func runClock() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.tick() else { return }
                try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(50))
            }
        }
    }

    private func tick() -> TimeInterval {
        let date = Date()
        now = date
        if mayAlert(at: date) { fireDueAlarms(at: date) }
        // Nobody answered, so the other devices go on.
        for alert in alerts where alert.closesAt <= date { close(alert.id) }
        // The person may answer elsewhere, and the push about it can get lost.
        if let wait = waitWhileAlerting(at: date), date.timeIntervalSince(lastSharing) >= wait { startSharing() }
        let pauseEnded = settings.pausedUntil.map { $0 <= date } ?? false
        if pauseEnded || date.timeIntervalSince(lastCheck) >= Self.checkInterval { Task { await check() } }
        let minute = 60 - date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
        var next = [alarms.nextDue, settings.pausedUntil].compactMap { $0?.timeIntervalSince(date) }
        if let wait = waitWhileAlerting(at: date) { next.append(wait) }
        if sharing != nil, let due = alarms.nextDue, due.timeIntervalSince(date) > 10 { next.append(due.timeIntervalSince(date) - 10) }
        return max(0.05, min(30, minute, next.min() ?? minute))
    }

    private func fireDueAlarms(at date: Date) {
        let due = alarms.fire(now: date, presence: presence())
        guard !due.ringing.isEmpty || !due.skipped.isEmpty else { return }
        AlarmLog.app.info("alerts due: shown=\(due.ringing.count, privacy: .public) skipped=\(due.skipped.count, privacy: .public)")
        for request in due.ringing { ring(request, at: date) }
        noteSkipped(due, at: date)
        Task { await check() }
    }

    private func noteSkipped(_ due: InAppAlarmScheduler.Due, at date: Date) {
        func lines(of request: AlarmRequest) -> [AgendaLine] {
            (outcome?.lines ?? []).filter { request.memberIDs.contains($0.id) }
        }
        var skipped = settings.skippedAlerts
        for request in due.skipped where request.alarmID != Self.testAlertID {
            let meetings = lines(of: request)
            for line in meetings { skipped.add(SkippedAlert(line, showsTitle: settings.snapshotShowsTitles, date: date)) }
            if meetings.isEmpty { skipped.add(SkippedAlert(date: date, title: nil, start: request.alarmDate, code: nil)) }
        }
        skipped.removeShown(Set(due.ringing.flatMap(lines).map { MeetingCode.code(title: $0.title, start: $0.startDate) }))
        if skipped != settings.skippedAlerts { settings.skippedAlerts = skipped }
    }

    private func calendarChanged() {
        refreshAccess()
        changeTask?.cancel()
        changeTask = Task { [weak self] in
            // A sync reports many changes in a row.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await self?.check() }
        }
    }

    func check() async {
        lastCheck = Date()
        guard !needsSetup else { return }
        if let until = settings.pausedUntil, until <= Date() { settings.pausedUntil = nil }
        refreshAccess()
        var skipped = settings.skippedAlerts
        skipped.tidy(showsTitles: settings.snapshotShowsTitles, now: Date())
        if skipped != settings.skippedAlerts { settings.skippedAlerts = skipped }
        isChecking = true
        defer { isChecking = false }
        var config = settings.currentConfiguration()
        if !settings.alertsOnMac { (config.paused, config.isTurnedOff) = (true, true) }
        let shared = sharing?.state.current
        config.sharedSwitches = sharing?.pendingSwitches ?? [:]
        let result = await core.reconcile(config: config)
        outcome = result
        sharing?.applied(result.appliedSwitches, alarms: result.verifiedAlarmCount)
        now = Date()
        if result.lastReconciliationAt != nil { sharing?.read(result.lines) }
        if result.lastReconciliationAt != nil, result.failures.isEmpty { sharing?.checked(with: shared, alarms: result.verifiedAlarmCount) }
        startSharing()
        // No warning about missed checks: the Mac sleeps, and then the iPhone rings.
        await warnings?.update(CheckWarnings(outcome: result, pausedOpenEnded: true), isAppOpen: Self.isWindowOpen)
        await refreshNotificationPermission()
    }

    /// Alarms were set, snoozed or cancelled: the clock needs its next time,
    /// and an alert whose alarm is gone has to close.
    private func alarmsChanged() {
        let ringing = alarms.ringingIDs
        if alerts.contains(where: { !ringing.contains($0.id) }) {
            for alert in alerts where !ringing.contains(alert.id) { notifications?.remove(alert.id) }
            alerts.removeAll { !ringing.contains($0.id) }
            showAlerts()
        }
        runClock()
    }

    // MARK: - Alerts (MR-03, MR-04)

    private func ring(_ request: AlarmRequest, at date: Date) {
        let known = (outcome?.lines ?? []).filter { request.memberIDs.contains($0.id) }
        let showsTitles = settings.snapshotShowsTitles
        let isTest = request.alarmID == Self.testAlertID
        var meetings = known.map {
            ActiveAlert.Meeting(
                id: $0.id, title: showsTitles ? $0.title : AlarmTitleComposer.genericTitle,
                start: $0.startDate, end: $0.endDate, link: $0.joinLink)
        }
        if meetings.isEmpty {
            meetings = [.init(id: request.alarmID.uuidString,
                              title: showsTitles || isTest ? request.presentedTitle : AlarmTitleComposer.genericTitle,
                              start: request.alarmDate)]
        }
        let alert = ActiveAlert(id: request.alarmID.uuidString, meetings: meetings, now: date)
        alerts.append(alert)
        showAlerts()
        presenter?.playSound(settings.sound, volume: settings.volume)
        notifications?.post(alert, snoozeMinutes: settings.snoozeMinutes)
    }

    func showAlerts() {
        presenter?.show(alerts.isEmpty ? nil : AnyView(AlertView(coordinator: self)), on: settings.alertDisplays)
    }

    /// The person answered it here.
    func dismiss(_ alertID: String) { close(alertID, isAnswer: true) }

    private func close(_ alertID: String, isAnswer: Bool = false) {
        Task {
            if isAnswer { await share(answerTo: alertID) }
            // Remembered first: a check in between would take the missing
            // alarm for a lost one and set it again (FR-07).
            _ = await core.alarmsDisappeared([alertID], selfCancelled: [])
            try? alarms.cancel(alarmID: alertID)
            await check()
        }
    }

    func snooze(_ alertID: String) {
        let until = Date() + TimeInterval(settings.snoozeMinutes * 60)
        alarms.snooze(alarmID: alertID, until: until)
        Task {
            await share(answerTo: alertID, snoozedUntil: until)
            await check()
        }
    }

    private func share(answerTo alertID: String, snoozedUntil: Date? = nil) async {
        guard let sharing, let alarm = await core.answeredAlarm(alertID) else { return }
        sharing.answered(alarm, snoozedUntil: snoozedUntil)
        startSharing()
    }

    func sendTestAlert() {
        let date = Date() + 3
        Task {
            _ = try? await alarms.schedule(AlarmRequest(
                alarmID: Self.testAlertID, alarmDate: date, presentedTitle: "Test alert", memberIDs: [], presentation: nil))
        }
    }

    func notificationAnswered(_ action: AlertNotifications.Action, alertID: String) {
        if alertID == WarningNotifications.problemID { return openedAgain() }
        guard let alert = alerts.first(where: { $0.id == alertID }) else { return }
        switch action {
        case .open: showAlerts()
        case .snooze: snooze(alertID)
        case .join: if let link = alert.meetings.lazy.compactMap(\.link).first { join(link, from: alertID) }
        }
    }

    // MARK: - Join (MR-05: only ever after a click or keystroke)

    func join(_ link: MeetingLink) { join(link, from: nil) }

    /// An address or a link in the notes; what it is stays out of the log.
    func open(_ url: URL) { openLink(url) }
    /// Google Maps opens in the browser. Not Waze: its link shows no address on
    /// a computer, only an offer to get the phone app.
    var mapsApps: [MapsApp] { [.apple, .google] }

    func join(_ link: MeetingLink, from alertID: String?) {
        AlarmLog.app.info("user join: provider=\(link.provider.rawValue, privacy: .public)")
        openLink(link.url)
        if let alertID { dismiss(alertID) }
    }

    /// The meeting whose alert is showing, else the one nearest to now.
    @discardableResult
    func joinNext() -> Bool {
        for alert in alerts {
            if let link = alert.meetings.lazy.compactMap(\.link).first {
                join(link, from: alert.id)
                return true
            }
        }
        guard let link = JoinNext.choice(from: outcome?.lines ?? [], now: Date())?.joinLink else {
            NSSound.beep()
            return false
        }
        join(link)
        return true
    }

    func updateShortcut() { shortcutTaken = !hotKey.set(settings.joinShortcut) }
    /// While the user types a new one.
    func suspendShortcut() { hotKey.set(nil) }

    // MARK: - User choices

    func openedAgain() { windowRequests += 1 }

    /// Clicked in the menu: opens the window with its details.
    func showDetails(of line: AgendaLine) {
        requestedMeetingID = line.id
        openedAgain()
    }
    func willQuit() { snapshots?.appWillQuit() }

    var isPaused: Bool { settings.alarmsPaused || pausedUntil != nil }
    var pausedUntil: Date? { settings.alarmsPaused ? nil : settings.pausedUntil.flatMap { $0 > now ? $0 : nil } }

    func setPaused(_ paused: Bool, until: Date? = nil) async {
        objectWillChange.send()
        save(paused: paused, until: until)
        sharing?.change(isPaused: paused, until: until)
        await check()
    }

    private func save(paused: Bool, until: Date?) {
        settings.alarmsPaused = paused && until == nil
        settings.pausedUntil = paused ? until : nil
    }

    func setAlarmEnabled(_ enabled: Bool, for occurrenceID: String) async {
        await save(enabled ? nil : .disabled, for: occurrenceID)
    }

    /// This meeting's own alert time; nil follows the settings again.
    func setLeadTime(minutes: Int?, for occurrenceID: String) async {
        await save(minutes.flatMap { try? LeadTime(minutes: $0) }.map(OccurrenceOverride.leadTime), for: occurrenceID)
    }

    private func save(_ choice: OccurrenceOverride?, for id: String) async {
        let lines = outcome?.lines ?? []
        // A time of its own turns the alert of a switched-off meeting on.
        if let line = lines.first(where: { $0.id == id }),
           choice == .disabled || (line.isAlarmOffByUser && !line.isSilencedByPause) {
            sharing?.turned(line, on: choice != .disabled, among: lines)
        }
        do {
            try await core.setOverride(choice, for: id)
            problem = nil
        } catch {
            problem = "Your choice couldn't be saved. Please try again."
        }
        await check()
    }

    /// Two-way access to a setting; a change applies at once.
    func setting<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<SettingsStore, T>) -> Binding<T> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in
                guard self.settings[keyPath: keyPath] != value else { return }
                self.objectWillChange.send()
                self.settings[keyPath: keyPath] = value
                Task { await self.check() }
            })
    }

    func setOpensAtLogin(_ isOn: Bool) {
        guard !MacEnvironment.isDemo else { opensAtLogin = isOn; return }
        let isChanged = changeLoginItem(isOn)
        problem = isChanged ? nil : "macOS didn't change the login setting. Check System Settings → General → Login Items."
        opensAtLogin = isChanged == isOn
    }

    func refreshAccess() {
        calendarAccess = permissions.isCalendarAccessGranted
        if !MacEnvironment.isDemo { opensAtLogin = readLoginItem() }
    }

    /// macOS asks only once; after a refusal only System Settings can help.
    func requestCalendarAccess() async {
        if permissions.canAskForCalendar {
            await permissions.askForCalendar()
        } else if !permissions.isCalendarAccessGranted {
            openCalendarPrivacy()
        }
        refreshAccess()
        await check()
    }

    func requestNotifications() async {
        if !MacEnvironment.isDemo { await notifications?.requestPermission() }
        await refreshNotificationPermission()
    }

    private func refreshNotificationPermission() async {
        guard !MacEnvironment.isDemo, let status = await notifications?.permission(), status != notificationPermission else { return }
        notificationPermission = status
    }

    /// The plan for the current settings, with nothing set.
    func previewPlan() async throws -> [AgendaLine] { try await core.preview(config: settings.currentConfiguration()) }

    func finishSetup() async {
        settings.onboardingCompleted = true
        needsSetup = false
        await check()
    }

    var skippedToday: Int { settings.skippedAlerts.filter { Calendar.current.isDateInToday($0.date) }.count }

    /// Asks the shared devices again each time, because the iPhone's answer
    /// may arrive after the alert was left out.
    var skippedSummary: SkippedAlertSummary {
        SkippedAlertSummary(
            settings.skippedAlerts, devices: settings.sharesPauses ? sharing?.state.others ?? [] : [],
            showsTitles: settings.snapshotShowsTitles, now: Date())
    }

    /// Today's meetings that aren't over, and snoozed ones.
    var today: [AgendaLine] {
        (outcome?.lines ?? []).filter { line in
            if case .excluded(.allDay) = line.decision { return false }
            if let until = line.snoozedUntil, until > now { return true }
            return Calendar.current.isDateInToday(line.startDate) && (line.endDate ?? line.startDate) > now
        }
    }
}
