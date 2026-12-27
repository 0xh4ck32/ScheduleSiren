import AlarmKit
import EventKit
import Foundation
import MeetingAlarmCore
import SwiftUI
import UserNotifications
import WidgetKit

/// Production app coordinator: a thin @MainActor ObservableObject shell
/// over the core `ReconciliationCoordinator` actor (PRD §6.2–6.3, §9).
/// All planning/reconciliation logic lives in core (host-tested); this
/// type owns platform plumbing only: publishing outcomes, permission
/// requests, the test-alarm flow, and the AlarmKit update-stream observer
/// that turns user stops into FR-07 dismissal records.
@MainActor
final class AppCoordinator: MeetingChoices, SettingsEditing {
    static let shared = AppCoordinator()

    /// Replaced in tests, which must not leave the app.
    var openLink: @MainActor (URL) -> Void = { UIApplication.shared.open($0) }
    /// Whether an app for this link is installed. Replaced in tests: the
    /// simulator has neither Google Maps nor Waze.
    var canOpenLink: @MainActor (URL) -> Bool = { UIApplication.shared.canOpenURL($0) }
    var alarmPermission: @MainActor () -> AlarmManager.AuthorizationState = { AlarmService.authorizationState }
    @Published var outcome: ReconciliationOutcome?
    @Published var isReconciling = false
    @Published var calendarAccessGranted = false
    @Published var alarmAuthorized = false
    /// iOS asks only once; after a denial only the Settings app can help.
    @Published var calendarAccessDenied = false
    private var askedForCalendar = false
    @Published private(set) var alarmsDenied = false
    @Published var testAlarmID: UUID?
    /// Fire moment of the armed test alarm (UI status display).
    @Published private(set) var testAlarmFireDate: Date?
    /// §6.3.6 explicit pause mirror (settings → UI).
    @Published private(set) var isPaused = false
    /// End of a timed pause, if that is why alarms are paused.
    @Published private(set) var pausedUntil: Date?
    /// Until setup is finished nothing is scheduled (PRD §3.1).
    @Published private(set) var needsOnboarding: Bool
    /// Meetings to choose from when a shared alarm's Join covers several.
    @Published var joinChoices: [AgendaLine] = []
    /// Whether iOS may show warnings while the app is closed.
    @Published var warningPermission = UNAuthorizationStatus.authorized
    /// Delivery/observer issues (BG submit failures, observer errors) —
    /// bounded and sanitized (PR-05); shown alongside reconcile failures.
    @Published var deliveryIssues: [String] = []
    /// Why the test alarm wasn't set, shown beside its button.
    @Published var testAlarmIssue: String?

    /// Alarms ringing right now, shown by the app itself while it is open.
    @Published var ringing: [RingingAlarm] = []

    let settings = SettingsStore()

    private let scheduler = AlarmKitAlarmScheduler()
    private let ownershipStore = AppOwnershipStore()
    private let overrideStore = AppOverrideStore()
    private let coordinator: ReconciliationCoordinator
    /// nil while this build can't use iCloud.
    private(set) var sharing: PauseSharing?
    private var observerTask: Task<Void, Never>?
    private var resumeTask: Task<Void, Never>?
    private var ringingTask: Task<Void, Never>?
    private var calendarTask: Task<Void, Never>?

    private init() {
        // Anyone who already has alarms set up this app before it had a
        // first-run flow.
        if !settings.onboardingCompleted, let owned = try? ownershipStore.loadOwnership(), !owned.isEmpty {
            settings.onboardingCompleted = true
        }
        needsOnboarding = !settings.onboardingCompleted
        coordinator = ReconciliationCoordinator(
            calendar: EventKitCalendarReader(),
            alarms: AlarmService.keepsAlarmsInMemory ? InAppAlarmScheduler() : scheduler,
            permissions: AppPermissionsProvider(),
            ownership: ownershipStore,
            overrides: overrideStore,
            snapshots: AppSnapshotWriter(),
            refresh: BGRefreshAdapter { issue in
                // Called from the core actor; hop to MainActor. The
                // singleton exists by the time this closure can run.
                Task { @MainActor in
                    AppCoordinator.shared.reportIssue(issue)
                }
            },
            otherAlarmIDs: { Set([SettingsStore().testAlarm?.id.uuidString].compactMap(\.self)) },
            clock: { Date() }
        )
        if let test = settings.testAlarm, test.date > Date() {
            testAlarmID = test.id
            testAlarmFireDate = test.date
        }
        AlarmIntentHandlers.stopped = { [weak self] id in await self?.stoppedByPerson(id) }
        AlarmIntentHandlers.snoozed = { [weak self] id, minutes in await self?.alarmSnoozed(id, minutes: minutes) }
        AlarmIntentHandlers.join = { [weak self] ids in _ = await self?.joinFromAlarm(occurrenceIDs: ids) }
        if let cloud = PauseClouds.forThisApp() { sharePauses(through: cloud) }
    }

    // MARK: - Sharing pauses with the person's other devices

    /// Tests pass a stand-in; nil ends the sharing.
    func sharePauses(through cloud: (any PauseCloud)?) {
        guard let cloud else { sharing = nil; return }
        var app = PauseSharing.App(
            kind: deviceName == "iPad" ? .iPad : .iPhone,
            isOn: { [settings] in settings.sharesPauses }, setOn: { [settings] in settings.sharesPauses = $0 },
            load: { [settings] in settings.pauseSharing }, save: { [settings] in settings.pauseSharing = $0 },
            apply: { [weak self] in self?.save(paused: $0.isPaused, until: $0.until) },
            check: { [weak self] in await self?.reconcile(.otherDevice) })
        app.installation = { UIDevice.current.identifierForVendor?.uuidString }
        app.hasWatch = { WatchLink.shared.isWatchAppInstalled }
        app.isReady = { [weak self] in self?.needsOnboarding == false }
        app.isListed = { [settings] in settings.ringsOnThisDevice }
        app.isVisible = { UIApplication.shared.applicationState == .active }
        app.changed = { [weak self] in self?.objectWillChange.send() }
        app.refreshCalendars = { CalendarService.askAccountsForNews() }
        app.follow = { [weak self] answers in
            guard let self else { return nil }
            do {
                return try await self.coordinator.follow(answers, config: self.configuration)
            } catch {
                AlarmLog.app.error("answers from other devices not applied: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        app.log = { History.shared.add($0) }
        sharing = PauseSharing(cloud: cloud, app: app)
    }

    /// Tells the other devices what a check found here.
    func report(_ result: ReconciliationOutcome, with pause: SharedPause?) {
        guard result.lastReconciliationAt != nil else { return }
        sharing?.found(result.lines)
        sharing?.read(result.lines)
        if result.failures.isEmpty { sharing?.checked(with: pause, alarms: result.verifiedAlarmCount) }
    }

    /// Never waited for by anything on screen. iOS leaves the app some time
    /// to finish when the person goes to another app.
    private func startSharing() {
        guard let sharing else { return }
        let time = BackgroundTime()
        Task {
            await sharing.sync()
            time.end()
        }
    }

    func reportIssue(_ issue: String) {
        deliveryIssues.append(issue)
        if deliveryIssues.count > 20 {
            deliveryIssues.removeFirst(deliveryIssues.count - 20)
        }
    }

    // MARK: - Permissions (PRD §3.1: in-context requests, honest states)

    func refreshAuthorizationStates() {
        calendarAccessGranted = CalendarService.authorizationStatus == .fullAccess
        if calendarAccessGranted { CalendarService.watchForChanges() }
        alarmAuthorized = AlarmService.authorizationState == .authorized
        calendarAccessDenied = Self.needsSettings(CalendarService.authorizationStatus, wasAsked: askedForCalendar)
        alarmsDenied = AlarmService.authorizationState == .denied
    }

    /// Also after the person took the permission back: that check clears the
    /// widgets and the Watch.
    var canCheck: Bool { CalendarService.access == .revoked || (calendarAccessGranted && alarmAuthorized) }

    /// iOS offers to turn "add events only" into full access just once; after
    /// that only the Settings app can.
    nonisolated static func needsSettings(_ status: EKAuthorizationStatus, wasAsked: Bool) -> Bool {
        status == .denied || status == .restricted || (status == .writeOnly && wasAsked)
    }

    func grantCalendarAccess() async {
        let granted = await CalendarService.requestFullAccess()
        askedForCalendar = true
        refreshAuthorizationStates()
        AlarmLog.app.info("calendar access request: granted=\(granted, privacy: .public) status=\(String(describing: CalendarService.authorizationStatus), privacy: .public)")
    }

    func grantAlarmAccess() async {
        do {
            _ = try await AlarmService.requestAuthorization()
            AlarmLog.app.info("alarm authorization request: state=\(String(describing: AlarmService.authorizationState), privacy: .public)")
        } catch {
            AlarmLog.app.error("alarm authorization request failed: \(error.localizedDescription, privacy: .public)")
            reportIssue("We couldn't turn on alarms. Please try again.")
        }
        refreshAuthorizationStates()
    }

    // MARK: - Reconciliation

    /// Turned off on this device counts as a pause without an end, which
    /// stays here.
    var configuration: ReconciliationConfiguration {
        var config = settings.currentConfiguration()
        if !settings.ringsOnThisDevice { (config.paused, config.isTurnedOff) = (true, true) }
        return config
    }

    func reconcile(_ trigger: CheckTrigger = .app) async {
        guard !needsOnboarding else { return }
        isReconciling = true
        updatePause()
        defer { isReconciling = false }
        refreshAuthorizationStates()
        AlarmLog.app.debug(
            "app reconcile: calendar=\(self.calendarAccessGranted, privacy: .public) alarms=\(self.alarmAuthorized, privacy: .public) paused=\(self.isPaused, privacy: .public)"
        )
        let shared = sharing?.state.current
        var config = configuration
        config.refreshesWhilePaused = sharing != nil && settings.sharesPauses
        config.sharedSwitches = sharing?.pendingSwitches ?? [:]
        let result = await coordinator.reconcile(config: config)
        outcome = result
        sharing?.applied(result.appliedSwitches, alarms: result.verifiedAlarmCount)
        report(result, with: shared)
        startSharing()
        History.shared.add(.check(
            trigger, succeeded: result.lastReconciliationAt != nil,
            alarms: result.lastReconciliationAt.map { _ in result.verifiedAlarmCount }))
        AlarmLog.app.info(
            "app reconcile outcome: verified=\(result.verifiedAlarmCount, privacy: .public) gaps=\(result.unscheduledCount, privacy: .public) failures=\(result.failures.count, privacy: .public) health=\(String(describing: result.health), privacy: .public)"
        )
        // widget-design §8.2: the snapshot was just rewritten — ask WidgetKit
        // to re-render the widgets now so they don't sit on the previous
        // reconcile's data (owner-reported: a past meeting lingered in the
        // widget). Best-effort + OS-throttled — Apple may defer it and the UI
        // never promises instant updates. reloadAllTimelines (not per-kind)
        // avoids app<->extension kind-name coupling. Settings-driven changes
        // (privacy/pause/calendar/lead) funnel through reconcile(), so this
        // single call site covers every state change.
        WidgetCenter.shared.reloadAllTimelines()
        updateWatch()
        await WarningNotifications().update(
            CheckWarnings(outcome: result, pausedOpenEnded: settings.alarmsPaused || !settings.ringsOnThisDevice),
            isAppOpen: UIApplication.shared.applicationState == .active)
        await refreshWarningPermission()
    }

    // MARK: - Warnings while the app is closed

    private func refreshWarningPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if warningPermission != status { warningPermission = status }
    }

    /// The next check sets the notification for a missed check.
    func allowWarnings() async {
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            AlarmLog.app.error("notification permission request failed: \(error.localizedDescription, privacy: .public)")
        }
        await reconcile()
    }

    func declineWarnings() {
        objectWillChange.send()
        settings.declinedWarnings = true
    }

    private func updatePause() {
        if let until = settings.pausedUntil, until <= Date() { settings.pausedUntil = nil }
        pausedUntil = settings.alarmsPaused ? nil : settings.pausedUntil
        isPaused = settings.alarmsPaused || pausedUntil != nil
        resumeTask?.cancel()
        resumeTask = pausedUntil.map { until in
            // Only refreshes what is on screen: alarms after the pause are
            // already scheduled, whether or not the app is running then.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(until.timeIntervalSinceNow + 1))
                if !Task.isCancelled { await self?.reconcile() }
            }
        }
    }

    /// Two-way access to a setting; a change applies to alarms at once.
    func setting<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<SettingsStore, T>) -> Binding<T> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in
                guard self.settings[keyPath: keyPath] != newValue else { return }
                self.objectWillChange.send()
                self.settings[keyPath: keyPath] = newValue
                Task { await self.reconcile() }
            })
    }

    // MARK: - First run (PRD §3.1)

    /// The plan for the current settings, with nothing scheduled.
    func previewPlan() async throws -> [AgendaLine] {
        try await coordinator.preview(config: settings.currentConfiguration())
    }

    func finishOnboarding() async {
        settings.sound = settings.sound // the one setup showed, also from now on
        settings.onboardingCompleted = true
        needsOnboarding = false
        await reconcile()
    }

    // MARK: - Join (FR-18: only ever after a tap)

    func join(_ link: MeetingLink) {
        AlarmLog.app.info("user join: provider=\(link.provider.rawValue, privacy: .public)")
        UIApplication.shared.open(link.url)
    }

    /// An address or a link in the notes; what it is stays out of the log.
    func open(_ url: URL) { openLink(url) }

    var mapsApps: [MapsApp] {
        MapsApp.allCases.filter { $0.installedCheck.map(canOpenLink) ?? true }
    }

    /// Join tapped on an alarm. The link is read from the calendar now; a
    /// shared alarm with several links asks which meeting to open.
    /// Also used for Join on the Watch. False when there is no link any more.
    @discardableResult
    func joinFromAlarm(occurrenceIDs: [String]) async -> Bool {
        let now = Date()
        let day: TimeInterval = 24 * 60 * 60
        let meetings = (try? CalendarService.fetchOccurrences(from: now.addingTimeInterval(-day), to: now.addingTimeInterval(day))) ?? []
        let choices = meetings.filter { occurrenceIDs.contains($0.id) && $0.joinLink != nil }.map {
            AgendaLine(id: $0.id, title: $0.title, startDate: $0.startDate, decision: .eligible,
                       plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false, joinLink: $0.joinLink)
        }
        // iOS ignores `open` until the app has come to the foreground.
        for _ in 0..<50 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(100))
        }
        AlarmLog.app.info("join from alarm: links=\(choices.count, privacy: .public)")
        if choices.count == 1, let link = choices[0].joinLink {
            join(link)
        } else if choices.isEmpty {
            reportIssue("The meeting link is no longer in your calendar.")
        } else {
            joinChoices = choices
        }
        return !choices.isEmpty
    }

    /// The meeting nearest to now. False when none has a link.
    func joinNext(in lines: [AgendaLine], now: Date = Date()) async -> Bool {
        guard let next = JoinNext.choice(from: lines, now: now) else { return false }
        return await joinFromAlarm(occurrenceIDs: [next.id])
    }

    /// Sets this meeting's own lead time; nil returns it to the default.
    func setLeadTime(minutes: Int?, for occurrenceID: String) async {
        // A time of its own turns the alarm of a switched-off meeting on.
        if let line = line(occurrenceID), line.isAlarmOffByUser, !line.isSilencedByPause { await share(true, for: occurrenceID) }
        do {
            let lead = try minutes.map(LeadTime.init(minutes:))
            try await coordinator.setOverride(lead.map(OccurrenceOverride.leadTime), for: occurrenceID)
        } catch {
            AlarmLog.app.error("lead override save failed: \(error.localizedDescription, privacy: .public)")
            reportIssue("Your alarm preference couldn't be saved. Please try again.")
        }
        await reconcile()
    }

    private func line(_ occurrenceID: String) -> AgendaLine? { outcome?.lines.first { $0.id == occurrenceID } }

    private func share(_ isOn: Bool, for occurrenceID: String) async {
        guard let sharing else { return }
        // The Watch can ask before the first check since the app started.
        if line(occurrenceID) == nil { await reconcile() }
        guard let line = line(occurrenceID) else { return }
        sharing.turned(line, on: isOn, among: outcome?.lines ?? [])
    }

    /// FR-08 per-meeting alarm toggle: persists the user's choice
    /// durably, then reconciles so the change takes effect immediately.
    func setAlarmEnabled(_ enabled: Bool, for occurrenceID: String) async {
        AlarmLog.app.info("user toggle alarm: enabled=\(enabled, privacy: .public)")
        await share(enabled, for: occurrenceID)
        do {
            try await coordinator.setOverride(enabled ? nil : .disabled, for: occurrenceID)
        } catch {
            AlarmLog.app.error("override save failed: \(error.localizedDescription, privacy: .public)")
            reportIssue("Your alarm preference couldn't be saved. Please try again.")
        }
        await reconcile()
    }

    /// §6.3.6 explicit pause: pausing cancels every scheduled alarm;
    /// resuming re-arms everything
    /// (deterministic identities make re-arm safe).
    /// With `until`, only alarms before that moment are cancelled.
    /// - Parameter source: the Watch, when the person did it there.
    func setPaused(_ paused: Bool, until: Date? = nil, source: DeviceKind? = nil) async {
        AlarmLog.app.info("user pause toggle: paused=\(paused, privacy: .public) timed=\(until != nil, privacy: .public)")
        save(paused: paused, until: until)
        sharing?.change(isPaused: paused, until: until, source: source)
        await reconcile()
    }

    private func save(paused: Bool, until: Date?) {
        settings.alarmsPaused = paused && until == nil
        settings.pausedUntil = paused ? until : nil
    }

    // MARK: - Test alarm (PRD §3.1.7: explicit confirmation, easy cancel)
    //
    // Deliberately NOT in the ownership store (PoC carry-over): the observer
    // ignores it (not app-owned). Checks remove alarms without a record, so
    // `settings.testAlarm` tells them to leave this one alone.
    // Production lifecycle treatment is a Phase 4 decision.

    func scheduleTestAlarm() async {
        testAlarmIssue = nil
        // Someone can get here without having been asked. AlarmKit's refusal
        // says nothing useful, and a missing permission is no problem to report.
        if alarmPermission() == .notDetermined, UIApplication.shared.applicationState == .active { await grantAlarmAccess() }
        guard alarmPermission() == .authorized else {
            testAlarmIssue = "Schedule Siren isn't allowed to set alarms yet. Allow alarms for it in the Settings app, then try again."
            return
        }
        let fireDate = Date().addingTimeInterval(120)
        AlarmLog.app.info("test alarm: arming for \(fireDate.ISO8601Format(), privacy: .public)")
        do {
            // The test alarm keeps its own deterministic v1 identity
            // (never in the ownership store — reconcile must not touch
            // it); presented title/member metadata follow the G0 shape.
            // Uses the chosen sound and snooze, so it tests those too.
            let alarmID = AlarmIdentity.alarmID(occurrenceID: "poc-test-alarm", alarmDate: fireDate)
            // Before it is set, or a check at this moment would remove it.
            settings.testAlarm = (alarmID, fireDate)
            let id = try await AlarmService.schedule(AlarmRequest(
                alarmID: alarmID,
                alarmDate: fireDate,
                presentedTitle: "Schedule Siren Test",
                memberIDs: ["poc-test-alarm"],
                presentation: AlarmPresentationSpec(
                    options: settings.alarmOptions, presentedTitle: "Schedule Siren Test", canJoin: false, showsTitles: true)
            ))
            testAlarmID = id
            testAlarmFireDate = fireDate
            AlarmLog.alarmkit.info("test alarm armed: id=\(id.uuidString, privacy: .public)")
        } catch {
            settings.testAlarm = nil
            AlarmLog.alarmkit.error("test alarm failed: \(error.localizedDescription, privacy: .public)")
            FieldReports.send(ProblemReport(.testAlarmNotSet, error: error))
            testAlarmIssue = "The test alarm couldn't be set. Please try again."
        }
    }

    func cancelTestAlarm() {
        guard let id = testAlarmID else { return }
        AlarmLog.app.info("test alarm: cancelling \(id.uuidString, privacy: .public)")
        try? AlarmService.cancel(alarmID: id.uuidString)
        settings.testAlarm = nil
        testAlarmID = nil
        testAlarmFireDate = nil
    }

    /// Test affordance (PoC T2 alarm delivery): driven by the
    /// `-MAArmTestAlarm` launch argument, mirroring `-MAUITestReset`.
    /// Arms the 2-minute test alarm at launch so presentation can be
    /// verified on a physical device via screen capture — no manual
    /// interaction needed. Inert without the argument. (Not DEBUG-gated:
    /// required in the Release build on the test device; the argument gate
    /// keeps it inert in normal use, and a Debug build cannot update over
    /// the installed Release one — get-task-allow mismatch.)
    func armTestAlarmIfNeeded() {
        guard CommandLine.arguments.contains("-MAArmTestAlarm") else { return }
        Task { await scheduleTestAlarm() }
    }

    /// Lists every alarm iOS holds for this app, before and after a check, for
    /// `devicectl ... --console`: nothing outside the app can read them.
    /// Inert without `-MAListAlarms`, and prints no titles (PR-05).
    func reviewAlarmsIfNeeded() {
        guard CommandLine.arguments.contains("-MAListAlarms") else { return }
        Task {
            do {
                printAlarms(leftover: try await coordinator.unrecordedAlarms())
                await reconcile()
                print("CHECKED \(outcome?.failures.joined(separator: " ") ?? "no result")")
                printAlarms(leftover: try await coordinator.unrecordedAlarms())
            } catch {
                print("REVIEW FAILED \(error)")
            }
        }
    }

    private func printAlarms(leftover: Set<String>) {
        guard let alarms = try? AlarmService.registeredAlarms() else { return print("REVIEW FAILED: alarms can't be read") }
        for alarm in alarms {
            let date = if case .fixed(let date) = alarm.schedule { date.ISO8601Format() } else { "no date" }
            print("ALARM \(date) \(alarm.id.uuidString) \(alarm.state) \(leftover.contains(alarm.id.uuidString) ? "LEFTOVER" : "ok")")
        }
        print("TOTAL \(alarms.count) LEFTOVER \(leftover.count)")
    }

    // MARK: - FR-07 observer (AlarmKit update stream → dismissal records)

    /// Observes AlarmKit's update stream: when an app-owned alarm
    /// disappears WITHOUT being cancelled by us, record a `.stopped`
    /// dismissal so the alarm is never rearmed (FR-07). Only an alarm that
    /// was due can have been stopped; core sets the others again.
    ///
    /// G0 whole-block stop (§15.2.7): a GROUP alarm is the ONLY alarm its
    /// members have, so `recordDismissals(forStoppedAlarm:)` records the
    /// dismissal for EVERY member occurrence — stopping the block must
    /// never re-arm it partially.
    ///
    /// Verified SDK constraints driving this design: `Alarm.State` has no
    /// `.stopped` case and `Alarm` exposes no metadata — a stop surfaces
    /// only as disappearance, and occurrence mapping goes through
    /// ownership records (alarmID → member occurrence IDs).
    ///
    /// Known PoC limits (device verification, protocol T3): the stream
    /// delivers while our task runs; stops observed after termination are
    /// reconciled on next launch via the ownership diff.
    func startAlarmObserver() {
        guard observerTask == nil else { return }
        observerTask = Task { @MainActor in
            let registered = (try? AlarmService.registeredAlarms()) ?? []
            var previousIDs = Set(registered.map(\.id.uuidString))
            updateRinging(AlarmService.ringing(in: registered))
            for await alarms in AlarmService.updates() {
                updateRinging(AlarmService.ringing(in: alarms))
                let currentIDs = Set(alarms.map(\.id.uuidString))
                let gone = previousIDs.subtracting(currentIDs)
                previousIDs = currentIDs
                if !gone.isEmpty { await alarmsStopped(gone) }
            }
        }
    }

    /// While the app runs, it doesn't wait for a tap on Refresh.
    func startCalendarObserver() {
        CalendarService.observeChanges { [weak self] in self?.calendarChanged() }
        // Events without a time zone and alarm hours move with the clock.
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.calendarChanged() }
        }
    }

    private func calendarChanged() {
        calendarTask?.cancel()
        calendarTask = Task { [weak self] in
            // A sync reports many changes in a row.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.refreshAuthorizationStates()
            guard self.canCheck else { return }
            await self.reconcile(.calendar)
        }
    }

    // MARK: - An alarm rings while the app is open

    private func updateRinging(_ alarms: [(id: UUID, snoozeMinutes: Int?)]) {
        let owned = alarms.isEmpty ? [] : (try? ownershipStore.loadOwnership()) ?? []
        let new = alarms.map { alarm in
            RingingAlarm(
                id: alarm.id, memberIDs: owned.first { $0.alarmID == alarm.id.uuidString }?.occurrenceIDs ?? [],
                snoozeMinutes: alarm.snoozeMinutes)
        }
        guard new != ringing else { return }
        ringing = new
        RingingAlarmScreen.update(self)
        askWhileRinging()
    }

    /// The person may answer on another device, and the push about it can get
    /// lost. Only while this app runs, which iOS decides.
    private func askWhileRinging() {
        ringingTask?.cancel()
        guard !ringing.isEmpty, sharing != nil else { return }
        ringingTask = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                round += 1
                try? await Task.sleep(for: .seconds(round <= 24 ? 5 : 30))
                if !Task.isCancelled { await self?.sharing?.sync() }
            }
        }
    }

    /// The person tapped Stop or Join, which iOS may have reported as a
    /// vanished alarm before.
    private func stoppedByPerson(_ id: String) async {
        await share(answerTo: id)
        await alarmsStopped([id])
    }

    private func share(answerTo alarmID: String, snoozedUntil: Date? = nil) async {
        guard let sharing, let alarm = await coordinator.answeredAlarm(alarmID) else { return }
        sharing.answered(alarm, snoozedUntil: snoozedUntil)
        // Before the check: something rings elsewhere.
        startSharing()
    }

    // The same actions as the buttons of the system's alarm.
    func stopRinging(_ alarm: RingingAlarm) {
        answer("stop") { _ = try await StopAlarmIntent(alarmID: alarm.id).perform() }
    }

    func snoozeRinging(_ alarm: RingingAlarm) {
        answer("snooze") {
            try AlarmService.snooze(alarm.id)
            _ = try await SnoozeAlarmIntent(alarmID: alarm.id, minutes: alarm.snoozeMinutes ?? 0).perform()
        }
    }

    func joinRinging(_ alarm: RingingAlarm, meetingID: String) {
        answer("join") { _ = try await JoinMeetingIntent(alarmID: alarm.id, memberIDs: [meetingID]).perform() }
    }

    /// The alarm leaves the screen once iOS reports that it no longer rings.
    private func answer(_ name: String, _ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                AlarmLog.app.error("ringing alarm: \(name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Core decides which of these the user stopped, and remembers it. A
    /// snoozed alarm stays registered, so it never ends up here.
    private func alarmsStopped(_ ids: Set<String>) async {
        if let testAlarmID, ids.contains(testAlarmID.uuidString) {
            settings.testAlarm = nil
            self.testAlarmID = nil
            testAlarmFireDate = nil
        }
        let vanished = await coordinator.alarmsDisappeared(ids, selfCancelled: scheduler.recentlyCancelledIDs)
        guard vanished > 0 else { return }
        AlarmLog.app.info("observer: \(vanished, privacy: .public) alarm(s) stopped or lost (FR-07)")
        await reconcile()
    }

    /// Widgets and the Watch keep showing the meeting until it rings again.
    private func alarmSnoozed(_ id: String, minutes: Int) async {
        AlarmLog.app.info("alarm snoozed: minutes=\(minutes, privacy: .public)")
        let until = Date().addingTimeInterval(TimeInterval(minutes * 60))
        scheduler.recordSnooze(alarmID: id, until: until)
        if minutes > 0 { await share(answerTo: id, snoozedUntil: until) }
        await reconcile()
    }

    #if DEBUG
    /// Test-harness reset (docs/TESTING.md): driven by the -MAUITestReset
    /// launch argument. Clears app-local settings, App Group state
    /// (ownership/overrides/dismissals), the shared snapshot file, and
    /// cancels leftover alarms so every UI test run starts from a known
    /// clean state. System-level permissions are untouched. DEBUG-only.
    static func resetTestStateIfNeeded() {
        guard CommandLine.arguments.contains("-MAUITestReset") else { return }
        let defaults = UserDefaults.standard
        for key in SettingsStore.allKeys {
            defaults.removeObject(forKey: key)
        }
        // Most tests start past the first-run flow.
        SettingsStore().onboardingCompleted = !CommandLine.arguments.contains("-MAShowOnboarding")
        if SettingsStore().onboardingCompleted { SettingsStore().sendsProblemReports = false }
        if let group = UserDefaults(suiteName: MeetingAlarmShared.appGroupID) {
            for key in ["poc.ownershipRecords.v1", "overrides.v1", "dismissals.v1", "snoozes.v1"] {
                group.removeObject(forKey: key)
            }
        }
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: MeetingAlarmShared.appGroupID
        ) {
            try? FileManager.default.removeItem(
                at: container.appendingPathComponent("sync-snapshot.json")
            )
        }
        if let alarms = try? AlarmService.registeredAlarms() {
            for alarm in alarms {
                try? AlarmService.cancel(alarmID: alarm.id.uuidString)
            }
        }
        #if targetEnvironment(simulator)
        // Loads the fictional meetings before the first screen, so UI tests
        // need not scroll to the Settings button that does the same.
        if CommandLine.arguments.contains("-MASeedDemoData"), CalendarService.authorizationStatus == .fullAccess {
            do {
                try DemoDataSeeder.seed()
            } catch {
                AlarmLog.app.error("test reset: demo seed failed")
            }
        }
        #endif
        AlarmLog.app.info("test reset: app state cleared")
    }
    #endif
}

/// Asks iOS not to suspend the app before some work is done.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
