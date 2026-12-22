import SwiftUI
import UIKit
import UserNotifications

@main
struct FriendDay1App: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("themeMode") private var themeModeRaw: String = Day1ThemeMode.system.rawValue

    private var resolvedColorScheme: ColorScheme? {
        (Day1ThemeMode(rawValue: themeModeRaw) ?? .system).colorScheme
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(resolvedColorScheme)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        WatchSessionManager.shared.activate()
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let body = (info["nudgeBody"] as? String) ?? response.notification.request.content.body
        let missionId = (info["missionId"] as? String) ?? ""
        await MainActor.run {
            HourlyNudgeScheduler.shared.handleNotificationTap(body: body, missionId: missionId)
        }
    }
}
