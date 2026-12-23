import MeetingAlarmCore
import SwiftUI

/// Sync health (PRD §5): last calendar read and verified reconciliation,
/// active coverage, pending issues, refresh action, concise guidance.
/// Honest by construction: separates "calendar read" from "alarm
/// verification" (FR-15) and states platform limits without promises.
struct SyncHealthView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    private var issues: [String] {
        // The same background-refresh failure can surface via both the
        // reconcile outcome and delivery issues; dedupe identical entries,
        // preserving order.
        var seen = Set<String>()
        return ((coordinator.outcome?.failures ?? []) + coordinator.deliveryIssues)
            .filter { seen.insert($0).inserted }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Status") {
                    LabeledContent("Health", value: healthText)
                    LabeledContent("Alarms set", value: "\(coordinator.outcome?.verifiedAlarmCount ?? 0)")
                    LabeledContent("Alarms not set", value: "\(coordinator.outcome?.unscheduledCount ?? 0)")
                    if let coverageEnd = coordinator.outcome?.coverageEnd {
                        LabeledContent("Alarms scheduled through", value: coverageEnd, format: .dateTime.month().day())
                    }
                }
                Section("Last completed") {
                    LabeledContent("Calendars checked", value: Self.time(coordinator.outcome?.lastCalendarReadAt))
                    LabeledContent("Alarms checked", value: Self.time(coordinator.outcome?.lastReconciliationAt))
                }
                Section("Pending issues") {
                    if issues.isEmpty {
                        Text("None.").foregroundStyle(.secondary)
                    } else {
                        ForEach(issues, id: \.self) { issue in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Theme.warning)
                                    .accessibilityHidden(true)
                                Text(issue)
                            }
                            .font(.subheadline)
                        }
                    }
                }
                Section {
                    Button {
                        Task { await coordinator.reconcile() }
                    } label: {
                        if coordinator.isReconciling {
                            ProgressView()
                        } else {
                            Label("Refresh now", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(coordinator.isReconciling)
                } header: {
                    Text("Refresh")
                } footer: {
                    Text("Refresh reads your calendar now and confirms every alarm is set. iOS decides when (if) background updates happen — this app never promises a fixed interval.")
                }
                Section("Guidance") {
                    Text("“Calendars checked” means your calendar was read just now. A calendar provider may still be updating in the background, so a meeting changed moments before it starts could be missed. Schedule Siren can't promise zero missed events.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .headerProminence(.increased)
            .navigationTitle("Alarm status")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private static func time(_ date: Date?) -> String {
        date?.formatted(.dateTime.hour().minute().second()) ?? "Not yet"
    }

    private var healthText: String {
        switch coordinator.outcome?.health {
        case .healthy: "Healthy"
        case .stale: "May be out of date"
        case .needsAttention: "Needs attention"
        case .paused: "Paused — alarms off (resume in Settings)"
        case nil: "Not checked yet"
        }
    }
}