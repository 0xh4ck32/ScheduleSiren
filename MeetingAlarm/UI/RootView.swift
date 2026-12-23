import MeetingAlarmCore
import SwiftUI

/// Phase 4 product UI (PRD §5): Today / Upcoming / Settings tabs. Event
/// details and Sync health present as sheets from agenda rows / toolbar.
struct RootView: View {
    @ObservedObject private var coordinator = AppCoordinator.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            TodayView(coordinator: coordinator)
                .tabItem { Label("Today", systemImage: "sun.max") }
            UpcomingView(coordinator: coordinator)
                .tabItem { Label("Upcoming", systemImage: "calendar") }
            SettingsView(coordinator: coordinator)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(Theme.accent)
        .fullScreenCover(isPresented: .constant(coordinator.needsOnboarding)) {
            OnboardingView(coordinator: coordinator)
                .tint(Theme.accent)
        }
        .confirmationDialog(
            "Which meeting do you want to join?",
            isPresented: Binding(
                get: { !coordinator.joinChoices.isEmpty },
                set: { if !$0 { coordinator.joinChoices = [] } }),
            titleVisibility: .visible
        ) {
            ForEach(coordinator.joinChoices) { choice in
                if let link = choice.joinLink {
                    Button(choice.title) { coordinator.join(link) }
                }
            }
        }
        // FR-10: check again every time the app comes to the foreground.
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            coordinator.refreshAuthorizationStates()
            guard coordinator.calendarAccessGranted, coordinator.alarmAuthorized else { return }
            Task { await coordinator.reconcile(.opened) }
        }
    }
}
