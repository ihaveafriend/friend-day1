import Foundation

public final class AppGroupStore: @unchecked Sendable {
    public static let shared = AppGroupStore()

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private enum Key {
        static let tasks = "fd1.tasks"
        static let memories = "fd1.memories"
        static let pendingTranscript = "fd1.pendingTranscript"
        static let pendingMemory = "fd1.pendingMemory"
        static let voiceMode = "fd1.voiceMode"
        static let layout = "fd1.layout"
        static let voiceTier = "fd1.voiceTier"
        static let backendURL = "fd1.backendURL"
        static let apiToken = "fd1.apiToken"
        static let quietHoursEnabled = "fd1.quietHoursEnabled"
        static let lastHourlyStamp = "fd1.lastHourlyStamp"
        static let offlineQueue = "fd1.offlineQueue"
    }

    public init(suiteName: String = FriendDay1Config.appGroupID) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        seedDemoIfNeeded()
    }

    public var tasks: [FriendTask] {
        get { decode([FriendTask].self, key: Key.tasks) ?? [] }
        set { encode(newValue, key: Key.tasks) }
    }

    public var openTasks: [FriendTask] {
        TaskSorting.sortOpenTasks(tasks)
    }

    public var currentTask: FriendTask? {
        TaskSorting.currentTask(in: tasks)
    }

    public var memories: [MemoryItem] {
        get { decode([MemoryItem].self, key: Key.memories) ?? [] }
        set { encode(newValue, key: Key.memories) }
    }

    public var pendingTranscript: String? {
        get { defaults.string(forKey: Key.pendingTranscript) }
        set { defaults.set(newValue, forKey: Key.pendingTranscript) }
    }

    public var pendingMemoryText: String? {
        get { defaults.string(forKey: Key.pendingMemory) }
        set { defaults.set(newValue, forKey: Key.pendingMemory) }
    }

    public var layout: MainLayout {
        get { MainLayout(rawValue: defaults.string(forKey: Key.layout) ?? "") ?? .blocks }
        set { defaults.set(newValue.rawValue, forKey: Key.layout) }
    }

    public var voiceTier: VoiceTier {
        get { VoiceTier(rawValue: defaults.string(forKey: Key.voiceTier) ?? "") ?? .pro }
        set { defaults.set(newValue.rawValue, forKey: Key.voiceTier) }
    }

    public var backendURL: String {
        get {
            let value = defaults.string(forKey: Key.backendURL) ?? ""
            return value.isEmpty ? FriendDay1Config.defaultBackendURL : value
        }
        set { defaults.set(newValue, forKey: Key.backendURL) }
    }

    public var apiToken: String {
        get {
            // 设置里保存的空字符串不能覆盖打包进 Info.plist 的内置令牌。
            let saved = (defaults.string(forKey: Key.apiToken) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !saved.isEmpty {
                return saved
            }
            return FriendDay1Config.bundledAPIToken
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                defaults.removeObject(forKey: Key.apiToken)
            } else {
                defaults.set(trimmed, forKey: Key.apiToken)
            }
        }
    }

    public var quietHoursEnabled: Bool {
        get {
            if defaults.object(forKey: Key.quietHoursEnabled) == nil { return true }
            return defaults.bool(forKey: Key.quietHoursEnabled)
        }
        set { defaults.set(newValue, forKey: Key.quietHoursEnabled) }
    }

    public var voiceCaptureMode: String {
        get { defaults.string(forKey: Key.voiceMode) ?? "dictation" }
        set { defaults.set(newValue, forKey: Key.voiceMode) }
    }

    public func complete(taskID: String, enqueueRemote: Bool = true) {
        let stamp = Self.timestamp()
        tasks = TaskSorting.completing(taskID, in: tasks, at: stamp)
        if enqueueRemote {
            enqueue(["op": "complete", "id": taskID])
        }
    }

    public func skip(taskID: String, enqueueRemote: Bool = true) {
        tasks = TaskSorting.skipping(taskID, in: tasks)
        if enqueueRemote {
            enqueue(["op": "skip", "id": taskID])
        }
    }

    public func replaceTasks(_ items: [FriendTask]) {
        tasks = items
    }

    public func addMemory(text: String, source: String, kind: String = "voice_memory", enqueueRemote: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var items = memories
        let item = MemoryItem(
            id: "m_\(String(UUID().uuidString.prefix(12)))",
            text: trimmed,
            source: source,
            kind: kind,
            createdAt: Self.timestamp()
        )
        items.insert(item, at: 0)
        memories = items
        if enqueueRemote {
            enqueue(["op": "memory", "text": trimmed, "source": source, "kind": kind])
        }
    }

    public func deleteMemory(id: String, enqueueRemote: Bool = true) {
        memories = memories.filter { $0.id != id }
        if enqueueRemote {
            enqueue(["op": "memory_delete", "id": id])
        }
    }

    /// 只读取，不清空；键盘成功插入后再调用 clearPendingTranscript()。
    public func peekPendingTranscript() -> String? {
        defaults.synchronize()
        guard let value = pendingTranscript, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    public func clearPendingTranscript() {
        defaults.removeObject(forKey: Key.pendingTranscript)
        defaults.synchronize()
    }

    public func consumePendingTranscript() -> String? {
        let value = peekPendingTranscript()
        clearPendingTranscript()
        return value
    }

    public var offlineQueue: [[String: String]] {
        get { decode([[String: String]].self, key: Key.offlineQueue) ?? [] }
        set { encode(newValue, key: Key.offlineQueue) }
    }

    public func enqueue(_ item: [String: String]) {
        var queue = offlineQueue
        queue.append(item)
        offlineQueue = queue
    }

    public static func timestamp(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private func seedDemoIfNeeded() {
        guard tasks.isEmpty else { return }
        let stamp = Self.timestamp()
        tasks = [
            FriendTask(id: "t_demo_001", title: "把 Google 表格链接发给开发侧启动对接", priority: .p0, rowIndex: 1, source: "键盘", createdAt: stamp),
            FriendTask(id: "t_demo_002", title: "确认 TestFlight 测试名单与开发者账号进度", priority: .p1, rowIndex: 2, source: "主App", createdAt: stamp),
            FriendTask(id: "t_demo_003", title: "核对 VPS 健康检查与表格同步是否可用", priority: .p0, rowIndex: 3, source: "主App", createdAt: stamp),
            FriendTask(id: "t_demo_004", title: "用三十秒语音复盘今日内容方向", priority: .p2, rowIndex: 4, source: "手表", createdAt: stamp),
            FriendTask(id: "t_demo_005", title: "验证手表表盘只显示当前一条任务", priority: .p1, rowIndex: 5, source: "手表", createdAt: stamp),
            FriendTask(id: "t_demo_006", title: "配置 08:00 到 24:00 整点提醒", priority: .p0, rowIndex: 6, source: "主App", createdAt: stamp),
            FriendTask(id: "t_demo_007", title: "检查键盘顶部只保留任务打勾和更多菜单", priority: .p1, rowIndex: 7, source: "键盘", createdAt: stamp),
            FriendTask(id: "t_demo_008", title: "整理个人记忆库可查可删流程", priority: .p2, rowIndex: 8, source: "主App", createdAt: stamp)
        ]
    }

    private func encode<T: Encodable>(_ value: T, key: String) {
        if let data = try? encoder.encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? decoder.decode(type, from: data)
    }
}
