import MeetingAlarmCore
import SwiftUI

/// The day at the top of the list, worked out from where its rows are. Rows
/// behind the week strip don't count, though the system calls them visible.
@MainActor @Observable
final class TopDay {
    private(set) var date: Date?
    @ObservationIgnored private var rows: [String: (date: Date, bottom: CGFloat)] = [:]
    /// The strip's lower edge; rows are measured on the same scale.
    @ObservationIgnored var stripBottom: CGFloat = 0 { didSet { update() } }

    func moved(_ id: String, of date: Date, bottom: CGFloat) {
        rows[id] = (date, bottom)
        update()
    }

    func removed(_ id: String) {
        rows[id] = nil
        update()
    }

    private func update() {
        // A sliver of a row isn't worth naming its day. Between rows nothing
        // counts: keep the last day.
        let top = rows.values.filter { $0.bottom > stripBottom + 12 }.map(\.date).min()
        if let top, top != date { date = top }
    }
}

extension View {
    func tracked(by topDay: TopDay, id: String, date: Date) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
            topDay.moved(id, of: date, bottom: $0)
        }
        .onDisappear { topDay.removed(id) }
    }
}

/// Seven days with how many meetings will ring; tapping one jumps there.
struct WeekStrip: View {
    let agenda: UpcomingAgenda
    let pickedDay: Date?
    /// Read here, so scrolling redraws the strip and not the whole list.
    let topDay: TopDay
    let onSelect: (Date) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(agenda.summary)
                    .foregroundStyle(Theme.secondaryText)
                if agenda.missingCount > 0 {
                    Label(agenda.missingCount == 1 ? "1 \(alarmNoun) not set" : "\(agenda.missingCount) \(alarmNoun)s not set",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 4)
            HStack(spacing: 0) {
                ForEach(agenda.days) { day in
                    Button { onSelect(day.date) } label: { label(day) }
                        .buttonStyle(.plain)
                }
            }
        }
        // Seven columns can't grow further; VoiceOver reads each in full.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
            topDay.stripBottom = $0
        }
    }

    private func label(_ day: AgendaDay) -> some View {
        let count = agenda.ringingCount(day)
        let isCurrent = day.date == (pickedDay ?? topDay.date ?? agenda.days.first?.date)
        let detail = day.lines.isEmpty ? "Clear" : count == 0 ? "None" : "\(count) " + wording("ring", mac: count == 1 ? "alert" : "alerts")
        return VStack(spacing: 1) {
            Text(day.date, format: .dateTime.weekday(.abbreviated))
                .font(.caption)
            Text(day.date, format: .dateTime.day())
                .font(.system(.body, design: .rounded, weight: .semibold))
                .foregroundStyle(isCurrent ? Color.white : count == 0 ? Theme.secondaryText : Color.primary)
            Text(detail)
                .font(.caption)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(isCurrent ? Color.white : Theme.secondaryText)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(isCurrent ? Theme.switchOn : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(day.date.formatted(.dateTime.weekday(.wide).month(.wide).day())), "
                + (day.lines.isEmpty ? "no meetings" : count == 0 ? wording("no meeting will ring", mac: "no alerts") : count == 1 ? wording("1 meeting will ring", mac: "1 alert") : "\(count) " + wording("meetings will ring", mac: "alerts")))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
