import SwiftUI

/// Palette for the app and its widgets, taken from the app icon: indigo field, amber bell.
/// Every colour has a light and a dark value; text colours keep at least
/// 4.5:1 contrast on their card (PRD §5).
enum Theme {
    /// Interactive elements and the selected tab.
    static let accent = dynamic(light: 0x3D37A6, dark: 0xABA7FF)
    /// Switch track, and field behind white text: 4.5:1 with white, 3:1 with the card.
    static let switchOn = dynamic(light: 0x3D37A6, dark: 0x6C66E2)
    /// Field of the "this alarm will ring" card. Same in both appearances.
    static let armedField = Color(hex: 0x2E2A7D)
    static let armedSecondary = Color(hex: 0xD5D3F7)
    /// Bell amber. Only legible on `armedField`, never on a light card.
    static let amber = Color(hex: 0xFFC83D)
    /// Status text on list cards.
    static let verified = dynamic(light: 0x1C7331, dark: 0x4CD970)
    /// Secondary text in rows; the system's secondary grey is about 3.4:1.
    static let secondaryText = dynamic(light: 0x5E5C72, dark: 0xB4B2C8)
    /// The same in widgets. See-through, so it also stays quieter than the
    /// main text when iOS recolours the widget.
    static let widgetSecondary = Color.primary.opacity(0.7)
    static let warning = dynamic(light: 0x9A4B00, dark: 0xFFB454)

    /// Row of the meeting shown beside the list.
    static let selectedRow = dynamic(light: 0xE6E4FA, dark: 0x2F2C5C)

    /// Badge fill behind a white symbol.
    static let warningField = Color(hex: 0x9A4B00)

    #if os(macOS)
    static let widgetCard = Color(nsColor: .windowBackgroundColor)
    static let page = dynamic(light: 0xF2F2F7, dark: 0x1A1A1F)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x2A2A31)
    static let quietFill = dynamic(light: 0xE4E4EA, dark: 0x3A3A43)
    #elseif os(iOS)
    static let widgetCard = Color(.secondarySystemGroupedBackground)
    static let page = Color(.systemGroupedBackground)
    static let card = Color(.secondarySystemGroupedBackground)
    static let quietFill = Color(.tertiarySystemFill)
    #elseif os(watchOS)
    /// Behind a badge on a list row.
    static let card = Color(hex: 0x1C1C1E)
    #endif

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        #if os(watchOS)
        Color(hex: dark) // The Watch is always dark.
        #elseif os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
        #else
        Color(UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light))
        })
        #endif
    }
}

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
