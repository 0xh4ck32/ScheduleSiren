import Foundation
import Testing
@testable import MeetingAlarm

/// Regression: no build up to 16 had the background mode, so iOS refused every
/// refresh request and the calendar was only read when the app was opened.
/// The tests run inside the app, so `Bundle.main` is what gets installed.
@Test func theAppMayRefreshInTheBackground() {
    let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
    #expect(modes.contains("fetch"), "BGAppRefreshTaskRequest needs UIBackgroundModes: fetch (project.yml)")
    let identifiers = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
    #expect(identifiers.contains(BGRefreshManager.taskIdentifier))
}
