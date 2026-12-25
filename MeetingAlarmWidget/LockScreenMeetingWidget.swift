import MeetingAlarmCore
import SwiftUI
import WidgetKit

/// Next meeting's time and alarm status on the Lock Screen (FR-17). The
/// system tints these, so status is always a symbol plus words or shape.
struct LockScreenMeetingWidget: Widget {
    static let kind = "LockScreenMeetingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: MeetingProvider()) { entry in
            LockScreenWidgetView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(refreshURL)
        }
        .configurationDisplayName("Next Meeting")
        .description("Your next meeting today and whether its alarm is set.")
        #if os(watchOS)
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular, .accessoryCorner])
        #else
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular])
        #endif
    }
}

struct LockScreenWidgetView: View {
    let entry: MeetingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline: LockScreenInline(entry: entry)
        case .accessoryCircular: LockScreenCircular(entry: entry)
        #if os(watchOS)
        case .accessoryCorner: WatchCorner(entry: entry)
        #endif
        default: LockScreenRectangular(entry: entry)
        }
    }
}

struct LockScreenRectangular: View {
    let entry: MeetingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let content = entry.content {
                if let next = content.rows.first {
                    HStack(spacing: 4) {
                        Image(systemName: next.alarm.symbol).accessibilityLabel(next.alarmLabel)
                        Text(next.shownTime, format: .dateTime.hour().minute()).monospacedDigit()
                        next.countdown(from: entry.date).fontWeight(.regular)
                    }
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .widgetAccentable()
                    Text(next.title).lineLimit(1).privacySensitive()
                    status(content, next)
                        .font(.caption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(.secondary)
                } else {
                    Text("No more meetings").font(.headline).widgetAccentable()
                    (content.notice.map { Text($0.text) } ?? content.ageText).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Schedule Siren").font(.headline).widgetAccentable()
                Text("Open app to sync").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func status(_ content: WidgetContent, _ next: WidgetContent.Row) -> Text {
        if let notice = content.notice { return Text(notice.text) }
        guard let note = next.alarmNote else { return content.ageText }
        return next.alarm.isVerified ? Text("\(note) · \(content.age)") : Text(note)
    }
}

/// One line beside the date; the system shows one symbol and one text.
struct LockScreenInline: View {
    let entry: MeetingEntry

    var body: some View {
        if let content = entry.content {
            if let notice = content.notice, let silence = notice.silence {
                Label(silence, systemImage: notice.symbol)
            } else if let next = content.rows.first {
                Label("\(next.shownTime.formatted(.dateTime.hour().minute())) \(next.title)", systemImage: next.alarm.symbol)
                    .accessibilityValue(next.alarmLabel)
                    .privacySensitive()
            } else {
                Label("No more meetings", systemImage: "calendar")
            }
        } else {
            Label("Open app to sync", systemImage: "bell")
        }
    }
}

struct LockScreenCircular: View {
    let entry: MeetingEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                if let notice = entry.content?.notice, let silence = notice.silence {
                    Image(systemName: notice.symbol).accessibilityLabel(silence)
                } else if let next = entry.content?.rows.first {
                    Image(systemName: next.alarm.symbol)
                        .font(.caption)
                        .widgetAccentable()
                        .accessibilityLabel(next.alarmLabel)
                    // No room for "AM"; the time alone is unambiguous today.
                    Text(next.shownTime.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                } else {
                    Image(systemName: entry.content == nil ? "arrow.triangle.2.circlepath" : "calendar")
                        .accessibilityLabel(entry.content == nil ? "Open app to sync" : "No more meetings today")
                }
            }
            .padding(4)
        }
    }
}
