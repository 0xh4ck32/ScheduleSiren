import AppKit
import MeetingAlarmCore
import SwiftUI
import Testing

private struct ShowcaseCalendar: CalendarReading {
    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence] {
        ShowcaseMeeting.all().map { meeting in
            MeetingOccurrence(
                id: meeting.title, title: meeting.title, startDate: meeting.start,
                endDate: meeting.start + TimeInterval(meeting.minutes * 60), isAllDay: false,
                joinLink: MeetingLinkDetector.link(eventURL: meeting.link, location: nil, notes: nil))
        }.filter { $0.endDate > from && $0.startDate < to }
    }
}

/// The App Store pictures of the Mac app, with made-up meetings, in Apple's
/// largest size. Run by `bundle exec fastlane screenshots`
/// (docs/SCREENSHOTS.md). Nothing appears on the screen, so no screen
/// recording permission is needed and nothing else on the Mac can get into a
/// picture.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["STORE_SCREENSHOTS"] != nil)) @MainActor
struct MacStoreScreenshotTests {
    private static let size = CGSize(width: 1440, height: 900) // points, at 2x

    @Test func alert() throws {
        let meeting = ShowcaseMeeting.ringing(in: 0)
        let link = MeetingLinkDetector.link(eventURL: meeting.link, location: nil, notes: nil)
        let alert = ActiveAlert(id: "a", meetings: [.init(
            id: "1", title: meeting.title, start: meeting.start,
            end: meeting.start + TimeInterval(meeting.minutes * 60), link: link)], now: meeting.start)
        let image = try capture(AlertContent(alerts: [alert], snoozeMinutes: 5), size: Self.size)
        try save("1-alert", Image(nsImage: image).resizable())
    }

    @Test func windows() async throws {
        let rig = Rig(calendar: ShowcaseCalendar())
        rig.app.readLoginItem = { true }
        await rig.app.check()
        for (page, name, size) in [
            (MainView.Page.today, "2-today", CGSize(width: 1080, height: 600)),
            (.upcoming, "3-upcoming", CGSize(width: 1180, height: 740)),
        ] {
            let image = try await captureWindow(MainView(coordinator: rig.app, page: page), size: size)
            try save(name, onBackdrop(image))
        }
    }

    @Test func menu() async throws {
        let rig = Rig(calendar: ShowcaseCalendar())
        rig.app.readLoginItem = { true }
        await rig.app.check()
        let menu = MenuView(coordinator: rig.app).background(Theme.card)
        let height = NSHostingView(rootView: menu).fittingSize.height
        let image = try capture(menu, size: CGSize(width: 360, height: height), scale: 4)
        let shown = CGSize(width: 720, height: height * 2)
        try save("4-menu", onBackdrop(image, size: shown, corner: 28))
    }

    // MARK: - Drawing

    private func onBackdrop(_ image: NSImage, size: CGSize? = nil, corner: CGFloat = 0) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.36, green: 0.33, blue: 0.80), Theme.armedField], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(nsImage: image)
                .resizable()
                .frame(width: (size ?? image.size).width, height: (size ?? image.size).height)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 40, y: 20)
        }
    }

    private func capture(_ view: some View, size: CGSize, scale: CGFloat = 2) throws -> NSImage {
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
    private func captureWindow(_ view: some View, size: CGSize) async throws -> NSImage {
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
        // Apps may always picture their own windows. The SDK hides the
        // function because ScreenCaptureKit replaces it, but that needs the
        // screen recording permission.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let onlyThisWindow: UInt32 = 1 << 3, withoutShadow: UInt32 = 1 << 0, bestResolution: UInt32 = 1 << 3
        let image = try #require(
            capture(.null, onlyThisWindow, UInt32(window.windowNumber), withoutShadow | bestResolution)?.takeRetainedValue())
        #expect(image.width == Int(window.frame.width) * 2, "Needs a Retina display")
        return NSImage(cgImage: image, size: window.frame.size)
    }

    private func draw(_ view: NSView, scale: CGFloat) throws -> NSImage {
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

    /// Without transparency, which Apple refuses.
    private func save(_ name: String, _ view: some View) throws {
        let folder = try #require(ProcessInfo.processInfo.environment["STORE_SCREENSHOTS"])
        let renderer = ImageRenderer(content: view.frame(width: Self.size.width, height: Self.size.height))
        renderer.scale = 2
        renderer.isOpaque = true
        let image = try #require(renderer.cgImage)
        let colors = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let opaque = try #require(context.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: opaque).representation(using: .png, properties: [:]))
        try png.write(to: URL(filePath: folder).appending(path: "\(name).png"))
        #expect(image.width == 2880 && image.height == 1800)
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
