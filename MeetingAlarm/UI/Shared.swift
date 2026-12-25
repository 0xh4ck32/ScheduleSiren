import MeetingAlarmCore
import SwiftUI

// MARK: - Agenda model

/// What Today shows: the next meeting that can ring, and the rest of the day.
/// Running meetings come first there, to be joined late.
struct TodayAgenda {
    /// Several when they start at the same moment; empty when none is left.
    let next: [AgendaLine]
    let rest: [AgendaLine]
    let now: Date

    /// A snoozed meeting stays after its start, until it rings again.
    /// Excluded events (declined, keyword…) never become the next meeting,
    /// but stay in `rest` so their exclusion is still explained (FR-04).
    init(lines: [AgendaLine], now: Date, calendar: Calendar = .current) {
        let remaining = lines
            .filter { ($0.startDate > now || AlarmStatus(line: $0, now: now).isSnoozed) && calendar.isDate($0.startDate, inSameDayAs: now) }
            .sorted { ($0.startDate, $0.title, $0.id) < ($1.startDate, $1.title, $1.id) }
        let eligible = remaining.filter { $0.decision == .eligible }
        let next = eligible.filter { $0.startDate == eligible.first?.startDate }
        self.next = next
        self.now = now
        let running = lines
            .filter { $0.decision == .eligible && $0.startDate <= now && ($0.endDate ?? $0.startDate) > now && !AlarmStatus(line: $0, now: now).isSnoozed }
            .sorted { ($0.startDate, $0.title, $0.id) < ($1.startDate, $1.title, $1.id) }
        let nextIDs = Set(next.map(\.id))
        rest = running + remaining.filter { !nextIDs.contains($0.id) }
    }
}

// MARK: - Cards

/// Sound arcs from the app icon, radiating from the card's corner.
/// Decorative, and drawn only when the alarm is verified.
struct RingArcs: View {
    var body: some View {
        Canvas { context, size in
            let corner = CGPoint(x: size.width, y: 0)
            for (radius, opacity) in [(54.0, 1.0), (78.0, 0.6), (102.0, 0.3)] {
                var arc = Path()
                arc.addArc(center: corner, radius: radius,
                           startAngle: .degrees(115), endAngle: .degrees(155), clockwise: false)
                context.stroke(arc, with: .color(Theme.amber.opacity(opacity)),
                               style: StrokeStyle(lineWidth: 8, lineCap: .round))
            }
        }
        .frame(width: 110, height: 110)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Card surface: indigo with arcs when the alarm is verified, a plain card
/// in every other state, so one glance tells whether it will ring.
struct AlarmCardSurface: ViewModifier {
    let isArmed: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topTrailing) {
                // The largest text needs that corner.
                if isArmed, !typeSize.isAccessibilitySize { RingArcs() }
            }
            .background(isArmed ? Theme.armedField : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

extension View {
    /// A button in one of the app's own colours.
    @ViewBuilder
    func filled(_ color: Color, text: Color = .white) -> some View {
        #if os(macOS)
        buttonStyle(FilledButtonStyle(color: color, text: text))
        #else
        buttonStyle(.borderedProminent).tint(color).foregroundStyle(text)
        #endif
    }
}

#if os(macOS)
/// macOS takes the colour out of its own prominent buttons while the window
/// is behind others, which left white text on white.
private struct FilledButtonStyle: ButtonStyle {
    let color: Color
    let text: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .foregroundStyle(text)
            .background(color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}
#endif

/// Opens a validated meeting link; only ever on a tap (FR-18).
struct JoinButton: View {
    let link: MeetingLink
    var isOnArmedCard = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Group {
                // The icon would cover the largest text.
                if typeSize.isAccessibilitySize {
                    Text("Join with \(link.provider.name)")
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("Join with \(link.provider.name)", systemImage: "video.fill")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .filled(isOnArmedCard ? Theme.amber : Theme.switchOn, text: isOnArmedCard ? Theme.armedField : .white)
    }
}

/// Next-meeting card. FR-16: the moving countdown is not a calendar
/// refresh, so the card states the alarm's verified status separately.
struct NextMeetingCard: View {
    /// Usually one; several when they start at the same moment.
    let lines: [AgendaLine]
    var onToggleAlarm: ((AgendaLine, Bool) -> Void)?
    var onJoin: ((MeetingLink) -> Void)?
    var onSelect: ((AgendaLine) -> Void)?

    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 64
    @Environment(\.alarmsAreOff) private var alarmsAreOff

    private var isArmed: Bool {
        lines.contains { let status = AlarmStatus(line: $0); return status == .verified || status.isSnoozed }
    }
    /// Counts down to the next ring when every meeting here is snoozed.
    private var ringsAgain: Date? {
        let ends = lines.compactMap { AlarmStatus(line: $0).isSnoozed ? $0.snoozedUntil : nil }
        return ends.count == lines.count ? ends.min() : nil
    }
    private var secondary: Color { isArmed ? Theme.armedSecondary : Theme.secondaryText }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let start = lines.first?.startDate {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    countdown((ringsAgain ?? start).timeIntervalSince(context.date), isSnoozed: ringsAgain != nil)
                }
                if lines.count > 1 {
                    Text(start, format: .dateTime.hour().minute())
                        .font(.subheadline)
                        .foregroundStyle(secondary)
                }
            }
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 4) {
                    if lines.count == 1 { onlyMeeting(line) } else { oneOfSeveral(line) }
                }
                .padding(.top, 4)
                .contentShape(Rectangle())
                .onTapGesture { onSelect?(line) }
                .accessibilityAction(named: "Show details of \(line.title)") { onSelect?(line) }
            }
        }
        .foregroundStyle(isArmed ? Color.white : Color.primary)
        .modifier(AlarmCardSurface(isArmed: isArmed))
    }

    @ViewBuilder
    private func onlyMeeting(_ line: AgendaLine) -> some View {
        Text(line.title)
            .font(.title2.weight(.semibold))
        Text("\(line.startDate.formatted(.dateTime.hour().minute()))\(ringing(line).map { " · \(alarmNoun) \($0)" } ?? "")")
            .font(.subheadline)
            .foregroundStyle(secondary)
        HStack {
            statusLabel(line, text: AlarmStatus(line: line).text(isOff: alarmsAreOff))
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            bell(line)
        }
        .frame(minHeight: 44)
        .padding(.top, 4)
        joinButton(line)
    }

    /// Title and alarm beside its own bell, so each can be turned off alone.
    @ViewBuilder
    private func oneOfSeveral(_ line: AgendaLine) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                    .font(.title3.weight(.semibold))
                statusLabel(line, text: ringing(line).map { "\(alarmNoun.capitalized) \($0)" } ?? AlarmStatus(line: line).text(isOff: alarmsAreOff))
                    .font(.subheadline)
            }
            Spacer(minLength: 8)
            bell(line)
        }
        .frame(minHeight: 44)
        joinButton(line)
    }

    private func statusLabel(_ line: AgendaLine, text: String) -> some View {
        let status = AlarmStatus(line: line)
        // On indigo the status colors are too dark to read.
        let color = !isArmed ? status.color : status == .verified || status == .gap || status.isSnoozed ? Theme.amber : Theme.armedSecondary
        return HStack(spacing: 8) {
            // The bell beside it already shows the normal states.
            if !hasBell(line) {
                Image(systemName: status.symbol).accessibilityHidden(true)
            }
            Text(text)
        }
        .foregroundStyle(color)
    }

    /// A gap is the app's problem, not an alarm the user turned off.
    private func hasBell(_ line: AgendaLine) -> Bool { onToggleAlarm != nil && AlarmStatus(line: line) != .gap }

    @ViewBuilder
    private func bell(_ line: AgendaLine) -> some View {
        if let onToggleAlarm, hasBell(line) {
            BellButton(title: line.title, isOn: !line.isAlarmOffByUser, isOnArmedCard: isArmed) { onToggleAlarm(line, $0) }
                .disabled(AlarmStatus(line: line) == .paused)
        }
    }

    @ViewBuilder
    private func joinButton(_ line: AgendaLine) -> some View {
        if let link = line.joinLink, let onJoin {
            JoinButton(link: link, isOnArmedCard: isArmed) { onJoin(link) }
                .accessibilityLabel(lines.count == 1 ? "Join with \(link.provider.name)" : "Join \(line.title) with \(link.provider.name)")
                .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func countdown(_ remaining: TimeInterval, isSnoozed: Bool) -> some View {
        let parts = Self.parts(remaining)
        let label = isSnoozed ? wording("Rings again in", mac: "Alerts again in") : parts.isEmpty ? "Starting" : "Starts in"
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if parts.isEmpty {
                    Text("Now").font(.system(size: min(numberSize, 96), weight: .bold, design: .rounded))
                }
                ForEach(parts, id: \.unit) { part in
                    Text("\(part.value)")
                        .font(.system(size: min(numberSize, 96), weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(part.unit)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.isEmpty
            ? (isSnoozed ? wording("Rings again now", mac: "Alerts again now") : "Starting now")
            : label + " " + parts.map { "\($0.value) \($0.unit)" }.joined(separator: " "))
    }

    /// nil unless its alarm is verified (FR-15).
    private func ringing(_ line: AgendaLine) -> String? {
        guard AlarmStatus(line: line) == .verified, let alarm = line.plannedAlarmDate else { return nil }
        if line.ringsAtStart { return wording("rings at start", mac: "at start") }
        let more = line.verifiedAlarmDates.count - 1
        return wording("rings at ", mac: "at ") + "\(alarm.formatted(.dateTime.hour().minute()))" + (more > 0 ? " and \(more) more" : "")
    }

    /// Countdown split into numbers and units; empty once the start passes.
    static func parts(_ seconds: TimeInterval) -> [(value: Int, unit: String)] {
        let total = Int(seconds)
        guard total > 0 else { return [] }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 { return [(hours, "h"), (minutes, "min")] }
        if minutes > 0 { return [(minutes, "min")] }
        return [(total, "s")]
    }
}

// Previews use realistic FICTIONAL fixtures (PRD §5) — never the user's
// actual schedule.
#Preview("Next meeting card — fictional fixture") {
    NextMeetingCard(
        lines: [AgendaLine(
            id: "fx-5", title: "Weekly Roadmap Review (fictional)",
            startDate: Date().addingTimeInterval(25 * 60),
            decision: .eligible,
            plannedAlarmDate: Date().addingTimeInterval(25 * 60),
            isFallbackToStart: false, isVerified: true)],
        onToggleAlarm: { _, _ in }
    )
    .padding()
}