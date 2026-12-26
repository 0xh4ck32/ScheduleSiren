import SwiftUI
import Testing
import UIKit

/// Shows a view in a real window inside the test app, and finds and presses
/// its controls the way VoiceOver does. No UI test runner is involved.
@MainActor
final class ScreenHost {
    private let window: UIWindow

    init(_ view: some View, size: CGSize? = nil, isRegular: Bool = false) throws {
        Self.turnOnAccessibility
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(view.transaction { $0.disablesAnimations = true }))
        if isRegular { host.traitOverrides.horizontalSizeClass = .regular }
        window.rootViewController = host
        // Tall, so lists draw all their rows.
        window.frame = CGRect(origin: .zero, size: size ?? CGSize(width: isRegular ? 900 : 402, height: 2600))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }

    /// Kept in TEST_RUNNER_SCREEN_IMAGES, when that names a folder.
    func save(_ name: String, dark: Bool = false) async throws {
        guard let folder = ProcessInfo.processInfo.environment["SCREEN_IMAGES"] else { return }
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        try await Task.sleep(for: .milliseconds(400))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try image.pngData()?.write(to: URL(filePath: folder).appending(path: name + ".png"))
    }

    func close() {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    /// SwiftUI only builds its accessibility tree when something asks for it.
    private static let turnOnAccessibility: Void = {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
    }()

    var labels: [String] { elements().compactMap { $0.accessibilityLabel } }

    func shows(_ text: String) async -> Bool { await element(text) != nil }

    func tap(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) async {
        guard let element = await element(label) else {
            Issue.record("\(label) is not on screen. There is: \(labels)", sourceLocation: sourceLocation)
            return
        }
        if !element.accessibilityActivate() { Issue.record("\(label) can't be pressed", sourceLocation: sourceLocation) }
        try? await Task.sleep(for: .milliseconds(60))
    }

    /// False when it is not on screen, too.
    func isEnabled(_ label: String) async -> Bool {
        await element(label).map { !$0.accessibilityTraits.contains(.notEnabled) } ?? false
    }

    /// Exact labels win over ones that only contain the text.
    private func element(_ text: String) async -> NSObject? {
        for _ in 0..<60 {
            let all = elements()
            if let match = all.first(where: { $0.accessibilityLabel == text })
                ?? all.first(where: { $0.accessibilityLabel?.contains(text) == true || $0.accessibilityValue?.contains(text) == true }) { return match }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    private func elements() -> [NSObject] {
        window.layoutIfNeeded()
        var found: [NSObject] = [], seen = Set<ObjectIdentifier>()
        func visit(_ object: NSObject) {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return }
            // Lists keep the rows they removed, hidden, to use them again.
            if (object as? UIView)?.isHidden == true { return }
            if object.isAccessibilityElement { found.append(object) }
            for case let child as NSObject in object.accessibilityElements ?? [] { visit(child) }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for index in 0..<count { if let child = object.accessibilityElement(at: index) as? NSObject { visit(child) } }
            }
            (object as? UIView)?.subviews.forEach(visit)
        }
        visit(window)
        // Sheets and dialogs live beside the presenting view.
        var controller = window.rootViewController?.presentedViewController
        while let shown = controller {
            visit(shown.view)
            controller = shown.presentedViewController
        }
        return found
    }
}
