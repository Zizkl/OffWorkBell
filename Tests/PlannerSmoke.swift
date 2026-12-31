import Foundation
import UserNotifications

@main
struct PlannerSmoke {
    @MainActor static func main() {
        UserDefaults.standard.removeObject(forKey: "snoozeDay")
        UserDefaults.standard.removeObject(forKey: "snoozeAt")
        let store = ReminderStore()
        store.settings = ReminderSettings()
        store.records = [:]
        store.authorization = .authorized
        let cal = Calendar.current
        let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 18))!
        precondition(cal.component(.weekday, from: monday) == 2)
        let plan = store.plan(now: monday)
        precondition(plan.count == 60)
        precondition(cal.component(.hour, from: plan[0].1) == 18 && cal.component(.minute, from: plan[0].1) == 45)
        precondition(plan[1].1.timeIntervalSince(plan[0].1) == 1200)
        let key = store.dayKey(monday)
        precondition(plan.filter { $0.0 == key }.count == 13)
        precondition(plan.allSatisfy { (2...6).contains(cal.component(.weekday, from: $0.1)) })
        store.records[key] = monday
        let afterDone = store.plan(now: monday)
        precondition(!afterDone.contains { $0.0 == key })
        precondition(cal.component(.weekday, from: afterDone[0].1) == 3)
        store.settings.enabled = false
        precondition(store.plan(now: monday).isEmpty)
        store.settings.enabled = true
        store.authorization = .denied
        precondition(store.plan(now: monday).isEmpty)
        let delayed = cal.date(bySettingHour: 19, minute: 17, second: 0, of: monday)!
        UserDefaults.standard.set(key, forKey: "snoozeDay")
        UserDefaults.standard.set(delayed, forKey: "snoozeAt")
        let snoozed = ReminderStore()
        snoozed.settings = ReminderSettings()
        snoozed.records = [:]
        snoozed.authorization = .authorized
        let delayedPlan = snoozed.plan(now: monday)
        precondition(delayedPlan[0].1 == delayed)
        precondition(delayedPlan[1].1.timeIntervalSince(delayed) == 1200)
        let tuesday = cal.date(byAdding: .day, value: 1, to: monday)!
        let nextDay = snoozed.plan(now: tuesday)
        precondition(cal.component(.hour, from: nextDay[0].1) == 18 && cal.component(.minute, from: nextDay[0].1) == 45)
        UserDefaults.standard.removeObject(forKey: "snoozeDay")
        UserDefaults.standard.removeObject(forKey: "snoozeAt")
        precondition(ShortcutLink.url(name: "  ") == nil)
        let link = ShortcutLink.url(name: " 打卡 & +/? ")!
        let parts = URLComponents(url: link, resolvingAgainstBaseURL: false)!
        precondition(parts.scheme == "shortcuts" && parts.host == "run-shortcut")
        precondition(parts.queryItems?.count == 1 && parts.queryItems?.first?.value == "打卡 & +/?")
        print("Planner smoke checks passed")
    }
}
