import MeetingAlarmCore
import SwiftUI
import WidgetKit

/// The next meeting at a glance (FR-16 compact).
struct NextMeetingWidget: Widget {
    /// The first widget's kind. Never change a kind: iOS ties placed widgets
    /// to it, and one whose kind is gone ignores taps.
    static let kind = "PoCWidget"

    // Never with a value inserted: WidgetKit crashes on those.
    #if os(macOS)
    private static let summary: LocalizedStringKey = "Your next meeting and whether its alert is set."
    #else
    private static let summary: LocalizedStringKey = "Your next meeting and whether its alarm is set."
    #endif

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: MeetingProvider()) { entry in
            NextMeetingView(entry: entry)
                .containerBackground(for: .widget) { HomeWidgetBackground(entry: entry) }
                .widgetURL(refreshURL)
        }
        .configurationDisplayName("Next Meeting")
        .description(Self.summary)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// The rest of today (FR-16 larger layout).
struct UpcomingMeetingsWidget: Widget {
    static let kind = "UpcomingMeetingsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: MeetingProvider()) { entry in
            UpcomingMeetingsView(entry: entry)
                .containerBackground(for: .widget) { Theme.widgetCard }
                .widgetURL(refreshURL)
        }
        .configurationDisplayName("Today's Meetings")
        .description("The rest of today's meetings, then the coming days.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

/// Indigo only when the next meeting's alarm is confirmed, as in the app.
struct HomeWidgetBackground: View {
    let entry: MeetingEntry

    var body: some View {
        entry.isArmed ? Theme.armedField : Theme.widgetCard
    }
}

extension MeetingEntry {
    var isArmed: Bool { content?.rows.first.map { $0.alarm.isVerified || $0.isSnoozed } ?? false }
}

struct NextMeetingView: View {
    let entry: MeetingEntry
    @Environment(\.widgetFamily) private var family
    /// Set by tests; widgets read their real family.
    var isWide: Bool?

    private var secondary: Color { entry.isArmed ? Theme.armedSecondary : Theme.widgetSecondary }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let content = entry.content {
                if let next = content.rows.first {
                    HStack(spacing: 4) {
                        Text("\(next.isSnoozed ? "Rings" : "Starts") \(next.countdown(from: entry.date))").foregroundStyle(secondary)
                        if next.alarmNote == nil {
                            Spacer(minLength: 0)
                            Image(systemName: next.alarm.symbol)
                                .foregroundStyle(entry.isArmed ? Theme.amber : Theme.widgetSecondary)
                                .accessibilityLabel(next.alarmLabel)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Text(next.shownTime, format: .dateTime.hour().minute())
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.7)
                    Text(next.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .privacySensitive()
                    Spacer(minLength: 0)
                    // The footer already says that alarms are paused.
                    if let note = next.alarmNote, next.alarm != .paused {
                        StatusLine(symbol: next.alarm.symbol, text: note)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(entry.isArmed ? Theme.amber : next.alarm == .missing ? Theme.warning : Theme.widgetSecondary)
                    }
                } else {
                    NothingLeftToday(content: content, isWide: isWide ?? (family != .systemSmall))
                    Spacer(minLength: 0)
                }
                Footer(content: content, secondary: secondary, warning: entry.isArmed ? Theme.amber : Theme.warning)
            } else {
                NotSyncedView()
            }
        }
        .foregroundStyle(entry.isArmed ? Color.white : Color.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct UpcomingMeetingsView: View {
    let entry: MeetingEntry
    @Environment(\.widgetFamily) private var family
    /// Set by tests; widgets read their real family.
    var rowLimit: Int?

    private var limit: Int { rowLimit ?? (family == .systemLarge ? 6 : 3) }
    /// The large widget has room for a note on the alarm under the title.
    private var isRoomy: Bool { limit > 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: isRoomy ? 12 : 8) {
            if let content = entry.content, content.rows.isEmpty {
                if isRoomy, content.laterDays.map(\.rows.count).reduce(0, +) > 1 {
                    LaterDaysList(content: content, limit: limit)
                } else if isRoomy {
                    QuietWeek(content: content)
                    Footer(content: content, secondary: Theme.widgetSecondary, warning: Theme.warning)
                } else {
                    NothingLeftToday(content: content, isWide: true)
                    Spacer(minLength: 0)
                    Footer(content: content, secondary: Theme.widgetSecondary, warning: Theme.warning)
                }
            } else if let content = entry.content {
                if isRoomy {
                    // The smallest iPads have no room for every row.
                    ViewThatFits(in: .vertical) {
                        rows(content, limit)
                        rows(content, limit - 1)
                        rows(content, limit - 2)
                    }
                } else {
                    rows(content, limit)
                }
            } else {
                NotSyncedView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func rows(_ content: WidgetContent, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: isRoomy ? 12 : 8) {
            ForEach(content.rows.prefix(count)) { row in
                MeetingRow(row: row, showsAlarmNote: isRoomy)
            }
            Spacer(minLength: 0)
            ListFooter(content: content, hidden: content.rows.count - count)
        }
    }
}

/// Today is over: the next meeting on a later day, named by its day and never
/// on the indigo field, so it can't be taken for one today.
private struct NothingLeftToday: View {
    let content: WidgetContent
    let isWide: Bool

    private var later: [(day: WidgetContent.Day, row: WidgetContent.Row)] {
        content.laterDays.flatMap { day in day.rows.map { (day, $0) } }
    }

    var body: some View {
        if let next = later.first {
            HStack(alignment: .top, spacing: 14) {
                nextMeeting(next.day, next.row)
                if isWide, later.count > 1 {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Then").font(.caption.weight(.semibold)).foregroundStyle(Theme.widgetSecondary)
                        ForEach(later.dropFirst().prefix(2), id: \.row.id) { item in
                            following(item.row, day: item.day == next.day ? nil : item.day)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "calendar").font(.title2).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text("No more meetings today").font(.headline)
                if content.knowsComingDays {
                    Text("Nothing in the next 7 days").font(.caption).foregroundStyle(Theme.widgetSecondary)
                }
            }
        }
    }

    private func nextMeeting(_ day: WidgetContent.Day, _ row: WidgetContent.Row) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(day.name).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if row.alarmNote == nil {
                    Image(systemName: row.alarm.symbol).accessibilityLabel(row.alarmLabel)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.accent)
            // The start, also while snoozed: a snooze can end before midnight.
            Text(row.start, format: .dateTime.hour().minute())
                .font(.system(.title, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(row.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(row.alarmNote == nil ? 2 : 1)
                .privacySensitive()
            if let note = row.alarmNote {
                StatusLine(symbol: row.alarm.symbol, text: note)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(row.alarm == .missing ? Theme.warning : Theme.widgetSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func following(_ row: WidgetContent.Row, day: WidgetContent.Day?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if let day { Text(day.shortName).foregroundStyle(Theme.accent) }
                Text(row.start, format: .dateTime.hour().minute()).monospacedDigit()
                Spacer(minLength: 0)
                Image(systemName: row.alarm.symbol)
                    .foregroundStyle(row.alarm.color)
                    .accessibilityLabel(row.alarmLabel)
            }
            .font(.system(.caption, design: .rounded, weight: .semibold))
            .lineLimit(1)
            Text(row.title).font(.caption).foregroundStyle(Theme.widgetSecondary).lineLimit(1).privacySensitive()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The large widget with one meeting or none ahead: centred, as a list that
/// short would leave the widget looking empty.
private struct QuietWeek: View {
    let content: WidgetContent

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 48))
                .foregroundStyle(Theme.accent)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
            Text("No more meetings today").font(.title3.weight(.semibold))
            if let day = content.laterDays.first, let row = day.rows.first {
                Text("\(day.name), \(row.start, format: .dateTime.hour().minute())")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 12)
                Text(row.title).font(.subheadline).lineLimit(2).privacySensitive()
                StatusLine(symbol: row.alarm.symbol, text: row.alarmLabel)
                    .font(.caption)
                    .foregroundStyle(row.alarm == .missing ? Theme.warning : Theme.widgetSecondary)
            } else if content.knowsComingDays {
                Text("Nothing in the next 7 days").font(.subheadline).foregroundStyle(Theme.widgetSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The large widget when today is over: the coming days with their meetings.
private struct LaterDaysList: View {
    let content: WidgetContent
    let limit: Int

    var body: some View {
        // Day names and alarm notes take room, so as many rows as fit.
        ViewThatFits(in: .vertical) {
            ForEach((1...limit).reversed(), id: \.self) { list(rows: $0) }
        }
    }

    private func list(rows count: Int) -> some View {
        let days = firstRows(count)
        return VStack(alignment: .leading, spacing: 12) {
            StatusLine(symbol: "checkmark.circle.fill", text: "No more meetings today")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.widgetSecondary)
            ForEach(days) { day in
                if day.id != days.first?.id { Divider() }
                Text(day.name).font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                ForEach(day.rows) { MeetingRow(row: $0, showsAlarmNote: true, time: $0.start).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            ListFooter(content: content, hidden: content.laterDays.map(\.rows.count).reduce(0, +) - count)
        }
    }

    private func firstRows(_ count: Int) -> [WidgetContent.Day] {
        var left = count
        return content.laterDays.compactMap { day in
            let rows = Array(day.rows.prefix(left))
            left -= rows.count
            return rows.isEmpty ? nil : WidgetContent.Day(date: day.date, daysAhead: day.daysAhead, rows: rows)
        }
    }
}

private struct ListFooter: View {
    let content: WidgetContent
    let hidden: Int

    var body: some View {
        HStack {
            Footer(content: content, secondary: Theme.widgetSecondary, warning: Theme.warning)
            Spacer(minLength: 4)
            if hidden > 0 {
                Text("+\(hidden) more").font(.caption2.weight(.semibold)).foregroundStyle(Theme.widgetSecondary)
            }
        }
    }
}

private struct MeetingRow: View {
    let row: WidgetContent.Row
    let showsAlarmNote: Bool
    /// Instead of the row's own time.
    var time: Date?
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = 72

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(time ?? row.shownTime, format: .dateTime.hour().minute())
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: timeWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.subheadline)
                    .lineLimit(1)
                    .privacySensitive()
                if showsAlarmNote, let note = row.alarmNote {
                    Text(note)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(Theme.widgetSecondary)
                        .accessibilityHidden(true) // the symbol says it
                }
            }
            Spacer(minLength: 0)
            Image(systemName: row.alarm.symbol)
                .font(.caption)
                .foregroundStyle(row.alarm.color)
                .accessibilityLabel(row.alarmLabel)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension WidgetContent.Alarm {
    /// On a plain card.
    var color: Color { isVerified ? Theme.accent : self == .missing ? Theme.warning : Theme.widgetSecondary }
}

private struct StatusLine: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// Any problem first, then always the age of the data.
private struct Footer: View {
    let content: WidgetContent
    let secondary: Color
    let warning: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let notice = content.notice {
                StatusLine(symbol: notice.symbol, text: notice.text)
                    .fontWeight(.semibold)
                    .foregroundStyle(warning)
            }
            content.ageText
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(secondary)
        }
        .font(.caption2)
    }
}

private struct NotSyncedView: View {
    var body: some View {
        Image(systemName: "bell.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
        Text("Open Schedule Siren to check your calendar").font(.subheadline.weight(.semibold))
    }
}
