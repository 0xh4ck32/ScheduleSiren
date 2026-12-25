import MeetingAlarmCore
import SwiftUI

/// Today's meetings and their alarms (WR-03), pause (WR-04), and how old the
/// data is (WR-07).
struct TodayView: View {
    @ObservedObject var model: WatchModel
    @State private var isChoosingPause = false
    @State private var isPickingPauseEnd = false

    var body: some View {
        NavigationStack(path: $model.path) {
            // Meetings start and data ages while the app is open.
            TimelineView(.everyMinute) { context in
                content(now: context.date)
            }
            .navigationTitle("Today")
            .navigationDestination(for: String.self) { MeetingView(model: model, id: $0) }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let state = model.state, let today = WidgetContent(state: state, now: now, groupsSharedAlarms: false) {
            List {
                if let notice = today.notice {
                    NoticeRow(notice: notice)
                    if case .paused = notice { pauseButton(notice) }
                }
                ForEach(state.inProgress(at: now).filter { meeting in !today.rows.contains { $0.id == meeting.id } }) { meeting in
                    NavigationLink(value: meeting.id) {
                        MeetingLabel(title: meeting.title ?? AlarmTitleComposer.genericTitle, time: Text("Now"), symbol: "video.fill", note: "Join")
                    }
                }
                ForEach(today.rows) { row in
                    NavigationLink(value: row.id) {
                        MeetingLabel(
                            title: row.title, time: Text(row.shownTime, format: .dateTime.hour().minute()),
                            symbol: row.alarm.symbol, note: row.alarmNote, alarm: row.alarm,
                            isPending: model.pendingAlarms[row.id] != nil)
                    }
                }
                if today.rows.isEmpty {
                    Text("No more meetings today").foregroundStyle(Theme.secondaryText).listRowBackground(Color.clear)
                }
                Section {
                    if case .paused = today.notice {} else { pauseButton(today.notice) }
                } footer: {
                    HStack(spacing: 4) {
                        // Not the live `ageText`: in this list it makes SwiftUI
                        // redraw without end, which froze the app.
                        Text("Checked \(today.age(at: now))")
                        if model.isRefreshing { ProgressView().frame(width: 14, height: 14) }
                    }
                }
            }
        } else {
            ContentUnavailableView(
                model.state?.needsSetup == true ? "Finish setup on your iPhone" : "Open Schedule Siren on your iPhone",
                systemImage: "iphone",
                description: Text("Your meetings then appear here."))
        }
    }

    @ViewBuilder
    private func pauseButton(_ notice: WidgetContent.Notice?) -> some View {
        if model.isChangingPause {
            HStack { ProgressView().frame(width: 20, height: 20); Text("Waiting for iPhone") }
                .foregroundStyle(Theme.secondaryText)
        } else if case .paused = notice {
            Button("Resume alarms", systemImage: "play.fill") { Task { await model.resume() } }
        } else {
            Button("Pause alarms", systemImage: "pause.fill") { isChoosingPause = true }
                .confirmationDialog("Pause all alarms?", isPresented: $isChoosingPause, titleVisibility: .visible) {
                    Button("For 1 hour") { pause(until: Date().addingTimeInterval(3600)) }
                    Button("For the rest of today") { pause(until: Calendar.current.dateInterval(of: .day, for: Date())?.end) }
                    Button("Until a date") { isPickingPauseEnd = true }
                    Button("Until I resume", role: .destructive) { pause(until: nil) }
                    Button("Cancel", role: .cancel) {}
                }
                .sheet(isPresented: $isPickingPauseEnd) { PauseUntilDateView { pause(until: $0) } }
        }
    }

    private func pause(until: Date?) { Task { await model.pause(until: until) } }
}

private struct NoticeRow: View {
    let notice: WidgetContent.Notice

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(notice.text, systemImage: notice.symbol).font(.headline).foregroundStyle(Theme.warning)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondaryText) }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String? {
        switch notice {
        case .paused(nil): "No meeting will ring until you resume."
        case .paused: "Later alarms stay set."
        case .needsAttention: "Check Schedule Siren on your iPhone."
        case .stale: "Your iPhone hasn't sent an update recently."
        }
    }
}

struct MeetingLabel: View {
    let title: String
    let time: Text
    let symbol: String
    var note: String?
    var alarm: WidgetContent.Alarm?
    var isPending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if isPending {
                    ProgressView().frame(width: 16, height: 16)
                } else {
                    Image(systemName: symbol).foregroundStyle(symbolColor).accessibilityHidden(note != nil)
                        .accessibilityLabel("Alarm at start")
                }
                time.font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
            }
            Text(title).lineLimit(2)
            if isPending {
                Text("Waiting for iPhone").font(.footnote).foregroundStyle(Theme.secondaryText)
            } else if let note {
                Text(note).font(.footnote).foregroundStyle(alarm == .missing || alarm == .unknown ? Theme.warning : Theme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbolColor: Color {
        switch alarm {
        case .verified, .snoozed: Theme.amber
        case .missing, .unknown: Theme.warning
        case .passed, .off: Theme.secondaryText
        case nil: Theme.accent
        }
    }
}
