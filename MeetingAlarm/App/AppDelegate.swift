import MeetingAlarmCore
import UIKit

extension History {
    static let shared = History(directoryURL: .applicationSupportDirectory)
}

/// Records launches and swipes. SwiftUI reports neither.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private var openedScenes: Set<String> = []
    private let launchedAt = Date()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let refresh = switch application.backgroundRefreshStatus {
        case .available: "on"
        case .denied: "off"
        case .restricted: "restricted"
        @unknown default: "unknown"
        }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        History.shared.add(.launched(build: build, backgroundRefresh: refresh))
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneOpened), name: UIScene.willConnectNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(leftScreen), name: UIApplication.didEnterBackgroundNotification, object: nil)
        // Silent pushes only, so iOS asks the person nothing.
        if AppCoordinator.shared.sharing != nil { application.registerForRemoteNotifications() }
        return true
    }

    /// iCloud says that another device paused or resumed, turned one meeting
    /// off or on, answered an alarm or has a changed calendar.
    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        History.shared.add(.wokenByICloud(
            inBackground: application.applicationState != .active, aboutMeeting: CloudKitPauseCloud.isAboutMeeting(userInfo)))
        var finish: (() -> Void)? = { completionHandler(.newData) }
        Task {
            await AppCoordinator.shared.sharing?.sync(afterPush: true)
            await AppCoordinator.shared.sharing?.looked()
            finish?()
            finish = nil
        }
        // iOS allows about 30 seconds and wakes an app less often that takes
        // longer.
        Task {
            try? await Task.sleep(for: .seconds(25))
            finish?()
            finish = nil
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AlarmLog.app.error("pause sharing: no pushes: \(error.localizedDescription, privacy: .public)")
    }

    @objc private func sceneOpened(_ notification: Notification) {
        guard let scene = notification.object as? UIScene else { return }
        openedScenes.insert(scene.session.persistentIdentifier)
    }

    @objc private func leftScreen() {
        if !openedScenes.isEmpty { History.shared.add(.leftScreen) }
    }

    /// The app was closed in the app switcher, in this run or before it.
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        History.shared.add(.swipe(
            closed: Set(sceneSessions.map(\.persistentIdentifier)), openedInThisRun: openedScenes,
            sinceLaunch: Date().timeIntervalSince(launchedAt)))
    }
}
