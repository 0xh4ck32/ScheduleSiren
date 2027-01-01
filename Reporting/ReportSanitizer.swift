import Foundation
import MeetingAlarmCore
import Sentry

/// The last thing every report passes before it is stored or sent (PR-09).
/// It keeps what is listed here and removes everything else, so a new field
/// in Sentry's SDK or a careless line in the app can't carry a meeting along.
enum ReportSanitizer {
    /// Swift's own words for common mistakes. They quote nothing.
    static let knownReasons = [
        "Index out of range", "Unexpectedly found nil", "Arithmetic overflow", "Division by zero", "Negative count",
        "Range requires lowerBound", "Duplicate values for key", "Duplicate keys of type", "Not enough bits",
    ]

    /// Sentry's fixed text when the system ended the app.
    static let endedBySystem = "The OS watchdog terminated your app, possibly because it overused RAM."

    static let contextKeys: [String: Set<String>] = [
        "app": ["type", "app_identifier", "app_version", "app_build", "app_memory", "in_foreground"],
        "device": ["type", "family", "model", "arch", "simulator", "memory_size", "free_memory", "low_power_mode", "thermal_state"],
        "os": ["type", "name", "version", "build"],
    ]

    /// - Parameter since: when the person agreed. Older problems stay here.
    static func clean(_ event: Event, since: Date? = nil) -> Event? {
        // Only problems: no traces, feedback or anything a later SDK adds.
        guard event.type == nil else { return nil }
        if let since, let happened = event.timestamp, happened < since { return nil }

        let problem = AlarmProblem.allCases.first { $0.rawValue == event.message?.formatted }
        event.message = problem.map { SentryMessage(formatted: $0.rawValue) }
        event.tags = event.tags.map(clean)
        let incomingExtra = event.extra
        let count = incomingExtra?["count"] as? Int
        var extra: [String: Any] = [:]
        if let count { extra["count"] = count }
        if problem == .alarmsVanished {
            switch incomingExtra?["alarm_readback"] as? String {
            case "read":
                if let count, let missing = incomingExtra?["missing_on_readback"] as? Int,
                   missing >= 0, missing <= count {
                    extra["alarm_readback"] = "read"
                    extra["missing_on_readback"] = missing
                }
            case "unavailable":
                extra["alarm_readback"] = "unavailable"
            default:
                break
            }
        }
        event.extra = extra.isEmpty ? nil : extra
        if problem == nil { event.fingerprint = nil }
        event.error = nil
        event.logger = nil
        event.transaction = nil
        event.request = nil
        event.modules = nil
        // The name of a Mac often holds the person's name.
        event.serverName = nil
        // Sentry's lasting number for this installation. Crashes can be fixed
        // without knowing which reports come from the same device.
        event.user = nil

        event.context = event.context.map { context in
            contextKeys.reduce(into: [:]) { kept, entry in
                guard let values = context[entry.key]?.filter({ entry.value.contains($0.key) }), !values.isEmpty else { return }
                kept[entry.key] = values
            }
        }
        event.breadcrumbs = event.breadcrumbs?.filter { step in
            step.data = nil
            step.origin = nil
            return step.category == "app" && step.message.map(ReportStep.isKnown) == true
        }
        event.exceptions?.forEach(clean)
        event.threads?.forEach { thread in
            thread.name = nil
            clean(thread.stacktrace)
        }
        clean(event.stacktrace)
        event.debugMeta?.forEach { $0.codeFile = $0.codeFile.map(fileName) }
        return event
    }

    /// A crash's reason can quote whatever the app was handling, also with
    /// memory introspection off.
    private static func clean(_ exception: Exception) {
        let kind = exception.mechanism?.type ?? "", value = exception.value ?? ""
        exception.value = if kind == "watchdog_termination", value == endedBySystem {
            value
        } else if kind.hasPrefix("mx_"), isMeasurement(value) {
            value
        } else {
            knownReasons.first { value.contains($0) }
        }
        if let type = exception.type, !isKindOfCrash(type), !isErrorDomain(type) { exception.type = "Unknown" }
        exception.module = nil
        if let mechanism = exception.mechanism {
            mechanism.desc = nil
            mechanism.data = nil
            mechanism.helpLink = nil
            mechanism.meta?.error = nil
            // The address that was read can be a piece of text.
            mechanism.meta?.machException = mechanism.meta?.machException?.filter { $0.key != "subcode" }
        }
        clean(exception.stacktrace)
    }

    private static func clean(_ stacktrace: SentryStacktrace?) {
        guard let stacktrace else { return }
        // Swift keeps texts of up to 15 letters in registers.
        stacktrace.registers = [:]
        for frame in stacktrace.frames {
            frame.vars = nil
            frame.contextLine = nil
            frame.preContext = nil
            frame.postContext = nil
            frame.package = frame.package.map(fileName)
            frame.fileName = frame.fileName.map(fileName)
        }
    }

    /// On a Mac the folders before it can hold the person's name.
    private static func fileName(_ path: String) -> String { (path as NSString).lastPathComponent }

    private static func clean(_ tags: [String: String]) -> [String: String] {
        var kept: [String: String] = [:]
        if let problem = tags["problem"], AlarmProblem.allCases.contains(where: { "\($0)" == problem }) { kept["problem"] = problem }
        if let domain = tags["error_domain"] { kept["error_domain"] = isErrorDomain(domain) ? domain : "other" }
        if let code = tags["error_code"], Int(code) != nil { kept["error_code"] = code }
        return kept
    }

    /// "NSCocoaErrorDomain", "com.apple.AlarmKit.Alarm" or one of our own error
    /// types. Just looking like code isn't enough: so do the names of many
    /// Macs, and event IDs.
    private static func isErrorDomain(_ text: String) -> Bool {
        matches(text, #"com\.apple\.[A-Za-z.]{1,60}|[A-Z]{2}[A-Za-z]{0,40}ErrorDomain|(MeetingAlarm|MeetingAlarmCore|MeetingAlarmMac)\.[A-Za-z.]{1,60}"#)
    }

    /// "EXC_BREAKPOINT", "SIGABRT", "NSRangeException", "MXHangDiagnostic".
    private static func isKindOfCrash(_ text: String) -> Bool {
        matches(text, #"EXC_[A-Z_]{1,30}|SIG[A-Z]{1,10}|(NS|UI|CA|CK|CF|EK|WK|AV)[A-Z][A-Za-z]{1,50}|MX[A-Z][A-Za-z]{1,30}|WatchdogTermination|C\+\+ Exception|Fatal error"#)
    }

    /// "MXHangDiagnostic hangDuration:3.2 sec"
    private static func isMeasurement(_ text: String) -> Bool {
        matches(text, #"MX[A-Za-z]{1,40}( [A-Za-z]{1,40}:[0-9.,]{1,20}([ \x{00A0}\x{202F}]?[\p{L}.]{1,12})?){1,4}"#)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil && !text.contains(where: \.isNewline)
    }
}
