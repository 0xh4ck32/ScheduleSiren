import MeetingAlarmCore
import SwiftUI

/// First-run setup (PRD §3.1): value and privacy, permissions in context,
/// calendars, timing, a preview, then scheduling on the user's say-so.
/// A denied permission never blocks the way into the app.
struct OnboardingView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.openURL) private var openURL

    private enum Step { case welcome, calendarAccess, calendars, alarms, timing, preview, finish }

    @State private var step = Step.welcome
    @State private var wasAsked = false
    @State private var isWorking = false
    @State private var choices: [CalendarService.CalendarChoice] = []
    @State private var selected: Set<String> = []
    @State private var lead: Int? = 0
    @State private var plan: [AgendaLine] = []
    @State private var planFailed = false
    @StateObject private var preview = SoundPreview()

    var body: some View {
        Group {
            switch step {
            case .welcome: welcome
            case .calendarAccess: calendarAccess
            case .calendars: calendars
            case .alarms: alarms
            case .timing: timing
            case .preview: planPreview
            case .finish: finish
            }
        }
        .environment(\.defaultMinListRowHeight, 44)
        .disabled(isWorking)
        .interactiveDismissDisabled()
        // Permission may have been changed in the Settings app.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            coordinator.refreshAuthorizationStates()
        }
    }

    // MARK: - Steps

    private var welcome: some View {
        page("Never miss a meeting") {
            Section {
                point("alarm.fill", "Real alarms", "Meetings ring like your morning alarm, even in Silent mode or a Focus.")
                point("arrow.triangle.2.circlepath", "Set for you", "Alarms follow your calendar when meetings move or are canceled.")
                point("lock.fill", "Private", "Only your devices can read your meetings. No account and no ads.")
            }
        } actions: {
            primary("Get started") { go(.calendarAccess) }
        }
    }

    private var calendarAccess: some View {
        page("Your calendar") {
            Section {
                point("calendar", "Read, never changed", "Schedule Siren reads your events to know when to ring. It never edits them.")
            }
            if wasAsked, !coordinator.calendarAccessGranted {
                denied("Without calendar access there are no meetings to ring for. You can allow it in the Settings app at any time.")
            }
        } actions: {
            if coordinator.calendarAccessGranted {
                primary("Continue") { loadCalendars(); go(.calendars) }
            } else if wasAsked {
                primary("Open Settings", openSettings)
                secondary("Continue without calendar") { go(.alarms) }
            } else {
                primary("Allow calendar access") {
                    run {
                        await coordinator.grantCalendarAccess()
                        wasAsked = true
                        if coordinator.calendarAccessGranted { loadCalendars(); go(.calendars) }
                    }
                }
                secondary("Not now") { go(.alarms) }
            }
        }
    }

    private var calendars: some View {
        page("Which calendars ring?") {
            ForEach(CalendarService.CalendarAccount.group(choices)) { account in
                Section(account.name) {
                    ForEach(account.calendars) { calendar in
                        Toggle(isOn: Binding(
                            get: { selected.contains(calendar.id) },
                            set: { if $0 { selected.insert(calendar.id) } else { selected.remove(calendar.id) } }
                        )) {
                            CalendarChoiceLabel(choice: calendar)
                        }
                        .tint(Theme.switchOn)
                        .accessibilityLabel("\(calendar.displayTitle), \(calendar.detail)")
                    }
                }
            }
            Section("Missing a calendar?") {
                Text("Add your Google or Outlook account in the Settings app under Apps → Calendar → Calendar Accounts. Its meetings then appear here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } actions: {
            if choices.isEmpty {
                primary("Continue") { go(.alarms) }
            } else {
                primary("Continue") {
                    coordinator.settings.selectedCalendarIDs = Array(selected)
                    go(.alarms)
                }
                .disabled(selected.isEmpty)
                secondary("Use all calendars") {
                    coordinator.settings.selectedCalendarIDs = nil
                    go(.alarms)
                }
            }
        }
    }

    private var alarms: some View {
        page("Real alarms") {
            Section {
                point("bell.and.waves.left.and.right.fill", "Hard to miss", "iOS asks once whether Schedule Siren may set alarms. They ring through Silent mode and Focus.")
            }
            if wasAsked, !coordinator.alarmAuthorized {
                denied("Without this, no meeting will ring. You can allow alarms in the Settings app at any time.")
            }
        } actions: {
            if coordinator.alarmAuthorized {
                primary("Continue") { go(.timing) }
            } else if wasAsked {
                primary("Open Settings", openSettings)
                secondary("Continue without alarms") { go(.timing) }
            } else {
                primary("Allow alarms") {
                    run {
                        await coordinator.grantAlarmAccess()
                        wasAsked = true
                        if coordinator.alarmAuthorized { go(.timing) }
                    }
                }
                secondary("Not now") { go(.timing) }
            }
        }
    }

    private var timing: some View {
        let sound = coordinator.setting(\.sound), volume = coordinator.setting(\.volume)
        return page("How should it ring?") {
            Section {
                LeadTimePicker(title: "Alarm time", minutes: $lead)
            } footer: {
                Text("You can add more alarms, or choose a different time for a single meeting, later.")
            }
            Section {
                Picker("Sound", selection: Binding(
                    get: { sound.wrappedValue },
                    set: { sound.wrappedValue = $0; preview.play($0, volume: volume.wrappedValue) })) {
                    ForEach(AlarmSound.choices) { Text($0.name).tag($0) }
                }
                VolumePicker(sound: sound.wrappedValue, volume: volume) {
                    preview.play(sound.wrappedValue, volume: volume.wrappedValue)
                }
            } footer: {
                Text(VolumePicker.note(for: sound.wrappedValue))
            }
        } actions: {
            primary("Continue") {
                preview.stop()
                coordinator.settings.leadMinutes = lead ?? 0
                guard coordinator.calendarAccessGranted else { go(.finish); return }
                run {
                    do {
                        plan = try await coordinator.previewPlan()
                        planFailed = false
                    } catch {
                        planFailed = true
                    }
                    go(.preview)
                }
            }
        }
    }

    private var planPreview: some View {
        let ringing = plan.filter { $0.plannedAlarmDate != nil }
        let silent = plan.filter { if case .excluded = $0.decision { true } else { false } }
        return page("Your next 7 days") {
            if planFailed {
                Section { Text("We couldn't read your calendar. You can finish setup and refresh later.") }
            } else if plan.isEmpty {
                Section { Text("No meetings in the next 7 days. New ones are added as they appear.") }
            }
            if !ringing.isEmpty {
                Section(coordinator.alarmAuthorized ? "Will ring" : "Would ring once alarms are allowed") {
                    ForEach(ringing) { line in
                        previewRow(line, detail: "Alarm at \((line.plannedAlarmDate ?? line.startDate).formatted(.dateTime.hour().minute()))")
                    }
                }
            }
            if !silent.isEmpty {
                Section("Won't ring") {
                    ForEach(silent) { line in
                        if case .excluded(let reason) = line.decision {
                            previewRow(line, detail: reason.displayText)
                        }
                    }
                }
            }
        } actions: {
            primary(coordinator.alarmAuthorized ? "Turn on alarms" : "Continue") { go(.finish) }
            secondary("Change the alarm time") { go(.timing) }
        }
    }

    private var finish: some View {
        page(isReady ? "You're all set" : "Setup isn't finished") {
            if isReady {
                Section {
                    point("checkmark.circle.fill", "Alarms will be set when you tap Done", "The Today screen shows which ones are set.")
                    point("square.grid.2x2.fill", "Add a widget", "Touch and hold your Home or Lock Screen, tap Edit, and look for Schedule Siren.")
                }
            } else {
                denied("Meetings won't ring until you allow what's missing. The Today screen will remind you.")
            }
            if coordinator.alarmAuthorized {
                Section {
                    if let date = coordinator.testAlarmFireDate {
                        LabeledContent("Test alarm", value: "Rings at \(date.formatted(.dateTime.hour().minute().second()))")
                        Button("Cancel test alarm", role: .destructive) { coordinator.cancelTestAlarm() }
                    } else {
                        Button("Try a test alarm") { run { await coordinator.scheduleTestAlarm() } }
                    }
                } footer: {
                    Text("Rings in 2 minutes. Lock your \(deviceName) to see it full screen.")
                }
            }
        } actions: {
            primary("Done") { run { await coordinator.finishOnboarding() } }
        }
    }

    private var isReady: Bool { coordinator.calendarAccessGranted && coordinator.alarmAuthorized }

    // MARK: - Building blocks

    private func page(
        _ title: String, @ViewBuilder content: () -> some View, @ViewBuilder actions: () -> some View
    ) -> some View {
        List {
            Section {
                header(title)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            content()
        }
        .headerProminence(.increased)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) { actions() }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
    }

    private func header(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "bell.fill")
                .font(.system(size: 32)) // fixed: sits in a fixed badge
                .foregroundStyle(Theme.amber)
                .frame(width: 72, height: 72)
                .background(Theme.armedField, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
        }
        // Inset from the row's rounded corners, which would clip the title.
        .padding(.top, 24)
        .padding([.horizontal, .bottom], 8)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func denied(_ text: String) -> some View {
        Section {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(Theme.warning)
        }
    }

    private func previewRow(_ line: AgendaLine, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.title)
            Text("\(line.startDate.formatted(.dateTime.weekday().hour().minute())) · \(detail)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.switchOn)
    }

    private func secondary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).frame(minHeight: 34)
    }

    private func go(_ next: Step) {
        wasAsked = false
        withAnimation { step = next }
    }

    private func run(_ work: @escaping () async -> Void) {
        isWorking = true
        Task {
            await work()
            isWorking = false
        }
    }

    private func loadCalendars() {
        choices = CalendarService.calendarChoices()
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
