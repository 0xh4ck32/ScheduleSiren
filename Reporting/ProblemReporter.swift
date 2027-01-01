import Foundation
import MeetingAlarmCore
import Sentry

/// Sends crashes, hangs and alarm problems to Sentry (PR-09, docs/SENTRY.md).
/// Nothing from the calendar may leave the device, so everything Sentry would
/// collect by watching the app is off, nothing starts before the person agrees, and
/// `ReportSanitizer` keeps only what it knows.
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

    #if DEBUG
    /// Takes the place of the network and of the folder in a test.
    static var standIn: (session: URLSession, folder: URL)?
    #endif

    private static var isAllowed: Bool {
        #if DEBUG
        testReport != nil || standIn != nil
        #else
        true
        #endif
    }

    /// Everything Sentry keeps on this device, apart from other files, so that
    /// all of it can be removed.
    private static var folder: URL {
        #if DEBUG
        if let standIn { return standIn.folder }
        #endif
        return .cachesDirectory.appending(path: "ProblemReports")
    }

    /// At launch. Without a yes, Sentry isn't even started.
    static func start(settings: SettingsStore = SettingsStore()) {
        removeFilesOfOlderBuilds()
        update(isOn: settings.sendsProblemReports, since: settings.problemReportsSince)
        sendTestReport()
    }

    /// The person's answer, in setup or in Settings.
    static func choose(_ isOn: Bool, in settings: SettingsStore) {
        settings.sendsProblemReports = isOn
        // What an earlier yes left behind doesn't belong to this one.
        if isOn, isAllowed, !SentrySDK.isEnabled { removeFiles() }
        update(isOn: isOn, since: settings.problemReportsSince)
    }

    static func update(isOn: Bool, since: Date? = nil) {
        guard isAllowed else { return }
        guard isOn else {
            FieldReports.connect(nil)
            // First, because closing sends what is still waiting.
            removeFiles()
            if SentrySDK.isEnabled { SentrySDK.close() }
            // Again, for what was written meanwhile.
            removeFiles()
            return
        }
        guard !SentrySDK.isEnabled else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SentrySDK.start { options in
            configure(options, since: since)
            options.cacheDirectoryPath = folder.path(percentEncoded: false)
            #if DEBUG
            if let standIn { options.urlSession = standIn.session }
            #endif
        }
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

    private static func removeFiles() { try? FileManager.default.removeItem(at: folder) }

    /// Builds up to 41 kept Sentry's files, with waiting reports and a lasting
    /// number for the installation, directly in the caches folder.
    private static func removeFilesOfOlderBuilds() {
        #if !DEBUG
        #if os(macOS)
        // Without the sandbox, that folder is shared with other apps.
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil else { return }
        #endif
        for name in ["io.sentry", "SentryCrash", "INSTALLATION"] {
            try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: name))
        }
        #endif
    }

    nonisolated static func configure(_ options: Options, since: Date? = nil) {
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
        // Neither counts of what was left out nor measurements.
        options.sendClientReports = false
        options.enableMetrics = false
        #if os(iOS)
        options.attachScreenshot = false
        options.attachViewHierarchy = false
        #endif
        // No file may come along, whoever adds it.
        options.maxAttachmentSize = 0
        options.beforeSend = { ReportSanitizer.clean($0, since: since) }
        // Also keeps other texts out of the files on the device.
        options.beforeBreadcrumb = { step in
            step.category == "app" && step.message.map(ReportStep.isKnown) == true ? step : nil
        }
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
        var extra: [String: Any] = [:]
        if let count = report.count { extra["count"] = count }
        if report.problem == .alarmsVanished {
            switch report.alarmReadback {
            case .missing(let count):
                extra["alarm_readback"] = "read"
                extra["missing_on_readback"] = count
            case .unavailable:
                extra["alarm_readback"] = "unavailable"
            case nil:
                break
            }
        }
        if !extra.isEmpty { event.extra = extra }
        return event
    }

    private static func sendTestReport() {
        #if DEBUG
        switch testReport {
        case "problem": FieldReports.send(ProblemReport(.alarmsNotSet, error: CocoaError(.featureUnsupported)))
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
