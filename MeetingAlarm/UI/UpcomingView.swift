import MeetingAlarmCore
import SwiftUI

/// Upcoming (PRD §5): chronological view of the remaining scheduling
/// horizon with status — including an explanation for every excluded
/// event (FR-04: exclusions are explainable, not silent).
///
/// Compact width shows the list and opens details in a sheet; regular
/// width (foldable unfolded) keeps both side by side.
struct UpcomingView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheetLine: AgendaLine?
    @State private var selectedID: String?
    @State private var topDay = TopDay()
    /// The day tapped in the strip, until the user scrolls on. The last days
    /// can't reach the top of the list, so `topDay` alone would miss them.
    @State private var pickedDay: Date?

    private var lines: [AgendaLine] { coordinator.outcome?.lines ?? [] }
    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var hasPermissions: Bool { coordinator.calendarAccessGranted && coordinator.alarmAuthorized }

    var body: some View {
        NavigationStack {
            // Re-evaluated each minute, so a meeting that starts or ends
            // changes without waiting for a refresh.
            EveryMinute { now in
                let agenda = UpcomingAgenda(lines: lines, now: now)
                // The same list in both widths, so folding or unfolding
                // keeps the scroll position.
                HStack(spacing: 0) {
                    // Lists side by side drop the margin where they meet.
                    list(agenda)
                        .padding(.trailing, isRegular ? 16 : 0)
                        .frame(maxWidth: isRegular ? 440 : .infinity)
                    if isRegular {
                        Divider()
                        detailPane(agenda).padding(.leading, 16)
                    }
                }
                .background(Color(.systemGroupedBackground))
            }
            .headerProminence(.increased)
            .navigationTitle("Upcoming")
            .toolbar {
                AlarmToolbar(coordinator: coordinator)
            }
            .sheet(item: $sheetLine) { line in
                MeetingDetailsSheet(line: line, coordinator: coordinator)
            }
            // Unfolding with the sheet open moves the meeting to the pane.
            .onChange(of: isRegular) { _, isRegular in
                guard isRegular, let line = sheetLine else { return }
                selectedID = line.id
                sheetLine = nil
            }
        }
        .environment(\.alarmsAreOff, !coordinator.settings.ringsOnThisDevice)
    }

    // MARK: - List

    private func list(_ agenda: UpcomingAgenda) -> some View {
        ScrollViewReader { proxy in
            List {
                AlarmStatusSections(coordinator: coordinator)
                if agenda.isEmpty {
                    emptyState
                } else {
                    ForEach(agenda.entries) { entry in
                        switch entry {
                        case .day(let day): daySection(day, agenda)
                        case .empty(let dates): emptySection(dates, agenda)
                        }
                    }
                }
                if let checked = coordinator.outcome?.lastReconciliationAt {
                    Section {} footer: {
                        Text("Alarms last checked at \(checked.formatted(.dateTime.hour().minute()))")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .listSectionSpacing(.compact)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { pickedDay = nil }
            }
            .refreshable { await coordinator.reconcile() }
            .topBar {
                // During an open-ended pause nothing rings on any day.
                if !agenda.isEmpty, coordinator.settings.ringsOnThisDevice, !coordinator.isPaused || coordinator.pausedUntil != nil {
                    WeekStrip(agenda: agenda, pickedDay: pickedDay, topDay: topDay) { date in
                        guard let id = agenda.entryID(for: date) else { return }
                        pickedDay = date
                        // The first pass estimates the height of rows it
                        // hasn't drawn yet; at the second they are known.
                        if reduceMotion {
                            proxy.scrollTo(id, anchor: .top)
                            Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                proxy.scrollTo(id, anchor: .top)
                            }
                        } else {
                            withAnimation {
                                proxy.scrollTo(id, anchor: .top)
                            } completion: {
                                withAnimation { proxy.scrollTo(id, anchor: .top) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The day's title is a row of its own: a list can scroll to a row but
    /// not to a section header.
    @ViewBuilder
    private func daySection(_ day: AgendaDay, _ agenda: UpcomingAgenda) -> some View {
        Section {
            // Side by side, the largest text would break "Tomorrow" in two.
            let isLarge = typeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                Text(day.title(now: agenda.now))
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(day.date, format: .dateTime.month().day())
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .id(day.date)
            .tracked(by: topDay, id: "title \(day.date)", date: day.date)
            .listRowInsets(.vertical, 0)
            .listRowBackground(Color.clear)
        }
        .listSectionSpacing(0)
        Section {
            ForEach(day.lines) { line in
                AgendaRowView(
                    line: line,
                    now: agenda.now,
                    onToggleAlarm: { enabled in
                        Task { await coordinator.setAlarmEnabled(enabled, for: line.id) }
                    },
                    onJoin: coordinator.join,
                    onTap: { open(line) }
                )
                .accessibilityAddTraits(isShownInPane(line, agenda) ? .isSelected : [])
                .tracked(by: topDay, id: line.id, date: day.date)
                .listRowInsets(.vertical, 6)
                .listRowBackground(isShownInPane(line, agenda) ? Theme.selectedRow : nil)
            }
        }
    }

    private func emptySection(_ dates: [Date], _ agenda: UpcomingAgenda) -> some View {
        Section {
            Text(agenda.emptyText(dates))
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .id(dates[0])
                .tracked(by: topDay, id: "empty \(dates[0])", date: dates[0])
                .listRowInsets(.vertical, 0)
                .listRowBackground(Color.clear)
        }
    }

    /// "No meetings" is only said after a successful calendar read.
    @ViewBuilder
    private var emptyState: some View {
        if let outcome = coordinator.outcome {
            if outcome.lastCalendarReadAt != nil {
                Text("No meetings in the next 7 days.").foregroundStyle(Theme.secondaryText)
            } else if hasPermissions, outcome.failures.isEmpty { // else shown above
                Text("Your meetings couldn't be loaded. Please try again.")
                    .foregroundStyle(Theme.warning)
            }
        } else if hasPermissions {
            Text("Refresh to load your meetings.").foregroundStyle(Theme.secondaryText)
        }
    }

    // MARK: - Details

    private func shownLine(_ agenda: UpcomingAgenda) -> AgendaLine? {
        agenda.days.flatMap(\.lines).first { $0.id == selectedID } ?? agenda.firstMeeting
    }

    private func isShownInPane(_ line: AgendaLine, _ agenda: UpcomingAgenda) -> Bool {
        isRegular && shownLine(agenda)?.id == line.id
    }

    private func open(_ line: AgendaLine) {
        if isRegular { selectedID = line.id } else { sheetLine = line }
    }

    @ViewBuilder
    private func detailPane(_ agenda: UpcomingAgenda) -> some View {
        if let line = shownLine(agenda) {
            MeetingDetailsList(line: line, now: agenda.now, coordinator: coordinator)
                .id(line.id)
        } else {
            Color(.systemGroupedBackground).ignoresSafeArea()
        }
    }
}

private extension View {
    func topBar(@ViewBuilder content: () -> some View) -> some View {
        modifier(TopBar(bar: content()))
    }
}

/// Stays above the list and hides the rows that scroll behind it.
private struct TopBar<Bar: View>: ViewModifier {
    let bar: Bar
    /// The large title has given way to the small one.
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        if #available(iOS 27, *) {
            // The soft effect lets rows show through.
            content
                .scrollEdgeEffectStyle(.hard, for: .top)
                .safeAreaBar(edge: .top, spacing: 0) { bar }
        } else {
            // iOS 26 blurs the large title above a `safeAreaBar`, and an
            // opaque navigation bar covers it.
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    bar
                        .frame(maxWidth: .infinity)
                        .background(Color(.systemGroupedBackground), ignoresSafeAreaEdges: .horizontal)
                }
                .toolbarBackground(Color(.systemGroupedBackground), for: .navigationBar)
                .toolbarBackgroundVisibility(isScrolled ? .visible : .hidden, for: .navigationBar)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 8 } action: {
                    isScrolled = $1
                }
        }
    }
}
