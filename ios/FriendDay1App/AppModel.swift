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
    @Published var toast: String?
    @Published var showProSheet = false
    @Published var showSettings = false
    @Published var showMemories = false
    @Published var backendURL: String = FriendDay1Config.defaultBackendURL
    @Published var apiToken: String = ""
    @Published var quietHoursEnabled = true
    @Published var hourlyReminderEnabled = true
    @Published var focusBannerIntervalHours: Int = 2
    @Published var hasCompletedOnboarding = false
    @Published var activationNotice: String?

    private let store = AppGroupStore.shared
    private let voice = BackgroundVoiceCoordinator.shared
    private var cancellables: Set<AnyCancellable> = []

    init() {
        reloadFromStore()
        voice.onRemoteDataChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.reloadFromStore()
            }
        }
        voice.$lastResult
            .compactMap { $0 }
            .sink { [weak self] result in
                guard let self else { return }
                self.reloadFromStore()
                if result.intent == "add_task" {
                    let msg = result.actionSummary.isEmpty ? "已自动加入任务" : result.actionSummary
                    self.flash("✦ \(msg)")
                } else if result.intent == "add_memory" {
                    let msg = result.actionSummary.isEmpty ? "已存入记忆库" : result.actionSummary
                    self.flash("✦ \(msg)")
                } else if !result.text.isEmpty {
                    self.flash("已记下")
                }
            }
            .store(in: &cancellables)

        voice.$lastErrorMessage
            .compactMap { $0 }
            .sink { [weak self] msg in
                self?.flash(msg)
            }
            .store(in: &cancellables)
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
        hourlyReminderEnabled = store.hourlyReminderEnabled
        focusBannerIntervalHours = store.focusBannerIntervalHours
        hasCompletedOnboarding = store.hasCompletedOnboarding
    }

    func bootstrap() async {
        reloadFromStore()
        if voice.hasMicrophonePermission {
            await voice.activateKeepAlive()
        }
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

    @discardableResult
    func activateBackgroundVoice() async -> Bool {
        let ok = await voice.activateKeepAlive()
        if ok {
            flash("✓ 原地语音通道已激活")
        } else {
            flash("请在系统设置中允许麦克风权限")
        }
        return ok
    }

    /// Status pill tap: stop the background channel when running, restart it when stopped or asleep.
    func toggleBackgroundVoice() async {
        let wasActive = voice.isKeepAliveActive
        await voice.toggleKeepAlive()
        if wasActive {
            activationNotice = nil
            flash("语音通道已关闭，麦克风已释放")
        } else if voice.isKeepAliveActive {
            flash("✓ 原地语音通道已开启")
        } else {
            flash("请在系统设置中允许麦克风权限")
        }
    }

    func completeOnboarding() {
        store.hasCompletedOnboarding = true
        hasCompletedOnboarding = true
    }

    func reopenOnboarding() {
        store.hasCompletedOnboarding = false
        hasCompletedOnboarding = false
    }

    func startInPlaceRecording() {
        voice.startCapture(source: "主App", fromKeyboard: false)
    }

    func stopInPlaceRecording() {
        voice.stopCapture()
    }

    func cancelInPlaceRecording() {
        voice.cancelCapture()
    }

    func handle(url: URL) {
        guard url.scheme == FriendDay1Config.urlScheme else { return }
        let host = url.host ?? url.path.replacingOccurrences(of: "/", with: "")
        if host == "activate" || host == "voice" {
            Task {
                let ok = await activateBackgroundVoice()
                if ok {
                    activationNotice = "原地语音通道已激活，切回刚才的 App 即可原地说话"
                }
            }
        } else if host == "tasks" {
            if !hasCompletedOnboarding {
                completeOnboarding()
            }
        } else if host == "memory" {
            if !hasCompletedOnboarding {
                completeOnboarding()
            }
            startInPlaceRecording()
        }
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

    func setFocusBannerInterval(_ hours: Int) {
        focusBannerIntervalHours = hours
        store.focusBannerIntervalHours = hours
    }

    func saveSettings() {
        store.backendURL = backendURL
        store.apiToken = apiToken
        store.quietHoursEnabled = quietHoursEnabled
        store.hourlyReminderEnabled = hourlyReminderEnabled
        store.focusBannerIntervalHours = focusBannerIntervalHours
        Task { await ReminderScheduler.shared.reschedule() }
    }

    func deleteMemory(_ item: MemoryItem) {
        store.deleteMemory(id: item.id, enqueueRemote: false)
        reloadFromStore()
        Task { try? await APIClient.shared.deleteMemoryRemote(id: item.id) }
    }

    func flash(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toast == message { toast = nil }
        }
    }
}
