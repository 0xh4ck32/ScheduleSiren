import MeetingAlarmCore
import SwiftUI

/// When all-day events ring, in minutes from midnight.
struct AllDayTimePicker: View {
    @Binding var minute: Int

    var body: some View {
        DatePicker("\(alarmNoun.capitalized) time for all-day events", selection: Binding(
            get: { WorkingHoursPage.date(minute) }, set: { minute = WorkingHoursPage.minute($0) }), displayedComponents: .hourAndMinute)
    }
}

/// Days and hours in which meetings ring.
struct WorkingHoursPage: View {
    @Binding var hours: WorkingHours?
    private static let standard = WorkingHours(startMinute: 9 * 60, endMinute: 17 * 60, weekdays: [2, 3, 4, 5, 6])

    var body: some View {
        let hours = $hours
        Form {
            Section {
                Toggle("Only during these hours", isOn: Binding(
                    get: { hours.wrappedValue != nil },
                    set: { hours.wrappedValue = $0 ? Self.standard : nil }))
                    .tint(Theme.switchOn)
            } footer: {
                Text("Meetings that start outside these days and hours won't ring.")
                    .foregroundStyle(Theme.secondaryText)
            }
            if let current = hours.wrappedValue {
                Section("Hours") {
                    DatePicker("From", selection: time(hours, \.startMinute), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: time(hours, \.endMinute), displayedComponents: .hourAndMinute)
                }
                Section {
                    ForEach(Self.weekdays, id: \.self) { day in
                        Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: Binding(
                            get: { current.weekdays.contains(day) },
                            set: { isOn in
                                if isOn { hours.wrappedValue?.weekdays.insert(day) }
                                else { hours.wrappedValue?.weekdays.remove(day) }
                            }))
                            .tint(Theme.switchOn)
                    }
                } header: {
                    Text("Days")
                } footer: {
                    if current.weekdays.isEmpty {
                        Text("No days selected — no alarms will be scheduled.")
                            .foregroundStyle(Theme.warning)
                    }
                }
            }
        }
        .headerProminence(.increased)
        .navigationTitle("Alarm hours")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// Starting on the user's first day of the week.
    private static var weekdays: [Int] {
        (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }
    }

    static func summary(_ hours: WorkingHours?, calendar: Calendar = .current) -> String {
        guard let hours else { return "Any time" }
        func text(_ minute: Int) -> String { date(minute).formatted(.dateTime.hour().minute()) }
        return "\(days(hours.weekdays, calendar)), \(text(hours.startMinute)) – \(text(hours.endMinute))"
    }

    /// "Mon–Fri", or "Mon, Wed" for single days.
    private static func days(_ days: Set<Int>, _ calendar: Calendar) -> String {
        if days.isEmpty { return "No days" }
        if days.count == 7 { return "Every day" }
        let week = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        func name(_ day: Int) -> String { calendar.shortWeekdaySymbols[day - 1] }
        return week.split { !days.contains($0) }.flatMap { run in
            run.count > 2 ? ["\(name(run.first!))–\(name(run.last!))"] : run.map(name)
        }.joined(separator: ", ")
    }

    static func date(_ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: Date()) ?? Date()
    }

    private func time(_ hours: Binding<WorkingHours?>, _ key: WritableKeyPath<WorkingHours, Int>) -> Binding<Date> {
        Binding(
            get: { Self.date(hours.wrappedValue?[keyPath: key] ?? 0) },
            set: { hours.wrappedValue?[keyPath: key] = Self.minute($0) })
    }

    static func minute(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
