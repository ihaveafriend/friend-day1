import Foundation
import FriendDay1Shared
import SwiftUI
import UIKit

@MainActor
final class FocusViewModel: ObservableObject {
    @Published var selectedMode: AdvisorMode = .evaluate
    @Published var inputText: String = ""
    @Published var selectedImageData: Data?
    @Published var isSending = false
    @Published var isTranscribing = false
    @Published var errorMessage: String?

    @Published var pendingLockEvaluation: AdvisorEvaluationResult?
    @Published var showReplaceMissionConfirm = false

    let store: MissionStore
    let recorder: ForegroundVoiceRecorder

    init(store: MissionStore? = nil, recorder: ForegroundVoiceRecorder? = nil) {
        let resolvedStore = store ?? MissionStore()
        let resolvedRecorder = recorder ?? ForegroundVoiceRecorder()
        self.store = resolvedStore
        self.recorder = resolvedRecorder
        self.selectedMode = resolvedStore.activeMission == nil ? .evaluate : .coach

        WatchSessionManager.shared.onToggleFirstStepFromWatch = { [weak self] in
            self?.store.toggleFirstStepDone()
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

    func sendCurrentInput() async {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let imageData = selectedImageData
        guard !trimmed.isEmpty || imageData != nil else { return }

        errorMessage = nil
        let mode: AdvisorMode = (store.activeMission == nil) ? .evaluate : selectedMode

        // Compress image if attached so request is snappy on mobile networks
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
        inputText = ""
        selectedImageData = nil

        isSending = true
        defer { isSending = false }

        let recentHistory = store.displayedMessages
            .dropLast()
            .suffix(8)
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
            history: Array(recentHistory),
            customProvider: customProvider,
            customApiKey: customKey,
            customModel: customModel
        )

        do {
            let result = try await APIClient.shared.advisorChat(payload)
            let assistantMsg = AdvisorMessage(
                role: "assistant",
                mode: mode,
                text: result.reply,
                evaluation: result.evaluation,
                nextStep: result.nextStep,
                provider: result.provider,
                model: result.model,
                visionNotice: result.visionNotice
            )
            store.appendMessage(assistantMsg)
        } catch {
            errorMessage = "军师暂时掉线：\(error.localizedDescription)"
        }
    }

    func requestLockMission(_ evaluation: AdvisorEvaluationResult) {
        if store.activeMission != nil {
            pendingLockEvaluation = evaluation
            showReplaceMissionConfirm = true
        } else {
            store.lockNewMission(from: evaluation)
            selectedMode = .coach
        }
    }

    func confirmReplaceMission() {
        guard let eval = pendingLockEvaluation else { return }
        store.lockNewMission(from: eval, archiveOldAs: .abandoned, oldReviewNote: "切换新主线前归档")
        pendingLockEvaluation = nil
        showReplaceMissionConfirm = false
        selectedMode = .coach
    }

    func completeActiveMission(note: String = "") {
        store.finishActiveMission(status: .completed, reviewNote: note)
        selectedMode = .evaluate
    }

    func abandonActiveMission(note: String = "") {
        store.finishActiveMission(status: .abandoned, reviewNote: note)
        selectedMode = .evaluate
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
