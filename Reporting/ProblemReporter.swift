import Foundation
import MeetingAlarmCore
import Sentry

/// Sends crashes, hangs and alarm problems to Sentry (PR-09, docs/SENTRY.md).
/// Nothing from the calendar may leave the device, so everything Sentry would
/// collect by watching the app is off, and texts of unknown origin are removed.
@MainActor
enum ProblemReporter {
    /// Not a secret: it only allows sending.
    private nonisolated static let address =
        "https://115fe04e87c07348bd2d1497e76e63e2@o4512658432196608.ingest.us.sentry.io/4512658486788096"

    /// Debug builds, and so all tests, send nothing unless asked to by a test
    /// report: `-MAReportTest problem` or `-MAReportTest crash`.
    private static var testReport: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "MAReportTest")
        #else
        nil
        #endif
    }

    private static var isAllowed: Bool {
        #if DEBUG
        testReport != nil
        #else
        true
        #endif
    }

    static func start(settings: SettingsStore = SettingsStore()) {
        update(isOn: settings.sendsProblemReports)
        sendTestReport()
    }

    /// Also called when the user changes the setting.
    static func update(isOn: Bool) {
        guard isAllowed, isOn != SentrySDK.isEnabled else { return }
        guard isOn else {
            FieldReports.connect(nil)
            SentrySDK.close()
            return
        }
        SentrySDK.start(configureOptions: configure)
        let alreadySent = AlreadySent()
        FieldReports.connect(.init(
            problem: { report in
                // A lasting problem comes back at every check.
                guard alreadySent.isNew(report.problem) else { return }
                SentrySDK.capture(event: event(for: report))
            },
            step: { text in
                let step = Breadcrumb(level: .info, category: "app")
                step.message = text
                SentrySDK.addBreadcrumb(step)
            }))
    }

    nonisolated static func configure(_ options: Options) {
        options.dsn = address
        label(options, source: .current)
        #if DEBUG
        options.environment = "development"
        #endif
        options.sendDefaultPii = false
        options.enableMemoryIntrospection = false
        // These watch taps, screens, files and requests, which can show titles
        // and meeting links.
        options.enableSwizzling = false
        options.enableAutoBreadcrumbTracking = false
        options.enableNetworkBreadcrumbs = false
        options.enableCaptureFailedRequests = false
        options.enableAutoPerformanceTracing = false
        // Would tell us each time someone uses the app.
        options.enableAutoSessionTracking = false
        // iOS and macOS report hangs and heavy use of the processor themselves.
        // Sentry's own hang tracker took a suspended app for a hanging one
        // after background checks; Sentry has deprecated it for that.
        options.enableMetricKit = true
        options.enableAppHangTracking = false
        options.beforeSend = removingUnknownTexts
    }

    nonisolated static func label(_ options: Options, source: InstallSource) {
        options.environment = source.rawValue
        // Installing a new build ends the running app, which looks the same as
        // the system ending it. MetricKit still reports real cases.
        options.enableWatchdogTerminationTracking = source != .direct
    }

    nonisolated static func event(for report: ProblemReport) -> Event {
        let event = Event(level: .error)
        event.message = SentryMessage(formatted: report.problem.rawValue)
        event.fingerprint = ["alarm-problem", "\(report.problem)", report.errorDomain ?? "", report.errorCode.map(String.init) ?? ""]
        var tags = ["problem": "\(report.problem)"]
        tags["error_domain"] = report.errorDomain
        tags["error_code"] = report.errorCode.map(String.init)
        event.tags = tags
        if let count = report.count { event.extra = ["count": count] }
        return event
    }

    /// Swift's own words for common mistakes. They quote nothing.
    nonisolated static let knownReasons = [
        "Index out of range", "Unexpectedly found nil", "Arithmetic overflow", "Division by zero", "Negative count",
        "Range requires lowerBound", "Duplicate values for key", "Duplicate keys of type", "Not enough bits",
    ]

    /// A crash's reason can quote whatever the app was handling, also with
    /// memory introspection off. Only Swift's own words stay, beside the type
    /// and the stack trace. Reports of hangs have fixed texts.
    nonisolated static func removingUnknownTexts(_ event: Event) -> Event? {
        for exception in event.exceptions ?? [] {
            let kind = exception.mechanism?.type ?? ""
            if kind == "AppHang" || kind == "watchdog_termination" || kind.hasPrefix("mx_") { continue }
            exception.value = knownReasons.first { exception.value?.contains($0) == true }
        }
        // Made from the device's identifier. The random user number is enough
        // to count the devices with a problem.
        event.context?["app"]?["device_app_hash"] = nil
        return event
    }

    private static func sendTestReport() {
        #if DEBUG
        switch testReport {
        case "problem": FieldReports.send(ProblemReport(.testAlarmNotSet, error: CocoaError(.featureUnsupported)))
        case "crash":
            // Later, so that the report of an earlier crash gets sent.
            Task {
                try? await Task.sleep(for: .seconds(5))
                fatalError("Fictional title that must not be sent")
            }
        default: break
        }
        #endif
    }
}

/// Each problem is reported once per run of the app.
final class AlreadySent: @unchecked Sendable {
    private let lock = NSLock()
    private var problems: Set<AlarmProblem> = []

    func isNew(_ problem: AlarmProblem) -> Bool { lock.withLock { problems.insert(problem).inserted } }
}
