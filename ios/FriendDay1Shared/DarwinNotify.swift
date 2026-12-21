import CoreFoundation
import Foundation

public enum FriendDarwinNotification {
    public static let voiceStart = "com.friendday1.voice.start"
    public static let voiceStop = "com.friendday1.voice.stop"
    public static let voiceCancel = "com.friendday1.voice.cancel"
    public static let voiceUpdate = "com.friendday1.voice.update"
    public static let voiceDone = "com.friendday1.voice.done"
    /// Keyboard -> main app: "are you alive?" (also counts as user activity)
    public static let ping = "com.friendday1.ping"
    /// Main app -> keyboard: "yes, keep-alive is running"
    public static let pong = "com.friendday1.pong"
}

public enum DarwinNotify {
    private static let lock = NSLock()
    private static var handlers: [String: [UUID: () -> Void]] = [:]
    private static var registeredNames: Set<String> = []

    public static func post(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }

    public final class Token {
        private let name: String
        private let id: UUID
        private var active = true

        fileprivate init(name: String, id: UUID) {
            self.name = name
            self.id = id
        }

        public func cancel() {
            guard active else { return }
            active = false
            DarwinNotify.removeHandler(name: name, id: id)
        }

        deinit {
            cancel()
        }
    }

    public static func observe(_ name: String, handler: @escaping () -> Void) -> Token {
        let id = UUID()
        lock.lock()
        var bucket = handlers[name] ?? [:]
        bucket[id] = handler
        handlers[name] = bucket
        let shouldRegister = !registeredNames.contains(name)
        if shouldRegister {
            registeredNames.insert(name)
        }
        lock.unlock()

        if shouldRegister {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterAddObserver(
                center,
                nil,
                { _, _, cfName, _, _ in
                    guard let cfName else { return }
                    let key = cfName.rawValue as String
                    DarwinNotify.dispatch(key)
                },
                name as CFString,
                nil,
                .deliverImmediately
            )
        }
        return Token(name: name, id: id)
    }

    private static func removeHandler(name: String, id: UUID) {
        lock.lock()
        handlers[name]?.removeValue(forKey: id)
        lock.unlock()
    }

    private static func dispatch(_ name: String) {
        lock.lock()
        let callbacks = Array((handlers[name] ?? [:]).values)
        lock.unlock()
        guard !callbacks.isEmpty else { return }
        DispatchQueue.main.async {
            for callback in callbacks {
                callback()
            }
        }
    }
}
