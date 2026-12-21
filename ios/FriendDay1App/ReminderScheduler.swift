import Foundation
import FriendDay1Shared
import UserNotifications

final class ReminderScheduler {
    static let shared = ReminderScheduler()
    static let completeActionID = "FD1_COMPLETE"
    static let categoryID = "FD1_HOURLY"

    func registerCategories() {
        let complete = UNNotificationAction(
            identifier: Self.completeActionID,
            title: "完成",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [complete],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func reschedule() async {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()

        let store = AppGroupStore.shared
        guard store.hourlyReminderEnabled else { return }
        guard let task = store.currentTask else { return }

        let hours = store.quietHoursEnabled ? Array(8...23) : Array(0...23)
        for hour in hours {
            var components = DateComponents()
            components.hour = hour
            components.minute = 0

            let content = UNMutableNotificationContent()
            content.title = String(format: "%02d:00", hour)
            content.body = task.title
            content.sound = .default
            content.categoryIdentifier = Self.categoryID
            content.userInfo = ["taskID": task.id]
            content.interruptionLevel = .timeSensitive
            if #available(iOS 15.0, *) {
                content.relevanceScore = 1
            }

            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            let request = UNNotificationRequest(
                identifier: "fd1.hourly.\(hour)",
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
    }
}
