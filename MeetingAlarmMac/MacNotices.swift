import MeetingAlarmCore
import SwiftUI

/// Why alerts may not come, each with the button that fixes it. Shown first
/// in the menu and in the window.
struct MacNotices: View {
    @ObservedObject var coordinator: MacCoordinator
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if !coordinator.calendarAccess {
            row("Schedule Siren can't see your calendar.", "Allow") { Task { await coordinator.requestCalendarAccess() } }
        } else if !coordinator.settings.alertsOnMac {
            row("Alerts are off on this Mac.", "Turn on") { coordinator.setting(\.alertsOnMac).wrappedValue = true }
        } else if coordinator.isPaused {
            let end = coordinator.pausedUntil, showsDevices = overview?.devices.isEmpty == false
            row(PauseText.title(until: end) + "." + (showsDevices ? "" : " " + PauseText.detail(until: end)), "Resume") {
                Task { await coordinator.setPaused(false) }
            }
            if let overview, showsDevices { devices(PauseDevicesView(overview: overview)) }
        } else {
            ForEach(coordinator.outcome?.failures ?? [], id: \.self) { row($0, "Try again") { Task { await coordinator.check() } } }
        }
        if !coordinator.isPaused, coordinator.settings.alertsOnMac, let overview, let title = overview.stuckTitle {
            row("\(title). \(overview.stuckAdvice)")
            devices(PauseDevicesView(overview: overview, explains: false))
        }
        if let problem = coordinator.problem { row(problem) }
        if !coordinator.opensAtLogin {
            row("No alerts after a restart until you open Schedule Siren.", "Open at login") { coordinator.setOpensAtLogin(true) }
        }
        let skipped = coordinator.skippedSummary
        if let missed = skipped.missed {
            row(missed, "Check calendars") {
                coordinator.settingsPage = .meetings
                openSettings()
                NSApp.activate()
            }
        }
        if let unconfirmed = skipped.unconfirmed { row(unconfirmed, isWarning: false) }
        if coordinator.settings.problemReportChoice == nil, !coordinator.needsSetup { reportQuestion }
    }

    /// For whoever set up the app before setup asked (PR-09).
    @ViewBuilder private var reportQuestion: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ProblemReportText.title).font(.headline)
            Text("\(ProblemReportText.purpose) \(problemReportsNote)").fixedSize(horizontal: false, vertical: true)
            HStack {
                Link("Privacy policy", destination: privacyPolicyURL)
                Spacer()
                Button(ProblemReportText.decline) { answer(false) }
                Button(ProblemReportText.agree) { answer(true) }
            }
            .controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        Divider()
    }

    private func answer(_ agrees: Bool) {
        coordinator.objectWillChange.send()
        ProblemReporter.choose(agrees, in: coordinator.settings)
    }

    @ViewBuilder
    private func row(_ text: String, _ button: String? = nil, isWarning: Bool = true, action: @escaping () -> Void = {}) -> some View {
        Notice(text, button, isWarning: isWarning, action: action)
        Divider()
    }

    private var overview: PauseOverview? { coordinator.sharing?.overview(now: Date()) }

    @ViewBuilder
    private func devices(_ view: PauseDevicesView) -> some View {
        view.padding(.horizontal, 14).padding(.vertical, 8)
        Divider()
    }
}

struct Notice: View {
    private let text: String
    private let button: String?
    private let isWarning: Bool
    private let action: () -> Void

    init(_ text: String, _ button: String? = nil, isWarning: Bool = true, action: @escaping () -> Void = {}) {
        self.text = text
        self.button = button
        self.isWarning = isWarning
        self.action = action
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(isWarning ? Theme.warning : Theme.secondaryText)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let button { Button(button, action: action).controlSize(.small) }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
