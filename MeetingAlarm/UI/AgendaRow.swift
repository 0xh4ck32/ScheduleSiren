import MeetingAlarmCore
import SwiftUI

/// One agenda line. A meeting that can ring gets its time, title, ring time
/// and a bell (FR-08); one that can't gets a single quiet line with the
/// reason (FR-04). An event marked Free has both, to turn it on. The date is the section's job.
struct AgendaRowView: View {
    let line: AgendaLine
    var now = Date()
    var onToggleAlarm: ((Bool) -> Void)?
    var onJoin: ((MeetingLink) -> Void)?
    var onTap: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var timeColumn: CGFloat = 54

    @Environment(\.alarmsAreOff) private var alarmsAreOff
    private var status: AlarmStatus { AlarmStatus(line: line, now: now) }

    var body: some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { onTap?() }
    }

    @ViewBuilder
    private var content: some View {
        if case .excluded(let reason) = line.decision {
            skipped(reason)
        } else if typeSize.isAccessibilitySize {
            // The control sits beside the time, so the title keeps the full
            // width and words don't break.
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    time
                    Spacer(minLength: 8)
                    control
                }
                details
            }
            .padding(.vertical, 4)
        } else {
            HStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    time.frame(width: timeColumn, alignment: .leading)
                    details.frame(maxWidth: .infinity, alignment: .leading)
                }
                control
            }
        }
    }

    // MARK: Skipped

    /// Same columns whatever the title's length, so rows line up.
    private func skipped(_ reason: ExclusionReason) -> some View {
        let isAllDay = reason == .allDay
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        let row = layout {
            // For an all-day event the time column is the reason.
            HStack {
                Text(isAllDay ? reason.rowText : line.startDate.formatted(.dateTime.hour().minute()))
                    .fixedSize()
                    .frame(minWidth: isLarge ? nil : timeColumn, alignment: .leading)
                if isLarge, line.canBeTurnedOn(at: now) {
                    Spacer(minLength: 8)
                    bell
                }
            }
            if isAllDay {
                title.lineLimit(isLarge ? nil : 2)
            } else {
                // One line when it fits; otherwise the reason moves below.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        title.lineLimit(1)
                        Spacer(minLength: 0)
                        Text(reason.rowText)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title.lineLimit(isLarge ? nil : 2)
                        Text(reason.rowText)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.subheadline)
        .foregroundStyle(Theme.secondaryText)
        return HStack(spacing: 12) {
            row
            if !isLarge, line.canBeTurnedOn(at: now) { bell }
        }
    }

    // MARK: Parts

    @ViewBuilder
    private var bell: some View {
        if let onToggleAlarm {
            BellButton(title: line.title, isOn: line.wantsAlarm, action: onToggleAlarm)
                .disabled(line.isSilencedByPause)
        }
    }

    @ViewBuilder
    private var time: some View {
        // "8:48 PM" splits onto two lines to leave width for the title;
        // 24-hour locales have a single part. Accessibility sizes have
        // the full width already.
        let text = line.startDate.formatted(.dateTime.hour().minute())
        let parts = typeSize.isAccessibilitySize
            ? [text] : text.split(whereSeparator: \.isWhitespace).map(String.init)
        VStack(alignment: .leading, spacing: 0) {
            Text(parts[0])
                .font(.system(.body, design: .rounded, weight: .semibold))
                .monospacedDigit()
            if parts.count > 1 {
                Text(parts.dropFirst().joined(separator: " "))
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var title: some View {
        Text(line.title)
            .accessibilityHint(onTap == nil ? "" : "Shows meeting details")
            .accessibilityAction { onTap?() }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            title
                .font(.body.weight(.medium))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .accessibilityValue(line.ringText(status, isOff: alarmsAreOff) == nil ? wording("Rings at start", mac: "Alert at start") : "")
            if let ringText = line.ringText(status, isOff: alarmsAreOff) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    // The bell shows the normal states; a problem also gets its
                    // own symbol, so colour is never the only sign (PRD §5).
                    if status == .gap {
                        Image(systemName: status.symbol).accessibilityHidden(true)
                    }
                    Text(ringText)
                        .accessibilityLabel(status == .verified ? wording("Rings ", mac: "Alert at ") + ringText : ringText)
                }
                .font(.footnote.weight(isEarly || status == .gap ? .semibold : .regular))
                .foregroundStyle(isEarly ? Theme.accent : status == .gap ? Theme.warning : Theme.secondaryText)
            }
            if line.isFallbackToStart, status.willRing {
                Text("Its usual earlier time had passed.")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private var isEarly: Bool { status == .verified && !line.ringsAtStart }

    @ViewBuilder
    private var control: some View {
        switch status {
        case .alreadyStarted:
            if let link = line.joinLink, let onJoin {
                Button("Join") { onJoin(link) }
                    .font(.subheadline.weight(.semibold))
                    .filled(Theme.switchOn)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel("Join \(line.title)")
            }
        case .gap, .excluded:
            // A gap is the app's problem, not a choice the user made.
            EmptyView()
        case .verified, .active, .snoozed, .offByUser, .paused, .planned:
            bell
        }
    }
}

/// Turns one meeting's alarm on or off. VoiceOver gets a switch.
struct BellButton: View {
    let title: String
    let isOn: Bool
    /// Amber there, because indigo would disappear into the card.
    var isOnArmedCard = false
    let action: (Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { action(!isOn) } label: {
            Image(systemName: isOn ? "bell.fill" : "bell.slash")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isOnArmedCard && isOn ? Theme.armedField : isOnArmedCard || isOn ? .white : Theme.secondaryText)
                .frame(width: 38, height: 38)
                .background(isOnArmedCard ? (isOn ? Theme.amber : .white.opacity(0.15)) : isOn ? Theme.switchOn : Theme.quietFill, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Toggle("\(alarmNoun.capitalized) for \(title)", isOn: Binding(get: { isOn }, set: { action($0) }))
        }
    }
}

// Previews use realistic FICTIONAL fixtures (PRD §5) — never the user's
// actual schedule.
#Preview("Agenda rows — fictional fixtures") {
    let soon = Date().addingTimeInterval(3600)
    List {
        AgendaRowView(line: AgendaLine(
            id: "fx-1", title: "Design Sync (fictional)", startDate: soon, decision: .eligible,
            plannedAlarmDate: soon, isFallbackToStart: false, isVerified: true), onToggleAlarm: { _ in })
        AgendaRowView(line: AgendaLine(
            id: "fx-2", title: "Focus Time", startDate: soon,
            decision: .excluded(.keywordExcluded("Focus Time")),
            plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false))
        AgendaRowView(line: AgendaLine(
            id: "fx-3", title: "1:1 (alarm off)", startDate: soon, decision: .eligible,
            plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false,
            isAlarmOffByUser: true), onToggleAlarm: { _ in })
        AgendaRowView(line: AgendaLine(
            id: "fx-4", title: "Customer Call (no alarm set)", startDate: soon, decision: .eligible,
            plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false))
    }
}
