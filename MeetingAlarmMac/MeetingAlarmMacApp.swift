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
        MacCoordinator.shared.start()
        // Without a Dock icon the setup window would open behind others.
        if MacCoordinator.shared.needsSetup { NSApp.activate() }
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
