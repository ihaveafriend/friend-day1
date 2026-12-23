import Foundation
import FriendDay1Shared
import SwiftUI
import UIKit

@MainActor
final class FocusViewModel: ObservableObject {
    @Published var inputText: String = ""
    @Published var selectedImageData: Data?
    @Published var isSending = false
    @Published var isTranscribing = false
    @Published var errorMessage: String?
    /// v0.5.1: live working status shown under the latest message while the advisor is working.
    @Published var liveStatusText: String?

    @Published var pendingLockMission: SuggestedMissionItem?
    @Published var showReplaceMissionConfirm = false

    let store: MissionStore
    let recorder: ForegroundVoiceRecorder
    let profile: AdvisorProfileStore
    let nudgeScheduler: HourlyNudgeScheduler

    init(
        store: MissionStore? = nil,
        recorder: ForegroundVoiceRecorder? = nil,
        profile: AdvisorProfileStore? = nil,
        nudgeScheduler: HourlyNudgeScheduler? = nil
    ) {
        let resolvedStore = store ?? MissionStore()
        let resolvedRecorder = recorder ?? ForegroundVoiceRecorder()
        let resolvedProfile = profile ?? AdvisorProfileStore.shared
        let resolvedScheduler = nudgeScheduler ?? HourlyNudgeScheduler.shared
        self.store = resolvedStore
        self.recorder = resolvedRecorder
        self.profile = resolvedProfile
        self.nudgeScheduler = resolvedScheduler

        WatchSessionManager.shared.onToggleFirstStepFromWatch = { [weak self] in
            self?.store.toggleFirstStepDone()
        }

        resolvedScheduler.onNudgeTapped = { [weak self] body, _ in
            self?.insertIncomingNudgeMessage(body: body)
        }
    }

    var canSend: Bool {
        !isSending && !isTranscribing && (
            !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            selectedImageData != nil
        )
    }

    func toggleRecording() async {
        errorMessage = nil
        if recorder.isRecording {
            isTranscribing = true
            defer { isTranscribing = false }
            do {
                let text = try await recorder.stopAndTranscribe()
                if inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    inputText = text
                } else {
                    inputText = inputText + " " + text
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            do {
                try await recorder.startRecording()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancelRecording() {
        recorder.cancelRecording()
    }

    func sendQuickOption(_ option: QuickOptionItem) async {
        guard !isSending && !isTranscribing else { return }
        await sendTextMessage(option.prompt, imageData: nil)
    }

    func sendFallbackDigestOption() async {
        guard !isSending && !isTranscribing else { return }
        await sendTextMessage("我暂时还没新想法", imageData: nil)
    }

    func sendCurrentInput() async {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let imageData = selectedImageData
        guard !trimmed.isEmpty || imageData != nil else { return }
        inputText = ""
        selectedImageData = nil
        await sendTextMessage(trimmed, imageData: imageData)
    }

    private func sendTextMessage(_ trimmed: String, imageData: Data?) async {
        errorMessage = nil
        let mode: AdvisorMode = (store.activeMission == nil) ? .evaluate : .coach

        var compressedJPEG: Data?
        var savedFilename: String?
        if let imageData {
            compressedJPEG = Self.compressJPEG(imageData)
            if let jpeg = compressedJPEG {
                savedFilename = store.saveImageData(jpeg)
            }
        }

        let userMsg = AdvisorMessage(
            role: "user",
            mode: mode,
            text: trimmed,
            imageFilename: savedFilename
        )
        store.appendMessage(userMsg)

        isSending = true
        liveStatusText = "正在连接\(profile.displayName)…"
        defer {
            isSending = false
            liveStatusText = nil
        }

        let recentHistory = store.displayedMessages
            .dropLast()
            .suffix(10)
            .map { AdvisorHistoryItemDTO(role: $0.role, content: $0.text) }

        let providerOption = AppGroupStore.shared.advisorProvider
        let customProvider: String? = (providerOption == .builtin) ? nil : providerOption.rawValue
        let customKey: String? = {
            guard providerOption != .builtin else { return nil }
            let val = KeychainStore.load(account: providerOption.rawValue)
            return val.isEmpty ? nil : val
        }()
        let customModel: String? = {
            guard providerOption != .builtin else { return nil }
            let val = AppGroupStore.shared.advisorCustomModel
            return val.isEmpty ? nil : val
        }()

        let payload = AdvisorChatPayload(
            mode: mode,
            message: trimmed,
            imageBase64: compressedJPEG?.base64EncodedString(),
            imageMimeType: "image/jpeg",
            currentMission: store.activeMission,
            advisorName: profile.displayName,
            history: Array(recentHistory),
            customProvider: customProvider,
            customApiKey: customKey,
            customModel: customModel
        )

        do {
            let result = try await APIClient.shared.advisorChatStreaming(payload) { [weak self] text in
                guard let self, self.isSending else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    self.liveStatusText = text
                }
            }
            liveStatusText = nil
            // 0.4.3：服务端没给选项就保持为空，不再注入默认选项卡片。
            let options = result.quickOptions ?? []
            let cardPrompt = options.isEmpty ? "" : (result.cardPrompt ?? "")

            let assistantMsg = AdvisorMessage(
                role: "assistant",
                mode: mode,
                text: result.reply,
                evaluation: result.evaluation,
                nextStep: result.nextStep,
                cardPrompt: cardPrompt,
                quickOptions: options,
                suggestedFirstStep: result.suggestedFirstStep ?? result.nextStep,
                suggestedMission: result.suggestedMission,
                provider: result.provider,
                model: result.model,
                visionNotice: result.visionNotice,
                searchSources: (result.searchSources?.isEmpty == false) ? result.searchSources : nil
            )
            store.appendMessage(assistantMsg)

            if store.activeMission != nil {
                scheduleHourlyNudgesInBackground()
            }
        } catch {
            errorMessage = "\(profile.displayName)暂时掉线：\(error.localizedDescription)"
        }
    }

    func requestLockMission(_ suggested: SuggestedMissionItem) {
        if store.activeMission != nil {
            pendingLockMission = suggested
            showReplaceMissionConfirm = true
        } else {
            store.lockNewMission(from: suggested)
            scheduleHourlyNudgesInBackground()
        }
    }

    func confirmReplaceMission() {
        guard let suggested = pendingLockMission else { return }
        store.lockNewMission(from: suggested, archiveOldAs: .abandoned, oldReviewNote: "切换新主线前归档")
        pendingLockMission = nil
        showReplaceMissionConfirm = false
        scheduleHourlyNudgesInBackground()
    }

    func updateFirstStep(_ step: String) {
        store.updateFirstStep(step)
        scheduleHourlyNudgesInBackground()
    }

    func completeActiveMission(note: String = "") {
        store.finishActiveMission(status: .completed, reviewNote: note)
        scheduleHourlyNudgesInBackground()
    }

    func abandonActiveMission(note: String = "") {
        store.finishActiveMission(status: .abandoned, reviewNote: note)
        scheduleHourlyNudgesInBackground()
    }

    func scheduleHourlyNudgesInBackground() {
        let mission = store.activeMission
        let advisorName = profile.displayName
        let recent = store.displayedMessages.suffix(4).map { "\($0.isUser ? "我" : advisorName)：\($0.text)" }.joined(separator: " | ")
        Task {
            await nudgeScheduler.refreshAndSchedule(
                for: mission,
                advisorName: advisorName,
                recentContext: recent
            )
        }
    }

    func insertIncomingNudgeMessage(body: String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Avoid duplicating identical consecutive nudge
        if let last = store.displayedMessages.last, !last.isUser, last.text == trimmed {
            return
        }
        let msg = AdvisorMessage(
            role: "assistant",
            mode: store.activeMission != nil ? .coach : .evaluate,
            text: trimmed,
            cardPrompt: "",
            quickOptions: [],
            isNudge: true
        )
        store.appendMessage(msg)
    }

    static func defaultOptions(hasMission: Bool) -> [QuickOptionItem] {
        if hasMission {
            return [
                QuickOptionItem(label: "把第一步拆更细", prompt: "帮我把今天第一步拆成现在就能做的最小动作", kind: "step"),
                QuickOptionItem(label: "说说我卡在哪儿", prompt: "我现在推进到一半有点卡住了，帮我看看", kind: "step"),
                QuickOptionItem(label: "这步快干完了", prompt: "今天这一步我快做完了，帮我看看怎么验收", kind: "step"),
            ]
        }
        return [
            QuickOptionItem(label: "挑 3 个能收钱的切口", prompt: "帮我挑 3 个今天就能试水的小切口", kind: "angle"),
            QuickOptionItem(label: "先聊聊手头想法", prompt: "我脑子里有个模糊想法，咱先轻松聊聊看靠不靠谱", kind: "angle"),
            QuickOptionItem(label: "定今天第一步", prompt: "帮我直接定一个今天 30 分钟内能做完的第一步", kind: "step"),
        ]
    }

    private static func compressJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return data }
        let maxSide: CGFloat = 1280
        let size = image.size
        let scale = min(1.0, maxSide / max(size.width, size.height))
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)

        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return resized.jpegData(compressionQuality: 0.72) ?? data
    }
}
