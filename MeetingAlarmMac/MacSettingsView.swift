import MeetingAlarmCore
import SwiftUI

enum SettingsPage { case general, alerts, meetings, status }

/// Settings (MR-06), and the state of alerts (MR-08).
struct MacSettingsView: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        TabView(selection: $coordinator.settingsPage) {
            Tab("General", systemImage: "gearshape", value: SettingsPage.general) { GeneralSettings(coordinator: coordinator) }
            Tab("Alerts", systemImage: "bell", value: SettingsPage.alerts) { AlertSettings(coordinator: coordinator) }
            Tab("Meetings", systemImage: "calendar", value: SettingsPage.meetings) { MeetingSettings(coordinator: coordinator) }
            Tab("Status", systemImage: "checkmark.circle", value: SettingsPage.status) { StatusSettings(coordinator: coordinator) }
        }
        .formStyle(.grouped)
        .tint(Theme.switchOn)
        .frame(width: 540, height: 560)
        .onAppear { coordinator.refreshAccess() }
    }
}

struct GeneralSettings: View {
    @ObservedObject var coordinator: MacCoordinator
    @State private var showsAcknowledgments = false

    var body: some View {
        Form {
            Section {
                Toggle("Show alerts on this Mac", isOn: coordinator.setting(\.alertsOnMac))
                Toggle("Open at login", isOn: Binding(get: { coordinator.opensAtLogin }, set: coordinator.setOpensAtLogin))
            } footer: {
                Footer("Your iPhone and Apple Watch ring for the same meetings. Turn alerts off here to leave them to your iPhone. This Mac only alerts while you're using it.")
            }
            if let problem = coordinator.problem {
                Text(problem).foregroundStyle(Theme.warning)
            }
            if let sharing = coordinator.sharing {
                Section { SharePausesToggle(sharing: sharing, needsAccount: sharing.needsAccount, isOn: coordinator.settings.sharesPauses, changed: { coordinator.startSharing() }) }
            }
            Section("Menu bar") {
                Picker("Show", selection: coordinator.setting(\.menuBarStyle)) {
                    Text("Meeting title and countdown").tag(MenuBarText.Style.title)
                    Text("Countdown only").tag(MenuBarText.Style.time)
                    Text("Icon only").tag(MenuBarText.Style.icon)
                }
            }
            Section {
                LabeledContent("Join next meeting") { ShortcutRecorder(coordinator: coordinator) }
                if coordinator.shortcutTaken {
                    Text("Another app uses this shortcut. Please choose a different one.").foregroundStyle(Theme.warning)
                }
            } header: {
                Text("Keyboard shortcut")
            } footer: {
                Footer("Works in every app. Opens the video call of the meeting nearest to now.")
            }
            Section {
                Toggle("Send problem reports", isOn: Binding(
                    get: { coordinator.settings.sendsProblemReports },
                    set: {
                        coordinator.objectWillChange.send()
                        ProblemReporter.choose($0, in: coordinator.settings)
                    }))
                Link("Privacy policy", destination: privacyPolicyURL)
                Button("\(Acknowledgments.title)…") { showsAcknowledgments = true }
                    .buttonStyle(.link)
            } footer: {
                Footer(ProblemReportText.summary)
            }
        }
        .sheet(isPresented: $showsAcknowledgments) {
            VStack(spacing: 0) {
                Text(Acknowledgments.title).font(.headline).padding(.top)
                AcknowledgmentsView()
                Divider()
                Button("Done") { showsAcknowledgments = false }
                    .keyboardShortcut(.defaultAction)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding()
            }
            .frame(width: 500, height: 480)
        }
    }
}

/// Click, then type the new shortcut.
struct ShortcutRecorder: View {
    @ObservedObject var coordinator: MacCoordinator
    @State private var monitor: Any?

    var body: some View {
        HStack {
            Button(monitor == nil ? coordinator.settings.joinShortcut?.text ?? "None" : "Type a shortcut…") {
                monitor == nil ? record() : stop()
            }
            if monitor == nil, coordinator.settings.joinShortcut != nil {
                Button { save(nil) } label: { Label("Remove shortcut", systemImage: "xmark.circle.fill").labelStyle(.iconOnly) }
                    .buttonStyle(.borderless)
            }
        }
        .onDisappear { if monitor != nil { stop() } }
    }

    private func record() {
        coordinator.suspendShortcut()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil } // Escape
            if let shortcut = KeyShortcut(event: event) { save(shortcut) } else { NSSound.beep() }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        coordinator.updateShortcut()
    }

    private func save(_ shortcut: KeyShortcut?) {
        coordinator.setting(\.joinShortcut).wrappedValue = shortcut
        stop()
    }
}

extension KeyShortcut {
    /// nil without Control, Option or Command: plain keys are for typing.
    init?(event: NSEvent) {
        self.init(keyCode: event.keyCode, flags: event.modifierFlags, characters: event.charactersIgnoringModifiers)
    }

    init?(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String?) {
        guard !flags.isDisjoint(with: [.control, .option, .command]),
              let key = characters?.uppercased(), let first = key.unicodeScalars.first,
              first.value > 32, !(0xF700...0xF8FF).contains(first.value) else { return nil }
        var modifiers: UInt32 = 0
        for (flag, value) in [(NSEvent.ModifierFlags.control, 0x1000), (.option, 0x0800), (.shift, 0x0200), (.command, 0x0100)]
        where flags.contains(flag) { modifiers |= UInt32(value) }
        self.init(keyCode: UInt32(keyCode), modifiers: modifiers, key: key)
    }
}

struct AlertSettings: View {
    @ObservedObject var coordinator: MacCoordinator
    @StateObject private var preview = SoundPreview()
    @State private var choices: [CalendarService.CalendarChoice] = []

    private var customCalendarCount: Int {
        choices.filter { coordinator.settings.calendarLeadMinutes[$0.id] != nil }.count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LeadTimePicker(title: "Alert time", minutes: Binding(
                        get: { coordinator.settings.leadMinutes },
                        set: { coordinator.setting(\.leadMinutes).wrappedValue = $0 ?? 0 }))
                    LeadTimePicker(title: "Second alert", noneLabel: "Off", minutes: coordinator.extraLead(0))
                    if !coordinator.settings.extraLeadMinutes.isEmpty {
                        LeadTimePicker(title: "Third alert", noneLabel: "Off", minutes: coordinator.extraLead(1))
                    }
                    Toggle("Use each event's own alert times", isOn: coordinator.setting(\.usesEventAlerts))
                    NavigationLink {
                        CalendarLeadPage(coordinator: coordinator, choices: choices)
                    } label: {
                        LabeledContent("Times by calendar", value: customCalendarCount == 0 ? "None" : "\(customCalendarCount)")
                    }
                } header: {
                    Text("Timing")
                } footer: {
                    Footer("If every alert time for a meeting has passed, the alert comes at the start instead. Meetings without alert times of their own use the times above.")
                }
                Section {
                    Picker("Sound", selection: Binding(
                        get: { coordinator.settings.sound },
                        set: { coordinator.setting(\.sound).wrappedValue = $0; preview.playAlert(coordinator.settings) })) {
                        ForEach(AlarmSound.choices) { Text($0.name).tag($0) }
                    }
                    MacVolumePicker(coordinator: coordinator, preview: preview)
                    Picker("Snooze", selection: coordinator.setting(\.snoozeMinutes)) {
                        ForEach(SettingsStore.snoozeChoices, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                    }
                    Picker("Cover", selection: coordinator.setting(\.alertDisplays)) {
                        Text("All displays").tag(AlertDisplays.all)
                        Text("The display I'm using").tag(AlertDisplays.current)
                    }
                } header: {
                    Text("When an alert shows")
                } footer: {
                    Footer("High is as loud as this Mac's own volume. Medium and Low are quieter, and a muted Mac stays silent. Your other devices keep their own setting.")
                }
                Section {
                    Toggle("Show meeting titles in alerts and widgets", isOn: coordinator.setting(\.snapshotShowsTitles))
                } footer: {
                    Footer("Turn this off if you often share your screen. Alerts, notifications and widgets then say “Meeting”.")
                }
            }
        }
        .onAppear { if coordinator.calendarAccess { choices = MacEnvironment.calendarChoices() } }
        .onDisappear { preview.stop() }
    }
}

/// How loud alerts are on this Mac.
struct MacVolumePicker: View {
    @ObservedObject var coordinator: MacCoordinator
    @ObservedObject var preview: SoundPreview

    var body: some View {
        Picker("Volume", selection: Binding(
            get: { coordinator.settings.volume },
            set: { coordinator.setting(\.volume).wrappedValue = $0; preview.playAlert(coordinator.settings) })) {
            ForEach(AlarmVolume.allCases) { Text($0.name).tag($0) }
        }
    }
}

extension SoundPreview {
    /// As an alert will sound on this Mac.
    func playAlert(_ settings: SettingsStore) {
        if !MacEnvironment.isMuted { play(settings.sound, volume: settings.volume) }
    }
}

struct MeetingSettings: View {
    @ObservedObject var coordinator: MacCoordinator
    @State var choices: [CalendarService.CalendarChoice] = []
    @State private var newKeyword = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Calendars") {
                    Toggle("Alert for all calendars", isOn: Binding(
                        get: { coordinator.settings.selectedCalendarIDs == nil },
                        set: { coordinator.setting(\.selectedCalendarIDs).wrappedValue = $0 ? nil : choices.map(\.id) }))
                    if let selected = coordinator.settings.selectedCalendarIDs, !choices.contains(where: { selected.contains($0.id) }) {
                        Text(FilterText.noCalendars).foregroundStyle(Theme.warning)
                    }
                }
                if coordinator.settings.selectedCalendarIDs != nil {
                    ForEach(CalendarService.CalendarAccount.group(choices)) { account in
                        Section(account.name) {
                            ForEach(account.calendars) { row($0) }
                        }
                    }
                }
                Section {
                    NavigationLink {
                        WorkingHoursPage(hours: coordinator.setting(\.workingHours))
                    } label: {
                        LabeledContent("Alert hours", value: WorkingHoursPage.summary(coordinator.settings.workingHours))
                    }
                    Toggle("Only meetings with other people", isOn: coordinator.setting(\.requiresOtherAttendees))
                    Toggle("Include tentative and unanswered", isOn: coordinator.setting(\.includesTentativeAndUnanswered))
                    Toggle("Include events marked Free", isOn: coordinator.setting(\.includesFreeEvents))
                    Toggle("Include declined invitations", isOn: coordinator.setting(\.includesDeclined))
                } header: {
                    Text("Which meetings alert")
                } footer: {
                    Footer(FilterText.events)
                }
                Section {
                    Toggle("Include all-day events", isOn: coordinator.setting(\.includesAllDay))
                    if coordinator.settings.includesAllDay { AllDayTimePicker(minute: coordinator.setting(\.allDayMinute)) }
                } footer: {
                    Footer(FilterText.allDay)
                }
                Section {
                    ForEach(coordinator.settings.excludedKeywords, id: \.self) { keyword in
                        HStack {
                            Text(keyword)
                            Spacer()
                            Button { coordinator.setting(\.excludedKeywords).wrappedValue.removeAll { $0 == keyword } } label: {
                                Label("Remove \(keyword)", systemImage: "trash").labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        TextField("Keyword", text: $newKeyword, prompt: Text("Add a keyword")).labelsHidden().onSubmit(addKeyword)
                        Button("Add", action: addKeyword).disabled(trimmedKeyword.isEmpty)
                    }
                } header: {
                    Text("Excluded keywords")
                } footer: {
                    Footer(FilterText.keywords)
                }
            }
        }
        .onAppear { if coordinator.calendarAccess { choices = MacEnvironment.calendarChoices() } }
    }

    private func row(_ choice: CalendarService.CalendarChoice) -> some View {
        Toggle(isOn: Binding(
            get: { coordinator.settings.selectedCalendarIDs?.contains(choice.id) ?? true },
            set: { isOn in
                coordinator.setting(\.selectedCalendarIDs).wrappedValue = ChosenCalendars.turning(
                    choice.id, on: isOn, chosen: coordinator.settings.selectedCalendarIDs ?? [], available: choices.map(\.id))
            })) {
            CalendarChoiceLabel(choice: choice)
        }
        .accessibilityLabel("\(choice.displayTitle), \(choice.detail)")
    }

    private var trimmedKeyword: String { newKeyword.trimmingCharacters(in: .whitespaces) }

    private func addKeyword() {
        let keyword = trimmedKeyword
        newKeyword = ""
        guard !keyword.isEmpty,
              !coordinator.settings.excludedKeywords.contains(where: { $0.caseInsensitiveCompare(keyword) == .orderedSame }) else { return }
        coordinator.setting(\.excludedKeywords).wrappedValue.append(keyword)
    }
}

struct StatusSettings: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        Form {
            Section("Alerts") {
                LabeledContent("Status", value: statusText(coordinator.outcome?.health, isOff: !coordinator.settings.alertsOnMac))
                LabeledContent("Alerts set for the next 7 days", value: "\(coordinator.outcome?.verifiedAlarmCount ?? 0)")
                LabeledContent("Alerts not set", value: "\(coordinator.outcome?.unscheduledCount ?? 0)")
                if let end = coordinator.outcome?.coverageEnd {
                    LabeledContent("Alerts set through", value: end, format: .dateTime.month().day())
                }
                LabeledContent("Stayed silent today", value: "\(coordinator.skippedToday)")
            }
            Section("Last completed") {
                LabeledContent("Calendars checked", value: Self.time(coordinator.outcome?.lastCalendarReadAt))
                LabeledContent("Alerts checked", value: Self.time(coordinator.outcome?.lastReconciliationAt))
                Button("Check now") { Task { await coordinator.check() } }.disabled(coordinator.isChecking)
            }
            if let failures = coordinator.outcome?.failures, !failures.isEmpty {
                Section("Problems") {
                    ForEach(failures, id: \.self) { Text($0).foregroundStyle(Theme.warning) }
                }
            }
            Section {
                LabeledContent("Calendars (read-only)") {
                    if coordinator.calendarAccess {
                        Text("Allowed").foregroundStyle(Theme.verified)
                    } else {
                        Button("Allow") { Task { await coordinator.requestCalendarAccess() } }
                    }
                }
                LabeledContent("Notifications about problems") {
                    switch coordinator.notificationPermission {
                    case .notDetermined: Button("Allow") { Task { await coordinator.requestNotifications() } }
                    case .denied: Button("Open System Settings") { coordinator.openNotificationSettings() }
                    default: Text("Allowed").foregroundStyle(Theme.verified)
                    }
                }
            } header: {
                Text("Permissions")
            } footer: {
                Footer("This Mac stays silent while it is locked, asleep or not used for 5 minutes. Your iPhone alarm rings as usual.")
            }
        }
    }

    private static func time(_ date: Date?) -> String { date?.formatted(.dateTime.hour().minute().second()) ?? "Not yet" }
}

private struct Footer: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
