import MeetingAlarmCore
import SwiftUI

// PoC app entry (PRD §8 gate). BG task handler registration must happen at
// launch, before any background delivery (Apple: BGTaskScheduler docs).
@main
struct MeetingAlarmApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        #if DEBUG
        // Test-harness state reset (docs/TESTING.md): the UI test runner
        // passes -MAUITestReset so every run starts clean. DEBUG-only.
        AppCoordinator.resetTestStateIfNeeded()
        #endif
        ProblemReporter.start()
        // Remote alarm-delivery test (PoC T2): -MAArmTestAlarm arms the
        // 2-minute test alarm at launch so presentation can be verified
        // on a physical device without manual interaction. Launch-argument
        // gated (inert in normal use); intentionally NOT DEBUG-gated so it
        // is present in the Release build deployed to the test device.
        AppCoordinator.shared.armTestAlarmIfNeeded()
        BGRefreshManager.register()
        AppCoordinator.shared.reviewAlarmsIfNeeded()
        AppCoordinator.shared.startAlarmObserver()
        // Not in unit tests, whose meetings a check would replace.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { AppCoordinator.shared.startCalendarObserver() }
        WatchLink.shared.activate()
    }

    /// The unit tests draw each screen themselves, with their own meetings.
    /// The app's own screen checks the real calendar as soon as it appears,
    /// and that check replaced the tests' meetings mid-test.
    @ViewBuilder private var launchScreen: some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            Color.clear
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            launchScreen
                .onOpenURL { url in
                    // Widgets open the app with schedulesiren://refresh.
                    guard url.scheme == "schedulesiren", url.host() == "refresh" else { return }
                    Task { await AppCoordinator.shared.reconcile(.widget) }
                }
                // Join on the Watch, continued here through Handoff (WR-05).
                .onContinueUserActivity(WatchState.joinActivity) { activity in
                    guard let id = activity.userInfo?[WatchState.joinActivityID] as? String else { return }
                    Task { await AppCoordinator.shared.joinFromAlarm(occurrenceIDs: [id]) }
                }
        }
    }
}