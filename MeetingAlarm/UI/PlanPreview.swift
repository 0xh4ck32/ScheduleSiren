import MeetingAlarmCore
import SwiftUI

// Parts of the first setup that the iPhone and Mac apps share.

/// Setup starts with every calendar on, so nothing is missed by accident.
/// Calendars somebody already chose stay as they are.
struct SetupCalendars: Equatable {
    let all: Set<String>
    /// nil means all calendars, also ones added later.
    let saved: [String]?
    var selected: Set<String>

    init(choices: [CalendarService.CalendarChoice] = [], saved: [String]? = nil) {
        all = Set(choices.map(\.id))
        self.saved = saved
        selected = saved.map { Set($0) } ?? all
    }

    var usesAll: Bool { all.isSubset(of: selected) }
    var isEmpty: Bool { all.isDisjoint(with: selected) }

    var summary: String { usesAll ? "All" : "\(all.intersection(selected).count) of \(all.count)" }

    /// What to save.
    var result: [String]? {
        if let saved, Set(saved) == selected { return saved }
        return usesAll ? nil : Array(selected)
    }
}

/// One switch for each calendar, by account.
struct CalendarSwitches: View {
    let choices: [CalendarService.CalendarChoice]
    @Binding var selected: Set<String>

    var body: some View {
        ForEach(CalendarService.CalendarAccount.group(choices)) { account in
            Section(account.name) {
                ForEach(account.calendars) { calendar in
                    Toggle(isOn: Binding(
                        get: { selected.contains(calendar.id) },
                        set: { if $0 { selected.insert(calendar.id) } else { selected.remove(calendar.id) } }
                    )) {
                        CalendarChoiceLabel(choice: calendar)
                    }
                    .tint(Theme.switchOn)
                    .accessibilityLabel("\(calendar.displayTitle), \(calendar.detail)")
                }
            }
        }
    }
}

/// What the next 7 days would be like with the chosen settings.
struct PlanPreview: View {
    let plan: [AgendaLine]
    let hasFailed: Bool
    /// Alarms are allowed.
    let willRing: Bool

    private var ringing: [AgendaLine] { plan.filter { $0.plannedAlarmDate != nil } }
    private var silent: [AgendaLine] { plan.filter { if case .excluded = $0.decision { true } else { false } } }

    var body: some View {
        if hasFailed {
            Section { Text("We couldn't read your calendar. You can finish setup and refresh later.") }
        } else if plan.isEmpty {
            Section { Text("No meetings in the next 7 days. New ones are added as they appear.") }
        }
        if !ringing.isEmpty {
            Section(willRing ? wording("Will ring", mac: "Will alert you") : "Would ring once alarms are allowed") {
                ForEach(ringing) { line in
                    row(line, "\(alarmNoun.capitalized) at \((line.plannedAlarmDate ?? line.startDate).formatted(.dateTime.hour().minute()))")
                }
            }
        }
        if !silent.isEmpty {
            Section(wording("Won't ring", mac: "Won't alert you")) {
                ForEach(silent) { line in
                    if case .excluded(let reason) = line.decision { row(line, reason.displayText) }
                }
            }
        }
    }

    /// With its date: seven days from now has the same weekday as today.
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday().month().day())
    }

    private func row(_ line: AgendaLine, _ detail: String) -> some View {
        // An all-day event has no time; its start only says midnight.
        let time = line.isAllDay ? "" : " \(line.startDate.formatted(.dateTime.hour().minute()))"
        let when = Self.day(line.startDate) + time
        return VStack(alignment: .leading, spacing: 2) {
            Text(line.title)
            Text("\(when) · \(detail)")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}
