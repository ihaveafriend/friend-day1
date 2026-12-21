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
        static let hourlyReminderEnabled = "fd1.hourlyReminderEnabled"
        static let lastHourlyStamp = "fd1.lastHourlyStamp"
        static let offlineQueue = "fd1.offlineQueue"

        // v0.3.0 Background Voice IPC
        static let backgroundHeartbeat = "fd1.voice.heartbeat"
        static let voiceState = "fd1.voice.state"
        static let livePartialText = "fd1.voice.partialText"
        static let liveAudioLevel = "fd1.voice.audioLevel"
        static let finalTranscript = "fd1.voice.finalTranscript"
        static let finalIntent = "fd1.voice.finalIntent"
        static let actionSummary = "fd1.voice.actionSummary"
        static let voiceResultID = "fd1.voice.resultID"
        static let lastConsumedResultID = "fd1.voice.lastConsumedResultID"
        static let voiceErrorMessage = "fd1.voice.errorMessage"

        // v0.3.0 Onboarding & 2-hour Focus Banner Rhythm
        static let hasCompletedOnboarding = "fd1.onboarding.completed"
        static let focusBannerIntervalHours = "fd1.focusBanner.intervalHours"
        static let lastFocusBannerShownAt = "fd1.focusBanner.lastShownAt"
        static let firstInstalledAt = "fd1.firstInstalledAt"
    }

    public init(suiteName: String = FriendDay1Config.appGroupID) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if defaults.double(forKey: Key.firstInstalledAt) == 0 {
            defaults.set(Date().timeIntervalSince1970, forKey: Key.firstInstalledAt)
        }
        // Clean up any leftover demo tasks from earlier builds
        let existing = decode([FriendTask].self, key: Key.tasks) ?? []
        if existing.contains(where: { $0.id.hasPrefix("t_demo_") }) {
            let cleaned = existing.filter { !$0.id.hasPrefix("t_demo_") }
            encode(cleaned, key: Key.tasks)
        }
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

    public var hourlyReminderEnabled: Bool {
        get {
            if defaults.object(forKey: Key.hourlyReminderEnabled) == nil { return true }
            return defaults.bool(forKey: Key.hourlyReminderEnabled)
        }
        set { defaults.set(newValue, forKey: Key.hourlyReminderEnabled) }
    }

    public var voiceCaptureMode: String {
        get { defaults.string(forKey: Key.voiceMode) ?? "dictation" }
        set { defaults.set(newValue, forKey: Key.voiceMode) }
    }

    // MARK: - Background Voice IPC (file-based, see VoiceChannelFile)

    private var channel: VoiceChannelFile { VoiceChannelFile.shared }

    /// true when this process can reach the shared App Group container.
    public var isAppGroupAvailable: Bool { channel.isContainerAvailable }

    public var voiceChannelSnapshot: VoiceChannelSnapshot { channel.read() }

    public var backgroundHeartbeat: Double {
        get { channel.read().heartbeat }
        set {
            channel.update {
                $0.heartbeat = newValue
                $0.keepAlive = newValue > 0
            }
        }
    }

    public var isBackgroundVoiceReady: Bool {
        channel.isReady(channel.read())
    }

    /// Main app heartbeat. keepAlive=false clears it (manual stop or idle sleep).
    public func writeHeartbeat(keepAlive: Bool = true, slept: Bool = false) {
        channel.update {
            if keepAlive {
                $0.heartbeat = Date().timeIntervalSince1970
                $0.keepAlive = true
                $0.sleptAt = 0
            } else {
                $0.heartbeat = 0
                $0.keepAlive = false
                if slept { $0.sleptAt = Date().timeIntervalSince1970 }
            }
        }
    }

    public var voiceState: String {
        get { channel.read().state }
        set { channel.update { $0.state = newValue } }
    }

    public var livePartialText: String {
        get { channel.read().partialText }
        set { channel.update { $0.partialText = newValue } }
    }

    public var liveAudioLevel: Double {
        get { channel.read().audioLevel }
        set { channel.update { $0.audioLevel = newValue } }
    }

    public var finalTranscript: String {
        get { channel.read().finalTranscript }
        set { channel.update { $0.finalTranscript = newValue } }
    }

    public var finalIntent: String {
        get { channel.read().finalIntent }
        set { channel.update { $0.finalIntent = newValue } }
    }

    public var actionSummary: String {
        get { channel.read().actionSummary }
        set { channel.update { $0.actionSummary = newValue } }
    }

    public var voiceResultID: String {
        get { channel.read().resultID }
        set { channel.update { $0.resultID = newValue } }
    }

    /// Stored locally in this process: only the keyboard consumes results, so no cross-process write races.
    public var lastConsumedResultID: String {
        get { defaults.string(forKey: Key.lastConsumedResultID) ?? "" }
        set { defaults.set(newValue, forKey: Key.lastConsumedResultID) }
    }

    public var voiceErrorMessage: String {
        get { channel.read().errorMessage }
        set { channel.update { $0.errorMessage = newValue } }
    }

    public func resetVoiceIPC() {
        channel.update {
            $0.state = "idle"
            $0.partialText = ""
            $0.audioLevel = 0
            $0.errorMessage = ""
        }
    }

    // MARK: - Onboarding & 2-Hour Focus Banner Rhythm

    public var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: Key.hasCompletedOnboarding) }
        set { defaults.set(newValue, forKey: Key.hasCompletedOnboarding) }
    }

    /// 2 = every 2 hours (default), 0 = off, -1 = always show
    public var focusBannerIntervalHours: Int {
        get {
            if defaults.object(forKey: Key.focusBannerIntervalHours) == nil { return 2 }
            return defaults.integer(forKey: Key.focusBannerIntervalHours)
        }
        set { defaults.set(newValue, forKey: Key.focusBannerIntervalHours) }
    }

    public var lastFocusBannerShownAt: Double {
        get { defaults.double(forKey: Key.lastFocusBannerShownAt) }
        set { defaults.set(newValue, forKey: Key.lastFocusBannerShownAt) }
    }

    public var firstInstalledAt: Double {
        get { defaults.double(forKey: Key.firstInstalledAt) }
        set { defaults.set(newValue, forKey: Key.firstInstalledAt) }
    }

    public func shouldShowFocusBanner(now: Date = Date()) -> Bool {
        let interval = focusBannerIntervalHours
        if interval == 0 { return false }
        if interval < 0 { return true }
        let ref = lastFocusBannerShownAt > 0 ? lastFocusBannerShownAt : firstInstalledAt
        guard ref > 0 else { return false }
        return now.timeIntervalSince1970 - ref >= Double(interval) * 3600.0
    }

    public func dismissFocusBanner(now: Date = Date()) {
        lastFocusBannerShownAt = now.timeIntervalSince1970
    }

    // MARK: - Tasks & Memories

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

    public func replaceTasks(_ incoming: [FriendTask]) {
        tasks = incoming
    }

    public func addMemory(text: String, source: String, enqueueRemote: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = MemoryItem(id: "m_\(UUID().uuidString.prefix(12))", text: trimmed, source: source, kind: "voice_memory", createdAt: Self.timestamp())
        var list = memories
        list.insert(item, at: 0)
        memories = list
        if enqueueRemote {
            enqueue(["op": "memory", "text": trimmed, "source": source, "kind": "voice_memory"])
        }
    }

    public func deleteMemory(id: String, enqueueRemote: Bool = true) {
        memories = memories.filter { $0.id != id }
        if enqueueRemote {
            enqueue(["op": "memory_delete", "id": id])
        }
    }

    public func peekPendingTranscript() -> String? {
        guard let value = pendingTranscript, !value.isEmpty else { return nil }
        return value
    }

    public func clearPendingTranscript() {
        pendingTranscript = nil
    }

    public func consumePendingTranscript() -> String? {
        guard let value = pendingTranscript, !value.isEmpty else { return nil }
        pendingTranscript = nil
        return value
    }

    public func consumePendingMemory() -> String? {
        guard let value = pendingMemoryText, !value.isEmpty else { return nil }
        pendingMemoryText = nil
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

    public func shouldShowHourlyBanner(now: Date = Date()) -> Bool {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        if quietHoursEnabled && hour < 8 {
            return false
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HH"
        let stamp = formatter.string(from: now)
        return defaults.string(forKey: Key.lastHourlyStamp) != stamp
    }

    public func markHourlyBannerShown(now: Date = Date()) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HH"
        defaults.set(formatter.string(from: now), forKey: Key.lastHourlyStamp)
    }

    public static func timestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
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
