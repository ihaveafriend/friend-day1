import AVFoundation
import Foundation
import FriendDay1Shared
import Speech
import SwiftUI

/// Thread-safe audio-render-thread capture state (accessed outside MainActor).
/// Also refreshes the keep-alive heartbeat from the audio thread (throttled), so the
/// heartbeat never depends on a run-loop Timer that iOS may pause in the background.
private final class AudioTapState: @unchecked Sendable {
    private let lock = NSLock()
    private var isCapturing = false
    private var audioFile: AVAudioFile?
    private var fileURL: URL?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var lastTapPublishTime: CFAbsoluteTime = 0
    private var lastHeartbeatTime: CFAbsoluteTime = 0

    func begin(
        file: AVAudioFile,
        fileURL: URL,
        request: SFSpeechAudioBufferRecognitionRequest?
    ) {
        lock.lock()
        self.audioFile = file
        self.fileURL = fileURL
        self.recognitionRequest = request
        self.isCapturing = true
        self.lastTapPublishTime = 0
        lock.unlock()
    }

    func end() -> (URL?, SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        self.isCapturing = false
        let url = self.fileURL
        self.fileURL = nil
        self.audioFile = nil
        let req = self.recognitionRequest
        self.recognitionRequest = nil
        lock.unlock()
        return (url, req)
    }

    /// Returns (shouldPublishLevel, shouldWriteHeartbeat). When not capturing both are false.
    func processBuffer(_ buffer: AVAudioPCMBuffer) -> (Bool, Bool) {
        lock.lock()
        let capturing = isCapturing
        let file = audioFile
        let req = recognitionRequest
        let now = CFAbsoluteTimeGetCurrent()
        if !capturing {
            // Idle warm channel: do nothing except a throttled heartbeat (no file, no recognition, no level).
            let hb = (now - lastHeartbeatTime) >= 2.0
            if hb { lastHeartbeatTime = now }
            lock.unlock()
            return (false, hb)
        }
        let shouldPublish = (now - lastTapPublishTime) >= 0.1
        if shouldPublish {
            lastTapPublishTime = now
        }
        let shouldHeartbeat = (now - lastHeartbeatTime) >= 1.5
        if shouldHeartbeat {
            lastHeartbeatTime = now
        }
        lock.unlock()

        if let file {
            try? file.write(from: buffer)
        }
        req?.append(buffer)
        return (shouldPublish, shouldHeartbeat)
    }
}

/// Keeps a low-power silent audio session alive in the background so the Keyboard Extension
/// can trigger in-place recording with live streaming partial text and Groq Whisper final polish
/// without ever switching apps.
///
/// Keep-alive (Option A, approved): the audio session stays in .playAndRecord with the mic input tap
/// installed from the moment the channel is activated in the foreground, for the whole 15-minute
/// active window. iOS does not allow a background app to switch from .playback to .playAndRecord,
/// so the mic channel must already be warm when the keyboard sends voiceStart; recording then only
/// flips the tap into capture mode (no engine/session change in the background).
/// While idle the tap discards buffers (only a throttled heartbeat): no file writes, no recognition.
/// After 15 minutes without any recording or keyboard ping the channel sleeps completely and the
/// orange mic indicator turns off.
@MainActor
final class BackgroundVoiceCoordinator: ObservableObject {
    static let shared = BackgroundVoiceCoordinator()

    /// Idle auto-sleep timeout.
    static let idleSleepInterval: TimeInterval = 15 * 60

    @Published var isKeepAliveActive = false
    /// true when the channel was stopped automatically by the idle timeout.
    @Published var didAutoSleep = false
    @Published var voiceState: String = "idle"
    @Published var livePartialText: String = ""
    @Published var liveAudioLevel: Double = 0
    @Published var lastResult: ASRResult?
    @Published var lastErrorMessage: String?

    var onRemoteDataChanged: (() -> Void)?

    private let store = AppGroupStore.shared
    private let tapState = AudioTapState()
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var heartbeatTimer: DispatchSourceTimer?
    private var darwinTokens: [DarwinNotify.Token] = []
    private var interruptionObserver: NSObjectProtocol?
    private var configurationObserver: NSObjectProtocol?
    private var lastActivityAt = Date()
    private var micAttached = false

    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var activeSource: String = "键盘"
    private var activeFromKeyboard: Bool = true
    private var autoStopTask: Task<Void, Never>?
    private var activeSessionID = UUID()

    private init() {
        registerDarwinObservers()
        registerInterruptionObserver()
        // Start from a clean slate: if the app was killed, an old heartbeat file must not linger.
        store.writeHeartbeat(keepAlive: false)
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
            },
            // Ping/pong handshake: keyboard asks, we answer immediately if the channel is alive.
            DarwinNotify.observe(FriendDarwinNotification.ping) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handlePing()
                }
            }
        ]
    }

    private func handlePing() {
        guard isKeepAliveActive else { return }
        if engine?.isRunning != true {
            try? startIdleEngine()
        }
        guard engine?.isRunning == true else { return }
        noteActivity()
        writeHeartbeat()
        DarwinNotify.post(FriendDarwinNotification.pong)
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
                    if self.voiceState == "recording" {
                        self.cancelCapture()
                    }
                    try? self.startIdleEngine()
                    self.writeHeartbeat()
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
        noteActivity()
        didAutoSleep = false
        if isKeepAliveActive, let engine, engine.isRunning {
            writeHeartbeat()
            DarwinNotify.post(FriendDarwinNotification.pong)
            return true
        }
        do {
            try startIdleEngine()
            isKeepAliveActive = true
            startHeartbeat()
            writeHeartbeat()
            DarwinNotify.post(FriendDarwinNotification.pong)
            return true
        } catch {
            isKeepAliveActive = false
            store.writeHeartbeat(keepAlive: false)
            lastErrorMessage = "无法激活语音通道：\(error.localizedDescription)"
            return false
        }
    }

    /// Stop the channel completely (manual tap on the status pill). Releases audio and clears heartbeat.
    func deactivateKeepAlive(autoSleep: Bool = false) {
        if voiceState == "recording" {
            cancelCapture()
        }
        isKeepAliveActive = false
        stopHeartbeat()
        stopAudioEngineOnly()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        didAutoSleep = autoSleep
        store.writeHeartbeat(keepAlive: false, slept: autoSleep)
        if store.voiceState != "done" {
            store.resetVoiceIPC()
        }
    }

    /// Status pill tap: stop when running, (re)start when stopped/asleep.
    func toggleKeepAlive() async {
        if isKeepAliveActive {
            deactivateKeepAlive(autoSleep: false)
        } else {
            await activateKeepAlive()
        }
    }

    private func noteActivity() {
        lastActivityAt = Date()
    }

    private func makeSilentPlayer(on engine: AVAudioEngine) -> AVAudioPlayerNode {
        let player = AVAudioPlayerNode()
        engine.attach(player)

        let mixerFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        let silentFormat = AVAudioFormat(
            standardFormatWithSampleRate: mixerFormat.sampleRate > 0 ? mixerFormat.sampleRate : 44100,
            channels: 1
        )!
        engine.connect(player, to: engine.mainMixerNode, format: silentFormat)
        player.volume = 0.0

        let frameCount = AVAudioFrameCount(silentFormat.sampleRate)
        if let silentBuffer = AVAudioPCMBuffer(pcmFormat: silentFormat, frameCapacity: frameCount) {
            silentBuffer.frameLength = frameCount
            player.scheduleBuffer(silentBuffer, at: nil, options: .loops, completionHandler: nil)
        }
        return player
    }

    /// Warm keep-alive: .playAndRecord session + mic input tap installed once, up front (foreground).
    /// The tap ignores buffers until tapState.begin(...) is called for a recording.
    private func startIdleEngine() throws {
        stopAudioEngineOnly()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
        )
        try session.setActive(true, options: [])

        let newEngine = AVAudioEngine()
        let player = makeSilentPlayer(on: newEngine)

        let inputNode = newEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else {
            throw NSError(domain: "FriendDay1", code: -1, userInfo: [NSLocalizedDescriptionKey: "麦克风暂不可用"])
        }
        inputNode.removeTap(onBus: 0)
        let tapState = self.tapState
        let store = self.store
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            let (shouldPublish, shouldHeartbeat) = tapState.processBuffer(buffer)
            if shouldHeartbeat {
                store.writeHeartbeat()
            }
            guard shouldPublish else { return }
            let level = Self.computeRMSLevel(buffer)
            store.liveAudioLevel = level
            DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
            Task { @MainActor [weak self] in
                self?.liveAudioLevel = level
            }
        }

        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw error
        }
        player.play()

        self.engine = newEngine
        self.playerNode = player
        self.micAttached = true
    }

    /// After a recording ends: stay in the warm .playAndRecord keep-alive (no teardown, no category change).
    /// Only restart the warm engine if it unexpectedly stopped.
    private func returnToIdleIfNeeded() {
        guard isKeepAliveActive else { return }
        if engine?.isRunning != true || !micAttached {
            try? startIdleEngine()
        }
        writeHeartbeat()
    }

    private func stopAudioEngineOnly() {
        playerNode?.stop()
        if micAttached {
            engine?.inputNode.removeTap(onBus: 0)
        }
        engine?.stop()
        playerNode = nil
        engine = nil
        micAttached = false
    }

    private func startHeartbeat() {
        stopHeartbeat()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 2.0, repeating: 2.0, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.heartbeatTick()
            }
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func stopHeartbeat() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
    }

    private func heartbeatTick() {
        guard isKeepAliveActive else { return }
        let busy = voiceState == "recording" || voiceState == "processing"
        if busy {
            noteActivity()
        } else if Date().timeIntervalSince(lastActivityAt) >= Self.idleSleepInterval {
            // 15 minutes idle: sleep completely, release audio, clear heartbeat.
            deactivateKeepAlive(autoSleep: true)
            return
        }
        if engine?.isRunning == true {
            writeHeartbeat()
        } else {
            do {
                if voiceState == "recording" {
                    // Engine died mid-recording; abort cleanly and go idle.
                    cancelCapture()
                }
                try startIdleEngine()
                writeHeartbeat()
            } catch {
                // Keep trying on the next tick; heartbeat will go stale and keyboard shows activate.
            }
        }
    }

    private func writeHeartbeat() {
        store.writeHeartbeat(keepAlive: true)
    }

    // MARK: - Capture Lifecycle

    func startCapture(source: String, fromKeyboard: Bool) {
        if voiceState == "recording" || voiceState == "processing" {
            return
        }
        noteActivity()
        guard isKeepAliveActive, engine?.isRunning == true else {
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

        // Do NOT tear down / restart the engine or change the session category here: in the
        // background iOS refuses to open the microphone from a .playback session. The warm
        // .playAndRecord engine with the mic tap is already running; just switch the tap to capture.
        if engine?.isRunning != true || !micAttached {
            do {
                try startIdleEngine()
            } catch {
                lastErrorMessage = "无法启动录音：\(error.localizedDescription)"
                store.voiceErrorMessage = "无法启动录音，请重试"
                store.voiceState = "idle"
                DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
                return
            }
        }

        guard let inputFormat = engine?.inputNode.outputFormat(forBus: 0),
              inputFormat.sampleRate > 0 else {
            returnToIdleIfNeeded()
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
            returnToIdleIfNeeded()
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

        tapState.begin(file: audioFile, fileURL: fileURL, request: speechReq)

        livePartialText = ""
        liveAudioLevel = 0
        voiceState = "recording"
        store.livePartialText = ""
        store.liveAudioLevel = 0.08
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

        let (fileURL, req) = tapState.end()
        req?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        noteActivity()
        returnToIdleIfNeeded()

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

        let (fileURL, req) = tapState.end()
        req?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil

        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }

        livePartialText = ""
        liveAudioLevel = 0
        voiceState = "idle"
        noteActivity()
        returnToIdleIfNeeded()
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
        defer {
            noteActivity()
            returnToIdleIfNeeded()
        }

        guard let finalResult = result, !finalResult.text.isEmpty else {
            lastErrorMessage = "没有识别到内容，请再说一次"
            voiceState = "idle"
            store.voiceErrorMessage = "没有识别到内容"
            store.voiceState = "idle"
            DarwinNotify.post(FriendDarwinNotification.voiceUpdate)
            return
        }

        if finalResult.intent == "add_task" {
            _ = try? await APIClient.shared.refreshTasks()
            WatchSessionManager.shared.pushSnapshot()
            await ReminderScheduler.shared.reschedule()
            onRemoteDataChanged?()
        } else if finalResult.intent == "add_memory" {
            _ = try? await APIClient.shared.listMemories()
            onRemoteDataChanged?()
        } else if !fromKeyboard {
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
