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
            row(coordinator.pausedUntil.map { "Alerts are paused until \(Self.moment($0))." } ?? "Alerts are paused.", "Resume") {
                Task { await coordinator.setPaused(false) }
            }
            if let overview, !overview.devices.isEmpty { devices(PauseDevicesView(overview: overview)) }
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

    static func moment(_ date: Date) -> String { PauseEnd.text(date) }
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

struct PauseMenu: View {
    @ObservedObject var coordinator: MacCoordinator
    @State private var isPickingEnd = false

    var body: some View {
        Menu {
            Button("For 1 hour") { pause(until: Date() + 3600) }
            Button("For the rest of today") { pause(until: Calendar.current.dateInterval(of: .day, for: Date())?.end) }
            Button("Until a date…") { isPickingEnd = true }
            Button("Until I resume") { pause(until: nil) }
        } label: {
            Label("Pause alerts", systemImage: "pause.circle").labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Pause alerts")
        .popover(isPresented: $isPickingEnd) { PauseUntilDateView { pause(until: $0) } }
    }

    private func pause(until: Date?) { Task { await coordinator.setPaused(true, until: until) } }
}
