import AVFoundation
import Foundation
import FriendDay1Shared

enum ForegroundRecorderError: LocalizedError {
    case permissionDenied
    case startFailed
    case emptyAudio
    case emptyTranscript

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未开启麦克风权限，请在系统设置中允许 Friend Day1 使用麦克风。"
        case .startFailed:
            return "录音启动失败，请重试。"
        case .emptyAudio:
            return "录音时间太短，没有采集到声音。"
        case .emptyTranscript:
            return "没有识别到有效语音内容，请再说一次。"
        }
    }
}

/// Pure foreground, on-demand voice recorder.
/// Activates AVAudioSession ONLY while recording and deactivates immediately on stop/cancel.
@MainActor
final class ForegroundVoiceRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var audioLevel: Float = 0

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var meterTimer: Timer?
    private var startTime: Date?

    func startRecording() async throws {
        if isRecording { return }

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            throw ForegroundRecorderError.permissionDenied
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [])
        try session.setActive(true)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fd1-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        let newRecorder = try AVAudioRecorder(url: url, settings: settings)
        newRecorder.isMeteringEnabled = true
        guard newRecorder.prepareToRecord(), newRecorder.record() else {
            deactivateAudioSession()
            throw ForegroundRecorderError.startFailed
        }

        recorder = newRecorder
        fileURL = url
        startTime = Date()
        elapsedSeconds = 0
        audioLevel = 0.1
        isRecording = true

        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollMeter()
            }
        }
    }

    func stopAndTranscribe() async throws -> String {
        guard isRecording else { throw ForegroundRecorderError.emptyAudio }

        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        audioLevel = 0
        deactivateAudioSession()

        guard let url = fileURL else {
            throw ForegroundRecorderError.emptyAudio
        }
        defer {
            try? FileManager.default.removeItem(at: url)
            self.fileURL = nil
        }

        guard let data = try? Data(contentsOf: url), data.count > 256 else {
            throw ForegroundRecorderError.emptyAudio
        }

        let result = try await APIClient.shared.transcribe(
            audio: data,
            filename: url.lastPathComponent,
            contentType: "audio/mp4"
        )
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw ForegroundRecorderError.emptyTranscript
        }
        return text
    }

    func cancelRecording() {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        elapsedSeconds = 0
        audioLevel = 0
        deactivateAudioSession()
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
            fileURL = nil
        }
    }

    private func pollMeter() {
        guard let recorder, isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0) // -160 .. 0 dB
        let normalized = max(0.05, min(1.0, (power + 50) / 50))
        audioLevel = normalized
        if let startTime {
            elapsedSeconds = Date().timeIntervalSince(startTime)
        }
    }

    private func deactivateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
