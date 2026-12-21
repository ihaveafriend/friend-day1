import AVFoundation
import Combine
import Foundation
import FriendDay1Shared
import SwiftUI

enum VoiceCapturePhase: Equatable {
    case preparing
    case permissionDenied
    case recording
    case processing
    case dictationDone
    case memorySaved
    case failed
}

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
    @Published var showVoiceCapture = false
    @Published var captureKind: VoiceCaptureKind = .dictation
    @Published var capturePhase: VoiceCapturePhase = .preparing
    @Published var captureLevel: Double = 0
    @Published var captureElapsed: Double = 0
    @Published var captureResult: String = ""
    @Published var captureError: String?

    private let store = AppGroupStore.shared
    private let captureRecorder = ManualAudioRecorder()
    private var captureMeterTask: Task<Void, Never>?
    private var captureSessionID = UUID()
    /// 防止同一次录音被重复提交（重复点按 / 自动到时同时触发）。
    private var isProcessingRecording = false
    private var memorySaveInFlight = false

    static let captureMaxSeconds: Double = 60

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

    /// 主界面「语音速记」按钮：打开手动开始/结束的录音界面。
    func toggleMemoryRecording() {
        if showVoiceCapture {
            if capturePhase == .recording {
                finishCapture()
            }
            return
        }
        beginCapture(kind: .memory)
    }

    func handle(url: URL) {
        guard url.scheme == FriendDay1Config.urlScheme else { return }
        let host = url.host ?? url.path.replacingOccurrences(of: "/", with: "")
        if host == "memory" {
            pendingVoiceLaunch = .memory
            beginCapture(kind: .memory)
        } else if host == "voice" {
            pendingVoiceLaunch = .dictation
            beginCapture(kind: .dictation)
        }
    }

    /// 打开全屏录音界面：先请求麦克风权限，授权后才开始录音。
    func beginCapture(kind: VoiceCaptureKind) {
        captureMeterTask?.cancel()
        captureRecorder.cancel()
        captureSessionID = UUID()
        isProcessingRecording = false
        captureKind = kind
        capturePhase = .preparing
        captureLevel = 0
        captureElapsed = 0
        captureResult = ""
        captureError = nil
        isRecordingMemory = false
        showVoiceCapture = true
        let sessionID = captureSessionID
        Task { await startCaptureRecording(sessionID: sessionID) }
    }

    func restartCapture() {
        beginCapture(kind: captureKind)
    }

    private func startCaptureRecording(sessionID: UUID) async {
        let granted = await ManualAudioRecorder.requestMicrophonePermission()
        guard sessionID == captureSessionID, showVoiceCapture else { return }
        guard granted else {
            capturePhase = .permissionDenied
            return
        }
        do {
            try captureRecorder.start()
        } catch {
            captureError = "无法开始录音，请关闭其他占用麦克风的 App 后重试"
            capturePhase = .failed
            return
        }
        capturePhase = .recording
        isRecordingMemory = captureKind == .memory
        startMetering(sessionID: sessionID)
    }

    private func startMetering(sessionID: UUID) {
        captureMeterTask?.cancel()
        captureMeterTask = Task { [weak self] in
            var elapsed = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, sessionID == self.captureSessionID, self.capturePhase == .recording else { return }
                elapsed += 0.1
                self.captureElapsed = elapsed
                self.captureLevel = self.captureRecorder.level()
                if elapsed >= Self.captureMaxSeconds {
                    self.finishCapture()
                    return
                }
            }
        }
    }

    /// 用户点「说完了」（或到达 60 秒上限）：停止录音并识别。
    func finishCapture() {
        guard capturePhase == .recording, !isProcessingRecording else { return }
        isProcessingRecording = true
        captureMeterTask?.cancel()
        captureMeterTask = nil
        isRecordingMemory = false
        let fileURL = captureRecorder.stop()
        captureLevel = 0
        capturePhase = .processing
        let sessionID = captureSessionID
        let kind = captureKind
        Task { await processCapture(fileURL: fileURL, kind: kind, sessionID: sessionID) }
    }

    private func processCapture(fileURL: URL?, kind: VoiceCaptureKind, sessionID: UUID) async {
        defer {
            if sessionID == captureSessionID { isProcessingRecording = false }
            if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        }
        guard let fileURL, let data = try? Data(contentsOf: fileURL), data.count > 1024 else {
            guard sessionID == captureSessionID else { return }
            captureError = "录音太短，请再说一次"
            capturePhase = .failed
            return
        }

        var text: String?
        var failureDetail: String?
        if voiceTier == .pro {
            do {
                let result = try await APIClient.shared.transcribe(audio: data, filename: fileURL.lastPathComponent)
                let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { text = trimmed }
            } catch {
                failureDetail = "云端识别失败，已尝试离线识别"
            }
        }
        if text == nil {
            do {
                text = try await SpeechVoiceEngine().transcribeFile(fileURL)
            } catch {
                if failureDetail == nil { failureDetail = "没有识别到内容，请再说一次" }
            }
        }

        // 用户在识别期间关闭或重新开始了，丢弃这次结果。
        guard sessionID == captureSessionID, showVoiceCapture else { return }

        guard let text, !text.isEmpty else {
            captureError = failureDetail ?? "没有识别到内容，请再说一次"
            capturePhase = .failed
            return
        }

        switch kind {
        case .dictation:
            // 键盘语音输入只回传键盘，不写入记忆库。
            store.pendingTranscript = text
            captureResult = text
            capturePhase = .dictationDone
        case .memory:
            guard !memorySaveInFlight else { return }
            memorySaveInFlight = true
            store.addMemory(text: text, source: "主App", enqueueRemote: false)
            try? await APIClient.shared.saveMemoryRemote(text: text, source: "主App")
            memorySaveInFlight = false
            reloadFromStore()
            WatchSessionManager.shared.pushSnapshot()
            guard sessionID == captureSessionID, showVoiceCapture else { return }
            captureResult = text
            capturePhase = .memorySaved
        }
    }

    /// 关闭录音界面（取消 / 完成）。
    func closeCapture() {
        captureSessionID = UUID()
        captureMeterTask?.cancel()
        captureMeterTask = nil
        captureRecorder.cancel()
        isProcessingRecording = false
        isRecordingMemory = false
        showVoiceCapture = false
        pendingVoiceLaunch = nil
    }

    func deleteMemory(_ item: MemoryItem) {
        store.deleteMemory(id: item.id, enqueueRemote: false)
        reloadFromStore()
        Task { try? await APIClient.shared.deleteMemoryRemote(id: item.id) }
    }


    func flash(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toast == message { toast = nil }
        }
    }
}
