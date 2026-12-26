import MeetingAlarmCore
import SwiftUI

/// Today's meetings and their alarms (WR-03), pause (WR-04), how old the data
/// is (WR-07), and the way to everything else.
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
            .navigationDestination(for: WatchPage.self) { page in
                switch page {
                case .meeting(let id): MeetingView(model: model, id: id)
                case .upcoming: UpcomingView(model: model)
                case .status: StatusView(model: model)
                case .settings: WatchSettingsView(model: model)
                case .calendars: CalendarChoices(model: model)
                case .calendarTimes: CalendarTimes(model: model)
                case .keywords: Keywords(model: model)
                case .alarmHours:
                    WorkingHoursPage(hours: model.setting(\.workingHours) { .workingHours($0) }).disabled(model.isChangingSettings)
                }
            }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let state = model.state, let agenda = WatchAgenda(state: state, now: now) {
            List {
                if let notice = agenda.content.notice { noticeSection(notice, pause: state.status?.pause) }
                if !agenda.next.isEmpty {
                    Section(now.formatted(.dateTime.weekday(.wide).month().day())) {
                        ForEach(agenda.next) { row in
                            NextMeetingRow(row: row, now: now, isPending: model.pendingAlarms[row.id] != nil)
                        }
                    }
                }
                if agenda.next.isEmpty || !agenda.rest.isEmpty || !agenda.running.isEmpty {
                    Section("Remaining today") {
                        ForEach(agenda.running) { meeting in
                            NavigationLink(value: WatchPage.meeting(meeting.id)) {
                                MeetingLabel(title: meeting.title ?? AlarmTitleComposer.genericTitle, time: Text("Now"), symbol: "video.fill", note: "Join")
                            }
                        }
                        AgendaRows(model: model, items: agenda.rest)
                        if agenda.next.isEmpty, agenda.rest.isEmpty {
                            Text("No meetings left today").foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                Section {
                    NavigationLink(value: WatchPage.upcoming) { Label("Upcoming", systemImage: "calendar") }
                    NavigationLink(value: WatchPage.status) { Label("Alarm status", systemImage: "checkmark.shield") }
                    NavigationLink(value: WatchPage.settings) { Label("Settings", systemImage: "gearshape") }
                }
                Section {
                    if agenda.content.notice?.silence == nil { pauseButton }
                } footer: {
                    HStack(spacing: 4) {
                        // Not the live `ageText`: in this list it makes SwiftUI
                        // redraw without end, which froze the app.
                        Text("Checked \(agenda.content.age(at: now))")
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
    private func noticeSection(_ notice: WidgetContent.Notice, pause: PauseOverview?) -> some View {
        Section {
            NoticeRow(notice: notice, ringingWarning: pause?.ringingWarning)
            switch notice {
            case .paused:
                if let pause { DeviceRows(overview: pause) }
                if model.isChangingPause {
                    WaitingRow()
                } else {
                    Button("Resume", systemImage: "play.fill") { Task { await model.resume() } }
                }
            case .offOnPhone:
                if model.isChangingSettings {
                    WaitingRow()
                } else {
                    Button("Turn on", systemImage: "bell.fill") { Task { await model.changeSetting(.ringsOnPhone(true)) } }
                }
            case .needsAttention, .stale:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var pauseButton: some View {
        if model.isChangingPause {
            WaitingRow()
        } else {
            Button("Pause alarms", systemImage: "pause.fill") { isChoosingPause = true }
                .confirmationDialog("Pause all alarms?", isPresented: $isChoosingPause, titleVisibility: .visible) {
                    Button("For 1 hour") { pause(until: Date().addingTimeInterval(3600)) }
                    Button("For the rest of today") { pause(until: Calendar.current.dateInterval(of: .day, for: Date())?.end) }
                    Button("Until a date…") { isPickingPauseEnd = true }
                    Button("Until I resume", role: .destructive) { pause(until: nil) }
                    Button("Cancel", role: .cancel) {}
                }
                .sheet(isPresented: $isPickingPauseEnd) { PauseUntilDateView { pause(until: $0) } }
        }
    }

    private func pause(until: Date?) { Task { await model.pause(until: until) } }
}

/// The days after today, with the reason beside each meeting that won't ring.
struct UpcomingView: View {
    @ObservedObject var model: WatchModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let agenda = model.state.flatMap({ WatchAgenda(state: $0, now: context.date) }) {
                List {
                    ForEach(agenda.later) { day in
                        Section(WidgetContent.Day(date: day.date, daysAhead: day.daysAhead, rows: []).name) {
                            AgendaRows(model: model, items: day.items)
                        }
                    }
                    if agenda.later.isEmpty {
                        // Old data can't tell.
                        Text(agenda.content.knowsComingDays ? "No meetings in the next 7 days" : "Open Schedule Siren on your iPhone to check the coming days.")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .navigationTitle("Upcoming")
    }
}

/// "Waiting for iPhone": a change counts only once the iPhone has made it.
struct WaitingRow: View {
    var body: some View {
        HStack { ProgressView().frame(width: 20, height: 20); Text("Waiting for iPhone") }
            .foregroundStyle(Theme.secondaryText)
    }
}

/// Each device and whether it is paused.
struct DeviceRows: View {
    let overview: PauseOverview

    var body: some View {
        ForEach(overview.devices) { device in
            HStack(spacing: 8) {
                PauseDeviceIcon(device: device)
                VStack(alignment: .leading, spacing: 0) {
                    Text(device.name)
                    Text(device.sign.text)
                        .font(.footnote)
                        .foregroundStyle(device.sign == .mayRing ? Theme.warning : Theme.secondaryText)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(device.label)
        }
    }
}

struct NoticeRow: View {
    let notice: WidgetContent.Notice
    /// "iPad may still ring…", up here because the devices are further down.
    var ringingWarning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: notice.symbol).font(.headline).foregroundStyle(Theme.warning)
            Text(detail).font(.footnote).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch notice {
        case .paused(let end): PauseText.title(until: end)
        case .offOnPhone: "Alarms are off on your iPhone"
        case .needsAttention, .stale: notice.text
        }
    }

    var detail: String {
        switch notice {
        case .paused(let end): ringingWarning ?? PauseText.detail(until: end)
        case .offOnPhone: "No meeting will ring here or on your iPhone."
        case .needsAttention: "Alarm status says what is wrong."
        case .stale: "Your iPhone hasn't sent an update recently."
        }
    }
}

/// The next meeting on the indigo card that means "this will ring".
private struct NextMeetingRow: View {
    let row: WidgetContent.Row
    let now: Date
    let isPending: Bool

    private var isArmed: Bool {
        switch row.alarm {
        case .verified, .snoozed: !isPending
        case .passed, .off, .paused, .missing, .unknown: false
        }
    }

    var body: some View {
        NavigationLink(value: WatchPage.meeting(row.id)) {
            VStack(alignment: .leading, spacing: 2) {
                // Plain text that changes with the list: live text froze it.
                Text("\(row.isSnoozed ? "Rings again in" : "In") \(MenuBarText.countdown(to: row.shownTime, now: now))")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(isArmed ? Color.white : Color.primary)
                MeetingLabel(
                    title: row.title, time: Text(row.start, format: .dateTime.hour().minute()), symbol: row.alarm.symbol,
                    note: row.alarmNote, alarm: row.alarm, isPending: isPending, secondary: isArmed ? Theme.armedSecondary : Theme.secondaryText)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
        .listRowBackground(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isArmed ? Theme.armedField : Theme.card))
    }
}

/// Meetings that ring, and those that don't with the reason.
private struct AgendaRows: View {
    @ObservedObject var model: WatchModel
    let items: [WatchAgenda.Item]

    var body: some View {
        ForEach(items) { item in
            NavigationLink(value: WatchPage.meeting(item.id)) {
                switch item {
                case .meeting(let row):
                    MeetingLabel(
                        title: row.title, time: Text(row.shownTime, format: .dateTime.hour().minute()),
                        symbol: row.alarm.symbol, note: row.alarmNote, alarm: row.alarm, isPending: model.pendingAlarms[row.id] != nil)
                case .skipped(let meeting):
                    MeetingLabel(
                        title: meeting.title ?? AlarmTitleComposer.genericTitle,
                        time: meeting.reason == .allDay ? Text("All day") : Text(meeting.start, format: .dateTime.hour().minute()),
                        symbol: "bell.slash", note: meeting.reason == .allDay ? "No alarm" : meeting.reason.rowText, alarm: .off)
                }
            }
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
    var secondary = Theme.secondaryText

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
                Text("Waiting for iPhone").font(.footnote).foregroundStyle(secondary)
            } else if let note {
                Text(note).font(.footnote).foregroundStyle(alarm == .missing || alarm == .unknown ? Theme.warning : secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbolColor: Color {
        switch alarm {
        case .verified, .snoozed: Theme.amber
        case .missing, .unknown: Theme.warning
        case .passed, .off, .paused: Theme.secondaryText
        case nil: Theme.accent
        }
    }
}
