import SwiftUI
import UIKit
import UserNotifications

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let done = UNNotificationAction(identifier: "DONE", title: "已打卡", options: [])
        let later = UNNotificationAction(identifier: "SNOOZE", title: "20分钟后提醒", options: [])
        let category = UNNotificationCategory(identifier: "CLOCK_OUT", actions: [done, later], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([category])
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completion: @escaping () -> Void) {
        let day = response.notification.request.content.userInfo["day"] as? String
        let taskID = response.notification.request.content.userInfo["taskID"] as? String
        let action = response.actionIdentifier
        Task { @MainActor in
            await ReminderStore.shared.handleNotification(action: action, day: day, taskID: taskID)
            completion()
        }
    }
    func applicationSignificantTimeChange(_ application: UIApplication) {
        Task { @MainActor in await ReminderStore.shared.refresh() }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner, .list, .sound])
        Task { @MainActor in await ReminderStore.shared.refresh() }
    }
}

@main
struct OffWorkBellApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var delegate
    @StateObject private var store = ReminderStore.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store)
                .task { await store.refresh() }
                .onChange(of: phase) { value in
                    if value == .active { Task { await store.refresh() } }
                }
        }
    }
}
