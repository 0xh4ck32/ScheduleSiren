import MeetingAlarmCore
import SwiftUI

/// The menu bar item (MR-01).
struct MenuBarLabel: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        HStack {
            icon
            if let text = MenuBarText.text(
                for: coordinator.outcome?.lines ?? [], style: coordinator.settings.menuBarStyle, now: coordinator.now) {
                Text(text)
            }
        }
        .accessibilityLabel("Schedule Siren")
    }

    private var icon: Image {
        if coordinator.needsSetup || !coordinator.calendarAccess || coordinator.outcome?.health == .needsAttention {
            return Image(systemName: "exclamationmark.triangle.fill")
        }
        return Image(nsImage: coordinator.isPaused || !coordinator.settings.alertsOnMac ? BellIcon.off : BellIcon.ringing)
    }
}

/// The dropdown (MR-02, MR-08).
struct MenuView: View {
    @ObservedObject var coordinator: MacCoordinator
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if coordinator.needsSetup {
                Notice("Finish setting up Schedule Siren to get alerts.", "Continue") {
                    openWindow(id: "setup")
                    NSApp.activate()
                }
                Divider()
            } else {
                MacNotices(coordinator: coordinator)
                // Without a calendar read, an empty list would be a guess.
                if coordinator.outcome?.lastCalendarReadAt != nil {
                    MenuAgenda(
                        lines: coordinator.today, later: later, now: coordinator.now,
                        canToggle: coordinator.settings.alertsOnMac && !coordinator.isPaused,
                        onToggle: { line, isOn in Task { await coordinator.setAlarmEnabled(isOn, for: line.id) } },
                        onJoin: { coordinator.join($0) },
                        onSelect: coordinator.showDetails)
                }
                SilentAlerts(coordinator: coordinator)
                ReportQuestion(coordinator: coordinator)
            }
            Divider()
            footer
        }
        .frame(width: 360)
        .environment(\.alarmsAreOff, !coordinator.settings.alertsOnMac)
        .onAppear { Task { await coordinator.check() } }
    }

    /// The next meeting after today, once today is done.
    private var later: AgendaLine? {
        NextMeeting.next(in: coordinator.outcome?.lines ?? [], now: coordinator.now)
            .flatMap { Calendar.current.isDateInToday($0.startDate) ? nil : $0 }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            RefreshButton(label: "Check calendar now") { await coordinator.check() }
            if let checked = coordinator.outcome?.lastCalendarReadAt {
                Text("Checked \(checked.formatted(.dateTime.hour().minute()))")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            if !coordinator.needsSetup {
                Button("All meetings") { coordinator.openedAgain() }.help("Open Today and Upcoming in a window")
            }
            if !coordinator.isPaused, coordinator.settings.alertsOnMac, !coordinator.needsSetup { PauseMenu { end in Task { await coordinator.setPaused(true, until: end) } } }
            Button {
                openSettings()
                NSApp.activate()
            } label: { Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly) }
                .help("Settings")
            Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power").labelStyle(.iconOnly) }
                .help("Quit. There are no alerts while Schedule Siren is closed.")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Today's meetings with their alert, Join and a bell.
struct MenuAgenda: View {
    let lines: [AgendaLine]
    var later: AgendaLine?
    let now: Date
    var canToggle = true
    var onToggle: (AgendaLine, Bool) -> Void = { _, _ in }
    var onJoin: (MeetingLink) -> Void = { _ in }
    var onSelect: (AgendaLine) -> Void = { _ in }
    @State private var hoveredID: String?
    @Environment(\.alarmsAreOff) private var alarmsAreOff

    var body: some View {
        if lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("No more meetings today").font(.headline)
                if let later {
                    // The time first: a long title would cut it off.
                    Text("Next: \(later.startDate.formatted(.dateTime.weekday(.wide).hour().minute()))")
                    Text(later.title)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        } else if lines.count > 8 {
            ScrollView { rows }.frame(height: 420)
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(lines) { row($0) }
        }
        .padding(.vertical, 6)
    }

    private func row(_ line: AgendaLine) -> some View {
        let status = AlarmStatus(line: line, now: now)
        let isQuiet = if case .excluded = status { true } else { false }
        return HStack(spacing: 10) {
            Text(line.startText)
                .font(.system(.body, design: .rounded, weight: isQuiet ? .regular : .semibold))
                .monospacedDigit()
                .frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(line.title).fontWeight(isQuiet ? .regular : .medium).lineLimit(1).help(line.title)
                    .accessibilityHint("Shows meeting details")
                    .accessibilityAction { onSelect(line) }
                if let text = line.ringText(status, isOff: alarmsAreOff) {
                    Text(status == .verified && !line.ringsAtStart ? "Alert \(text)" : text)
                        .font(.footnote)
                        .foregroundStyle(status == .gap ? Theme.warning : status.isSnoozed ? Theme.verified : Theme.secondaryText)
                }
            }
            Spacer(minLength: 4)
            if let link = line.joinLink, !isQuiet {
                Button("Join") { onJoin(link) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(Theme.switchOn)
                    .accessibilityLabel("Join \(line.title)")
            }
            bell(line, status)
        }
        .foregroundStyle(isQuiet ? Theme.secondaryText : Color.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(hoveredID == line.id ? Theme.quietFill : .clear)
        .contentShape(Rectangle())
        .onHover { isInside in
            if isInside { hoveredID = line.id } else if hoveredID == line.id { hoveredID = nil }
        }
        .onTapGesture { onSelect(line) }
    }

    @ViewBuilder
    private func bell(_ line: AgendaLine, _ status: AlarmStatus) -> some View {
        let isHidden = switch status {
        case .alreadyStarted, .gap: true
        case .excluded: !line.canBeTurnedOn(at: now)
        case .verified, .active, .snoozed, .offByUser, .planned, .paused: false
        }
        if isHidden {
            Color.clear.frame(width: 24, height: 24)
        } else {
            Button { onToggle(line, !line.wantsAlarm) } label: {
                Image(systemName: line.wantsAlarm ? "bell.fill" : "bell.slash")
                    .foregroundStyle(!line.wantsAlarm || status == .paused ? Theme.secondaryText : Theme.accent)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canToggle || status == .paused)
            .help(line.wantsAlarm ? "Turn this alert off" : "Turn this alert on")
            .accessibilityRepresentation {
                Toggle("Alert for \(line.title)", isOn: Binding(get: { line.wantsAlarm }, set: { onToggle(line, $0) }))
            }
        }
    }
}
