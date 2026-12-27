import MeetingAlarmCore
import SwiftUI

/// First-run setup: what the app does, calendar access, then the choices
/// that decide whether alerts come at all (MR-09).
struct SetupView: View {
    @ObservedObject var coordinator: MacCoordinator
    @Environment(\.dismissWindow) private var dismissWindow

    enum Step { case welcome, calendar, calendars, alerts, preview, reports, finish }

    @State var step = Step.welcome
    @State private var wasAsked = false
    @State private var lead: Int? = 0
    @State private var opensAtLogin = true
    /// nil until calendar access is given; tests bring their own.
    @State var choices: [CalendarService.CalendarChoice]?
    @State private var picked = SetupCalendars()
    @State private var plan: [AgendaLine] = []
    @State private var planFailed = false
    @StateObject private var preview = SoundPreview()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            AppBadge()
            switch step {
            case .welcome: welcome
            case .calendar: calendar
            case .calendars: calendars
            case .alerts: alerts
            case .preview: planPreview
            case .reports: reports
            case .finish: finish
            }
        }
        .padding(32)
        .frame(width: 480, height: 620, alignment: .topLeading)
        .background(Theme.page)
        .tint(Theme.switchOn)
        .onDisappear { preview.stop() }
    }

    private var welcome: some View {
        page("Never miss a meeting") {
            card {
                point("macwindow", "Hard to miss", "When a meeting is due, an alert with sound covers your screen, even over full-screen apps.")
                point("iphone", "Your iPhone is the backup", "This Mac only alerts while you're using it. When it sleeps or you're away, rely on the alarm on your iPhone.")
                point("lock.fill", "Private", "Your calendar stays on this Mac. No account and no ads.")
            }
        } actions: {
            primary("Get started") { step = .calendar }
        }
    }

    private var calendar: some View {
        page("Your calendar") {
            card {
                point("calendar", "Read, never changed", "Schedule Siren reads the calendars on this Mac to know when to alert you. It never edits them.")
                if coordinator.calendarAccess {
                    Label("Calendar access is on", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.verified)
                } else if wasAsked {
                    Label("Without calendar access there are no alerts. Allow it in System Settings, then reopen Schedule Siren.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
            }
        } actions: {
            if coordinator.calendarAccess {
                primary("Continue", toCalendars)
            } else {
                Button("Not now") { step = .alerts }
                primary(wasAsked ? "Open System Settings" : "Allow calendar access") {
                    Task {
                        await coordinator.requestCalendarAccess()
                        wasAsked = true
                        if coordinator.calendarAccess { toCalendars() }
                    }
                }
            }
        }
    }

    private var calendars: some View {
        page("Which calendars alert?") {
            Form {
                CalendarSwitches(choices: choices ?? [], selected: $picked.selected)
                Section("Missing a calendar?") {
                    Text("Add your Google or Outlook account in System Settings under Internet Accounts. Its meetings then appear here.")
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .modifier(SetupForm())
        } actions: {
            if choices?.isEmpty != false {
                primary("Continue") { step = .alerts }
            } else {
                // With all of them on, Continue does the same.
                if !picked.usesAll {
                    Button("Use all calendars") {
                        coordinator.settings.selectedCalendarIDs = nil
                        step = .alerts
                    }
                }
                primary("Continue") {
                    coordinator.settings.selectedCalendarIDs = picked.result
                    step = .alerts
                }
                .disabled(picked.isEmpty)
            }
        }
    }

    private var alerts: some View {
        page("Your alerts") {
            Form {
                LeadTimePicker(title: "Alert time", minutes: $lead)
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
                point("menubar.arrow.up.rectangle", "Keep it open", "Schedule Siren lives in the menu bar and can only alert you while it's open. Can't see its bell? Open Schedule Siren again.")
            }
        } actions: {
            primary("Continue") {
                preview.stop()
                coordinator.settings.leadMinutes = lead ?? 0
                guard coordinator.calendarAccess else { askOrFinish(); return }
                Task {
                    do { plan = try await coordinator.previewPlan() } catch { planFailed = true }
                    step = .preview
                }
            }
        }
    }

    private var planPreview: some View {
        page("Your next 7 days") {
            Form { PlanPreview(plan: plan, hasFailed: planFailed, willRing: true) }.modifier(SetupForm())
        } actions: {
            Button("Change the alert time") { step = .alerts }
            primary("Continue", askOrFinish)
        }
    }

    /// PR-09: nothing is sent before a yes, and both answers look the same.
    private var reports: some View {
        page(ProblemReportText.title) {
            card {
                point("wrench.and.screwdriver", "What it's for", ProblemReportText.purpose)
                point("doc.text", "What is sent", ProblemReportText.sent)
                point("lock.fill", "What stays private", ProblemReportText.neverSent)
                point("hand.raised", "Your choice", ProblemReportText.choice)
                Link("Privacy policy", destination: privacyPolicyURL)
            }
        } actions: {
            Button(ProblemReportText.decline) { answer(false) }
            Button(ProblemReportText.agree) { answer(true) }
        }
    }

    private func answer(_ agrees: Bool) {
        ProblemReporter.choose(agrees, in: coordinator.settings)
        step = .finish
    }

    private func askOrFinish() { step = coordinator.settings.problemReportChoice == nil ? .reports : .finish }

    private var finish: some View {
        page(coordinator.calendarAccess ? "You're all set" : "Setup isn't finished") {
            card {
                if !coordinator.calendarAccess {
                    Label("There are no alerts until you allow calendar access. The menu will remind you.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
                point("bell.badge", "Notifications", "macOS asks next if it may also show notifications, in case something covers an alert or an alert can't be set.")
                point("play.circle", "See it once", "A test alert covers your screen after 3 seconds.")
                Button("Try a test alert", action: coordinator.sendTestAlert)
            }
        } actions: {
            primary("Turn on alerts") {
                Task {
                    if opensAtLogin { coordinator.setOpensAtLogin(true) }
                    await coordinator.requestNotifications()
                    await coordinator.finishSetup()
                    dismissWindow(id: "setup")
                }
            }
        }
    }

    private func toCalendars() {
        if choices == nil { choices = MacEnvironment.calendarChoices() }
        picked = SetupCalendars(choices: choices ?? [], saved: coordinator.settings.selectedCalendarIDs)
        step = .calendars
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
