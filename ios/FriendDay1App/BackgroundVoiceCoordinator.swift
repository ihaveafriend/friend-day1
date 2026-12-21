import AVFoundation
import Foundation
import FriendDay1Shared
import Speech
import SwiftUI

/// Keeps a low-power silent audio session alive in the background so the Keyboard Extension
/// can trigger in-place recording with live streaming partial text and Groq Whisper final polish
/// without ever switching apps.
@MainActor
final class BackgroundVoiceCoordinator: ObservableObject {
    static let shared = BackgroundVoiceCoordinator()

    @Published var isKeepAliveActive = false
    @Published var voiceState: String = "idle"
    @Published var livePartialText: String = ""
    @Published var liveAudioLevel: Double = 0
    @Published var lastResult: ASRResult?
    @Published var lastErrorMessage: String?

    var onRemoteDataChanged: (() -> Void)?

    private let store = AppGroupStore.shared
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var heartbeatTimer: Timer?
    private var darwinTokens: [DarwinNotify.Token] = []
    private var interruptionObserver: NSObjectProtocol?

    // Shared with audio render thread via captureLock
    private let captureLock = NSLock()
    private var isCapturing = false
    private var activeAudioFile: AVAudioFile?
    private var activeFileURL: URL?
    private var activeRecognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var lastTapPublishTime: CFAbsoluteTime = 0

    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var activeSource: String = "键盘"
    private var activeFromKeyboard: Bool = true
    private var autoStopTask: Task<Void, Never>?
    private var activeSessionID = UUID()

    private init() {
        registerDarwinObservers()
        registerInterruptionObserver()
    }

    private func registerDarwinObservers() {
        darwinTokens = [
            DarwinNotify.observe(FriendDarwinNotification.voiceStart) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.startCapture(source: "键盘", fromKeyboard: true)
                }
            },
            DarwinNotify.observe(FriendDarwinNotification.voiceStop) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.stopCapture()
                }
            },
            DarwinNotify.observe(FriendDarwinNotification.voiceCancel) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.cancelCapture()
                }
            }
        ]
    }

    private func registerInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == .ended, self.isKeepAliveActive {
                    try? self.restartAudioEngine()
                }
            }
        }
    }

    // MARK: - Permissions

    func requestPermissions() async -> Bool {
        let micGranted: Bool = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                SFSpeechRecognizer.requestAuthorization { _ in
                    continuation.resume()
                }
            }
        }
        return micGranted
    }

    var hasMicrophonePermission: Bool {
        AVAudioApplication.shared.recordPermission == .granted
    }

    // MARK: - Background Keep-Alive

    @discardableResult
    func activateKeepAlive() async -> Bool {
        let granted = await requestPermissions()
        guard granted else {
            isKeepAliveActive = false
            return false
        }
        if isKeepAliveActive, let engine, engine.isRunning {
            writeHeartbeat()
            return true
        }
        do {
            try restartAudioEngine()
            startHeartbeat()
            isKeepAliveActive = true
            return true
        } catch {
            isKeepAliveActive = false
            lastErrorMessage = "无法激活语音通道：\(error.localizedDescription)"
            return false
        }
    }

    private func restartAudioEngine() throws {
        stopAudioEngineOnly()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth]
        )
        try session.setActive(true, options: [])

        let newEngine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        newEngine.attach(player)

        let mixerFormat = newEngine.mainMixerNode.outputFormat(forBus: 0)
        let silentFormat = AVAudioFormat(
            standardFormatWithSampleRate: mixerFormat.sampleRate > 0 ? mixerFormat.sampleRate : 44100,
            channels: 1
        )!
        newEngine.connect(player, to: newEngine.mainMixerNode, format: silentFormat)
        player.volume = 0.0

        let frameCount = AVAudioFrameCount(silentFormat.sampleRate)
        if let silentBuffer = AVAudioPCMBuffer(pcmFormat: silentFormat, frameCapacity: frameCount) {
            silentBuffer.frameLength = frameCount
            // Buffer is zero-initialized (pure silence)
            player.scheduleBuffer(silentBuffer, at: nil, options: .loops, completionHandler: nil)
        }

        let inputNode = newEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.handleAudioTapBuffer(buffer)
        }

        newEngine.prepare()
        try newEngine.start()
        player.play()

        self.engine = newEngine
        self.playerNode = player
        writeHeartbeat()
    }

    private func stopAudioEngineOnly() {
        playerNode?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        playerNode = nil
        engine = nil
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        writeHeartbeat()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.engine?.isRunning == true {
                    self.writeHeartbeat()
                } else if self.isKeepAliveActive {
                    try? self.restartAudioEngine()
                }
            }
        }
    }

    private func writeHeartbeat() {
        store.backgroundHeartbeat = Date().timeIntervalSince1970
    }

    // MARK: - Capture Lifecycle

    func startCapture(source: String, fromKeyboard: Bool) {
        if voiceState == "recording" || voiceState == "processing" {
            return
        }
        guard engine?.isRunning == true else {
            Task {
                let ok = await activateKeepAlive()
                if ok {
                    startCapture(source: source, fromKeyboard: fromKeyboard)
                } else {
                    store.voiceErrorMessage = "请先打开 Friend Day1 授权麦克风"
                    store.voiceState = "idle"
                    DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
                }
            }
            return
        }

        guard let inputFormat = engine?.inputNode.outputFormat(forBus: 0),
              inputFormat.sampleRate > 0 else {
            return
        }

        let sessionID = UUID()
        activeSessionID = sessionID
        activeSource = source
        activeFromKeyboard = fromKeyboard
        lastErrorMessage = nil

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fd1-\(sessionID.uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: inputFormat.sampleRate,
            AVNumberOfChannelsKey: Int(inputFormat.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]

        guard let audioFile = try? AVAudioFile(forWriting: fileURL, settings: settings) else {
            lastErrorMessage = "无法创建录音文件"
            return
        }

        var speechReq: SFSpeechAudioBufferRecognitionRequest?
        if SFSpeechRecognizer.authorizationStatus() == .authorized,
           let recognizer = speechRecognizer,
           recognizer.isAvailable {
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            speechReq = req
            recognitionTask?.cancel()
            recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, _ in
                guard let result else { return }
                let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID, self.voiceState == "recording" else { return }
                    if !text.isEmpty && text != self.livePartialText {
                        self.livePartialText = text
                        self.store.livePartialText = text
                        DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
                    }
                }
            }
        }

        captureLock.lock()
        activeAudioFile = audioFile
        activeFileURL = fileURL
        activeRecognitionRequest = speechReq
        isCapturing = true
        lastTapPublishTime = 0
        captureLock.unlock()

        livePartialText = ""
        liveAudioLevel = 0
        voiceState = "recording"
        store.livePartialText = ""
        store.liveAudioLevel = 0
        store.voiceErrorMessage = ""
        store.voiceState = "recording"
        DarwinNotify.post(FriendDarwinNotification.voiceUpdate)

        autoStopTask?.cancel()
        autoStopTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self, self.activeSessionID == sessionID, self.voiceState == "recording" else { return }
            self.stopCapture()
        }
    }

    func stopCapture() {
        guard voiceState == "recording" else { return }
        autoStopTask?.cancel()
        autoStopTask = nil

        let sessionID = activeSessionID
        let partialSnapshot = livePartialText
        let source = activeSource
        let fromKeyboard = activeFromKeyboard

        captureLock.lock()
        isCapturing = false
        let fileURL = activeFileURL
        activeFileURL = nil
        activeAudioFile = nil
        let req = activeRecognitionRequest
        activeRecognitionRequest = nil
        captureLock.unlock()

        req?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil

        liveAudioLevel = 0
        voiceState = "processing"
        store.liveAudioLevel = 0
        store.voiceState = "processing"
        DarwinNotify.post(FriendDarwinNotification.voiceUpdate)

        Task {
            await finalizeRecording(
                fileURL: fileURL,
                partialFallback: partialSnapshot,
                source: source,
                fromKeyboard: fromKeyboard,
                sessionID: sessionID
            )
        }
    }

    func cancelCapture() {
        autoStopTask?.cancel()
        autoStopTask = nil
        activeSessionID = UUID()

        captureLock.lock()
        isCapturing = false
        let fileURL = activeFileURL
        activeFileURL = nil
        activeAudioFile = nil
        let req = activeRecognitionRequest
        activeRecognitionRequest = nil
        captureLock.unlock()

        req?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil

        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }

        livePartialText = ""
        liveAudioLevel = 0
        voiceState = "idle"
        store.resetVoiceIPC()
        DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
    }

    private func finalizeRecording(
        fileURL: URL?,
        partialFallback: String,
        source: String,
        fromKeyboard: Bool,
        sessionID: UUID
    ) async {
        defer {
            if let fileURL {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }

        var result: ASRResult?
        if let fileURL, let data = try? Data(contentsOf: fileURL), data.count > 1024 {
            if store.voiceTier == .pro {
                do {
                    let remote = try await APIClient.shared.transcribe(
                        audio: data,
                        filename: "clip.wav",
                        contentType: "audio/wav",
                        detectIntent: true,
                        source: source
                    )
                    let trimmed = remote.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        result = remote
                    }
                } catch {
                    // Fall back cleanly to live partial text
                }
            }
        }

        if result == nil {
            let trimmedPartial = partialFallback.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedPartial.isEmpty {
                result = ASRResult(
                    text: trimmedPartial,
                    rawText: trimmedPartial,
                    provider: "apple_speech",
                    cleaned: false,
                    mock: false,
                    intent: "dictate",
                    actionSummary: ""
                )
            }
        }

        guard activeSessionID == sessionID else { return }

        guard let finalResult = result, !finalResult.text.isEmpty else {
            lastErrorMessage = "没有识别到内容，请再说一次"
            voiceState = "idle"
            store.voiceErrorMessage = "没有识别到内容"
            store.voiceState = "idle"
            DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
            return
        }

        // Sync newly created tasks or memories from smart intent
        if finalResult.intent == "add_task" {
            _ = try? await APIClient.shared.refreshTasks()
            WatchSessionManager.shared.pushSnapshot()
            await ReminderScheduler.shared.reschedule()
            onRemoteDataChanged?()
        } else if finalResult.intent == "add_memory" {
            _ = try? await APIClient.shared.listMemories()
            onRemoteDataChanged?()
        } else if !fromKeyboard {
            // In Main App, plain dictation saves as a voice memory
            store.addMemory(text: finalResult.text, source: "主App", enqueueRemote: false)
            _ = try? await APIClient.shared.saveMemoryRemote(text: finalResult.text, source: "主App")
            onRemoteDataChanged?()
        }

        lastResult = finalResult
        livePartialText = ""
        liveAudioLevel = 0

        if fromKeyboard {
            store.finalTranscript = finalResult.text
            store.finalIntent = finalResult.intent
            store.actionSummary = finalResult.actionSummary
            store.voiceResultID = UUID().uuidString
            store.livePartialText = ""
            store.liveAudioLevel = 0
            store.voiceState = "done"
            voiceState = "idle"
            DarwinNotify.post(FriendDarwinNotification.voiceDone)
        } else {
            store.resetVoiceIPC()
            voiceState = "idle"
        }
    }

    // MARK: - Audio Render Thread Callback

    private nonisolated func handleAudioTapBuffer(_ buffer: AVAudioPCMBuffer) {
        captureLock.lock()
        guard isCapturing else {
            captureLock.unlock()
            return
        }
        let file = activeAudioFile
        let req = activeRecognitionRequest
        let now = CFAbsoluteTimeGetCurrent()
        let shouldPublish = (now - lastTapPublishTime) >= 0.1
        if shouldPublish {
            lastTapPublishTime = now
        }
        captureLock.unlock()

        if let file {
            try? file.write(from: buffer)
        }
        req?.append(buffer)

        guard shouldPublish else { return }

        let level = Self.computeRMSLevel(buffer)
        let store = self.store
        store.liveAudioLevel = level
        DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
        Task { @MainActor [weak self] in
            self?.liveAudioLevel = level
        }
    }

    private nonisolated static func computeRMSLevel(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameLength))
        let db = 20 * log10(max(rms, 0.00001))
        let normalized = (db + 50.0) / 45.0
        return Double(min(max(normalized, 0.0), 1.0))
    }
}
