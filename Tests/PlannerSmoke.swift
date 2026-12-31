import Foundation
import UserNotifications

@main
struct PlannerSmoke {
    @MainActor static func main() async {
        let d = UserDefaults.standard
        for key in ["tasks.v2", "settings", "records", "snoozeDay", "snoozeAt", "shortcutName"] { d.removeObject(forKey: key) }
        let cal = Calendar.current
        let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 18))!
        let legacy = ReminderSettings()
        d.set(try! JSONEncoder().encode(legacy), forKey: "settings")
        d.set(try! JSONEncoder().encode(["2026-12-28": monday]), forKey: "records")
        d.set("旧快捷指令", forKey: "shortcutName")
        let store = ReminderStore()
        precondition(store.items.count == 1 && store.items[0].id == ReminderStore.legacyID)
        precondition(store.items[0].settings == legacy && store.items[0].records["2026-12-28"] == monday)
        precondition(store.items[0].shortcutName == "旧快捷指令")
        store.authorization = .authorized
        let key = store.dayKey(monday)
        var a = ReminderItem(); a.name = "甲"
        var b = ReminderItem(); b.name = "乙"
        let pa = store.candidates(a, now: monday)
        let pb = store.candidates(b, now: monday)
        precondition(pa.count == 60 && pb.count == 60)
        precondition(pa[0].0 == a.id && pb[0].0 == b.id && pa[0].3 == pb[0].3)
        precondition(cal.component(.hour, from: pa[0].3) == 18 && cal.component(.minute, from: pa[0].3) == 45)
        precondition(pa.filter { $0.1 == key }.count == 13)
        precondition(pa[1].3.timeIntervalSince(pa[0].3) == 1200)
        let merged = (pa + pb).sorted { $0.3 < $1.3 }.prefix(60)
        precondition(merged.count == 60 && Set(merged.map { $0.0 }) == Set([a.id, b.id]))
        a.records[key] = monday
        precondition(!store.candidates(a, now: monday).contains { $0.1 == key })
        precondition(store.candidates(b, now: monday).contains { $0.1 == key })
        b.snoozeDay = key; b.snoozeAt = monday.addingTimeInterval(1200)
        precondition(store.candidates(b, now: monday).first!.3 == b.snoozeAt)
        a.settings.enabled = false
        precondition(store.candidates(a, now: monday).isEmpty)
        store.authorization = .denied
        precondition(store.candidates(b, now: monday).isEmpty)
        store.items = [a, b]; store.persist()
        let reloaded = ReminderStore()
        precondition(reloaded.items == [a, b])
        await reloaded.handleNotification(action: "DONE", day: key, taskID: b.id.uuidString)
        precondition(reloaded.items[0].records[key] == monday && reloaded.items[1].records[key] != nil)
        precondition(ShortcutLink.url(name: " ") == nil && ShortcutLink.url(name: "测试 & A") != nil)
        print("Multi-task planner smoke passed")
    }
}
