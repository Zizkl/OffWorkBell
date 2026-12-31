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

@MainActor
final class ReminderStore: ObservableObject {
    static let shared = ReminderStore()
    @Published var settings: ReminderSettings
    @Published var records: [String: Date]
    @Published var next: Date?
    @Published var authorization: UNAuthorizationStatus = .notDetermined
    @Published var problem = ""
    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private var snoozeDay: String?
    private var snoozeAt: Date?
    private var scheduling = false
    private var dirty = false
    init() {
        let d = UserDefaults.standard
        settings = d.data(forKey: "settings").flatMap { try? JSONDecoder().decode(ReminderSettings.self, from: $0) } ?? ReminderSettings()
        records = d.data(forKey: "records").flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
        snoozeDay = d.string(forKey: "snoozeDay")
        snoozeAt = d.object(forKey: "snoozeAt") as? Date
    }
    func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
    var todayKey: String { dayKey(Date()) }
    var doneToday: Bool { records[todayKey] != nil }
    func persist() {
        defaults.set(try? JSONEncoder().encode(settings), forKey: "settings")
        defaults.set(try? JSONEncoder().encode(records), forKey: "records")
        defaults.set(snoozeDay, forKey: "snoozeDay")
        defaults.set(snoozeAt, forKey: "snoozeAt")
    }
    func update() {
        persist()
        Task { await refresh() }
    }
    func requestPermission() async {
        do { _ = try await center.requestAuthorization(options: [.alert, .sound, .badge]) }
        catch { await refresh(); problem = error.localizedDescription; return }
        await refresh()
    }
    func refresh() async {
        authorization = await center.notificationSettings().authorizationStatus
        await reschedule()
    }
    func mark(_ day: String) async {
        records[day] = Date()
        if snoozeDay == day { snoozeDay = nil; snoozeAt = nil }
        persist()
        await refresh()
    }
    func undo() async {
        records.removeValue(forKey: todayKey)
        snoozeDay = nil; snoozeAt = nil
        persist()
        await refresh()
    }
    func snooze() async {
        guard !doneToday else { return }
        snoozeDay = todayKey
        snoozeAt = Date().addingTimeInterval(20 * 60)
        persist()
        await refresh()
    }
    func handleNotification(action: String, day: String?) async {
        guard let day else { await refresh(); return }
        if action == "DONE" { await mark(day) }
        else if action == "SNOOZE", day == todayKey { await snooze() }
        else { await refresh() }
    }
    func plan(now: Date) -> [(String, Date)] {
        guard settings.enabled, authorization == .authorized || authorization == .provisional else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var result: [(String, Date)] = []
        for offset in 0..<30 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let key = dayKey(day)
            guard settings.weekdays.contains(cal.component(.weekday, from: day)), records[key] == nil else { continue }
            guard let first = cal.date(bySettingHour: settings.startMinutes / 60, minute: settings.startMinutes % 60, second: 0, of: day),
                  let last = cal.date(bySettingHour: settings.endMinutes / 60, minute: settings.endMinutes % 60, second: 0, of: day) else { continue }
            var time = key == snoozeDay ? (snoozeAt ?? first) : first
            while time <= last && result.count < 60 {
                if time > now.addingTimeInterval(2) { result.append((key, time)) }
                time = time.addingTimeInterval(Double(max(1, settings.interval) * 60))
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
            let items = plan(now: Date())
            next = nil
            problem = ""
            for (day, date) in items {
                let content = UNMutableNotificationContent()
                content.title = "下班铃"
                content.body = "记得下班打卡。"
                content.categoryIdentifier = "CLOCK_OUT"
                content.userInfo = ["day": day]
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                let id = "owb." + day + "." + String(Int(date.timeIntervalSince1970))
                let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
                do {
                    try await center.add(request)
                    if next == nil { next = date }
                } catch { problem = error.localizedDescription }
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
    @AppStorage("shortcutName") private var shortcutName = ""
    @Environment(\.openURL) private var openURL
    @State private var shortcutProblem = ""
    @State private var showShortcutProblem = false
    private func launchShortcut() {
        guard let url = ShortcutLink.url(name: shortcutName) else {
            shortcutProblem = "请先在提醒设置中填写快捷指令名称。"
            showShortcutProblem = true
            return
        }
        openURL(url) { accepted in
            if !accepted {
                shortcutProblem = "无法打开快捷指令。请检查设备是否安装快捷指令。"
                showShortcutProblem = true
            }
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(Date(), style: .date).font(.subheadline).foregroundStyle(.secondary)
                        Label(store.doneToday ? "今日已确认" : "今日未打卡", systemImage: store.doneToday ? "checkmark.circle.fill" : "bell.badge.fill")
                            .font(.title2.bold()).foregroundStyle(store.doneToday ? Color.green : Color.orange)
                        if let next = store.next {
                            Text("下次提醒：" + next.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
                        } else { Text("当前没有已安排的提醒").font(.subheadline).foregroundStyle(.secondary) }
                    }.padding(.vertical, 8)
                    if store.doneToday {
                        Button("撤销今日确认") { Task { await store.undo() } }
                    } else {
                        Button("去打卡（快捷指令）") { launchShortcut() }
                        Button("已打卡") { Task { await store.mark(store.todayKey) } }
                        Button("20分钟后提醒") { Task { await store.snooze() } }
                    }
                } footer: {
                    Text("此处仅记录手动确认，不代表考勤系统中的打卡结果。延后提醒不会超过当天最晚时间。")
                }
                if store.authorization == .notDetermined {
                    Section { Button("开启通知") { Task { await store.requestPermission() } } }
                } else if store.authorization == .denied {
                    Section { Text("通知已关闭，请在系统设置中允许通知。") }
                }
                if !store.problem.isEmpty { Section { Text(store.problem).foregroundStyle(.red) } }
                Section {
                    NavigationLink("提醒设置") { SettingsView() }
                    NavigationLink("历史记录") { HistoryView() }
                } footer: {
                    Text("系统限制待发通知数量。请定期打开 App 以补充提醒；长时间不打开可能停止后续提醒。")
                }
            }
            .navigationTitle("下班铃")
            .alert("快捷指令", isPresented: $showShortcutProblem) { Button("好", role: .cancel) { } } message: { Text(shortcutProblem) }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: ReminderStore
    @AppStorage("shortcutName") private var shortcutName = ""
    @State private var shortcutDraft = ""
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ReminderSettings()
    @State private var invalid = false
    private let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    func timeBinding(_ key: WritableKeyPath<ReminderSettings, Int>) -> Binding<Date> {
        Binding(get: {
            let minutes = draft[keyPath: key]
            return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        }, set: { value in
            let c = Calendar.current.dateComponents([.hour, .minute], from: value)
            draft[keyPath: key] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }
    var body: some View {
        Form {
            Section {
                Toggle("开启提醒", isOn: $draft.enabled)
                DatePicker("开始时间", selection: timeBinding(\.startMinutes), displayedComponents: .hourAndMinute)
                DatePicker("结束时间", selection: timeBinding(\.endMinutes), displayedComponents: .hourAndMinute)
                Stepper("提醒间隔：\(draft.interval) 分钟", value: $draft.interval, in: 5...120, step: 5)
            } header: { Text("提醒时间") }
            Section {
                TextField("快捷指令名称", text: $shortcutDraft)
            } header: { Text("打卡快捷指令") } footer: { Text("填写设备中快捷指令的准确名称；点击去打卡会启动它，不会自动确认打卡成功。") }
            Section("工作日") {
                ForEach(1...7, id: \.self) { day in
                    Toggle(names[day - 1], isOn: Binding(get: { draft.weekdays.contains(day) }, set: { enabled in
                        draft.weekdays.removeAll { $0 == day }
                        if enabled { draft.weekdays.append(day); draft.weekdays.sort() }
                    }))
                }
            }
        }
        .navigationTitle("提醒设置")
        .onAppear { draft = store.settings; shortcutDraft = shortcutName }
        .toolbar {
            Button("保存") {
                guard draft.startMinutes <= draft.endMinutes, !draft.enabled || !draft.weekdays.isEmpty else { invalid = true; return }
                shortcutName = shortcutDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                store.settings = draft
                store.update()
                dismiss()
            }
        }
        .alert("设置无效", isPresented: $invalid) {
            Button("好", role: .cancel) { }
        } message: { Text("结束时间不能早于开始时间；开启提醒时请至少选择一个工作日。") }
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: ReminderStore
    var body: some View {
        List {
            if store.records.isEmpty {
                Text("暂无确认记录").foregroundStyle(.secondary)
            } else {
                ForEach(store.records.keys.sorted(by: >), id: \.self) { day in
                    HStack {
                        Text(day)
                        Spacer()
                        Text("已确认").foregroundStyle(.green)
                        if let date = store.records[day] { Text(date, style: .time).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle("历史记录")
    }
}
