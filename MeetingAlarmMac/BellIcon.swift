import AppKit

/// The bell of the app icon for the menu bar.
enum BellIcon {
    static let ringing = image(isOff: false)
    static let off = image(isOff: true)

    /// A template: macOS picks the colour that suits the menu bar.
    private static func image(isOff: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            BellDrawing.draw(in: context, size: rect.width, isOff: isOff)
            return true
        }
        image.isTemplate = true
        return image
    }
}
