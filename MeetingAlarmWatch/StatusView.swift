import MeetingAlarmCore
import SwiftUI

/// Whether the alarms are set, and a check on request. The
/// same facts as on the iPhone's own status page.
struct StatusView: View {
    @ObservedObject var model: WatchModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let state = model.state, let snapshot = state.snapshot { content(state, snapshot, now: context.date) }
        }
        .navigationTitle("Alarm status")
    }

    private func content(_ state: WatchState, _ snapshot: SyncSnapshot, now: Date) -> some View {
        List {
            Section("Alarms") {
                LabeledContent("Status", value: status(state, snapshot, now: now))
                LabeledContent("Alarms set", value: "\(snapshot.verifiedAlarmCount)")
                LabeledContent("Alarms not set", value: "\(snapshot.unscheduledCount)")
                if let end = snapshot.coverageEnd { LabeledContent("Alarms set through", value: end, format: .dateTime.month().day()) }
                LabeledContent("Alarms checked", value: snapshot.lastReconciliationAt?.formatted(.dateTime.hour().minute()) ?? "Not yet")
            }
            Section("Problems") {
                let problems = state.status?.problems ?? []
                if problems.isEmpty { Text("None.").foregroundStyle(Theme.secondaryText) }
                ForEach(problems, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.warning) }
            }
            Section {
                if model.isRefreshing {
                    WaitingRow()
                } else {
                    Button("Check now", systemImage: "arrow.triangle.2.circlepath") { Task { await model.check() } }
                }
            } footer: {
                Text("Your iPhone reads your calendar and confirms every alarm.")
            }
            if let pause = state.status?.pause, !pause.devices.isEmpty {
                Section("Your devices") { DeviceRows(overview: pause) }
            }
        }
    }

    private func status(_ state: WatchState, _ snapshot: SyncSnapshot, now: Date) -> String {
        switch WidgetContent(state: state, now: now)?.notice {
        case .offOnPhone: "Off on your iPhone"
        case .paused: SnapshotHealth.paused.text
        case .stale: SnapshotHealth.stale.text
        case .needsAttention: SnapshotHealth.needsAttention.text
        case nil: SnapshotHealth.healthy.text
        }
    }
}
