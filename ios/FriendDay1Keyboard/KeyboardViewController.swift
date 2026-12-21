import FriendDay1Shared
import SwiftUI
import UIKit

@MainActor
final class KeyboardStateModel: ObservableObject {
    @Published var isBackgroundReady = false
    @Published var voiceState: String = "idle"
    @Published var livePartialText: String = ""
    @Published var liveAudioLevel: Double = 0
    @Published var toastMessage: String?
    @Published var showFocusBanner = false
    @Published var currentTask: FriendTask?

    private let store = AppGroupStore.shared
    private var toastClearTask: Task<Void, Never>?

    func refreshFromStore(onInsertText: (String) -> Void) {
        isBackgroundReady = store.isBackgroundVoiceReady
        currentTask = store.currentTask
        showFocusBanner = store.shouldShowFocusBanner()

        // Legacy fallback pending transcript (if user ever came back from main app)
        if let legacy = store.peekPendingTranscript() {
            onInsertText(legacy)
            store.clearPendingTranscript()
        }

        let state = store.voiceState
        if state == "done" {
            let resultID = store.voiceResultID
            if !resultID.isEmpty && resultID != store.lastConsumedResultID {
                store.lastConsumedResultID = resultID
                let intent = store.finalIntent
                let text = store.finalTranscript
                let summary = store.actionSummary
                store.resetVoiceIPC()
                voiceState = "idle"
                livePartialText = ""
                liveAudioLevel = 0

                if intent == "add_task" || intent == "add_memory" {
                    let message = summary.isEmpty ? (intent == "add_task" ? "已自动加入任务" : "已存入记忆库") : summary
                    showToast("✦ \(message)")
                } else if !text.isEmpty {
                    onInsertText(text)
                }
                return
            } else {
                store.resetVoiceIPC()
                voiceState = "idle"
                return
            }
        }

        voiceState = state
        livePartialText = store.livePartialText
        liveAudioLevel = store.liveAudioLevel

        let err = store.voiceErrorMessage
        if !err.isEmpty && state == "idle" {
            store.voiceErrorMessage = ""
            showToast(err)
        }
    }

    func dismissFocusBanner() {
        store.dismissFocusBanner()
        showFocusBanner = false
    }

    func showToast(_ message: String) {
        toastClearTask?.cancel()
        toastMessage = message
        toastClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}

final class KeyboardViewController: UIInputViewController {
    private var host: UIHostingController<KeyboardRootView>?
    private let stateModel = KeyboardStateModel()
    private var pollTimer: Timer?
    private var darwinTokens: [DarwinNotify.Token] = []
    private var heightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 2 / 255, green: 2 / 255, blue: 8 / 255, alpha: 1)

        let rootView = KeyboardRootView(
            state: stateModel,
            startInPlaceVoice: { [weak self] in
                self?.handleMicTap()
            },
            stopInPlaceVoice: { [weak self] in
                self?.handleStopTap()
            },
            cancelInPlaceVoice: { [weak self] in
                self?.handleCancelTap()
            },
            insertText: { [weak self] text in
                self?.textDocumentProxy.insertText(text)
            },
            deleteBackward: { [weak self] in
                self?.textDocumentProxy.deleteBackward()
            },
            openHostApp: { [weak self] path in
                self?.openHostApp(path: path)
            },
            switchKeyboard: { [weak self] in
                self?.advanceToNextInputMode()
            },
            needsInputModeSwitchKey: needsInputModeSwitchKey
        )

        let host = UIHostingController(rootView: rootView)
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        self.host = host

        let height = view.heightAnchor.constraint(equalToConstant: 256)
        height.priority = .defaultHigh
        height.isActive = true
        heightConstraint = height

        darwinTokens = [
            DarwinNotify.observe(FriendDarwinNotification.voiceUpdate) { [weak self] in
                self?.syncState()
            },
            DarwinNotify.observe(FriendDarwinNotification.voiceDone) { [weak self] in
                self?.syncState()
            }
        ]
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncState()
        startPolling()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.syncState()
        }
    }

    private func syncState() {
        stateModel.refreshFromStore { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }
    }

    private func handleMicTap() {
        if AppGroupStore.shared.isBackgroundVoiceReady {
            stateModel.voiceState = "recording"
            stateModel.livePartialText = ""
            stateModel.liveAudioLevel = 0.08
            DarwinNotify.post(FriendDarwinNotification.voiceStart)
        } else {
            openHostApp(path: "activate")
        }
    }

    private func handleStopTap() {
        stateModel.voiceState = "processing"
        DarwinNotify.post(FriendDarwinNotification.voiceStop)
    }

    private func handleCancelTap() {
        stateModel.voiceState = "idle"
        stateModel.livePartialText = ""
        stateModel.liveAudioLevel = 0
        DarwinNotify.post(FriendDarwinNotification.voiceCancel)
    }

    private func openHostApp(path: String) {
        guard let url = URL(string: "\(FriendDay1Config.urlScheme)://\(path)") else { return }
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }
}
