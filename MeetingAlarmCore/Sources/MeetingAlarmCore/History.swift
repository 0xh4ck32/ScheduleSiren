import Foundation

/// What asked for a calendar check.
public enum CheckTrigger: String, Sendable {
    /// iOS, while the app was closed.
    case background = "by iOS in the background"
    case opened = "app opened"
    case widget, shortcut, watch
    case otherDevice = "pause changed on another device"
    /// A button, a changed setting or a stopped alarm.
    case app = "in the app"
}

public enum HistoryEvent: Equatable, Sendable {
    case launched(build: String, backgroundRefresh: String)
    case leftScreen
    case check(CheckTrigger, succeeded: Bool)
    case backgroundCheckCutShort
    /// A silent push from iCloud.
    case wokenByICloud(inBackground: Bool)
    /// Closed in the app switcher: iOS runs no background checks until the
    /// app is opened again.
    case swipedAway
    /// iOS reported the swipe only at this launch; it happened earlier.
    case swipedAwayBeforeLaunch

    var text: String {
        switch self {
        case .launched(let build, let refresh): "launched, build \(build), background refresh \(refresh)"
        case .leftScreen: "left the screen"
        case .check(let trigger, let succeeded): "check (\(trigger.rawValue))\(succeeded ? "" : " failed")"
        case .backgroundCheckCutShort: "background check cut short by iOS"
        case .wokenByICloud(let inBackground): "pause changed in iCloud\(inBackground ? ", app not on screen" : "")"
        case .swipedAway: Self.swipe
        case .swipedAwayBeforeLaunch: "\(Self.swipe) before this launch"
        }
    }

    static let swipe = "swiped away"

    /// iOS reports a swipe that ended the last run a moment after this launch,
    /// and not always before the app is on screen. It names the screen that was
    /// closed: one that opened in this run was closed in this run. An app that
    /// iOS started in the background has no screen, so there the time decides.
    public static func swipe(closed: Set<String>, openedInThisRun: Set<String>, sinceLaunch: TimeInterval) -> HistoryEvent {
        closed.isDisjoint(with: openedInThisRun) && sinceLaunch < 5 ? .swipedAwayBeforeLaunch : .swipedAway
    }
}

/// A short text file of checks, launches and swipes, so that a late check can
/// be explained afterwards. The file stays on the device and holds no calendar
/// content (PR-05); a problem report carries the latest events (`FieldReports`). docs/TESTING.md says how to read it from a phone.
public final class History: @unchecked Sendable {
    public static let fileName = "history.txt"

    private let url: URL
    private let limit: Int
    private let lock = NSLock()

    public init(directoryURL: URL, limit: Int = 500) {
        url = directoryURL.appendingPathComponent(Self.fileName)
        self.limit = limit
    }

    public func add(_ event: HistoryEvent, at date: Date = Date()) {
        FieldReports.addStep(event.text)
        lock.lock()
        defer { lock.unlock() }
        var lines = read()
        // iOS reports a swipe at the next launch even if the app was still
        // running and wrote it down itself.
        if event == .swipedAwayBeforeLaunch, swipeIsRecorded(in: lines) { return }
        lines.append("\(date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current))) \(event.text)")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((lines.suffix(limit).joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
        } catch {
            AlarmLog.app.error("history: write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return read()
    }

    private func read() -> [String] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Whether the run before this launch ended with a swipe it recorded.
    private func swipeIsRecorded(in lines: [String]) -> Bool {
        guard let launch = lines.lastIndex(where: { $0.contains(" launched, ") }) else { return false }
        return lines[..<launch].last?.hasSuffix(" \(HistoryEvent.swipe)") == true
    }
}
