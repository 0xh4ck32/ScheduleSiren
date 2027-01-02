import MeetingAlarmCore
import SwiftUI

/// Today (PRD §5): the meetings that remain TODAY — next-meeting hero
/// card plus a concise list with per-meeting toggles and details.
///
/// Owner decision 2026-12-18: alarm coverage / sync health live in
/// Settings, not here. The Upcoming tab holds the full horizon.
///
/// Layout adapts to window size (PRD §5: "adapt to compact and expanded
/// window sizes, including foldable/large iPhone displays" — e.g. the Duo
/// unfolded). Compact width keeps the single-column list; regular width
/// (foldable unfolded / iPad) splits into a hero+status sidebar and the
/// agenda, using only the standard size-class environment — no
/// device-specific API.
struct TodayView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedLine: AgendaLine?

    private var lines: [AgendaLine] { coordinator.outcome?.lines ?? [] }

    var body: some View {
        NavigationStack {
            // Re-evaluated each minute so a meeting that has started leaves
            // the card without waiting for a refresh.
            EveryMinute { now in
                let agenda = TodayAgenda(lines: lines, now: now)
                if horizontalSizeClass == .regular {
                    regularBody(agenda)
                } else {
                    compactBody(agenda)
                }
            }
            .headerProminence(.increased)
            .navigationTitle("Today")
            .navigationSubtitle(Text(Date(), format: typeSize.isAccessibilitySize
                ? .dateTime.weekday(.abbreviated).month(.abbreviated).day() : .dateTime.weekday(.wide).month(.wide).day()))
            .toolbar {
                AlarmToolbar(coordinator: coordinator)
            }
            .sheet(item: $selectedLine) { line in
                MeetingDetailsSheet(line: line, coordinator: coordinator)
            }
        }
        .environment(\.alarmsAreOff, !coordinator.settings.ringsOnThisDevice)
    }

    // MARK: - Compact (single column — unchanged behavior)

    private func compactBody(_ agenda: TodayAgenda) -> some View {
        List {
            AlarmStatusSections(coordinator: coordinator)
            nextMeetingSection(agenda)
            remainingTodaySection(agenda)
            TodayOffers(coordinator: coordinator)
        }
    }

    // MARK: - Regular (foldable unfolded / iPad): hero sidebar + agenda

    private func regularBody(_ agenda: TodayAgenda) -> some View {
        HStack(spacing: 0) {
            // Left: next-meeting hero + status/permissions, capped to a
            // readable sidebar width.
            List {
                AlarmStatusSections(coordinator: coordinator)
                nextMeetingSection(agenda)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .padding(.trailing, 16)
            .frame(maxWidth: 400)

            Divider()

            // Right: the agenda, filling the remaining width.
            List {
                remainingTodaySection(agenda)
                TodayOffers(coordinator: coordinator)
            }
            .listStyle(.insetGrouped)
            .padding(.leading, 16)
        }
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Shared sections (reused by both layouts)

    /// The next-meeting card, with every meeting that starts then, when one that can ring remains today.
    @ViewBuilder
    private func nextMeetingSection(_ agenda: TodayAgenda) -> some View {
        if !agenda.next.isEmpty {
            Section {
                NextMeetingCard(lines: agenda.next, onToggleAlarm: { line, enabled in
                    Task { await coordinator.setAlarmEnabled(enabled, for: line.id) }
                }, onJoin: coordinator.join, onSelect: { selectedLine = $0 })
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
    }

    /// The rest of the day, with per-meeting toggles.
    private func remainingTodaySection(_ agenda: TodayAgenda) -> some View {
        Section {
            if agenda.rest.isEmpty {
                Text(emptyText(agenda))
                    .foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(agenda.rest) { line in
                    AgendaRowView(
                        line: line,
                        now: agenda.now,
                        onToggleAlarm: { enabled in
                            Task { await coordinator.setAlarmEnabled(enabled, for: line.id) }
                        },
                        onJoin: coordinator.join,
                        onTap: { selectedLine = line }
                    )
                    .listRowInsets(.vertical, 6)
                }
            }
        } header: {
            Text("Remaining today")
        } footer: {
            if let checked = coordinator.outcome?.lastReconciliationAt {
                Text("Alarms last checked at \(checked.formatted(.dateTime.hour().minute()))")
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func emptyText(_ agenda: TodayAgenda) -> String {
        // Nothing went wrong: the section above says what to allow.
        switch (coordinator.calendarAccessGranted, coordinator.alarmAuthorized) {
        case (false, false): return "Allow calendar access and alarms to see your meetings."
        case (false, true): return "Allow calendar access to see your meetings."
        case (true, false): return "Allow alarms to see your meetings."
        case (true, true): break
        }
        if coordinator.outcome == nil { return coordinator.isReconciling ? "Checking your calendar…" : "Refresh to load your agenda." }
        if coordinator.outcome?.lastCalendarReadAt == nil { return "Your meetings couldn't be loaded." }
        if !agenda.next.isEmpty { return "Nothing else today." }
        return "No meetings left today. See Upcoming for the days ahead."
    }
}
