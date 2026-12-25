import MeetingAlarmCore
import SwiftUI

/// What settings pages need from the iPhone's or the Mac's coordinator.
@MainActor
protocol SettingsEditing: ObservableObject {
    var settings: SettingsStore { get }
    /// Two-way access to a setting; a change applies at once.
    func setting<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<SettingsStore, T>) -> Binding<T>
}

extension SettingsEditing {
    /// The second (0) and third (1) alarm of every meeting; nil turns it off.
    func extraLead(_ index: Int) -> Binding<Int?> {
        Binding(
            get: {
                let extra = self.settings.extraLeadMinutes
                return extra.indices.contains(index) ? extra[index] : nil
            },
            set: { newValue in
                self.setting(\.extraLeadMinutes).wrappedValue = self.settings.extraLeadMinutes.replacingLead(at: index, with: newValue)
            })
    }
}
