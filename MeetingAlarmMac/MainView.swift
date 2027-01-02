import MeetingAlarmCore
import SwiftUI

/// The window: Today and Upcoming as on an unfolded iPhone.
struct MainView: View {
    enum Page { case today, upcoming }

    @ObservedObject var coordinator: MacCoordinator
    @State var page = Page.today
    @State private var selectedID: String?
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        TabView(selection: $page) {
            Tab("Today", systemImage: "sun.max", value: Page.today) { TodayPage(coordinator: coordinator) }
            Tab("Upcoming", systemImage: "calendar", value: Page.upcoming) { UpcomingPage(coordinator: coordinator, selectedID: $selectedID) }
        }
        .tabViewStyle(.sidebarAdaptable)
        .toolbar {
            ToolbarItemGroup {
                if !coordinator.isPaused, coordinator.settings.alertsOnMac { PauseMenu { end in Task { await coordinator.setPaused(true, until: end) } } }
                RefreshButton(label: "Check calendar now") { await coordinator.check() }
                Button { openSettings() } label: { Label("Settings", systemImage: "gearshape") }
                    .help("Settings")
            }
        }
        .tint(Theme.accent)
        .environment(\.alarmsAreOff, !coordinator.settings.alertsOnMac)
        .frame(minWidth: 860, minHeight: 480)
        .onAppear { Task { await coordinator.check() } }
        // Also when this window opens because of the click.
        .onChange(of: coordinator.requestedMeetingID, initial: true) { _, id in
            guard let id else { return }
            selectedID = id
            page = .upcoming
            coordinator.requestedMeetingID = nil
        }
    }
}

/// The next meeting beside the rest of the day.
struct TodayPage: View {
    @ObservedObject var coordinator: MacCoordinator
    @State private var selected: AgendaLine?

    var body: some View {
        let agenda = TodayAgenda(lines: coordinator.outcome?.lines ?? [], now: coordinator.now)
        HStack(spacing: 0) {
            if !agenda.next.isEmpty {
                ScrollView {
                    VStack(spacing: 12) {
                        NoticeCard(coordinator: coordinator)
                        NextMeetingCard(
                            lines: agenda.next,
                            onToggleAlarm: { line, isOn in Task { await coordinator.setAlarmEnabled(isOn, for: line.id) } },
                            onJoin: coordinator.join, onSelect: { selected = $0 })
                    }
                    .padding(20)
                }
                .frame(width: 340)
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if agenda.next.isEmpty { NoticeCard(coordinator: coordinator) }
                    Text("Remaining today").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if agenda.rest.isEmpty {
                        if let text = emptyText(agenda) { Text(text).foregroundStyle(Theme.secondaryText) }
                    } else {
                        MeetingCard(lines: agenda.rest, now: agenda.now, coordinator: coordinator) { selected = $0 }
                    }
                    CheckedText(coordinator: coordinator)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.page)
        .navigationTitle("Today")
        .navigationSubtitle(Text(coordinator.now, format: .dateTime.weekday(.wide).month(.wide).day()))
        .sheet(item: $selected) { line in
            VStack(spacing: 0) {
                MeetingDetailsList(line: line, now: coordinator.now, coordinator: coordinator)
                HStack {
                    Spacer()
                    Button("Done") { selected = nil }.keyboardShortcut(.defaultAction)
                }
                .padding()
            }
            .frame(width: 440, height: 600)
            .background(Theme.page)
        }
    }

    /// nil when the calendar was never read: the notices say why.
    private func emptyText(_ agenda: TodayAgenda) -> String? {
        if coordinator.outcome?.lastCalendarReadAt == nil { return nil }
        return agenda.next.isEmpty ? "No meetings left today. See Upcoming for the days ahead." : "Nothing else today."
    }
}

/// The next 7 days beside the details of one meeting.
struct UpcomingPage: View {
    @ObservedObject var coordinator: MacCoordinator
    @Binding var selectedID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var topDay = TopDay()
    /// The day clicked in the strip, until the user scrolls on.
    @State private var pickedDay: Date?

    var body: some View {
        let agenda = UpcomingAgenda(lines: coordinator.outcome?.lines ?? [], now: coordinator.now)
        let shown = agenda.days.flatMap(\.lines).first { $0.id == selectedID } ?? agenda.firstMeeting
        HStack(spacing: 0) {
            list(agenda, shown)
            if let shown {
                Divider()
                MeetingDetailsList(line: shown, now: agenda.now, coordinator: coordinator)
                    .id(shown.id)
                    .frame(width: 340)
            }
        }
        .background(Theme.page)
        .navigationTitle("Upcoming")
        .navigationSubtitle("Next 7 days")
    }

    private func list(_ agenda: UpcomingAgenda, _ shown: AgendaLine?) -> some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !agenda.isEmpty {
                    WeekStrip(agenda: agenda, pickedDay: pickedDay, topDay: topDay) { date in
                        guard let id = agenda.entryID(for: date) else { return }
                        pickedDay = date
                        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: .top) }
                    }
                    .padding(.top, 12)
                    Divider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        NoticeCard(coordinator: coordinator)
                        if agenda.isEmpty {
                            if coordinator.outcome?.lastCalendarReadAt != nil {
                                Text("No meetings in the next 7 days.").foregroundStyle(Theme.secondaryText)
                            }
                        } else {
                            ForEach(agenda.entries) { entry($0, agenda, shown) }
                        }
                        CheckedText(coordinator: coordinator)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { pickedDay = nil }
                }
            }
        }
    }

    @ViewBuilder
    private func entry(_ entry: UpcomingAgenda.Entry, _ agenda: UpcomingAgenda, _ shown: AgendaLine?) -> some View {
        switch entry {
        case .day(let day):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(day.title(now: agenda.now)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(day.date, format: .dateTime.month().day()).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                MeetingCard(lines: day.lines, now: agenda.now, selectedID: shown?.id, coordinator: coordinator) { selectedID = $0.id }
            }
            .tracked(by: topDay, id: "\(day.date)", date: day.date)
        case .empty(let dates):
            Text(agenda.emptyText(dates))
                .foregroundStyle(Theme.secondaryText)
                .tracked(by: topDay, id: "\(dates[0])", date: dates[0])
        }
    }
}

// MARK: - Parts of both pages

/// Meetings as rows on one card.
private struct MeetingCard: View {
    let lines: [AgendaLine]
    let now: Date
    var selectedID: String?
    let coordinator: MacCoordinator
    let onSelect: (AgendaLine) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(lines) { line in
                if line.id != lines.first?.id { Divider().padding(.leading, 14) }
                AgendaRowView(
                    line: line, now: now,
                    onToggleAlarm: { isOn in Task { await coordinator.setAlarmEnabled(isOn, for: line.id) } },
                    onJoin: coordinator.join, onTap: { onSelect(line) })
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(line.id == selectedID ? Theme.selectedRow : .clear)
                .accessibilityAddTraits(line.id == selectedID ? .isSelected : [])
            }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct NoticeCard: View {
    let coordinator: MacCoordinator

    var body: some View {
        VStack(spacing: 0) {
            MacNotices(coordinator: coordinator)
            SilentAlerts(coordinator: coordinator)
            ReportQuestion(coordinator: coordinator)
        }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct CheckedText: View {
    @ObservedObject var coordinator: MacCoordinator

    var body: some View {
        if let checked = coordinator.outcome?.lastCalendarReadAt {
            Text("Calendar last checked at \(checked.formatted(.dateTime.hour().minute()))")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}
