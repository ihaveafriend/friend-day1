import Foundation
import WatchConnectivity
import WatchKit
import WidgetKit

@MainActor
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published var snapshot: WatchMissionSnapshot = AppGroupStore.shared.watchSnapshot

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
        snapshot = AppGroupStore.shared.watchSnapshot
    }

    func toggleFirstStep() {
        guard !snapshot.isEmpty else { return }
        let updated = WatchMissionSnapshot(
            missionID: snapshot.missionID,
            title: snapshot.title,
            firstStep: snapshot.firstStep,
            firstStepDone: !snapshot.firstStepDone
        )
        snapshot = updated
        AppGroupStore.shared.watchSnapshot = updated
        WidgetCenter.shared.reloadAllTimelines()

        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        let payload: [String: Any] = ["action": "toggle_first_step", "missionID": updated.missionID]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: { [weak self] reply in
                Task { @MainActor in
                    self?.apply(reply)
                }
            }, errorHandler: nil)
        } else {
            session.transferUserInfo(payload)
        }
    }

    private func apply(_ payload: [String: Any]) {
        let snap = WatchMissionSnapshot(
            missionID: payload["missionID"] as? String ?? "",
            title: payload["title"] as? String ?? "",
            firstStep: payload["firstStep"] as? String ?? "",
            firstStepDone: payload["firstStepDone"] as? Bool ?? false
        )
        snapshot = snap
        AppGroupStore.shared.watchSnapshot = snap
        WidgetCenter.shared.reloadAllTimelines()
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
