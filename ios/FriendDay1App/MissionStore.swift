import Foundation
import FriendDay1Shared
import UIKit

private struct PersistedState: Codable {
    var activeMission: FocusMission?
    var historyMissions: [FocusMission]
    var scratchMessages: [AdvisorMessage]
}

@MainActor
final class MissionStore: ObservableObject {
    @Published private(set) var activeMission: FocusMission?
    @Published private(set) var historyMissions: [FocusMission] = []
    @Published private(set) var scratchMessages: [AdvisorMessage] = []

    private let stateURL: URL
    private let imagesDir: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.stateURL = docs.appendingPathComponent("friend_day1_v04.json")
        self.imagesDir = docs.appendingPathComponent("advisor_images", isDirectory: true)
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        load()
        syncWatch()
    }

    var displayedMessages: [AdvisorMessage] {
        if let active = activeMission {
            return active.messages
        }
        return scratchMessages
    }

    func appendMessage(_ message: AdvisorMessage) {
        if var active = activeMission {
            active.messages.append(message)
            activeMission = active
        } else {
            scratchMessages.append(message)
        }
        save()
    }

    func lockNewMission(from evaluation: AdvisorEvaluationResult, archiveOldAs status: MissionStatus = .abandoned, oldReviewNote: String = "切换至新主线") {
        if var old = activeMission {
            old.status = status
            old.completedAt = Date()
            if old.reviewNote.isEmpty {
                old.reviewNote = oldReviewNote
            }
            historyMissions.insert(old, at: 0)
        }

        let carriedMessages = activeMission == nil ? scratchMessages : []
        let newMission = FocusMission(
            title: evaluation.suggestedTitle,
            summary: evaluation.summary,
            verdict: evaluation.verdict,
            fatalFlaw: evaluation.fatalFlaw,
            howToFix: evaluation.howToFix,
            firstStep: evaluation.firstStep,
            firstStepDone: false,
            createdAt: Date(),
            completedAt: nil,
            status: .active,
            reviewNote: "",
            messages: carriedMessages
        )
        activeMission = newMission
        scratchMessages = []
        save()
        syncWatch()
    }


    func lockNewMission(from suggested: SuggestedMissionItem, archiveOldAs status: MissionStatus = .abandoned, oldReviewNote: String = "切换至新主线") {
        let eval = AdvisorEvaluationResult(
            verdict: .go,
            verdictLabel: "靠谱",
            summary: suggested.summary.isEmpty ? "方向清晰，先把今天第一步落地。" : suggested.summary,
            fatalFlaw: "",
            howToFix: "",
            suggestedTitle: suggested.title,
            firstStep: suggested.firstStep
        )
        lockNewMission(from: eval, archiveOldAs: status, oldReviewNote: oldReviewNote)
    }

    func toggleFirstStepDone() {
        guard var active = activeMission else { return }
        active.firstStepDone.toggle()
        activeMission = active
        save()
        syncWatch()
    }

    func updateFirstStep(_ step: String) {
        let trimmed = step.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var active = activeMission else { return }
        active.firstStep = trimmed
        active.firstStepDone = false
        activeMission = active
        save()
        syncWatch()
    }

    func finishActiveMission(status: MissionStatus, reviewNote: String = "") {
        guard var active = activeMission else { return }
        active.status = status
        active.completedAt = Date()
        active.reviewNote = reviewNote.trimmingCharacters(in: .whitespacesAndNewlines)
        historyMissions.insert(active, at: 0)
        activeMission = nil
        scratchMessages = []
        save()
        syncWatch()
    }

    func clearScratchChat() {
        guard activeMission == nil else { return }
        scratchMessages = []
        save()
    }

    func saveImageData(_ data: Data) -> String? {
        let filename = "\(UUID().uuidString).jpg"
        let url = imagesDir.appendingPathComponent(filename)
        do {
            try data.write(to: url, options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    func loadImage(filename: String) -> UIImage? {
        let url = imagesDir.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func load() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? decoder.decode(PersistedState.self, from: data) else {
            return
        }
        self.activeMission = state.activeMission
        self.historyMissions = state.historyMissions
        self.scratchMessages = state.scratchMessages
    }

    private func save() {
        let state = PersistedState(
            activeMission: activeMission,
            historyMissions: historyMissions,
            scratchMessages: scratchMessages
        )
        if let data = try? encoder.encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    func syncWatch() {
        let snap: WatchMissionSnapshot
        if let active = activeMission {
            snap = WatchMissionSnapshot(
                missionID: active.id,
                title: active.title,
                firstStep: active.firstStep,
                firstStepDone: active.firstStepDone
            )
        } else {
            snap = WatchMissionSnapshot()
        }
        WatchSessionManager.shared.pushSnapshot(snap)
    }
}
