import MeetingAlarmCore
import SwiftUI

@main
struct MeetingAlarmMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var coordinator = MacCoordinator.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuView(coordinator: coordinator)
        } label: {
            MenuBarLabel(coordinator: coordinator)
        }
        .menuBarExtraStyle(.window)

        Window("Welcome to Schedule Siren", id: "setup") {
            SetupView(coordinator: coordinator)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(coordinator.needsSetup ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        // A widget's link would otherwise open this window, the first one.
        // `AppDelegate` opens the right one.
        .handlesExternalEvents(matching: [])

        // Opened by a click on a widget, from the menu, and when the app is
        // opened again: macOS hides the bell when the menu bar is full.
        Window("Schedule Siren", id: "main") {
            MainView(coordinator: coordinator)
                // In the Dock and the app switcher only while it is open.
                .onAppear { NSApp.setActivationPolicy(.regular) }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .defaultSize(width: 940, height: 660)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        // The menu, for the end-to-end tests: a full menu bar hides the bell.
        Window("Schedule Siren", id: "menu") {
            MenuView(coordinator: coordinator)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.topLeading)
        .commandsRemoved()
        .defaultLaunchBehavior(MacEnvironment.showsMenuWindow ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .onChange(of: coordinator.windowRequests) {
            openWindow(id: coordinator.needsSetup ? "setup" : "main")
            NSApp.activate()
        }

        Settings {
            MacSettingsView(coordinator: coordinator)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        ProblemReporter.start(settings: MacCoordinator.shared.settings)
        if !MacEnvironment.isDemo {
            let history = History(directoryURL: .applicationSupportDirectory)
            history.add(.launched(build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?", backgroundRefresh: nil))
            MacCoordinator.shared.history = history
        }
        MacCoordinator.shared.start()
        // Silent pushes only, so macOS asks the person nothing.
        if MacCoordinator.shared.sharing != nil { NSApp.registerForRemoteNotifications() }
        // Without a Dock icon the setup window would open behind others.
        if MacCoordinator.shared.needsSetup { NSApp.activate() }
    }

    /// iCloud says that another device paused or resumed,
    /// or turned one meeting off or on.
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        MacCoordinator.shared.history?.add(.wokenByICloud(
            inBackground: !application.isActive, aboutMeeting: CloudKitPauseCloud.isAboutMeeting(userInfo)))
        MacCoordinator.shared.startSharing(afterPush: true)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AlarmLog.app.error("pause sharing: no pushes: \(error.localizedDescription, privacy: .public)")
    }

    /// Opened again from Finder, Spotlight or Launchpad while it runs.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MacCoordinator.shared.openedAgain()
        return false
    }

    /// A click on a widget.
    func application(_ application: NSApplication, open urls: [URL]) { MacCoordinator.shared.openedAgain() }

    /// The alerts need the app to go on.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { MacCoordinator.shared.willQuit() }
}
