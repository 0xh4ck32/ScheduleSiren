import MeetingAlarmCore
import SwiftUI

/// Settings (PRD §5): timing, filters, privacy, permissions. Changes
/// apply on the next reconciliation (triggered immediately after each
/// write so the user sees the effect).
struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator

    @State private var keywords: [String] = []
    @State private var newKeyword: String = ""
    @State private var includesTentative = true
    @State private var showsTitles = true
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
            .navigationTitle("Settings")
            .onAppear(perform: loadFromSettings)
            .sheet(isPresented: $showingSyncHealth) {
                SyncHealthView(coordinator: coordinator)
            }
        }
    }

    private func loadFromSettings() {
        let settings = coordinator.settings
        keywords = settings.excludedKeywords
        includesTentative = settings.includesTentativeAndUnanswered
        showsTitles = settings.snapshotShowsTitles
        paused = coordinator.isPaused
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
                HStack(spacing: 12) {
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
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.tertiaryLabel))
                }
            }
            .accessibilityLabel("View alarm status")
            .accessibilityValue("\(coverage.title). \(coverage.detail)")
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
            .onChange(of: coordinator.isPaused) { _, isPaused in paused = isPaused }
            .confirmationDialog(
                "Pause all alarms?",
                isPresented: $showingPauseConfirmation,
                titleVisibility: .visible
            ) {
                Button("Pause for 1 hour") {
                    Task { await coordinator.setPaused(true, until: Date().addingTimeInterval(3600)) }
                }
                Button("Pause for the rest of today") {
                    let tomorrow = Calendar.current.dateInterval(of: .day, for: Date())?.end
                    Task { await coordinator.setPaused(true, until: tomorrow) }
                }
                Button("Pause until a date…") {
                    paused = false
                    isPickingPauseEnd = true
                }
                Button("Pause until I resume", role: .destructive) {
                    Task { await coordinator.setPaused(true) }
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
            if let until = coordinator.pausedUntil {
                Text("Alarms are paused until \(PauseEnd.text(until)). Later alarms stay set.")
                    .foregroundStyle(Theme.warning)
            } else if paused {
                Text("Alarms are paused. Resume from here or the Today screen.")
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private var coverage: CoverageSummary { CoverageSummary(outcome: coordinator.outcome) }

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
                WorkingHoursPage(hours: coordinator.setting(\.workingHours))
            } label: {
                LabeledContent("Alarm hours", value: WorkingHoursPage.summary(coordinator.settings.workingHours))
            }
            Toggle("Only meetings with other people", isOn: coordinator.setting(\.requiresOtherAttendees))
                .tint(Theme.switchOn)
            Toggle("Include tentative and unanswered", isOn: $includesTentative)
                .tint(Theme.switchOn)
                .onChange(of: includesTentative) { _, newValue in
                    guard newValue != coordinator.settings.includesTentativeAndUnanswered else { return }
                    coordinator.settings.includesTentativeAndUnanswered = newValue
                    Task { await coordinator.reconcile() }
                }
            Toggle("Include events marked Free", isOn: coordinator.setting(\.includesFreeEvents))
                .tint(Theme.switchOn)
        } header: {
            Text("Which meetings ring")
        } footer: {
            Text("All-day, canceled and declined events never ring. Tentative and unanswered are invitations you answered Maybe or haven't answered. Free is how an event shows your time in your calendar.")
        }
    }

    private var calendarsPage: some View {
        Form {
            Section {
                // Setter, not onChange: loading a saved selection must not
                // count as "switched off all calendars", which re-checks
                // every calendar and overwrites the user's choice.
                Toggle("Alarm on all calendars", isOn: Binding(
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
                    Text("No calendars selected — no alarms will be scheduled.")
                        .foregroundStyle(Theme.warning)
                } else if allCalendars {
                    Text("Turn this off to choose which calendars ring.")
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
        .navigationTitle("Calendars")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func calendarRow(_ choice: CalendarService.CalendarChoice) -> some View {
        Toggle(isOn: Binding(
            get: { selectedCalendarIDs.contains(choice.id) },
            set: { isOn in
                if isOn { selectedCalendarIDs.insert(choice.id) }
                else { selectedCalendarIDs.remove(choice.id) }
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
                        .accessibilityLabel("Remove exclusion keyword \(keyword)")
                    }
                }
                HStack {
                    TextField("Add exclusion keyword", text: $newKeyword)
                        .submitLabel(.done)
                        .onSubmit(addKeyword)
                    Button("Add", action: addKeyword)
                        .disabled(newKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("A keyword silences any meeting whose title contains it.")
            }
        }
        .navigationTitle("Excluded keywords")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Timing (FR-03, FR-19)

    private var timingSection: some View {
        Section {
            LeadTimePicker(title: "Advance notice", minutes: Binding(
                get: { coordinator.settings.leadMinutes },
                set: { coordinator.setting(\.leadMinutes).wrappedValue = $0 ?? 0 }))
            LeadTimePicker(title: "Second alarm", noneLabel: "Off", minutes: extraLead(0))
            if !coordinator.settings.extraLeadMinutes.isEmpty {
                LeadTimePicker(title: "Third alarm", noneLabel: "Off", minutes: extraLead(1))
            }
            Toggle("Use each event's own alert times", isOn: coordinator.setting(\.usesEventAlerts))
                .tint(Theme.switchOn)
            NavigationLink {
                CalendarLeadPage(coordinator: coordinator, choices: calendarChoices)
            } label: {
                LabeledContent("Times by calendar", value: customCalendarCount == 0 ? "None" : "\(customCalendarCount)")
            }
        } header: {
            Text("Timing")
        } footer: {
            Text("If every alarm time for a meeting has passed, it rings at the start instead. Meetings without alert times of their own use the times above.")
        }
    }

    private var customCalendarCount: Int {
        calendarChoices.filter { coordinator.settings.calendarLeadMinutes[$0.id] != nil }.count
    }

    private func extraLead(_ index: Int) -> Binding<Int?> {
        Binding(
            get: {
                let extra = coordinator.settings.extraLeadMinutes
                return extra.indices.contains(index) ? extra[index] : nil
            },
            set: { newValue in
                var extra = coordinator.settings.extraLeadMinutes
                if extra.indices.contains(index) { extra.remove(at: index) }
                if let newValue { extra.insert(newValue, at: min(index, extra.count)) }
                coordinator.setting(\.extraLeadMinutes).wrappedValue = extra
            })
    }

    // MARK: - Snooze, sound and join (FR-07, FR-18, FR-19)

    private var alarmSection: some View {
        Section {
            NavigationLink {
                SoundSettingsPage(coordinator: coordinator)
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
        }
    }

    private func addKeyword() {
        let trimmed = newKeyword.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !keywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            newKeyword = ""
            return
        }
        keywords.append(trimmed)
        newKeyword = ""
        coordinator.settings.excludedKeywords = keywords
        Task { await coordinator.reconcile() }
    }

    // MARK: - Privacy (FR-17, PR-04)

    @ViewBuilder private var privacySection: some View {
        Section {
            Toggle("Show meeting titles in widgets", isOn: $showsTitles)
                .tint(Theme.switchOn)
                .onChange(of: showsTitles) { _, newValue in
                    coordinator.settings.snapshotShowsTitles = newValue
                    Task { await coordinator.reconcile() }
                }
        } header: {
            Text("Privacy")
        } footer: {
            Text("When off, widgets and snoozed alarms on the Lock Screen never show meeting titles. Inside the app, your agenda is always visible.")
        }
        Section {
            Toggle("Send problem reports", isOn: Binding(
                get: { coordinator.settings.sendsProblemReports },
                set: {
                    coordinator.objectWillChange.send()
                    coordinator.settings.sendsProblemReports = $0
                    ProblemReporter.update(isOn: $0)
                }))
                .tint(Theme.switchOn)
            Link("Privacy policy", destination: privacyPolicyURL)
        } footer: {
            Text(problemReportsNote)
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
                } else {
                    Button("Grant") {
                        Task { await coordinator.grantCalendarAccess() }
                    }
                }
            }
            HStack {
                Label("Alarms", systemImage: "alarm")
                Spacer()
                if coordinator.alarmAuthorized {
                    Text("Allowed").foregroundStyle(Theme.verified)
                } else {
                    Button("Grant") {
                        Task { await coordinator.grantAlarmAccess() }
                    }
                }
            }
            HStack {
                Label("Notifications about problems", systemImage: "bell.badge")
                Spacer()
                switch coordinator.warningPermission {
                case .notDetermined:
                    Button("Grant") { Task { await coordinator.allowWarnings() } }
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
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Test alarm (PRD §3.1.7)

    private var testAlarmSection: some View {
        Section {
            if let fireDate = coordinator.testAlarmFireDate {
                LabeledContent(
                    "Status",
                    value: "Armed — fires " + fireDate.formatted(.dateTime.hour().minute().second())
                )
                Button("Cancel test alarm", role: .destructive) {
                    coordinator.cancelTestAlarm()
                }
            } else {
                Button("Arm test alarm (fires in 2 minutes)") {
                    Task { await coordinator.scheduleTestAlarm() }
                }
            }
        } header: {
            Text("Test alarm")
        } footer: {
            Text("Sets a real alarm without waiting for a meeting — so you can check the sound and timing.")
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
                .foregroundStyle(.secondary)
        }
    }
    #endif
}

/// One-line summary of the last reconciliation for the Settings status row.
struct CoverageSummary: Equatable {
    let title: String
    let detail: String
    let isGood: Bool

    var symbol: String { isGood ? "bell.fill" : "exclamationmark.triangle.fill" }

    init(outcome: ReconciliationOutcome?) {
        guard let outcome else {
            (title, detail, isGood) = ("Not checked yet", "Refresh to check your alarms", false)
            return
        }
        let count = outcome.verifiedAlarmCount
        let verified = count == 1 ? "1 alarm set" : "\(count) alarms set"
        let gaps = outcome.unscheduledCount
        switch outcome.health {
        case .paused: (title, isGood) = ("Alarms paused", false)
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
