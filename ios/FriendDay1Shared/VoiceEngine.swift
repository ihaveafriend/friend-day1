import Foundation

public enum VoiceCaptureKind: String, Sendable {
    case dictation
    case memory
}

public protocol VoiceEngine: AnyObject {
    var tier: VoiceTier { get }
    func start(kind: VoiceCaptureKind) async throws
    func stop() async throws -> String
    func cancel()
}

public enum VoiceEngineError: Error {
    case permissionDenied
    case unavailable
    case emptyResult
}
