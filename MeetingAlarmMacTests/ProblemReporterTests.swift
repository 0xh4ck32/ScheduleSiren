import Foundation
import MeetingAlarmCore
import Sentry
import Testing

/// What a problem report may hold (PR-09). The iPhone app uses the same file.
@Suite struct ProblemReporterTests {
    private func crash(_ kind: String) -> Event {
        let exception = Exception(value: "Salary talk with Alex", type: "Fictional")
        exception.mechanism = Mechanism(type: kind)
        let event = Event(level: .fatal)
        event.exceptions = [exception]
        return event
    }

    @Test(arguments: ["mach", "signal", "nsexception", "cpp_exception", "NSError", "HTTPClientError", "something new"])
    func textsThatCanQuoteAMeetingAreRemoved(kind: String) throws {
        let exception = try #require(ProblemReporter.removingUnknownTexts(crash(kind))?.exceptions?.first)
        #expect(exception.value == nil)
        #expect(exception.type == "Fictional")
    }

    @Test func anExceptionWithoutAKindLosesItsText() {
        let event = crash("mach")
        event.exceptions?.first?.mechanism = nil
        #expect(ProblemReporter.removingUnknownTexts(event)?.exceptions?.first?.value == nil)
    }

    @Test(arguments: ["AppHang", "watchdog_termination", "mx_hang_diagnostic"])
    func fixedTextsStay(kind: String) {
        #expect(ProblemReporter.removingUnknownTexts(crash(kind))?.exceptions?.first?.value != nil)
    }

    /// Found with a test crash: the message of `fatalError` came along.
    @Test func swiftsOwnWordsStayWithoutTheRest() {
        let event = crash("mach")
        event.exceptions?.first?.value = "App/File.swift:3: Fatal error: Duplicate values for key: 'Salary talk with Alex'"
        #expect(ProblemReporter.removingUnknownTexts(event)?.exceptions?.first?.value == "Duplicate values for key")
    }

    @Test func theDeviceIdentifierIsRemoved() {
        let event = crash("mach")
        event.context = ["app": ["device_app_hash": "abc", "app_version": "1.0"]]
        let app = ProblemReporter.removingUnknownTexts(event)?.context?["app"]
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

    @Test func reportsAreOnUntilTurnedOff() throws {
        let name = "ProblemReporterTests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        #expect(settings.sendsProblemReports)
        settings.sendsProblemReports = false
        #expect(!SettingsStore(defaults: defaults).sendsProblemReports)
    }
}
