import MeetingAlarmCore
import SwiftUI

/// The full-screen alert (MR-03).
struct AlertView: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        AlertContent(
            alerts: coordinator.alerts, snoozeMinutes: coordinator.settings.snoozeMinutes,
            onJoin: { coordinator.join($1, from: $0) }, onSnooze: coordinator.snooze, onDismiss: coordinator.dismiss)
    }
}

struct AlertContent: View {
    let alerts: [ActiveAlert]
    let snoozeMinutes: Int
    var onJoin: (String, MeetingLink) -> Void = { _, _ in }
    var onSnooze: (String) -> Void = { _ in }
    var onDismiss: (String) -> Void = { _ in }

    /// A click or key meant for another app must not answer the alert.
    @State private var acceptsInput = false

    var body: some View {
        ZStack {
            Theme.armedField.opacity(0.96)
            ViewThatFits(in: .vertical) {
                list
                ScrollView { list }
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            acceptsInput = true
        }
    }

    private var list: some View {
        VStack(spacing: 48) {
            Image(systemName: "bell.and.waves.left.and.right.fill")
                .font(.system(size: 64))
                .foregroundStyle(Theme.amber)
                .accessibilityHidden(true)
            ForEach(alerts) { alert in
                section(alert)
            }
        }
        .padding(48)
        .frame(maxWidth: .infinity)
    }

    private func section(_ alert: ActiveAlert) -> some View {
        VStack(spacing: 28) {
            ForEach(alert.meetings) { meeting in
                VStack(spacing: 12) {
                    // Once for meetings that start together.
                    if meeting == alert.meetings.first || meeting.start != alert.meetings.first?.start {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(Self.when(meeting.start, now: context.date))
                                .font(.system(size: 26, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Theme.amber)
                        }
                    }
                    Text(meeting.title)
                        .font(.system(size: alerts.count + alert.meetings.count > 2 ? 40 : 60, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.time(meeting))
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.armedSecondary)
                    if let link = meeting.link {
                        Button { onJoin(alert.id, link) } label: {
                            Label("Join with \(link.provider.name)", systemImage: "video.fill")
                        }
                        .buttonStyle(AlertButtonStyle(isProminent: true))
                        .accessibilityLabel("Join \(meeting.title) with \(link.provider.name)")
                        .padding(.top, 8)
                    }
                }
            }
            HStack(spacing: 16) {
                Button(snoozeMinutes == 1 ? "Snooze 1 minute" : "Snooze \(snoozeMinutes) minutes") { onSnooze(alert.id) }
                if alert == alerts.first {
                    Button("Dismiss") { onDismiss(alert.id) }.keyboardShortcut(.cancelAction)
                } else {
                    Button("Dismiss") { onDismiss(alert.id) }
                }
            }
            .buttonStyle(AlertButtonStyle(isProminent: false))
        }
        .frame(maxWidth: 1000)
        .disabled(!acceptsInput)
    }

    static func when(_ start: Date, now: Date) -> String {
        let seconds = start.timeIntervalSince(now)
        if seconds > 60 { return "Starts in \(MenuBarText.countdown(to: start, now: now))" }
        if seconds > 0 { return "Starts in \(Int(seconds.rounded(.up))) s" }
        if seconds > -60 { return "Starting now" }
        return "Started \(Int(-seconds / 60)) min ago"
    }

    private static func time(_ meeting: ActiveAlert.Meeting) -> String {
        guard let end = meeting.end, end > meeting.start else { return meeting.start.formatted(.dateTime.hour().minute()) }
        return (meeting.start..<end).formatted(.interval.hour().minute())
    }
}

private struct AlertButtonStyle: ButtonStyle {
    let isProminent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 22, weight: .semibold))
            .padding(.horizontal, 32)
            .frame(minWidth: 180, minHeight: 60)
            .foregroundStyle(isProminent ? Theme.armedField : .white)
            .background(isProminent ? Theme.amber : .white.opacity(0.16), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
