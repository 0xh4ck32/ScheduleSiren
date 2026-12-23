import MeetingAlarmCore
import SwiftUI

enum LeadTimeText {
    static let presets = [0, 1, 5, 10, 15, 30, 60]

    static func label(_ minutes: Int) -> String {
        switch minutes {
        case 0: "At start"
        case 1: "1 minute before"
        default: "\(minutes) minutes before"
        }
    }
}

/// Lead-time choice: presets plus a validated custom value (FR-03, FR-19).
/// With `noneLabel`, "no own value" (nil) is the first option.
struct LeadTimePicker: View {
    let title: String
    var noneLabel: String?
    @Binding var minutes: Int?

    @State var isCustom = false
    @State var customText = ""
    @State private var customError: String?

    private enum Choice: Hashable {
        case none, minutes(Int), custom
    }

    private var choice: Binding<Choice> {
        Binding(
            get: { isCustom ? .custom : minutes.map(Choice.minutes) ?? .none },
            set: { newValue in
                isCustom = newValue == .custom
                customError = nil
                switch newValue {
                case .none: minutes = nil
                case .minutes(let value): minutes = value
                case .custom: customText = ""
                }
            })
    }

    /// A saved custom value stays listed beside the presets.
    private var options: [Int] {
        Set(LeadTimeText.presets + [minutes].compactMap(\.self)).sorted()
    }

    var body: some View {
        Picker(title, selection: choice) {
            if let noneLabel { Text(noneLabel).tag(Choice.none) }
            ForEach(options, id: \.self) { Text(LeadTimeText.label($0)).tag(Choice.minutes($0)) }
            Text("Custom…").tag(Choice.custom)
        }
        if isCustom {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Minutes before (0–720)", text: $customText)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                if let customError {
                    Text(customError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Button("Apply custom lead", action: applyCustom)
                    .disabled(customText.isEmpty)
            }
        }
    }

    private func applyCustom() {
        guard let value = Int(customText.trimmingCharacters(in: .whitespaces)) else {
            customError = "Enter a whole number of minutes."
            return
        }
        guard let lead = try? LeadTime(minutes: value) else {
            customError = "Enter \(LeadTime.minimumMinutes)–\(LeadTime.maximumMinutes) minutes."
            return
        }
        customError = nil
        minutes = lead.minutes
    }
}
