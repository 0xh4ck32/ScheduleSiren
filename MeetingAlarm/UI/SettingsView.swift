import MeetingAlarmCore
import SwiftUI

/// Settings (PRD §5): timing, filters, privacy, permissions. Changes
/// apply on the next reconciliation (triggered immediately after each
/// write so the user sees the effect).
struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var keywords: [String] = []
    @State private var newKeyword: String = ""
    @State private var isWide = false
    @State private var paused = false
    @State private var showingPauseConfirmation = false
    @State private var isPickingPauseEnd = false
    @State private var showingSyncHealth = false
    @State private var calendarChoices: [CalendarService.CalendarChoice] = []
    @State private var selectedCalendarIDs: Set<String> = []
    @State private var allCalendars = true

    var body: some View {
        NavigationStack {
            Form {
                coverageSection
                timingSection
                alarmSection
                meetingsSection
                privacySection
                permissionsSection
                testAlarmSection
                #if DEBUG && targetEnvironment(simulator)
                debugSection
                #endif
            }
            .headerProminence(.increased)
            .readableWidth()
            .onGeometryChange(for: Bool.self) { $0.size.width > ReadableWidth.limit + 40 } action: { isWide = $0 }
            .navigationTitle("Settings")
            // Above the centred rows, not alone in the far corner.
            .navigationBarTitleDisplayMode(isWide ? .inline : .automatic)
            .onAppear { paused = coordinator.isPaused }
            // Also when the Watch changed them.
            .onReceive(coordinator.$outcome) { _ in loadFromSettings() }
            .sheet(isPresented: $showingSyncHealth) {
                SyncHealthView(coordinator: coordinator)
            }
        }
    }

    private func loadFromSettings() {
        let settings = coordinator.settings
        keywords = settings.excludedKeywords
        calendarChoices = CalendarService.calendarChoices()
        allCalendars = settings.selectedCalendarIDs == nil
        selectedCalendarIDs = Set(settings.selectedCalendarIDs ?? [])
    }

    // MARK: - Alarm coverage and pause (§6.3.6; coverage moved from Today —
    // owner decision 2026-12-18)

    private var coverageSection: some View {
        Section {
            Button {
                showingSyncHealth = true
            } label: {
                // Beside the largest text, the badge would leave no room.
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Image(systemName: coverage.symbol)
                        .font(.system(size: 20)) // fixed: sits in a fixed badge
                        .foregroundStyle(coverage.isGood ? Theme.amber : Color.white)
                        .frame(width: 44, height: 44)
                        .background(coverage.isGood ? Theme.armedField : Theme.warningField, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(coverage.title)
                            .font(.headline)
                            .foregroundStyle(Color.primary)
                        Text(coverage.detail)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    if !typeSize.isAccessibilitySize {
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color(.tertiaryLabel))
                    }
                }
            }
            .accessibilityLabel("View alarm status")
            .accessibilityValue("\(coverage.title). \(coverage.detail)")
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Ring alarms on this \(deviceName)", isOn: coordinator.setting(\.ringsOnThisDevice))
                    .tint(Theme.switchOn)
                Text(deviceName == "iPhone"
                    ? "Your Apple Watch rings with this iPhone, so turning this off silences both. Your other devices keep ringing."
                    : "Turn this off to leave alarms to your other devices.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            // Writes happen in the setter, not in onChange, so loading the
            // saved value never looks like the user flipping the switch.
            Toggle("Pause all alarms", isOn: Binding(
                get: { paused },
                set: { newValue in
                    paused = newValue
                    if newValue {
                        showingPauseConfirmation = true
                    } else {
                        Task { await coordinator.setPaused(false) }
                    }
                }
            ))
            .tint(Theme.switchOn)
            .disabled(!coordinator.settings.ringsOnThisDevice)
            .onChange(of: coordinator.isPaused) { _, isPaused in paused = isPaused }
            .confirmationDialog(
                "Pause all alarms?",
                isPresented: $showingPauseConfirmation,
                titleVisibility: .visible
            ) {
                PauseChoices {
                    let end = $0
                    Task { await coordinator.setPaused(true, until: end) }
                } pickDate: {
                    paused = false
                    isPickingPauseEnd = true
                }
                Button("Cancel", role: .cancel) { paused = false }
            } message: {
                Text("Pausing cancels every scheduled alarm. Your agenda stays visible. Resume any time — your alarms are set again automatically.")
            }
            .sheet(isPresented: $isPickingPauseEnd) {
                PauseUntilDateView { end in Task { await coordinator.setPaused(true, until: end) } }
            }
            if let sharing = coordinator.sharing {
                SharePausesToggle(sharing: sharing, needsAccount: sharing.needsAccount, isOn: coordinator.settings.sharesPauses) { Task { await sharing.sync() } }
            }
        } header: {
            Text("Alarm coverage")
        } footer: {
            // Not `paused`, which is already on while the choices are open.
            if coordinator.settings.ringsOnThisDevice, coordinator.isPaused {
                Text("\(PauseText.title(until: coordinator.pausedUntil)). \(PauseText.detail(until: coordinator.pausedUntil))")
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private var coverage: CoverageSummary {
        CoverageSummary(outcome: coordinator.outcome, isOff: !coordinator.settings.ringsOnThisDevice)
    }

    // MARK: - Which meetings ring (PRD §5, FR-04)

    private var meetingsSection: some View {
        Section {
            NavigationLink {
                calendarsPage
            } label: {
                LabeledContent("Calendars", value: allCalendars ? "All" : "\(selectedCount) of \(calendarChoices.count)")
            }
            NavigationLink {
                keywordsPage
            } label: {
                LabeledContent("Excluded keywords", value: keywords.isEmpty ? "None" : "\(keywords.count)")
            }
            NavigationLink {
                WorkingHoursPage(hours: coordinator.setting(\.workingHours)).readableWidth()
            } label: {
                LabeledContent("Alarm hours", value: WorkingHoursPage.summary(coordinator.settings.workingHours))
            }
            Toggle("Only meetings with other people", isOn: coordinator.setting(\.requiresOtherAttendees))
                .tint(Theme.switchOn)
            Toggle("Include tentative and unanswered", isOn: coordinator.setting(\.includesTentativeAndUnanswered))
                .tint(Theme.switchOn)
            Toggle("Include events marked Free", isOn: coordinator.setting(\.includesFreeEvents))
                .tint(Theme.switchOn)
        } header: {
            Text("Which meetings ring")
        } footer: {
            Text(FilterText.events)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var calendarsPage: some View {
        Form {
            Section {
                // Setter, not onChange: loading a saved selection must not
                // count as "switched off all calendars", which re-checks
                // every calendar and overwrites the user's choice.
                Toggle("Alarm for all calendars", isOn: Binding(
                    get: { allCalendars },
                    set: { on in
                        allCalendars = on
                        if on {
                            coordinator.settings.selectedCalendarIDs = nil
                        } else {
                            // Enter selection mode: start from everything checked.
                            selectedCalendarIDs = Set(calendarChoices.map(\.id))
                            coordinator.settings.selectedCalendarIDs = Array(selectedCalendarIDs)
                        }
                        Task { await coordinator.reconcile() }
                    }
                ))
                .tint(Theme.switchOn)
            } footer: {
                // Up here, not after the last calendar, so it stays in view
                // beside the switch that fixes it.
                if !allCalendars, selectedCount == 0 {
                    Text(FilterText.noCalendars)
                        .foregroundStyle(Theme.warning)
                } else if allCalendars {
                    Text("Turn this off to choose which calendars ring.")
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            if !allCalendars {
                ForEach(CalendarService.CalendarAccount.group(calendarChoices)) { account in
                    Section(account.name) {
                        ForEach(account.calendars) { choice in
                            calendarRow(choice)
                        }
                    }
                }
            }
        }
        .headerProminence(.increased)
        .readableWidth()
        .navigationTitle("Calendars")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func calendarRow(_ choice: CalendarService.CalendarChoice) -> some View {
        Toggle(isOn: Binding(
            get: { selectedCalendarIDs.contains(choice.id) },
            set: { isOn in
                selectedCalendarIDs = Set(ChosenCalendars.turning(
                    choice.id, on: isOn, chosen: Array(selectedCalendarIDs), available: calendarChoices.map(\.id)))
                coordinator.settings.selectedCalendarIDs = Array(selectedCalendarIDs)
                Task { await coordinator.reconcile() }
            }
        )) {
            CalendarChoiceLabel(choice: choice)
        }
        .tint(Theme.switchOn)
        .accessibilityLabel("\(choice.displayTitle), \(choice.detail)")
    }

    /// Saved identifiers can outlive their calendar; count only real ones.
    private var selectedCount: Int {
        calendarChoices.filter { selectedCalendarIDs.contains($0.id) }.count
    }

    private var keywordsPage: some View {
        Form {
            Section {
                ForEach(keywords, id: \.self) { keyword in
                    HStack {
                        Text(keyword)
                        Spacer()
                        Button {
                            keywords.removeAll { $0 == keyword }
                            coordinator.settings.excludedKeywords = keywords
                            Task { await coordinator.reconcile() }
                        } label: {
                            Label("Remove \(keyword)", systemImage: "trash")
                                .labelStyle(.iconOnly)
                        }
                    }
                }
                HStack {
                    TextField("Add a keyword", text: $newKeyword)
                        .submitLabel(.done)
                        .onSubmit(addKeyword)
                    Button("Add", action: addKeyword)
                        .disabled(newKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text(FilterText.keywords)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .readableWidth()
        .navigationTitle("Excluded keywords")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Timing (FR-03, FR-19)

    private var timingSection: some View {
        Section {
            LeadTimePicker(title: "Alarm time", minutes: Binding(
                get: { coordinator.settings.leadMinutes },
                set: { coordinator.setting(\.leadMinutes).wrappedValue = $0 ?? 0 }))
            LeadTimePicker(title: "Second alarm", noneLabel: "Off", minutes: coordinator.extraLead(0))
            if !coordinator.settings.extraLeadMinutes.isEmpty {
                LeadTimePicker(title: "Third alarm", noneLabel: "Off", minutes: coordinator.extraLead(1))
            }
            Toggle("Use each event's own alert times", isOn: coordinator.setting(\.usesEventAlerts))
                .tint(Theme.switchOn)
            NavigationLink {
                CalendarLeadPage(coordinator: coordinator, choices: calendarChoices).readableWidth()
            } label: {
                LabeledContent("Times by calendar", value: customCalendarCount == 0 ? "None" : "\(customCalendarCount)")
            }
        } header: {
            Text("Timing")
        } footer: {
            Text("If every alarm time for a meeting has passed, it rings at the start instead. Meetings without alert times of their own use the times above.")
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var customCalendarCount: Int {
        calendarChoices.filter { coordinator.settings.calendarLeadMinutes[$0.id] != nil }.count
    }

    // MARK: - Snooze, sound and join (FR-07, FR-18, FR-19)

    private var alarmSection: some View {
        Section {
            NavigationLink {
                SoundSettingsPage(coordinator: coordinator).readableWidth()
            } label: {
                LabeledContent("Sound", value: coordinator.settings.sound.name)
            }
            Picker("Snooze", selection: coordinator.setting(\.snoozeMinutes)) {
                ForEach(SettingsStore.snoozeChoices, id: \.self) { minutes in
                    Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                }
            }
            Picker("Button for video meetings", selection: coordinator.setting(\.prefersJoinButton)) {
                Text("Snooze").tag(false)
                Text("Join").tag(true)
            }
        } header: {
            Text("When an alarm rings")
        } footer: {
            Text("An alarm has room for one button beside Stop. Join opens the meeting's Zoom, Google Meet, Teams or Webex link. You can always join from the app.")
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private func addKeyword() {
        coordinator.settings.addKeyword(newKeyword)
        keywords = coordinator.settings.excludedKeywords
        newKeyword = ""
        Task { await coordinator.reconcile() }
    }

    // MARK: - Privacy (FR-17, PR-04)

    @ViewBuilder private var privacySection: some View {
        Section {
            Toggle("Show meeting titles in alarms and widgets", isOn: coordinator.setting(\.snapshotShowsTitles))
                .tint(Theme.switchOn)
        } header: {
            Text("Privacy")
        } footer: {
            Text("When off, alarms and widgets say “Meeting” instead. Inside the app, your agenda is always visible.")
                .foregroundStyle(Theme.secondaryText)
        }
        Section {
            Toggle("Send problem reports", isOn: Binding(
                get: { coordinator.settings.sendsProblemReports },
                set: {
                    coordinator.objectWillChange.send()
                    ProblemReporter.choose($0, in: coordinator.settings)
                }))
                .tint(Theme.switchOn)
            Link("Privacy policy", destination: privacyPolicyURL)
        } footer: {
            Text(problemReportsNote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    // MARK: - Permissions (PRD §3.1)

    private var permissionsSection: some View {
        Section("Permissions") {
            HStack {
                Label("Calendars (read-only)", systemImage: "calendar")
                Spacer()
                if coordinator.calendarAccessGranted {
                    Text("Allowed").foregroundStyle(Theme.verified)
                } else if coordinator.calendarAccessDenied {
                    openSettingsButton
                } else {
                    Button("Allow") {
                        Task { await coordinator.grantCalendarAccess() }
                    }
                }
            }
            HStack {
                Label("Alarms", systemImage: "alarm")
                Spacer()
                if coordinator.alarmAuthorized {
                    Text("Allowed").foregroundStyle(Theme.verified)
                } else if coordinator.alarmsDenied {
                    openSettingsButton
                } else {
                    Button("Allow") {
                        Task { await coordinator.grantAlarmAccess() }
                    }
                }
            }
            HStack {
                Label("Notifications about problems", systemImage: "bell.badge")
                Spacer()
                switch coordinator.warningPermission {
                case .notDetermined:
                    Button("Allow") { Task { await coordinator.allowWarnings() } }
                case .denied:
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                default:
                    Text("Allowed").foregroundStyle(Theme.verified)
                }
            }
            if !coordinator.calendarAccessGranted {
                Text("Reading your events requires calendar access. The app only reads — it never modifies your calendar.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    /// iOS doesn't ask again after a refusal.
    private var openSettingsButton: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
    }

    // MARK: - Test alarm (PRD §3.1.7)

    private var testAlarmSection: some View {
        Section {
            if let fireDate = coordinator.testAlarmFireDate {
                LabeledContent("Test alarm", value: "Rings at \(fireDate.formatted(.dateTime.hour().minute().second()))")
                Button("Cancel test alarm", role: .destructive) {
                    coordinator.cancelTestAlarm()
                }
            } else {
                Button("Try a test alarm") {
                    Task { await coordinator.scheduleTestAlarm() }
                }
                if let issue = coordinator.testAlarmIssue { Text(issue).foregroundStyle(Theme.warning) }
            }
        } header: {
            Text("Test alarm")
        } footer: {
            Text("Rings in 2 minutes with your sound and volume. Lock your \(deviceName) to see it full screen.")
                .foregroundStyle(Theme.secondaryText)
        }
    }

    // MARK: - Debug (simulator builds only)

    #if DEBUG && targetEnvironment(simulator)
    private var debugSection: some View {
        Section("Debug (simulator builds)") {
            Button("Load fictional demo meetings") {
                Task {
                    do {
                        _ = try DemoDataSeeder.seed()
                        await coordinator.reconcile()
                    } catch {
                        coordinator.reportIssue("Demo seed failed: \(error.localizedDescription)")
                    }
                }
            }
            Text("Seeds fictional events into the simulator calendar for UI testing (docs/TESTING.md). Release builds contain no calendar write path.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }
    #endif
}

extension View {
    /// Keeps a form's rows short enough to read across a wide iPad: the
    /// switch stays near its name.
    func readableWidth() -> some View { modifier(ReadableWidth()) }
}

private struct ReadableWidth: ViewModifier {
    static let limit: CGFloat = 700
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // nil keeps the system's own margins.
            .contentMargins(.horizontal, width > Self.limit + 40 ? (width - Self.limit) / 2 : nil, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// One-line summary of the last reconciliation for the Settings status row.
struct CoverageSummary: Equatable {
    let title: String
    let detail: String
    let isGood: Bool

    var symbol: String { isGood ? "bell.fill" : "exclamationmark.triangle.fill" }

    /// - Parameter isOff: the user turned alarms off on this device.
    init(outcome: ReconciliationOutcome?, isOff: Bool = false) {
        guard let outcome else {
            (title, detail, isGood) = ("Not checked yet", "Refresh to check your alarms", false)
            return
        }
        let count = outcome.verifiedAlarmCount
        let verified = count == 1 ? "1 alarm set" : "\(count) alarms set"
        let gaps = outcome.unscheduledCount
        switch outcome.health {
        case .paused: (title, isGood) = (isOff ? "Alarms are off on this \(deviceName)" : PauseText.title(until: nil), false)
        case .needsAttention: (title, isGood) = ("Needs attention", false)
        case .stale: (title, isGood) = ("May be out of date", false)
        case .healthy: (title, isGood) = (verified, true)
        }
        var parts: [String] = []
        if gaps > 0 {
            parts.append(gaps == 1 ? "1 alarm not set" : "\(gaps) alarms not set")
        } else if outcome.health == .healthy, let end = outcome.coverageEnd {
            parts.append("Through \(end.formatted(.dateTime.month().day()))")
        }
        if let checked = outcome.lastReconciliationAt {
            parts.append("checked at \(checked.formatted(.dateTime.hour().minute()))")
        }
        detail = parts.isEmpty ? "Open for details" : parts.joined(separator: " · ")
    }
}
