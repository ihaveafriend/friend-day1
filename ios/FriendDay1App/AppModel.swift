import Combine
import Foundation
import FriendDay1Shared
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var tasks: [FriendTask] = []
    @Published var memories: [MemoryItem] = []
    @Published var layout: MainLayout = .blocks
    @Published var voiceTier: VoiceTier = .pro
    @Published var isRecordingMemory = false
    @Published var toast: String?
    @Published var showProSheet = false
    @Published var showSettings = false
    @Published var showMemories = false
    @Published var backendURL: String = FriendDay1Config.defaultBackendURL
    @Published var apiToken: String = ""
    @Published var quietHoursEnabled = true
    @Published var pendingVoiceLaunch: VoiceCaptureKind?

    private let store = AppGroupStore.shared
    private var memoryEngine: VoiceEngine?

    init() {
        reloadFromStore()
    }

    var openTasks: [FriendTask] {
        TaskSorting.sortOpenTasks(tasks)
    }

    var currentTask: FriendTask? {
        TaskSorting.currentTask(in: tasks)
    }

    func reloadFromStore() {
        tasks = store.tasks
        memories = store.memories
        layout = store.layout
        voiceTier = store.voiceTier
        backendURL = store.backendURL
        apiToken = store.apiToken
        quietHoursEnabled = store.quietHoursEnabled
    }

    func bootstrap() async {
        reloadFromStore()
        await ReminderScheduler.shared.requestAuthorization()
        await ReminderScheduler.shared.reschedule()
        do {
            _ = try await APIClient.shared.refreshTasks()
            _ = try await APIClient.shared.listMemories()
            await APIClient.shared.flushOfflineQueue()
            reloadFromStore()
        } catch {
            reloadFromStore()
        }
        WatchSessionManager.shared.pushSnapshot()
    }

    func complete(_ task: FriendTask) {
        store.complete(taskID: task.id, enqueueRemote: false)
        reloadFromStore()
        WatchSessionManager.shared.pushSnapshot()
        Task {
            try? await APIClient.shared.completeRemote(taskID: task.id)
            await ReminderScheduler.shared.reschedule()
            reloadFromStore()
        }
        flash("已完成")
    }

    func skipCurrent() {
        guard let current = currentTask else { return }
        store.skip(taskID: current.id, enqueueRemote: false)
        reloadFromStore()
        WatchSessionManager.shared.pushSnapshot()
        Task {
            try? await APIClient.shared.skipRemote(taskID: current.id)
            await ReminderScheduler.shared.reschedule()
            reloadFromStore()
        }
        flash("已跳过至同级末尾")
    }

    func setLayout(_ value: MainLayout) {
        layout = value
        store.layout = value
    }

    func setVoiceTier(_ value: VoiceTier) {
        voiceTier = value
        store.voiceTier = value
    }

    func saveSettings() {
        store.backendURL = backendURL
        store.apiToken = apiToken
        store.quietHoursEnabled = quietHoursEnabled
        Task { await ReminderScheduler.shared.reschedule() }
    }

    func toggleMemoryRecording() {
        if isRecordingMemory {
            Task { await finishMemoryRecording() }
        } else {
            Task { await startMemoryRecording() }
        }
    }

    func startMemoryRecording() async {
        isRecordingMemory = true
        let engine = makePreferredEngine()
        memoryEngine = engine
        do {
            try await engine.start(kind: .memory)
        } catch {
            if voiceTier == .pro {
                let fallback = SpeechVoiceEngine()
                memoryEngine = fallback
                do {
                    try await fallback.start(kind: .memory)
                    return
                } catch {
                    isRecordingMemory = false
                    flash("无法开始录音")
                    return
                }
            }
            isRecordingMemory = false
            flash("无法开始录音")
        }
    }

    func finishMemoryRecording() async {
        guard let engine = memoryEngine else {
            isRecordingMemory = false
            return
        }
        do {
            let text = try await stopEngine(engine)
            store.addMemory(text: text, source: "主App", enqueueRemote: false)
            try? await APIClient.shared.saveMemoryRemote(text: text, source: "主App")
            reloadFromStore()
            WatchSessionManager.shared.pushSnapshot()
            flash("已存入记忆库")
        } catch {
            flash("没有识别到内容")
        }
        isRecordingMemory = false
        memoryEngine = nil
    }

    func deleteMemory(_ item: MemoryItem) {
        store.deleteMemory(id: item.id, enqueueRemote: false)
        reloadFromStore()
        Task { try? await APIClient.shared.deleteMemoryRemote(id: item.id) }
    }

    func handle(url: URL) {
        guard url.scheme == FriendDay1Config.urlScheme else { return }
        let host = url.host ?? url.path.replacingOccurrences(of: "/", with: "")
        if host == "memory" {
            pendingVoiceLaunch = .memory
            Task { await startMemoryRecording() }
        } else if host == "voice" {
            pendingVoiceLaunch = .dictation
            Task { await runKeyboardDictation() }
        }
    }

    func runKeyboardDictation() async {
        let engine = makePreferredEngine()
        do {
            try await engine.start(kind: .dictation)
            try await Task.sleep(nanoseconds: 4_000_000_000)
            let text = try await stopEngine(engine)
            store.pendingTranscript = text
            flash("语音已回传键盘")
        } catch {
            if voiceTier == .pro {
                do {
                    let fallback = SpeechVoiceEngine()
                    try await fallback.start(kind: .dictation)
                    try await Task.sleep(nanoseconds: 4_000_000_000)
                    let text = try await fallback.stop()
                    store.pendingTranscript = text
                    flash("已改用离线苹果语音")
                    return
                } catch {
                    flash("语音识别失败")
                    return
                }
            }
            flash("语音识别失败")
        }
    }

    private func makePreferredEngine() -> VoiceEngine {
        voiceTier == .pro ? CloudVoiceEngine() : SpeechVoiceEngine()
    }

    private func stopEngine(_ engine: VoiceEngine) async throws -> String {
        do {
            return try await engine.stop()
        } catch {
            if let cloud = engine as? CloudVoiceEngine, let fileURL = cloud.fileURL {
                return try await SpeechVoiceEngine().transcribeFile(fileURL)
            }
            throw error
        }
    }

    func flash(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toast == message { toast = nil }
        }
    }
}
