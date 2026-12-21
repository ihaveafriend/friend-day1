import Foundation
import WatchConnectivity
import WatchKit
import WidgetKit

@MainActor
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published var taskID: String = ""
    @Published var shortTitle: String = "当前没有待办"
    @Published var isRecording = false

    override init() {
        super.init()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
        refreshFromStore()
    }

    func refreshFromStore() {
        if let task = AppGroupStore.shared.currentTask {
            taskID = task.id
            shortTitle = task.shortTitle
        } else {
            taskID = ""
            shortTitle = "当前没有待办"
        }
    }

    func complete() {
        guard !taskID.isEmpty else { return }
        AppGroupStore.shared.complete(taskID: taskID)
        send(["action": "complete", "taskID": taskID])
        refreshFromStore()
        WidgetCenterBridge.reload()
    }

    func startMemory() {
        isRecording = true
    }

    func finishMemory(text: String) {
        isRecording = false
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        AppGroupStore.shared.addMemory(text: trimmed, source: "手表")
        send(["action": "memory", "text": trimmed])
    }

    private func send(_ message: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.isReachable {
            session.sendMessage(message, replyHandler: { [weak self] reply in
                Task { @MainActor in
                    self?.apply(reply)
                }
            }, errorHandler: nil)
        } else {
            session.transferUserInfo(message)
        }
    }

    private func apply(_ payload: [String: Any]) {
        taskID = payload["taskID"] as? String ?? ""
        shortTitle = payload["shortTitle"] as? String ?? "当前没有待办"
        WidgetCenterBridge.reload()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        session.sendMessage(["action": "refresh"], replyHandler: { reply in
            Task { @MainActor in
                self.apply(reply)
            }
        }, errorHandler: nil)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.apply(applicationContext)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.apply(message)
        }
    }
}

enum WidgetCenterBridge {
    static func reload() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
