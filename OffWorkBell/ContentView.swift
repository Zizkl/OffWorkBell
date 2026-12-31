import SwiftUI
import Combine
import UserNotifications

struct ReminderSettings: Codable, Equatable {
    var enabled = true
    var startMinutes = 1125
    var endMinutes = 1380
    var interval = 20
    var weekdays = [2, 3, 4, 5, 6]
}

struct ReminderItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "新任务"
    var settings = ReminderSettings()
    var shortcutName = ""
    var records: [String: Date] = [:]
    var snoozeDay: String?
    var snoozeAt: Date?
}

@MainActor
final class ReminderStore: ObservableObject {
    static let shared = ReminderStore()
    static let legacyID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    @Published var items: [ReminderItem]
    @Published var next: [UUID: Date] = [:]
    @Published var authorization: UNAuthorizationStatus = .notDetermined
    @Published var problem = ""
    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private var scheduling = false
    private var dirty = false
    private var storageError = false
    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "tasks.v2") {
            if let saved = try? JSONDecoder().decode([ReminderItem].self, from: data) { items = saved }
            else { items = []; storageError = true; problem = "无法读取任务数据，请勿删除应用。" }
        } else {
            var old = ReminderItem()
            old.id = Self.legacyID; old.name = "下班打卡"
            old.settings = d.data(forKey: "settings").flatMap { try? JSONDecoder().decode(ReminderSettings.self, from: $0) } ?? ReminderSettings()
            old.records = d.data(forKey: "records").flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
            old.snoozeDay = d.string(forKey: "snoozeDay"); old.snoozeAt = d.object(forKey: "snoozeAt") as? Date
            old.shortcutName = d.string(forKey: "shortcutName") ?? ""
            items = [old]
        }
    }
    func dayKey(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
    var todayKey: String { dayKey(Date()) }
    func persist() {
        guard !storageError else { return }
        do { defaults.set(try JSONEncoder().encode(items), forKey: "tasks.v2") }
        catch { problem = "保存任务失败：" + error.localizedDescription }
    }
    func save(_ draft: ReminderItem) {
        guard !storageError else { return }
        if let i = items.firstIndex(where: { $0.id == draft.id }) {
            var updated = draft; updated.records = items[i].records; updated.snoozeDay = items[i].snoozeDay; updated.snoozeAt = items[i].snoozeAt; items[i] = updated
        } else { items.append(draft) }
        persist(); Task { await refresh() }
    }
    func delete(_ id: UUID) {
        guard !storageError else { return }
        items.removeAll { $0.id == id }; persist(); Task { await refresh() }
    }
    func requestPermission() async {
        do { _ = try await center.requestAuthorization(options: [.alert, .sound, .badge]) }
        catch { problem = error.localizedDescription; return }
        await refresh()
    }
    func refresh() async {
        authorization = await center.notificationSettings().authorizationStatus
        guard !storageError else { return }
        await reschedule()
    }
    func mark(_ id: UUID, day: String) async {
        guard !storageError, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].records[day] = Date()
        if items[i].snoozeDay == day { items[i].snoozeDay = nil; items[i].snoozeAt = nil }
        persist(); await refresh()
    }
    func undo(_ id: UUID) async {
        guard !storageError, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].records.removeValue(forKey: todayKey); items[i].snoozeDay = nil; items[i].snoozeAt = nil
        persist(); await refresh()
    }
    func snooze(_ id: UUID) async {
        guard !storageError, let i = items.firstIndex(where: { $0.id == id }), items[i].records[todayKey] == nil else { return }
        items[i].snoozeDay = todayKey; items[i].snoozeAt = Date().addingTimeInterval(20 * 60)
        persist(); await refresh()
    }
    func handleNotification(action: String, day: String?, taskID: String?) async {
        guard let day = day else { await refresh(); return }
        guard let id = taskID == nil ? Self.legacyID : taskID.flatMap(UUID.init(uuidString:)) else { await refresh(); return }
        if action == "DONE" { await mark(id, day: day) }
        else if action == "SNOOZE", day == todayKey { await snooze(id) }
        else { await refresh() }
    }
    func candidates(_ item: ReminderItem, now: Date) -> [(UUID, String, String, Date)] {
        let s = item.settings
        guard s.enabled, authorization == .authorized || authorization == .provisional else { return [] }
        let cal = Calendar.current; let today = cal.startOfDay(for: now)
        var result: [(UUID, String, String, Date)] = []
        for offset in 0..<30 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let key = dayKey(day)
            guard s.weekdays.contains(cal.component(.weekday, from: day)), item.records[key] == nil else { continue }
            guard let first = cal.date(bySettingHour: s.startMinutes / 60, minute: s.startMinutes % 60, second: 0, of: day),
                  let last = cal.date(bySettingHour: s.endMinutes / 60, minute: s.endMinutes % 60, second: 0, of: day) else { continue }
            var time = key == item.snoozeDay ? (item.snoozeAt ?? first) : first
            while time <= last && result.count < 60 {
                if time > now.addingTimeInterval(2) { result.append((item.id, key, item.name, time)) }
                time = time.addingTimeInterval(Double(max(1, s.interval) * 60))
            }
            if result.count >= 60 { break }
        }
        return result
    }
    func reschedule() async {
        dirty = true
        guard !scheduling else { return }
        scheduling = true
        repeat {
            dirty = false
            let old = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: old.map { $0.identifier }.filter { $0.hasPrefix("owb.") })
            let now = Date()
            let plan = items.flatMap { candidates($0, now: now) }.sorted { $0.3 < $1.3 }.prefix(60)
            next = [:]
            for (id, day, name, date) in plan {
                let content = UNMutableNotificationContent()
                content.title = "下班铃"; content.body = name; content.categoryIdentifier = "CLOCK_OUT"
                content.userInfo = ["day": day, "taskID": id.uuidString]; content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                let request = UNNotificationRequest(identifier: "owb.\(id.uuidString).\(day).\(Int(date.timeIntervalSince1970))", content: content, trigger: trigger)
                do { try await center.add(request); if next[id] == nil { next[id] = date } }
                catch { problem = error.localizedDescription }
                if dirty { break }
            }
        } while dirty
        scheduling = false
    }
}

enum ShortcutLink {
    static func url(name: String) -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "shortcuts://run-shortcut?name=" + encoded)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: ReminderStore
    @Environment(\.openURL) private var openURL
    @State private var shortcutProblem = ""
    @State private var showShortcutProblem = false
    private func launch(_ item: ReminderItem) {
        guard let url = ShortcutLink.url(name: item.shortcutName) else {
            shortcutProblem = "请先在任务设置中填写快捷指令名称。"; showShortcutProblem = true; return
        }
        openURL(url) { accepted in
            if !accepted { shortcutProblem = "无法打开快捷指令，请检查设备是否安装快捷指令。"; showShortcutProblem = true }
        }
    }
    var body: some View {
        NavigationStack {
            List {
                if store.items.isEmpty { Text("暂无任务，请添加任务。").foregroundStyle(.secondary) }
                ForEach(store.items) { item in
                    Section {
                        Label(item.records[store.todayKey] == nil ? "今日未完成" : "今日已确认", systemImage: item.records[store.todayKey] == nil ? "bell.badge.fill" : "checkmark.circle.fill")
                            .foregroundStyle(item.records[store.todayKey] == nil ? Color.orange : Color.green)
                        if let date = store.next[item.id] { Text("下次提醒：" + date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline) }
                        else { Text(item.settings.enabled ? "暂无已安排的提醒" : "提醒已关闭").font(.subheadline).foregroundStyle(.secondary) }
                        if item.records[store.todayKey] != nil {
                            Button("撤销今日确认") { Task { await store.undo(item.id) } }
                        } else {
                            Button("运行快捷指令") { launch(item) }
                            Button("已完成") { Task { await store.mark(item.id, day: store.todayKey) } }
                            Button("20分钟后提醒") { Task { await store.snooze(item.id) } }
                        }
                        NavigationLink("编辑任务") { TaskEditorView(item: item, isNew: false) }
                        NavigationLink("历史记录") { HistoryView(id: item.id) }
                    } header: { Text(item.name) }
                }
                if store.authorization == .notDetermined { Section { Button("开启通知") { Task { await store.requestPermission() } } } }
                else if store.authorization == .denied { Section { Text("通知已关闭，请在系统设置中允许通知。") } }
                if !store.problem.isEmpty { Section { Text(store.problem).foregroundStyle(.red) } }
                Section { NavigationLink("添加任务") { TaskEditorView(item: ReminderItem(), isNew: true) } }
                footer: { Text("每个任务独立确认。系统限制待发通知数量；请定期打开 App 以补充提醒。快捷指令不会自动确认完成。") }
            }
            .navigationTitle("下班铃")
            .alert("快捷指令", isPresented: $showShortcutProblem) { Button("好", role: .cancel) {} } message: { Text(shortcutProblem) }
        }
    }
}

struct TaskEditorView: View {
    @EnvironmentObject var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ReminderItem
    @State private var invalid = false
    @State private var deleting = false
    let isNew: Bool
    private let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    init(item: ReminderItem, isNew: Bool) { _draft = State(initialValue: item); self.isNew = isNew }
    private func timeBinding(_ key: WritableKeyPath<ReminderSettings, Int>) -> Binding<Date> {
        Binding(get: {
            let minutes = draft.settings[keyPath: key]
            return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        }, set: { value in
            let c = Calendar.current.dateComponents([.hour, .minute], from: value)
            draft.settings[keyPath: key] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }
    var body: some View {
        Form {
            Section("任务") {
                TextField("任务名称", text: $draft.name)
                Toggle("开启提醒", isOn: $draft.settings.enabled)
            }
            Section("提醒时间") {
                DatePicker("开始时间", selection: timeBinding(\.startMinutes), displayedComponents: .hourAndMinute)
                DatePicker("结束时间", selection: timeBinding(\.endMinutes), displayedComponents: .hourAndMinute)
                Stepper("提醒间隔：\(draft.settings.interval) 分钟", value: $draft.settings.interval, in: 5...120, step: 5)
            }
            Section("快捷指令") {
                TextField("快捷指令名称", text: $draft.shortcutName)
                Text("填写设备中快捷指令的准确名称；运行后仍需手动确认。").font(.footnote).foregroundStyle(.secondary)
            }
            Section("工作日") {
                ForEach(1...7, id: \.self) { day in
                    Toggle(names[day - 1], isOn: Binding(get: { draft.settings.weekdays.contains(day) }, set: { enabled in
                        draft.settings.weekdays.removeAll { $0 == day }
                        if enabled { draft.settings.weekdays.append(day); draft.settings.weekdays.sort() }
                    }))
                }
            }
            if !isNew { Section { Button("删除任务", role: .destructive) { deleting = true } } }
        }
        .navigationTitle(isNew ? "添加任务" : "编辑任务")
        .toolbar {
            Button("保存") {
                draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                draft.shortcutName = draft.shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !draft.name.isEmpty, draft.settings.startMinutes <= draft.settings.endMinutes, !draft.settings.enabled || !draft.settings.weekdays.isEmpty else { invalid = true; return }
                store.save(draft); dismiss()
            }
        }
        .alert("设置无效", isPresented: $invalid) { Button("好", role: .cancel) {} } message: { Text("请填写任务名称；结束时间不能早于开始时间；开启提醒时至少选择一个工作日。") }
        .confirmationDialog("删除此任务及其记录？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除任务", role: .destructive) { store.delete(draft.id); dismiss() }
            Button("取消", role: .cancel) {}
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: ReminderStore
    let id: UUID
    var body: some View {
        List {
            if let item = store.items.first(where: { $0.id == id }) {
                if item.records.isEmpty { Text("暂无确认记录").foregroundStyle(.secondary) }
                else {
                    ForEach(item.records.keys.sorted(by: >), id: \.self) { day in
                        HStack {
                            Text(day); Spacer(); Text("已确认").foregroundStyle(.green)
                            if let date = item.records[day] { Text(date, style: .time).foregroundStyle(.secondary) }
                        }
                    }
                }
            } else { Text("任务已删除") }
        }
        .navigationTitle("历史记录")
    }
}
