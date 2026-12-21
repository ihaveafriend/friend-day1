import AVFoundation
import Foundation
import FriendDay1Shared

final class CloudVoiceEngine: NSObject, VoiceEngine {
    let tier: VoiceTier = .pro

    private var recorder: AVAudioRecorder?
    private(set) var fileURL: URL?

    func start(kind: VoiceCaptureKind) async throws {
        let mic = await AVAudioApplication.requestRecordPermission()
        guard mic else { throw VoiceEngineError.permissionDenied }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fd1-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder?.record()
        fileURL = url
        _ = kind
    }

    func stop() async throws -> String {
        recorder?.stop()
        try? AVAudioSession.sharedInstance().setActive(false)
        guard let fileURL, let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            throw VoiceEngineError.emptyResult
        }
        let result = try await APIClient.shared.transcribe(audio: data, filename: fileURL.lastPathComponent)
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { throw VoiceEngineError.emptyResult }
        return text
    }

    func cancel() {
        recorder?.stop()
        recorder = nil
    }
}
