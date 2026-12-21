import FriendDay1Shared
import SwiftUI
import UIKit
import UserNotifications

@main
struct FriendDay1App: App {
    @StateObject private var model = AppModel()
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onOpenURL { url in
                    model.handle(url: url)
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        ReminderScheduler.shared.registerCategories()
        WatchSessionManager.shared.activate()
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        if response.actionIdentifier == ReminderScheduler.completeActionID {
            if let taskID = response.notification.request.content.userInfo["taskID"] as? String {
                AppGroupStore.shared.complete(taskID: taskID, enqueueRemote: false)
                try? await APIClient.shared.completeRemote(taskID: taskID)
                WatchSessionManager.shared.pushSnapshot()
                await ReminderScheduler.shared.reschedule()
            }
        }
    }
}
