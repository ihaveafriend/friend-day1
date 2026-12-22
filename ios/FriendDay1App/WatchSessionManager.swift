import Foundation
import FriendDay1Shared
import WatchConnectivity

final class WatchSessionManager: NSObject, WCSessionDelegate {
    static let shared = WatchSessionManager()
    var onToggleFirstStepFromWatch: (() -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func pushSnapshot(_ snapshot: WatchMissionSnapshot = AppGroupStore.shared.watchSnapshot) {
        AppGroupStore.shared.watchSnapshot = snapshot
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let payload = dict(from: snapshot)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
        try? session.updateApplicationContext(payload)
    }

    private func dict(from snap: WatchMissionSnapshot) -> [String: Any] {
        [
            "missionID": snap.missionID,
            "title": snap.title,
            "firstStep": snap.firstStep,
            "firstStepDone": snap.firstStepDone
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
        replyHandler(dict(from: AppGroupStore.shared.watchSnapshot))
    }

    private func handle(_ message: [String: Any]) {
        let action = message["action"] as? String
        if action == "toggle_first_step" {
            DispatchQueue.main.async {
                self.onToggleFirstStepFromWatch?()
            }
        } else if action == "refresh" {
            pushSnapshot()
        }
    }
}
