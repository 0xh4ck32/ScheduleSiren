import MeetingAlarmCore
import SwiftUI

/// One meeting: its alarm (WR-04) and Join on the iPhone (WR-05).
struct MeetingView: View {
    @ObservedObject var model: WatchModel
    let id: String

    @State private var isJoining = false
    @State private var joinText: String?

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
        // Handoff: the iPhone offers to continue, and opens the link itself.
        .userActivity(WatchState.joinActivity, isActive: isJoining) { activity in
            activity.title = "Join meeting"
            activity.userInfo = [WatchState.joinActivityID: id]
            activity.isEligibleForHandoff = true
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let today = model.state.flatMap { WidgetContent(state: $0, now: now, groupsSharedAlarms: false) }
        let row = today?.rows.first { $0.id == id }
        let current = model.state?.inProgress(at: now).first { $0.id == id }
        if row == nil, current == nil {
            Text("This meeting is over or no longer in your calendar.").foregroundStyle(Theme.secondaryText)
        } else {
            List {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row?.title ?? current?.title ?? AlarmTitleComposer.genericTitle).font(.headline)
                    if let start = row?.start ?? current?.start {
                        Text(start, format: .dateTime.hour().minute()).foregroundStyle(Theme.secondaryText)
                    }
                }
                .listRowBackground(Color.clear)
                if model.state?.canJoin(id) == true { joinSection }
                if let row { alarmSection(row, notice: today?.notice) }
            }
        }
    }

    private var joinSection: some View {
        Section {
            Button("Join on iPhone", systemImage: "video.fill") { Task { await join() } }
                .disabled(isJoining && joinText == nil)
        } footer: {
            if let joinText { Text(joinText) }
        }
    }

    private func join() async {
        isJoining = true
        joinText = nil
        switch await model.join(id) {
        case .openedOnPhone:
            joinText = "Opened on your iPhone."
            isJoining = false
        case .linkGone:
            joinText = "The meeting link is no longer in your calendar."
            isJoining = false
        case .phoneNotInUse, .done, .failed, nil:
            joinText = "On your iPhone, open the App Switcher and tap Schedule Siren."
        }
    }

    @ViewBuilder
    private func alarmSection(_ row: WidgetContent.Row, notice: WidgetContent.Notice?) -> some View {
        let pending = model.pendingAlarms[id]
        Section {
            if case .paused = notice {
                // Changing it now would overwrite the user's own choice unseen.
                Text("Alarms are paused. Resume them to change this alarm.").foregroundStyle(Theme.secondaryText)
            } else {
                Toggle("Alarm", isOn: Binding(
                    get: { pending ?? (row.alarm != .off) },
                    set: { enabled in Task { await model.setAlarm(enabled, for: id) } }))
                    .tint(Theme.switchOn)
                    .disabled(pending != nil)
            }
        } footer: {
            Text(pending != nil ? "Waiting for iPhone" : row.alarmLabel)
        }
    }
}
