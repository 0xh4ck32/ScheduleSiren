import MeetingAlarmCore
import SwiftUI

/// The iPhone's settings, changed there: the Watch rings with the iPhone and
/// has none of its own.
struct WatchSettingsView: View {
    @ObservedObject var model: WatchModel
    @State private var hasFailed = false

    var body: some View {
        Group {
            if let settings = model.settings {
                List {
                    if model.isChangingSettings { WaitingRow() }
                    Group {
                        phone
                        timing(settings)
                        ringing(settings)
                        meetings(settings)
                        allDay(settings)
                        privacy
                    }
                    .disabled(model.isChangingSettings)
                }
            } else if hasFailed {
                List {
                    Text("Your iPhone didn't answer. Bring it closer and try again.").foregroundStyle(Theme.secondaryText)
                    Button("Try again") { Task { await load() } }
                }
            } else {
                ProgressView("Asking your iPhone")
            }
        }
        .tint(Theme.switchOn)
        .navigationTitle("Settings")
        .task { await load() }
    }

    private func load() async {
        hasFailed = false
        hasFailed = await !model.loadSettings()
    }

    private var phone: some View {
        Section {
            Toggle("Ring alarms on your iPhone", isOn: model.setting(\.ringsOnPhone) { .ringsOnPhone($0) })
        } footer: {
            Text("Your Watch rings with your iPhone, so turning this off silences both. Your other devices keep ringing.")
        }
    }

    // MARK: Timing

    private func timing(_ settings: WatchSettings) -> some View {
        Section("Timing") {
            LeadTimePicker(title: "Alarm time", minutes: Binding(
                get: { settings.leadMinutes }, set: { change(.leadMinutes($0 ?? 0)) }))
            LeadTimePicker(title: "Second alarm", noneLabel: "Off", minutes: extra(0, settings))
            if !settings.extraLeadMinutes.isEmpty {
                LeadTimePicker(title: "Third alarm", noneLabel: "Off", minutes: extra(1, settings))
            }
            Toggle("Use each event's own alert times", isOn: model.setting(\.usesEventAlerts) { .usesEventAlerts($0) })
            NavigationLink("Times by calendar", value: WatchPage.calendarTimes)
        }
    }

    private func extra(_ index: Int, _ settings: WatchSettings) -> Binding<Int?> {
        Binding(
            get: { settings.extraLeadMinutes.indices.contains(index) ? settings.extraLeadMinutes[index] : nil },
            set: { minutes in
                change(.extraLeadMinutes(settings.extraLeadMinutes.replacingLead(at: index, with: minutes)))
            })
    }

    // MARK: Ringing

    private func ringing(_ settings: WatchSettings) -> some View {
        Section("When an alarm rings") {
            Picker("Sound", selection: model.setting(\.soundID) { .sound(id: $0) }) {
                ForEach(settings.sounds) { Text($0.name).tag($0.id) }
            }
            if settings.volumes.isEmpty {
                LabeledContent("Volume", value: "Set by iPhone")
            } else {
                Picker("Volume", selection: model.setting(\.volumeID) { .volume(id: $0) }) {
                    ForEach(settings.volumes) { Text($0.name).tag($0.id) }
                }
            }
            Picker("Snooze", selection: model.setting(\.snoozeMinutes) { .snoozeMinutes($0) }) {
                ForEach(settings.snoozeChoices, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
            }
            Picker("Button for video meetings", selection: model.setting(\.prefersJoinButton) { .prefersJoinButton($0) }) {
                Text("Snooze").tag(false)
                Text("Join").tag(true)
            }
        }
    }

    // MARK: Which meetings

    private func meetings(_ settings: WatchSettings) -> some View {
        Section {
            NavigationLink(value: WatchPage.calendars) {
                LabeledContent("Calendars", value: settings.usesAllCalendars ? "All" : "\(settings.calendars.filter(\.rings).count) of \(settings.calendars.count)")
            }
            NavigationLink(value: WatchPage.keywords) {
                LabeledContent("Excluded keywords", value: settings.keywords.isEmpty ? "None" : "\(settings.keywords.count)")
            }
            NavigationLink(value: WatchPage.alarmHours) {
                LabeledContent("Alarm hours", value: WorkingHoursPage.summary(settings.workingHours))
            }
            Toggle("Only meetings with other people", isOn: model.setting(\.requiresOtherAttendees) { .requiresOtherAttendees($0) })
            Toggle("Include tentative and unanswered", isOn: model.setting(\.includesTentative) { .includesTentative($0) })
            Toggle("Include events marked Free", isOn: model.setting(\.includesFreeEvents) { .includesFreeEvents($0) })
            if let isOn = settings.includesDeclined {
                Toggle("Include declined invitations", isOn: Binding(get: { isOn }, set: { change(.includesDeclined($0)) }))
            }
        } header: {
            Text("Which meetings ring")
        } footer: {
            Text(FilterText.events)
        }
    }

    @ViewBuilder
    private func allDay(_ settings: WatchSettings) -> some View {
        if let isOn = settings.includesAllDay, let minute = settings.allDayMinute {
            Section {
                Toggle("Include all-day events", isOn: Binding(get: { isOn }, set: { change(.includesAllDay($0)) }))
                if isOn { AllDayTimePicker(minute: Binding(get: { minute }, set: { change(.allDayMinute($0)) })) }
            } footer: {
                Text(FilterText.allDay)
            }
        }
    }

    private var privacy: some View {
        Section {
            Toggle("Show meeting titles in alarms and widgets", isOn: model.setting(\.showsTitles) { .showsTitles($0) })
        } header: {
            Text("Privacy")
        } footer: {
            Text("When off, alarms, widgets and this app on your Watch say “Meeting” instead. Permissions, problem reports and sharing pauses are set on your iPhone.")
        }
    }

    private func change(_ change: WatchSettingChange) { Task { await model.changeSetting(change) } }
}

struct CalendarChoices: View {
    @ObservedObject var model: WatchModel

    var body: some View {
        let settings = model.settings ?? WatchSettings()
        List {
            if model.isChangingSettings { WaitingRow() }
            Group {
                Section {
                    Toggle("Alarm for all calendars", isOn: model.setting(\.usesAllCalendars) { .allCalendars($0) })
                } footer: {
                    if !settings.usesAllCalendars, !settings.calendars.contains(where: \.rings) {
                        Text(FilterText.noCalendars).foregroundStyle(Theme.warning)
                    }
                }
                if !settings.usesAllCalendars {
                    CalendarSections(calendars: settings.calendars) { calendar in
                        Toggle(calendar.name, isOn: Binding(
                            get: { calendar.rings },
                            set: { isOn in Task { await model.changeSetting(.calendar(id: calendar.id, rings: isOn)) } }))
                    }
                }
            }
            .disabled(model.isChangingSettings)
        }
        .navigationTitle("Calendars")
    }
}

struct CalendarTimes: View {
    @ObservedObject var model: WatchModel

    var body: some View {
        List {
            if model.isChangingSettings { WaitingRow() }
            CalendarSections(calendars: model.settings?.calendars ?? []) { calendar in
                LeadTimePicker(title: calendar.name, noneLabel: "Default", minutes: Binding(
                    get: { calendar.leadMinutes },
                    set: { minutes in Task { await model.changeSetting(.calendarLead(id: calendar.id, minutes: minutes)) } }))
            }
            .disabled(model.isChangingSettings)
        }
        .navigationTitle("Times by calendar")
    }
}

/// One section for each account, in the iPhone's order.
private struct CalendarSections<Row: View>: View {
    let calendars: [WatchSettings.Calendar]
    @ViewBuilder let row: (WatchSettings.Calendar) -> Row

    private var accounts: [String] {
        calendars.map(\.account).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        ForEach(accounts, id: \.self) { account in
            Section(account) {
                ForEach(calendars.filter { $0.account == account }) { row($0) }
            }
        }
    }
}

struct Keywords: View {
    @ObservedObject var model: WatchModel
    @State private var new = ""

    var body: some View {
        List {
            if model.isChangingSettings { WaitingRow() }
            Section {
                ForEach(model.settings?.keywords ?? [], id: \.self) { keyword in
                    HStack {
                        Text(keyword)
                        Spacer()
                        Button("Remove \(keyword)", systemImage: "trash") { Task { await model.changeSetting(.removeKeyword(keyword)) } }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.warning)
                    }
                }
                TextField("Add a keyword", text: $new)
                    .onSubmit {
                        let keyword = new.trimmingCharacters(in: .whitespaces)
                        new = ""
                        guard !keyword.isEmpty else { return }
                        Task { await model.changeSetting(.addKeyword(keyword)) }
                    }
            } footer: {
                Text(FilterText.keywords)
            }
            .disabled(model.isChangingSettings)
        }
        .navigationTitle("Excluded keywords")
    }
}
