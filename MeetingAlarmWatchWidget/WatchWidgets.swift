import MeetingAlarmCore
import SwiftUI
import WidgetKit

/// In a corner of the watch face: the bell, with the start along the edge.
struct WatchCorner: View {
    let entry: MeetingEntry

    var body: some View {
        if let notice = entry.content?.notice, let silence = notice.silence {
            symbol(notice.symbol, label: silence).widgetLabel(silence)
        } else if let next = entry.content?.rows.first {
            symbol(next.alarm.symbol, label: next.alarmLabel)
                .widgetLabel { Text("\(next.shownTime, format: .dateTime.hour().minute()) \(next.countdown(from: entry.date))") }
        } else if entry.content != nil {
            symbol("calendar", label: "Calendar").widgetLabel("No more meetings")
        } else {
            symbol("arrow.triangle.2.circlepath", label: "Sync").widgetLabel("Open app to sync")
        }
    }

    private func symbol(_ name: String, label: String) -> some View {
        Image(systemName: name).font(.title2).widgetAccentable().accessibilityLabel(label)
    }
}

struct NextTwoMeetingsWidget: Widget {
    static let kind = "NextTwoMeetingsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: MeetingProvider()) { entry in
            NextTwoMeetingsView(entry: entry)
                .containerBackground(Theme.armedField.gradient, for: .widget)
                .widgetURL(refreshURL)
        }
        .configurationDisplayName("Next Two Meetings")
        .description("Your next two meetings today and whether their alarms are set.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct NextTwoMeetingsView: View {
    let entry: MeetingEntry

    var body: some View {
        if let content = entry.content, content.rows.count > 1 {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(content.rows.prefix(2)) { row in
                    HStack(spacing: 4) {
                        Image(systemName: row.alarm.symbol)
                            .font(.caption)
                            .frame(width: 18)
                            .widgetAccentable()
                            .accessibilityLabel(row.alarmLabel)
                        Text(row.shownTime, format: .dateTime.hour().minute())
                            .fontWeight(.semibold).monospacedDigit().fixedSize()
                        Text(row.title).privacySensitive()
                    }
                    .font(.footnote)
                    .lineLimit(1)
                }
                (content.notice.map { Text($0.text) } ?? content.ageText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LockScreenRectangular(entry: entry)
        }
    }
}
