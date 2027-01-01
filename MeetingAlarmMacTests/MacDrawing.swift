import AppKit
import MeetingAlarmCore
import SwiftUI
import Testing

struct ShowcaseCalendar: CalendarReading {
    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence] {
        ShowcaseMeeting.all().map { meeting in
            MeetingOccurrence(
                id: meeting.title, title: meeting.title, startDate: meeting.start,
                endDate: meeting.start + TimeInterval(meeting.minutes * 60), isAllDay: false,
                joinLink: MeetingLinkDetector.link(eventURL: meeting.link, location: nil, notes: nil))
        }.filter { $0.endDate > from && $0.startDate < to }
    }
}

/// The app's own views as pictures, drawn outside every display, for the App
/// Store (docs/SCREENSHOTS.md).
@MainActor
enum MacDrawing {
    static func capture(_ view: some View, size: CGSize, scale: CGFloat = 2) throws -> NSImage {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: view.environment(\.controlActiveState, .key))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return try draw(host, scale: scale)
    }

    /// The whole window with its title bar and glass, as macOS puts it
    /// together. It is far outside every display.
    static func captureWindow(_ view: some View, size: CGSize) async throws -> NSImage {
        let window = HiddenWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingController(rootView: view.environment(\.controlActiveState, .key))
        host.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = host
        window.setContentSize(size)
        // macOS draws switches grey while another app is in use.
        let isActive = try #require(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)))
        let original = method_setImplementation(isActive, imp_implementationWithBlock({ _ in true } as @convention(block) (NSObject) -> Bool))
        window.orderBack(nil)
        window.becomeKey() // only tells its views, moves no keyboard focus
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        defer {
            window.close()
            method_setImplementation(isActive, original)
        }
        try await Task.sleep(for: .seconds(2))
        // With some mice connected, scroll bars would always show.
        func hideScrollBars(_ view: NSView) {
            (view as? NSScrollView)?.scrollerStyle = .overlay
            view.subviews.forEach(hideScrollBars)
        }
        window.contentView.map(hideScrollBars)
        try await Task.sleep(for: .seconds(1))
        // Apps may always picture their own windows. The SDK hides the
        // function because ScreenCaptureKit replaces it, but that needs the
        // screen recording permission.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let onlyThisWindow: UInt32 = 1 << 3, withoutShadow: UInt32 = 1 << 0, bestResolution: UInt32 = 1 << 3
        let image = try #require(
            capture(.null, onlyThisWindow, UInt32(window.windowNumber), withoutShadow | bestResolution)?.takeRetainedValue())
        #expect(image.width == Int(window.frame.width) * 2, "Needs a Retina display that is awake")
        return NSImage(cgImage: image, size: window.frame.size)
    }

    private static func draw(_ view: NSView, scale: CGFloat) throws -> NSImage {
        let size = view.bounds.size
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }
}

/// Looks like the window in use without taking the keyboard from anyone.
private final class HiddenWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc(_hasActiveAppearance) func hasActiveAppearance() -> Bool { true }
    @objc(_hasActiveControls) func hasActiveControls() -> Bool { true }
    @objc(_hasActiveAppearanceIgnoringKeyFocus) func hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
