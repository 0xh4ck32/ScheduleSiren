import MeetingAlarmCore
import SwiftUI

/// First-run setup (PRD §3.1): value and privacy, permissions in context, then
/// the plan with the few choices that shape it. "Turn on alarms" there sets
/// them. A denied permission never blocks the way into the app.
struct OnboardingView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step { case welcome, calendarAccess, alarms, plan }

    /// What the plan depends on.
    private struct PlanInput: Equatable {
        let lead: Int
        let calendars: Set<String>
        let checks: Int
    }

    @State private var step = Step.welcome
    @State private var wasAsked = false
    @State private var isWorking = false
    @State private var choices: [CalendarService.CalendarChoice] = []
    @State private var picked = SetupCalendars()
    @State private var lead = 0
    /// nil until the calendar was read.
    @State private var plan: [AgendaLine]?
    @State private var planFailed = false
    /// Goes up when the person comes back, maybe with a new account.
    @State private var checks = 0

    var body: some View {
        Group {
            switch step {
            case .welcome: welcome
            case .calendarAccess: calendarAccess
            case .alarms: alarms
            case .plan: planPage
            }
        }
        .environment(\.defaultMinListRowHeight, 44)
        .disabled(isWorking)
        .interactiveDismissDisabled()
        // Permission may have been changed in the Settings app.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            coordinator.refreshAuthorizationStates()
            if step == .plan { loadCalendars(); checks += 1 }
        }
        // However access was given: by iOS's question or in the Settings app.
        .onChange(of: coordinator.calendarAccessGranted) { _, isGranted in
            if isGranted, step == .calendarAccess { go(.alarms) }
        }
        .onChange(of: coordinator.alarmAuthorized) { _, isGranted in
            if isGranted, step == .alarms { go(.plan) }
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

    /// Apple's guidelines for a page before the system's question: one button
    /// that leads to it, "Continue" rather than "Allow", and no way around it.
    private var calendarAccess: some View {
        page("Your calendar") {
            Section {
                point("calendar", "Read, never changed", "Schedule Siren reads your events to know when to ring. It never edits them.")
                point("questionmark.circle", "Why “Full Access”?", "iOS lets an app read events only with Full Access, so that's what it asks for.")
            }
            if refusedCalendar {
                denied("Without calendar access there are no meetings to ring for. You can allow it in the Settings app at any time.")
            }
        } actions: {
            if refusedCalendar {
                primary("Open Settings", openSettings)
                secondary("Continue without calendar") { go(.alarms) }
            } else {
                primary("Continue") {
                    if coordinator.calendarAccessGranted { go(.alarms) } else { ask(coordinator.grantCalendarAccess) }
                }
            }
        }
    }

    private var refusedCalendar: Bool {
        !coordinator.calendarAccessGranted && (wasAsked || coordinator.calendarAccessDenied)
    }

    private var alarms: some View {
        page("Real alarms") {
            Section {
                point("bell.and.waves.left.and.right.fill", "Hard to miss", "Alarms ring even in Silent mode or a Focus." + (refusedAlarms ? "" : " Next, iOS asks whether Schedule Siren may set them."))
            }
            if refusedAlarms {
                denied("Without permission for alarms, no meeting will ring. You can allow them in the Settings app at any time.")
            }
        } actions: {
            if refusedAlarms {
                primary("Open Settings", openSettings)
                secondary("Continue without alarms") { go(.plan) }
            } else {
                primary("Continue") {
                    if coordinator.alarmAuthorized { go(.plan) } else { ask(coordinator.grantAlarmAccess) }
                }
            }
        }
    }

    private var refusedAlarms: Bool {
        !coordinator.alarmAuthorized && (wasAsked || coordinator.alarmsDenied)
    }

    /// What will ring, and the button that makes it so.
    private var planPage: some View {
        NavigationStack {
            page(isReady ? "Your next 7 days" : "Setup isn't finished") {
                if isReady { planChoices } else {
                    denied("Meetings won't ring until you allow \(missing). The Today screen will remind you.")
                }
                if coordinator.calendarAccessGranted {
                    if picked.isEmpty, !choices.isEmpty {
                        denied(FilterText.noCalendars)
                    } else if let plan {
                        PlanPreview(plan: plan, hasFailed: planFailed, willRing: coordinator.alarmAuthorized)
                    }
                }
            } actions: {
                if isReady {
                    primary("Turn on alarms", finish)
                } else {
                    primary("Open Settings", openSettings)
                    secondary("Finish later", finish)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: PlanInput(lead: lead, calendars: picked.selected, checks: checks)) { await makePlan() }
    }

    private var missing: String {
        [coordinator.calendarAccessGranted ? nil : "calendar access", coordinator.alarmAuthorized ? nil : "alarms"]
            .compactMap(\.self).formatted(.list(type: .and))
    }

    private func finish() {
        savePlanChoices()
        isWorking = true
        Task {
            await coordinator.finishOnboarding()
            isWorking = false
        }
    }

    private var planChoices: some View {
        Section {
            LeadTimePicker(title: "Alarm time", minutes: Binding(get: { lead }, set: { lead = $0 ?? 0 }))
            NavigationLink { calendarsPage } label: {
                LabeledContent("Calendars", value: picked.summary)
            }
            NavigationLink { SoundSettingsPage(coordinator: coordinator).readableWidth() } label: {
                LabeledContent("Sound", value: coordinator.settings.sound.name)
            }
        } footer: {
            Text("You can change these at any time in Settings.")
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var calendarsPage: some View {
        Form {
            if picked.isEmpty, !choices.isEmpty { denied(FilterText.noCalendars) }
            CalendarSwitches(choices: choices, selected: $picked.selected)
            Section("Missing a calendar?") {
                Text("Add your Google or Outlook account in the Settings app under Apps → Calendar → Calendar Accounts. Its meetings then appear here.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .headerProminence(.increased)
        .readableWidth()
        .navigationTitle("Which calendars ring?")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var isReady: Bool { coordinator.calendarAccessGranted && coordinator.alarmAuthorized }

    private func makePlan() async {
        savePlanChoices()
        guard coordinator.calendarAccessGranted else { return }
        do {
            plan = try await coordinator.previewPlan()
            planFailed = false
        } catch {
            plan = []
            planFailed = true
        }
    }

    private func savePlanChoices() {
        coordinator.settings.leadMinutes = lead
        if !choices.isEmpty { coordinator.settings.selectedCalendarIDs = picked.result }
    }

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
        // Without a bar, text would scroll over the clock.
        .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 0).background(.bar) }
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
            AppBadge()
            Text(title)
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
        }
        // Inset from the row's rounded corners, which would clip the title.
        .padding(.top, 24)
        .padding([.horizontal, .bottom], 8)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        // Beside the largest text, the icon would take the words' room.
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return layout {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: isLarge ? nil : 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Theme.secondaryText)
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

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.switchOn)
    }

    private func secondary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).frame(minHeight: 34)
    }

    private func go(_ next: Step) {
        wasAsked = false
        if next == .plan {
            lead = coordinator.settings.leadMinutes
            loadCalendars()
        }
        withAnimation(reduceMotion ? nil : .default) { step = next }
    }

    /// `onChange` leads on once access is given.
    private func ask(_ question: @escaping () async -> Void) {
        isWorking = true
        Task {
            await question()
            wasAsked = true
            isWorking = false
        }
    }

    private func loadCalendars() {
        guard coordinator.calendarAccessGranted else { return }
        // Keeps what was just chosen.
        let saved = choices.isEmpty ? coordinator.settings.selectedCalendarIDs : picked.result
        choices = CalendarService.calendarChoices()
        picked = SetupCalendars(choices: choices, saved: saved)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
