import Foundation
import FriendDay1Shared
import WatchConnectivity

final class WatchSessionManager: NSObject, WCSessionDelegate {
    static let shared = WatchSessionManager()

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func pushSnapshot() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let payload = snapshot()
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
        try? session.updateApplicationContext(payload)
    }

    private func snapshot() -> [String: Any] {
        let task = AppGroupStore.shared.currentTask
        return [
            "taskID": task?.id ?? "",
            "title": task?.title ?? "",
            "shortTitle": task?.shortTitle ?? "当前没有待办"
        ]
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        pushSnapshot()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(message)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handle(message)
        replyHandler(snapshot())
    }

    private func handle(_ message: [String: Any]) {
        let action = message["action"] as? String
        if action == "complete", let taskID = message["taskID"] as? String, !taskID.isEmpty {
            AppGroupStore.shared.complete(taskID: taskID, enqueueRemote: false)
            Task { try? await APIClient.shared.completeRemote(taskID: taskID) }
            pushSnapshot()
        } else if action == "memory", let text = message["text"] as? String {
            AppGroupStore.shared.addMemory(text: text, source: "手表", enqueueRemote: false)
            Task { try? await APIClient.shared.saveMemoryRemote(text: text, source: "手表") }
        } else if action == "refresh" {
            pushSnapshot()
        }
    }
}
