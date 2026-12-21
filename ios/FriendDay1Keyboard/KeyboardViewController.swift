import FriendDay1Shared
import SwiftUI
import UIKit

enum KeyboardChannelStatus: Equatable {
    /// Keyboard lacks "允许完全访问" (Full Access) — App Group is blocked by iOS.
    case needsFullAccess
    /// App Group container unreachable even though Full Access is on.
    case appGroupUnavailable
    /// Main app keep-alive is not running (never activated, stopped, auto-slept or killed).
    case needsActivation
    /// Keep-alive confirmed alive: tapping the mic records in place.
    case ready
}

@MainActor
final class KeyboardStateModel: ObservableObject {
    @Published var channelStatus: KeyboardChannelStatus = .needsActivation
    @Published var voiceState: String = "idle"
    @Published var livePartialText: String = ""
    @Published var liveAudioLevel: Double = 0
    @Published var toastMessage: String?
    @Published var showFocusBanner = false
    @Published var currentTask: FriendTask?

    var isBackgroundReady: Bool { channelStatus == .ready }

    private let store = AppGroupStore.shared
    private var toastClearTask: Task<Void, Never>?
    /// Last time the main app answered our ping.
    private var lastPongAt: Date?
    private let pongValidFor: TimeInterval = 15
    /// Optimistic recording window after tapping the mic: ignore a stale "idle" from the shared
    /// file until the main app has written "recording" (or the window expires).
    var pendingStartUntil: Date?
    private let pendingStartGrace: TimeInterval = 1.5

    func markPendingStart() {
        pendingStartUntil = Date().addingTimeInterval(pendingStartGrace)
    }

    func clearPendingStart() {
        pendingStartUntil = nil
    }

    func notePong() {
        lastPongAt = Date()
        if channelStatus != .needsFullAccess && channelStatus != .appGroupUnavailable {
            channelStatus = .ready
        }
    }

    func refreshFromStore(hasFullAccess: Bool, onInsertText: (String) -> Void) {
        channelStatus = computeStatus(hasFullAccess: hasFullAccess)
        currentTask = store.currentTask
        showFocusBanner = store.shouldShowFocusBanner()

        guard channelStatus != .needsFullAccess else { return }

        // Legacy fallback pending transcript (if user ever came back from main app)
        if let legacy = store.peekPendingTranscript() {
            onInsertText(legacy)
            store.clearPendingTranscript()
        }

        let state = store.voiceState
        if let until = pendingStartUntil {
            if state == "recording" || state == "processing" || state == "done"
                || !store.voiceErrorMessage.isEmpty || Date() >= until {
                pendingStartUntil = nil
            } else {
                // Main app hasn't written "recording" yet; keep showing the recording bar.
                voiceState = "recording"
                livePartialText = ""
                if liveAudioLevel <= 0 { liveAudioLevel = 0.08 }
                return
            }
        }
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

    private func computeStatus(hasFullAccess: Bool) -> KeyboardChannelStatus {
        if !hasFullAccess { return .needsFullAccess }
        if !store.isAppGroupAvailable { return .appGroupUnavailable }
        if store.isBackgroundVoiceReady { return .ready }
        if let lastPongAt, Date().timeIntervalSince(lastPongAt) < pongValidFor {
            // Pong arrived but the heartbeat file is momentarily behind; trust the live answer
            // unless the app explicitly cleared keep-alive.
            if store.voiceChannelSnapshot.keepAlive { return .ready }
        }
        return .needsActivation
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
    private var lastPingAt: Date?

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
            openSettings: { [weak self] in
                self?.openSettings()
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
            },
            DarwinNotify.observe(FriendDarwinNotification.pong) { [weak self] in
                self?.stateModel.notePong()
                self?.syncState()
            }
        ]
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sendPing()
        syncState()
        startPolling()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        sendPing()
        syncState()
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

    /// Ask the main app to confirm it is alive (throttled).
    private func sendPing(force: Bool = false) {
        if !force, let lastPingAt, Date().timeIntervalSince(lastPingAt) < 1.0 { return }
        lastPingAt = Date()
        DarwinNotify.post(FriendDarwinNotification.ping)
    }

    private func syncState() {
        // Keep asking while not ready, so a keyboard that appeared before the app answered recovers fast.
        if !stateModel.isBackgroundReady && stateModel.channelStatus != .needsFullAccess {
            if lastPingAt == nil || Date().timeIntervalSince(lastPingAt!) >= 1.0 {
                sendPing()
            }
        }
        stateModel.refreshFromStore(hasFullAccess: hasFullAccess) { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }
    }

    private func handleMicTap() {
        switch stateModel.channelStatus {
        case .needsFullAccess:
            openSettings()
        case .appGroupUnavailable:
            stateModel.showToast("共享通道不可用，请重装 Friend Day1 后再试")
        case .ready:
            beginRecording()
        case .needsActivation:
            // Last chance: ping and re-read the heartbeat file before jumping to the main app.
            DarwinNotify.post(FriendDarwinNotification.ping)
            if AppGroupStore.shared.isBackgroundVoiceReady {
                stateModel.notePong()
                beginRecording()
            } else {
                openHostApp(path: "activate")
            }
        }
    }

    private func beginRecording() {
        stateModel.markPendingStart()
        stateModel.voiceState = "recording"
        stateModel.livePartialText = ""
        stateModel.liveAudioLevel = 0.08
        DarwinNotify.post(FriendDarwinNotification.voiceStart)
    }

    private func handleStopTap() {
        stateModel.clearPendingStart()
        stateModel.voiceState = "processing"
        DarwinNotify.post(FriendDarwinNotification.voiceStop)
    }

    private func handleCancelTap() {
        stateModel.clearPendingStart()
        stateModel.voiceState = "idle"
        stateModel.livePartialText = ""
        stateModel.liveAudioLevel = 0
        DarwinNotify.post(FriendDarwinNotification.voiceCancel)
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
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
