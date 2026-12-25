import MeetingAlarmCore
import SwiftUI

/// First-run setup: what the app does, calendar access, then the choices
/// that decide whether alerts come at all (MR-09).
struct SetupView: View {
    @ObservedObject var coordinator: MacCoordinator
    @Environment(\.dismissWindow) private var dismissWindow

    enum Step { case welcome, calendar, alerts }

    @State var step = Step.welcome
    @State private var wasAsked = false
    @State private var lead: Int? = 0
    @State private var opensAtLogin = true
    @StateObject private var preview = SoundPreview()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(nsImage: BellIcon.ringing)
                .resizable()
                .frame(width: 44, height: 44)
                .foregroundStyle(Theme.amber)
                .frame(width: 68, height: 68)
                .background(Theme.armedField, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
            switch step {
            case .welcome: welcome
            case .calendar: calendar
            case .alerts: alerts
            }
        }
        .padding(32)
        .frame(width: 480, height: 540, alignment: .topLeading)
        .onDisappear { preview.stop() }
    }

    private var welcome: some View {
        page("Never miss a meeting") {
            point("macwindow", "Hard to miss", "When a meeting is due, an alert with sound covers your screen, even over full-screen apps.")
            point("iphone", "Your iPhone is the backup", "This Mac only alerts while you're using it. When it sleeps or you're away, rely on the alarm on your iPhone.")
            point("lock.fill", "Private", "Your calendar stays on this Mac. No account and no ads.")
        } actions: {
            primary("Get started") { step = .calendar }
        }
    }

    private var calendar: some View {
        page("Your calendar") {
            point("calendar", "Read, never changed", "Schedule Siren reads the calendars on this Mac to know when to alert you. It never edits them.")
            if coordinator.calendarAccess {
                Label("Calendar access is on", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.verified)
            } else if wasAsked {
                Label("Without calendar access there are no alerts. Allow it in System Settings, then reopen Schedule Siren.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
            }
        } actions: {
            if coordinator.calendarAccess {
                primary("Continue") { step = .alerts }
            } else {
                Button("Not now") { step = .alerts }
                primary(wasAsked ? "Open System Settings" : "Allow calendar access") {
                    Task {
                        await coordinator.requestCalendarAccess()
                        wasAsked = true
                        if coordinator.calendarAccess { step = .alerts }
                    }
                }
            }
        }
    }

    private var alerts: some View {
        page("Your alerts") {
            Form {
                LeadTimePicker(title: "Alert time", minutes: $lead)
                MacVolumePicker(coordinator: coordinator, preview: preview)
                Toggle("Open at login", isOn: $opensAtLogin)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 150)
            .padding(.horizontal, -20)
            point("menubar.arrow.up.rectangle", "Keep it open", "Schedule Siren lives in the menu bar and can only alert you while it's open. Can't see its bell? Open Schedule Siren again.")
            point("bell.badge", "Notifications", "macOS asks next if it may also show notifications, in case something covers the alert.")
        } actions: {
            primary("Turn on alerts") {
                Task {
                    coordinator.settings.leadMinutes = lead ?? 0
                    if opensAtLogin { coordinator.setOpensAtLogin(true) }
                    await coordinator.requestNotifications()
                    await coordinator.finishSetup()
                    dismissWindow(id: "setup")
                }
            }
        }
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
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
