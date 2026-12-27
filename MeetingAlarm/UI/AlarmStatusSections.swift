import MeetingAlarmCore
import SwiftUI

/// Pause and refresh, in the toolbar of Today and Upcoming.
struct AlarmToolbar: ToolbarContent {
    @ObservedObject var coordinator: AppCoordinator

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !coordinator.isPaused, coordinator.settings.ringsOnThisDevice {
                PauseMenu { end in Task { await coordinator.setPaused(true, until: end) } }
            }
            RefreshButton { await coordinator.reconcile() }
        }
    }
}

/// Why alarms can't ring, with the button that fixes it. Shown first on
/// Today and Upcoming.
struct AlarmStatusSections: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.openURL) private var openURL

    var body: some View {
        problems
        if !coordinator.settings.ringsOnThisDevice {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Alarms are off on this \(deviceName)").font(.headline).foregroundStyle(Theme.warning)
                    Text(deviceName == "iPhone" ? "No meeting will ring here or on your Apple Watch." : "No meeting will ring here.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                Button("Turn on") { coordinator.setting(\.ringsOnThisDevice).wrappedValue = true }
            }
        } else if coordinator.isPaused {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(PauseText.title(until: coordinator.pausedUntil))
                        .font(.headline)
                        .foregroundStyle(Theme.warning)
                    if let overview, !overview.devices.isEmpty {
                        PauseDevicesView(overview: overview).padding(.top, 6)
                    } else {
                        Text(PauseText.detail(until: coordinator.pausedUntil))
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Button("Resume") {
                    Task { await coordinator.setPaused(false) }
                }
            }
        } else if let overview, let title = overview.stuckTitle {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title).font(.headline).foregroundStyle(Theme.warning)
                    PauseDevicesView(overview: overview, explains: false)
                    Text(overview.stuckAdvice).font(.subheadline).foregroundStyle(Theme.secondaryText)
                }
            }
        }
        if !coordinator.calendarAccessGranted || !coordinator.alarmAuthorized {
            Section("Permissions needed") {
                // Whether the alarms already set still ring.
                if coordinator.calendarAccessDenied, let failures = coordinator.outcome?.failures {
                    ForEach(failures, id: \.self) { Text($0).font(.subheadline).foregroundStyle(Theme.warning) }
                }
                if !coordinator.calendarAccessGranted {
                    if coordinator.calendarAccessDenied {
                        settingsButton("Turn on calendar access in Settings")
                    } else {
                        Button("Allow calendar access") {
                            Task {
                                await coordinator.grantCalendarAccess()
                                await coordinator.reconcile()
                            }
                        }
                    }
                }
                if !coordinator.alarmAuthorized {
                    if coordinator.alarmsDenied {
                        settingsButton("Turn on alarms in Settings")
                    } else {
                        Button("Allow alarms") {
                            Task {
                                await coordinator.grantAlarmAccess()
                                await coordinator.reconcile()
                            }
                        }
                    }
                }
                Text("Schedule Siren reads your calendar on this \(deviceName) and sets real system alarms. Only your devices can read your meetings.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var overview: PauseOverview? { coordinator.sharing?.overview(now: Date()) }

    /// What the last check couldn't repair. A missing permission has its own
    /// section, with the button that fixes it.
    @ViewBuilder private var problems: some View {
        if let failures = coordinator.outcome?.failures, !failures.isEmpty,
           coordinator.calendarAccessGranted, coordinator.alarmAuthorized {
            Section {
                ForEach(failures, id: \.self) {
                    Label($0, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                }
                Button("Try again") { Task { await coordinator.reconcile() } }
                    .disabled(coordinator.isReconciling)
            }
        }
    }

    private func settingsButton(_ title: String) -> some View {
        Button(title) {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }
}

/// Asks once, after setup, whether iOS may warn about alarms while the app is
/// closed. Settings has the same choice later.
struct WarningOffer: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        if coordinator.warningPermission == .notDetermined, !coordinator.settings.declinedWarnings,
           coordinator.calendarAccessGranted, coordinator.alarmAuthorized {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Know when alarms need attention").font(.headline)
                    Text("Get a notification if an alarm can't be set or your calendar hasn't been checked for a while.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                Button("Turn on notifications") { Task { await coordinator.allowWarnings() } }
                Button("Not now") { coordinator.declineWarnings() }
            }
        }
    }
}


/// Asks whoever set up the app before setup asked (PR-09). Stays until answered.
struct ProblemReportOffer: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        if coordinator.settings.problemReportChoice == nil {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ProblemReportText.title).font(.headline)
                    Text("\(ProblemReportText.purpose) \(problemReportsNote)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                Button(ProblemReportText.agree) { answer(true) }
                Button(ProblemReportText.decline) { answer(false) }
                Link("Privacy policy", destination: privacyPolicyURL)
            } footer: {
                Text(ProblemReportText.choice).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func answer(_ agrees: Bool) {
        coordinator.objectWillChange.send()
        ProblemReporter.choose(agrees, in: coordinator.settings)
    }
}
