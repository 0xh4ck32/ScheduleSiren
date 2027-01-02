import MeetingAlarmCore
import SwiftUI

/// Why alerts may not come, each with the button that fixes it. Shown first
/// in the menu and in the window.
struct MacNotices: View {
    @ObservedObject var coordinator: MacCoordinator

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
        MissedAlerts(coordinator: coordinator)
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

/// Nothing is sent before a yes, and both answers look the same (PR-09).
/// Comes after the meetings, like on the iPhone.
struct ReportQuestion: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        if coordinator.settings.problemReportChoice == nil, !coordinator.needsSetup {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text(ProblemReportText.title).font(.headline)
                Text(ProblemReportText.question).fixedSize(horizontal: false, vertical: true)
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
            .padding(.vertical, 10)
        }
    }

    private func answer(_ agrees: Bool) {
        coordinator.objectWillChange.send()
        ProblemReporter.choose(agrees, in: coordinator.settings)
    }
}

/// Today's meetings that nothing rang for. Needs a look, so it comes first.
private struct MissedAlerts: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        let summary = coordinator.skippedSummary
        let meetings = summary.missed.since(coordinator.settings.closedMissedAlerts)
        if !meetings.isEmpty {
            SkippedAlertList(
                title: "Nothing rang while you were away",
                detail: "Your \(summary.phoneName) had no alarm for \(meetings.count == 1 ? "this meeting" : "these meetings"). Open Schedule Siren there to check.",
                meetings: meetings, isWarning: true
            ) {
                coordinator.objectWillChange.send()
                coordinator.settings.closedMissedAlerts = Date()
            }
            Divider()
        }
    }
}

/// Alerts this Mac left out because nobody was using it. Only news of the
/// past, so it comes after the meetings still ahead.
struct SilentAlerts: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        let meetings = coordinator.skippedSummary.unconfirmed.since(coordinator.settings.closedSilentAlerts)
        if !meetings.isEmpty {
            Divider()
            SkippedAlertList(
                title: "No alerts while you were away", detail: "This Mac alerts you only while you're using it.",
                meetings: meetings, isWarning: false
            ) {
                coordinator.objectWillChange.send()
                coordinator.settings.closedSilentAlerts = Date()
            }
        }
    }
}

private extension [SkippedAlert] {
    func since(_ date: Date?) -> [SkippedAlert] { filter { $0.date > date ?? .distantPast } }
}

/// A heading, then one line for each meeting: time and title, as in the agenda.
private struct SkippedAlertList: View {
    /// More would push the next meeting out of sight.
    private static let most = 3

    let title: String
    let detail: String
    let meetings: [SkippedAlert]
    let isWarning: Bool
    let close: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "moon.zzz")
                .foregroundStyle(isWarning ? Theme.warning : Theme.secondaryText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                    ForEach(meetings.count > Self.most + 1 ? meetings.prefix(Self.most) : meetings[...], id: \.self) { meeting in
                        GridRow {
                            Text(meeting.start.formatted(.dateTime.hour().minute())).monospacedDigit().foregroundStyle(Theme.secondaryText)
                            let name = meeting.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Meeting"
                            Text(name).lineLimit(1).truncationMode(.tail).help(name)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if meetings.count > Self.most + 1 {
                    Text("and \(meetings.count - Self.most) more").foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 0)
            Button("Close", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Close")
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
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
