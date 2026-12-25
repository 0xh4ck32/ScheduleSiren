import MeetingAlarmCore
import SwiftUI

/// Whether the alarms are set, a check on request, and the test alarm. The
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
            testAlarm(state.status?.testAlarmAt.flatMap { $0 > now ? $0 : nil })
        }
    }

    private func testAlarm(_ date: Date?) -> some View {
        Section {
            if let date { LabeledContent("Test alarm", value: "Rings at \(date.formatted(.dateTime.hour().minute()))") }
            if model.isChangingTest {
                WaitingRow()
            } else if date != nil {
                Button("Cancel test alarm", role: .destructive) { Task { await model.setTestAlarm(false) } }
            } else {
                Button("Try a test alarm") { Task { await model.setTestAlarm(true) } }
            }
        } header: {
            Text("Test alarm")
        } footer: {
            Text("Rings on your iPhone and here in 2 minutes.")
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
