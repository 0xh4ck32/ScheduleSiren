import MeetingAlarmCore
import SwiftUI

/// First-run setup: what the app does, calendar access, the choices that
/// decide whether alerts come at all (MR-09), then the plan. "Turn on alerts"
/// there ends it.
struct SetupView: View {
    @ObservedObject var coordinator: MacCoordinator
    @Environment(\.dismissWindow) private var dismissWindow

    /// `calendars` is opened from `plan` and leads back to it.
    enum Step { case welcome, calendar, alerts, plan, calendars }

    /// What the plan depends on.
    private struct PlanInput: Equatable {
        let step: Step
        let calendars: Set<String>
        let checks: Int
    }

    @State var step = Step.welcome
    /// Tests bring their own.
    var readChoices: @MainActor () -> [CalendarService.CalendarChoice] = MacEnvironment.calendarChoices
    @State private var lead = 0
    @State private var opensAtLogin = true
    @State private var choices: [CalendarService.CalendarChoice] = []
    @State private var picked = SetupCalendars()
    /// nil until the calendar was read.
    @State private var plan: [AgendaLine]?
    @State private var planFailed = false
    /// Goes up when the person comes back, maybe with a new account.
    @State private var checks = 0
    @StateObject private var preview = SoundPreview()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            AppBadge()
            switch step {
            case .welcome: welcome
            case .calendar: calendar
            case .alerts: alerts
            case .plan: planPage
            case .calendars: calendars
            }
        }
        .padding(32)
        .frame(width: 480, height: 620, alignment: .topLeading)
        .background(Theme.page)
        .tint(Theme.switchOn)
        .onAppear { lead = coordinator.settings.leadMinutes }
        .onDisappear { preview.stop() }
        .task(id: PlanInput(step: step, calendars: picked.selected, checks: checks)) { await makePlan() }
        // Access or an account may have been added in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            coordinator.refreshAccess()
            if step == .plan || step == .calendars { loadCalendars(); checks += 1 }
        }
        .onChange(of: coordinator.calendarAccess) { _, isGranted in
            if isGranted, step == .calendar { step = .alerts }
        }
    }

    private var welcome: some View {
        page("Never miss a meeting") {
            card {
                point("macwindow", "Hard to miss", "When a meeting is due, an alert with sound covers your screen, even over full-screen apps.")
                point("iphone", "Your iPhone is the backup", "This Mac only alerts while you're using it. Install Schedule Siren on your iPhone too: it rings when this Mac sleeps or you're away.")
                point("lock.fill", "Private", "Only your devices can read your meetings. No account and no ads.")
            }
        } actions: {
            primary("Get started") { step = .calendar }
        }
    }

    /// Like on the iPhone, one button leads to the system's question.
    private var calendar: some View {
        page("Your calendar") {
            card {
                point("calendar", "Read, never changed", "Schedule Siren reads the calendars on this Mac to know when to alert you. It never edits them.")
                point("questionmark.circle", "Why “Full Access”?", "macOS lets an app read events only with Full Access, so that's what it asks for.")
                if coordinator.calendarRefused {
                    Label("Without calendar access there are no alerts. Allow it in System Settings. If nothing changes here, quit Schedule Siren (⌘Q) and open it again.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } actions: {
            if coordinator.calendarRefused {
                Button("Continue without calendar") { step = .alerts }
                primary("Open System Settings") { Task { await coordinator.requestCalendarAccess() } }
            } else {
                // `onChange` leads on once access is given.
                primary("Continue") {
                    if coordinator.calendarAccess { step = .alerts } else { Task { await coordinator.requestCalendarAccess() } }
                }
            }
        }
    }

    private var alerts: some View {
        page("Your alerts") {
            Form {
                LeadTimePicker(title: "Alert time", minutes: Binding(get: { lead }, set: { lead = $0 ?? 0 }))
                Picker("Sound", selection: Binding(
                    get: { coordinator.settings.sound },
                    set: { coordinator.setting(\.sound).wrappedValue = $0; preview.playAlert(coordinator.settings) })) {
                    ForEach(AlarmSound.choices) { Text($0.name).tag($0) }
                }
                MacVolumePicker(coordinator: coordinator, preview: preview)
                Toggle("Open at login", isOn: $opensAtLogin)
            }
            .modifier(SetupForm())
            card {
                point("menubar.arrow.up.rectangle", "Keep it open", "Schedule Siren lives in the menu bar and can only alert you while it's open. Can't see its bell? Open Schedule Siren from Applications to see your meetings.")
            }
        } actions: {
            primary("Continue") {
                preview.stop()
                loadCalendars()
                step = .plan
            }
        }
    }

    /// What will alert, and the button that makes it so.
    private var planPage: some View {
        page(coordinator.calendarAccess ? "Your next 7 days" : "Setup isn't finished") {
            if coordinator.calendarAccess {
                Form {
                    Section {
                        LabeledContent("Calendars") {
                            Text(picked.summary)
                            Button("Choose…") { step = .calendars }.accessibilityLabel("Choose calendars")
                        }
                    }
                    if picked.isEmpty, !choices.isEmpty {
                        Section { noCalendars }
                    } else if let plan {
                        PlanPreview(plan: plan, hasFailed: planFailed, willRing: true)
                    }
                }
                .modifier(SetupForm())
            } else {
                card {
                    Label("There are no alerts until you allow calendar access. The menu will remind you.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
            }
            Text("Next, macOS asks about notifications. They tell you when an alert can't be shown.")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            if coordinator.calendarAccess {
                Button("Back") { step = .alerts }
                primary("Turn on alerts", finish)
            } else {
                Button("Finish later", action: finish)
                primary("Open System Settings") { Task { await coordinator.requestCalendarAccess() } }
            }
        }
    }

    private var calendars: some View {
        page("Which calendars alert?") {
            Form {
                if picked.isEmpty, !choices.isEmpty { Section { noCalendars } }
                CalendarSwitches(choices: choices, selected: $picked.selected)
                Section("Missing a calendar?") {
                    Text("Add your Google or Outlook account in System Settings under Internet Accounts. Its meetings then appear here.")
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .modifier(SetupForm())
        } actions: {
            primary("Done") { step = .plan }
        }
    }

    private var noCalendars: some View {
        Label(FilterText.noCalendars, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
    }

    private func makePlan() async {
        guard step == .plan else { return }
        saveChoices()
        guard coordinator.calendarAccess else { return }
        do {
            plan = try await coordinator.previewPlan()
            planFailed = false
        } catch {
            plan = []
            planFailed = true
        }
    }

    private func saveChoices() {
        coordinator.settings.leadMinutes = lead
        if !choices.isEmpty { coordinator.settings.selectedCalendarIDs = picked.result }
    }

    /// The alerts are on before macOS asks its question, which may stay
    /// unanswered.
    private func finish() {
        saveChoices()
        Task {
            if opensAtLogin { coordinator.setOpensAtLogin(true) }
            await coordinator.finishSetup()
            dismissWindow(id: "setup")
            await coordinator.requestNotifications()
        }
    }

    private func loadCalendars() {
        guard coordinator.calendarAccess else { return }
        // Keeps what was just chosen.
        let saved = choices.isEmpty ? coordinator.settings.selectedCalendarIDs : picked.result
        choices = readChoices()
        picked = SetupCalendars(choices: choices, saved: saved)
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func page(_ title: String, @ViewBuilder content: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
        Group {
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            content()
            Spacer(minLength: 0)
            HStack {
                Spacer()
                actions()
            }
            .controlSize(.large)
        }
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Theme.accent).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .tint(Theme.switchOn)
            .keyboardShortcut(.defaultAction)
    }
}

/// A list of white cards that scrolls when it is long.
private struct SetupForm: ViewModifier {
    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, -20)
    }
}
