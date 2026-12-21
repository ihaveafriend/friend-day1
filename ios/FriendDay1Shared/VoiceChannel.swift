import Foundation

/// Snapshot of the background voice channel, persisted as a small JSON file in the App Group container.
/// Files are used instead of UserDefaults(suiteName:) because cross-process UserDefaults reads are
/// cached by cfprefsd and frequently go stale inside keyboard extensions.
public struct VoiceChannelSnapshot: Codable, Sendable {
    /// Unix time of the last heartbeat written by the main app. 0 = keep-alive not running.
    public var heartbeat: Double = 0
    public var keepAlive: Bool = false
    /// idle | recording | processing | done
    public var state: String = "idle"
    public var partialText: String = ""
    public var audioLevel: Double = 0
    public var finalTranscript: String = ""
    public var finalIntent: String = "dictate"
    public var actionSummary: String = ""
    public var resultID: String = ""
    public var errorMessage: String = ""
    /// Set when the keep-alive went to sleep automatically after the idle timeout.
    public var sleptAt: Double = 0

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        heartbeat = try c.decodeIfPresent(Double.self, forKey: .heartbeat) ?? 0
        keepAlive = try c.decodeIfPresent(Bool.self, forKey: .keepAlive) ?? false
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "idle"
        partialText = try c.decodeIfPresent(String.self, forKey: .partialText) ?? ""
        audioLevel = try c.decodeIfPresent(Double.self, forKey: .audioLevel) ?? 0
        finalTranscript = try c.decodeIfPresent(String.self, forKey: .finalTranscript) ?? ""
        finalIntent = try c.decodeIfPresent(String.self, forKey: .finalIntent) ?? "dictate"
        actionSummary = try c.decodeIfPresent(String.self, forKey: .actionSummary) ?? ""
        resultID = try c.decodeIfPresent(String.self, forKey: .resultID) ?? ""
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage) ?? ""
        sleptAt = try c.decodeIfPresent(Double.self, forKey: .sleptAt) ?? 0
    }
}

/// File-based IPC between the main app (single writer) and the keyboard extension (reader).
public final class VoiceChannelFile: @unchecked Sendable {
    public static let shared = VoiceChannelFile()

    /// Generous staleness window; the Darwin ping/pong handshake confirms liveness instantly.
    public static let staleAfter: TimeInterval = 15

    private let lock = NSLock()
    private let fileName = "fd1-voice-channel.json"

    public init() {}

    /// nil when the App Group is unavailable to this process (missing entitlement or no Full Access).
    public var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FriendDay1Config.appGroupID)
    }

    public var isContainerAvailable: Bool { containerURL != nil }

    private var fileURL: URL? { containerURL?.appendingPathComponent(fileName) }

    public func read() -> VoiceChannelSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return readUnlocked()
    }

    /// Atomically read-modify-write. Only the main app should call this.
    @discardableResult
    public func update(_ mutate: (inout VoiceChannelSnapshot) -> Void) -> VoiceChannelSnapshot {
        lock.lock()
        defer { lock.unlock() }
        var snapshot = readUnlocked()
        mutate(&snapshot)
        writeUnlocked(snapshot)
        return snapshot
    }

    public func isReady(_ snapshot: VoiceChannelSnapshot, now: Date = Date()) -> Bool {
        guard snapshot.keepAlive, snapshot.heartbeat > 0 else { return false }
        let age = now.timeIntervalSince1970 - snapshot.heartbeat
        return age < Self.staleAfter && age > -Self.staleAfter
    }

    private func readUnlocked() -> VoiceChannelSnapshot {
        guard let fileURL else { return VoiceChannelSnapshot() }
        // Uncached read so we always see the bytes the other process just wrote.
        guard let data = try? Data(contentsOf: fileURL, options: .uncached),
              let snapshot = try? JSONDecoder().decode(VoiceChannelSnapshot.self, from: data) else {
            return VoiceChannelSnapshot()
        }
        return snapshot
    }

    private func writeUnlocked(_ snapshot: VoiceChannelSnapshot) {
        guard let fileURL, let data = try? JSONEncoder().encode(snapshot) else { return }
        do {
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            try? data.write(to: fileURL)
        }
    }
}
