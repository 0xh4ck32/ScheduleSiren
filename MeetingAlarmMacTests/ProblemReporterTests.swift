import Foundation
import MeetingAlarmCore
import Sentry
import Testing

/// What a problem report may hold (PR-09). The iPhone app uses the same file.
@Suite(.serialized) struct ProblemReporterTests {
    private func crash(_ kind: String) -> Event {
        let exception = Exception(value: "Salary talk with Alex", type: "NSFictionalException")
        exception.mechanism = Mechanism(type: kind)
        let event = Event(level: .fatal)
        event.exceptions = [exception]
        return event
    }

    @Test(arguments: ["mach", "signal", "nsexception", "cpp_exception", "NSError", "HTTPClientError", "something new"])
    func textsThatCanQuoteAMeetingAreRemoved(kind: String) throws {
        let exception = try #require(ReportSanitizer.clean(crash(kind))?.exceptions?.first)
        #expect(exception.value == nil)
        #expect(exception.type == "NSFictionalException")
    }

    @Test func anExceptionWithoutAKindLosesItsText() {
        let event = crash("mach")
        event.exceptions?.first?.mechanism = nil
        #expect(ReportSanitizer.clean(event)?.exceptions?.first?.value == nil)
    }

    @Test(arguments: [
        ("watchdog_termination", ReportSanitizer.endedBySystem),
        ("mx_hang_diagnostic", "MXHangDiagnostic hangDuration:3.2 sec"),
        ("mx_cpu_exception", "MXCPUException totalCPUTime:80,5 s totalSampledTime:90 s"),
    ])
    func fixedTextsStay(kind: String, text: String) {
        let event = crash(kind)
        event.exceptions?.first?.value = text
        #expect(ReportSanitizer.clean(event)?.exceptions?.first?.value == text)
        #expect(ReportSanitizer.clean(crash(kind))?.exceptions?.first?.value == nil, "Only those texts, whatever the kind")
    }

    /// Found with a test crash: the message of `fatalError` came along.
    @Test func swiftsOwnWordsStayWithoutTheRest() {
        let event = crash("mach")
        event.exceptions?.first?.value = "App/File.swift:3: Fatal error: Duplicate values for key: 'Salary talk with Alex'"
        #expect(ReportSanitizer.clean(event)?.exceptions?.first?.value == "Duplicate values for key")
    }

    @Test func theDeviceIdentifierIsRemoved() {
        let event = crash("mach")
        event.context = ["app": ["device_app_hash": "abc", "app_version": "1.0"]]
        let app = ReportSanitizer.clean(event)?.context?["app"]
        #expect(app?["device_app_hash"] == nil)
        #expect(app?["app_version"] as? String == "1.0")
    }

    @Test func nothingWatchesTheApp() {
        let options = Options()
        ProblemReporter.configure(options)
        #expect(options.parsedDsn != nil)
        #expect(!options.sendDefaultPii)
        #expect(!options.enableMemoryIntrospection)
        #expect(!options.enableSwizzling)
        #expect(!options.enableAutoBreadcrumbTracking)
        #expect(!options.enableNetworkBreadcrumbs)
        #expect(!options.enableCaptureFailedRequests)
        #expect(!options.enableAutoSessionTracking)
        #expect(!options.isTracingEnabled)
        #expect(!options.sendClientReports && !options.enableMetrics && !options.enableLogs)
        #expect(!options.enableMetricKitRawPayload)
        #expect(options.maxAttachmentSize == 0)
        #expect(options.beforeBreadcrumb != nil)
        #expect(options.beforeSend != nil)
    }

    /// Sentry's own hang tracker took a sleeping app for a hanging one: 53
    /// minutes, after a background check. The system's reports (MetricKit) don't.
    @Test func onlyTheSystemReportsHangs() {
        let options = Options()
        ProblemReporter.configure(options)
        #expect(!options.enableAppHangTracking)
        #expect(options.enableMetricKit)
    }

    /// Test builds must not look like customers' copies in Sentry.
    @Test(arguments: [
        (true, "receipt", InstallSource.direct),
        (true, "sandboxReceipt", .direct),
        (false, "sandboxReceipt", .testFlight),
        (false, "receipt", .appStore),
        (false, nil, .appStore),
    ] as [(Bool, String?, InstallSource)])
    func anIPhoneKnowsWhereItsAppCameFrom(hasProfile: Bool, receipt: String?, source: InstallSource) {
        #expect(InstallSource.onIPhone(hasProfile: hasProfile, receiptName: receipt) == source)
    }

    /// This test runs in a copy built on this Mac.
    @Test func theMacKnowsWhereItsAppCameFrom() {
        #expect(InstallSource.current == .direct)
    }

    /// A misspelled requirement would quietly make every Mac a direct install.
    @Test func theMarksOfTheStoresAreValidRequirements() {
        #expect(InstallSource.requirement(for: InstallSource.testFlightMark) != nil)
        #expect(InstallSource.requirement(for: InstallSource.appStoreMark) != nil)
    }

    /// Copying a new build onto a device ends the running app, which Sentry
    /// took for the system ending it.
    @Test func onlyCopiesFromAStoreReportBeingEndedByTheSystem() {
        for source in [InstallSource.direct, .testFlight, .appStore] {
            let options = Options()
            ProblemReporter.label(options, source: source)
            #expect(options.environment == source.rawValue)
            #expect(options.enableWatchdogTerminationTracking == (source != .direct))
        }
    }

    @Test func anAlarmProblemNamesItsCause() {
        let event = ProblemReporter.event(for: ProblemReport(.alarmsNotSet, count: 2, error: CocoaError(.fileNoSuchFile)))
        #expect(event.message?.formatted == "Alarms are missing after a check")
        #expect(event.tags == ["problem": "alarmsNotSet", "error_domain": "NSCocoaErrorDomain", "error_code": "4"])
        #expect(event.extra?["count"] as? Int == 2)
        #expect(event.fingerprint == ["alarm-problem", "alarmsNotSet", "NSCocoaErrorDomain", "4"])
    }

    @Test func disappearanceReadbackSurvivesSanitizationWithoutChangingGrouping() throws {
        for (readback, status, missing) in [(ProblemReport.AlarmReadback.missing(0), "read", 0 as Int?), (.missing(2), "read", 2), (.unavailable, "unavailable", nil)] {
            let event = ProblemReporter.event(for: ProblemReport(.alarmsVanished, count: 3, alarmReadback: readback))
            event.extra?["alarm_id"] = "fictional private ID"
            let clean = try #require(ReportSanitizer.clean(event))
            #expect(clean.extra?["count"] as? Int == 3)
            #expect(clean.extra?["alarm_readback"] as? String == status)
            #expect(clean.extra?["missing_on_readback"] as? Int == missing)
            #expect(clean.extra?["alarm_id"] == nil)
            #expect(clean.fingerprint == ["alarm-problem", "alarmsVanished", "", ""])
        }
    }

    @Test func aLastingProblemIsSentOnce() {
        let sent = AlreadySent()
        #expect(sent.isNew(.alarmsNotSet))
        #expect(!sent.isNew(.alarmsNotSet))
        #expect(sent.isNew(.calendarNotRead))
    }

    @MainActor @Test func testsSendNothing() {
        ProblemReporter.update(isOn: true)
        #expect(!SentrySDK.isEnabled)
    }

    // MARK: Consent

    private func withSettings(_ body: (SettingsStore, UserDefaults) throws -> Void) throws {
        let name = "ProblemReporterTests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        try body(SettingsStore(defaults: defaults), defaults)
    }

    @Test func nothingIsSentBeforeAnAnswer() throws {
        try withSettings { settings, defaults in
            #expect(settings.problemReportChoice == nil && !settings.sendsProblemReports)
            settings.sendsProblemReports = true
            #expect(SettingsStore(defaults: defaults).sendsProblemReports)
            #expect(abs((settings.problemReportsSince ?? .distantPast).timeIntervalSinceNow) < 5)
            settings.sendsProblemReports = false
            #expect(SettingsStore(defaults: defaults).problemReportChoice == false)
            #expect(settings.problemReportsSince == nil)
        }
    }

    /// Up to build 41 the switch was on unless turned off. Only a choice that
    /// somebody made is taken over; the others are asked.
    @Test(arguments: [true, false, nil]) func aChoiceFromAnOlderBuildStays(choice: Bool?) throws {
        try withSettings { settings, defaults in
            defaults.set(choice, forKey: "settings.sendsProblemReports.v1")
            #expect(settings.problemReportChoice == choice)
            #expect(settings.sendsProblemReports == (choice ?? false))
        }
    }

    @Test func whatHappenedBeforeTheAnswerStaysHere() {
        let agreed = Date(), event = crash("mach")
        event.timestamp = agreed - 60
        #expect(ReportSanitizer.clean(event, since: agreed) == nil)
        event.timestamp = agreed + 60
        #expect(ReportSanitizer.clean(event, since: agreed) != nil)
    }

    // MARK: What really leaves the device

    /// Starts Sentry with a network that records, and stops it again. All in
    /// one go on the main actor, so no other test meets the running SDK.
    @MainActor private func withRecorder(isOnline: Bool = true, _ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "reports-\(UUID().uuidString)")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Recorder.self]
        Recorder.reset(isOnline: isOnline)
        ProblemReporter.standIn = (URLSession(configuration: configuration), folder)
        defer {
            ProblemReporter.update(isOn: false)
            ProblemReporter.standIn = nil
            try? FileManager.default.removeItem(at: folder)
        }
        try body(folder)
    }

    /// Everything a careless line in the app, or in Sentry's SDK, could add.
    /// All of it is made up.
    private static let secrets = [
        "Salary talk with Alex", "Bring the severance letter", "Family Calendar", "zoom.us/j/5550100123", "200 Example Street",
        "Alex Example", "alex@example.com", "8F2C-fictional-event-id", "Kims-MacBook", "OneOnOneAlex",
    ]

    private static func report(with secret: String) -> Event {
        let frame = Frame()
        frame.function = "check()"
        frame.package = "/Users/\(secret)/Applications/Schedule Siren.app/Contents/MacOS/Schedule Siren"
        frame.fileName = "/Users/\(secret)/File.swift"
        frame.vars = ["title": secret]
        frame.contextLine = secret
        let stacktrace = SentryStacktrace(frames: [frame], registers: ["x0": secret])
        let mechanism = Mechanism(type: "nsexception")
        mechanism.desc = secret
        mechanism.data = ["title": secret]
        mechanism.helpLink = secret
        let exception = Exception(value: secret, type: secret)
        exception.module = secret
        exception.mechanism = mechanism
        exception.stacktrace = stacktrace
        let thread = SentryThread(threadId: 1)
        thread.name = secret
        thread.stacktrace = stacktrace
        let image = DebugMeta()
        image.codeFile = "/Users/\(secret)/Schedule Siren"
        let step = Breadcrumb(level: .info, category: "app")
        step.message = secret
        step.data = ["title": secret]
        let event = Event(level: .error)
        event.message = SentryMessage(formatted: secret)
        event.exceptions = [exception]
        event.threads = [thread]
        event.stacktrace = stacktrace
        event.debugMeta = [image]
        event.breadcrumbs = [step]
        event.tags = ["problem": secret, "error_domain": secret, "error_code": secret, "meeting": secret]
        event.extra = ["count": secret, "meeting": secret]
        event.context = ["app": ["app_name": secret, "view_names": [secret]], "meeting": ["title": secret]]
        event.fingerprint = [secret]
        event.logger = secret
        event.transaction = secret
        event.serverName = secret
        event.modules = [secret: secret]
        event.user = User(userId: secret)
        event.user?.email = secret
        event.request = SentryRequest()
        event.request?.url = secret
        return event
    }

    /// What makes a report useful stays.
    @Test(arguments: ["com.apple.AlarmKit.Alarm", "NSCocoaErrorDomain", "CKErrorDomain", "BGTaskSchedulerErrorDomain"])
    func kindsOfErrorsStay(domain: String) {
        let event = ProblemReporter.event(for: ProblemReport(.alarmsNotSet, error: NSError(domain: domain, code: -1)))
        #expect(ReportSanitizer.clean(event)?.tags == ["problem": "alarmsNotSet", "error_domain": domain, "error_code": "-1"])
    }

    @Test(arguments: ["EXC_BREAKPOINT", "SIGABRT", "NSInvalidArgumentException", "MXHangDiagnostic", "WatchdogTermination", "C++ Exception"])
    func kindsOfCrashesStay(kind: String) {
        let event = Event(level: .fatal)
        event.exceptions = [Exception(value: "", type: kind)]
        #expect(ReportSanitizer.clean(event)?.exceptions?.first?.type == kind)
    }

    @Test func noFieldOfAReportCanCarryAMeeting() throws {
        for secret in Self.secrets {
            let event = try #require(ReportSanitizer.clean(Self.report(with: secret)))
            let text = String(decoding: try JSONSerialization.data(withJSONObject: event.serialize()), as: UTF8.self).replacing("\\/", with: "/")
            #expect(!text.contains(secret), "\(text)")
        }
    }

    @MainActor @Test func noMeetingLeavesTheDevice() throws {
        try withRecorder { _ in
            ProblemReporter.update(isOn: true, since: Date() - 60)
            #expect(SentrySDK.isEnabled)
            for secret in Self.secrets {
                SentrySDK.configureScope { scope in
                    scope.setTag(value: secret, key: "meeting")
                    scope.setExtra(value: secret, key: "meeting")
                    scope.setContext(value: ["title": secret], key: "meeting")
                    scope.setUser(User(userId: secret))
                    scope.addAttachment(Attachment(data: Data(secret.utf8), filename: "\(secret).txt"))
                }
                let step = Breadcrumb(level: .info, category: "app")
                step.message = secret
                SentrySDK.addBreadcrumb(step)
                SentrySDK.capture(error: NSError(domain: secret, code: 1, userInfo: [NSLocalizedDescriptionKey: secret]))
                SentrySDK.capture(exception: NSException(name: NSExceptionName(secret), reason: secret, userInfo: ["title": secret]))
                SentrySDK.capture(message: secret)
                SentrySDK.capture(event: Self.report(with: secret))
            }
            FieldReports.send(ProblemReport(.alarmsNotSet, count: 2))
            SentrySDK.flush(timeout: 10)
            let sent = Recorder.texts.joined(separator: "\n").replacing("\\/", with: "/")
            #expect(sent.contains("Alarms are missing after a check"), "The real problem arrives")
            for secret in Self.secrets { #expect(!sent.contains(secret), "\(secret)") }
            for part in ["\"user\":", "server_name", "timezone", "locale", "\"type\":\"session\"", "\"type\":\"transaction\"", "\"type\":\"attachment\""] {
                #expect(!sent.contains(part), "\(part)")
            }
            #expect(sent.contains("\"infer_ip\":\"never\""), "Sentry must not take the address of the connection")
        }
    }

    /// Without a connection reports wait on the device. "Off" removes them.
    @MainActor @Test func offRemovesWaitingReportsAlsoForLaterLaunches() throws {
        try withRecorder(isOnline: false) { folder in
            ProblemReporter.update(isOn: true)
            FieldReports.send(ProblemReport(.alarmsNotSet))
            SentrySDK.flush(timeout: 5)
            let waiting = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            #expect(waiting.contains { $0.path().contains("envelopes/") }, "\(waiting)")

            Recorder.reset(isOnline: true)
            ProblemReporter.update(isOn: false)
            #expect(!SentrySDK.isEnabled && !FileManager.default.fileExists(atPath: folder.path()))
            FieldReports.send(ProblemReport(.calendarNotRead))
            // A later launch with reports off, then one with a new yes.
            ProblemReporter.update(isOn: false)
            #expect(!SentrySDK.isEnabled)
            ProblemReporter.update(isOn: true)
            SentrySDK.flush(timeout: 5)
            #expect(Recorder.texts.isEmpty, "\(Recorder.texts)")
        }
    }

    @MainActor @Test func aNewYesDoesNotSendWhatWasLeftBefore() throws {
        try withSettings { settings, _ in
            try withRecorder { folder in
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let old = folder.appending(path: "SentryCrash-leftover")
                try Data("old".utf8).write(to: old)
                ProblemReporter.choose(true, in: settings)
                #expect(SentrySDK.isEnabled && !FileManager.default.fileExists(atPath: old.path()))
                ProblemReporter.choose(false, in: settings)
                #expect(!SentrySDK.isEnabled && settings.problemReportChoice == false)
            }
        }
    }
}

/// A network that goes nowhere and remembers what was sent.
private final class Recorder: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var isOnline = true
    nonisolated(unsafe) private static var sent: [String] = []

    static var texts: [String] { lock.withLock { sent } }
    static func reset(isOnline: Bool) { lock.withLock { (self.isOnline, sent) = (isOnline, []) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard Self.lock.withLock({ Self.isOnline }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let text = Self.unzipped(body)
        Self.lock.withLock { Self.sent.append("\(url)\n\(request.allHTTPHeaderFields ?? [:])\n\(text)") }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private var body: Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }

    /// Gzip is raw deflate between a header of 10 and an end of 8 bytes.
    private static func unzipped(_ data: Data) -> String {
        guard data.starts(with: [0x1F, 0x8B]) else { return String(decoding: data, as: UTF8.self) }
        let raw = Data(data.dropFirst(10).dropLast(8)) as NSData
        guard let text = try? raw.decompressed(using: .zlib) else { return "could not be unzipped" }
        return String(decoding: text as Data, as: UTF8.self)
    }
}
