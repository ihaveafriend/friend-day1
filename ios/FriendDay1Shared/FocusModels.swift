import Foundation

public enum MissionStatus: String, Codable, Sendable {
    case active
    case completed
    case abandoned

    public var label: String {
        switch self {
        case .active: return "进行中"
        case .completed: return "已干完"
        case .abandoned: return "已放弃"
        }
    }
}

public enum AdvisorVerdict: String, Codable, Sendable {
    case go
    case adjust
    case drop

    public var label: String {
        switch self {
        case .go: return "靠谱"
        case .adjust: return "建议调整"
        case .drop: return "别做"
        }
    }
}

public enum AdvisorMode: String, Codable, Sendable, CaseIterable {
    case evaluate
    case coach

    public var label: String {
        switch self {
        case .evaluate: return "评估新想法"
        case .coach: return "推进当前主线"
        }
    }
}

public enum AdvisorProviderOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case builtin
    case gemini
    case deepseek
    case openai
    case anthropic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .builtin: return "内置云端军师（零配置）"
        case .gemini: return "Gemini（支持识图）"
        case .deepseek: return "DeepSeek"
        case .openai: return "OpenAI（支持识图）"
        case .anthropic: return "Claude（支持识图）"
        }
    }

    public var defaultModelPlaceholder: String {
        switch self {
        case .builtin: return "自动选择（当前 Groq）"
        case .gemini: return "gemini-2.5-flash"
        case .deepseek: return "deepseek-chat"
        case .openai: return "gpt-4o-mini"
        case .anthropic: return "claude-3-5-sonnet-latest"
        }
    }
}

public struct AdvisorEvaluationResult: Codable, Equatable, Sendable {
    public let verdict: AdvisorVerdict
    public let verdictLabel: String
    public let summary: String
    public let fatalFlaw: String
    public let howToFix: String
    public let suggestedTitle: String
    public let firstStep: String

    enum CodingKeys: String, CodingKey {
        case verdict
        case verdictLabel = "verdict_label"
        case summary
        case fatalFlaw = "fatal_flaw"
        case howToFix = "how_to_fix"
        case suggestedTitle = "suggested_title"
        case firstStep = "first_step"
    }

    public init(
        verdict: AdvisorVerdict,
        verdictLabel: String,
        summary: String,
        fatalFlaw: String,
        howToFix: String,
        suggestedTitle: String,
        firstStep: String
    ) {
        self.verdict = verdict
        self.verdictLabel = verdictLabel
        self.summary = summary
        self.fatalFlaw = fatalFlaw
        self.howToFix = howToFix
        self.suggestedTitle = suggestedTitle
        self.firstStep = firstStep
    }
}

public struct AdvisorMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let role: String // "user" | "assistant"
    public let mode: AdvisorMode
    public let text: String
    public let imageFilename: String?
    public let evaluation: AdvisorEvaluationResult?
    public let nextStep: String?
    public let provider: String?
    public let model: String?
    public let visionNotice: String?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        role: String,
        mode: AdvisorMode,
        text: String,
        imageFilename: String? = nil,
        evaluation: AdvisorEvaluationResult? = nil,
        nextStep: String? = nil,
        provider: String? = nil,
        model: String? = nil,
        visionNotice: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.mode = mode
        self.text = text
        self.imageFilename = imageFilename
        self.evaluation = evaluation
        self.nextStep = nextStep
        self.provider = provider
        self.model = model
        self.visionNotice = visionNotice
        self.createdAt = createdAt
    }

    public var isUser: Bool { role == "user" }
}

public struct FocusMission: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var summary: String
    public var verdict: AdvisorVerdict
    public var fatalFlaw: String
    public var howToFix: String
    public var firstStep: String
    public var firstStepDone: Bool
    public let createdAt: Date
    public var completedAt: Date?
    public var status: MissionStatus
    public var reviewNote: String
    public var messages: [AdvisorMessage]

    public init(
        id: String = UUID().uuidString,
        title: String,
        summary: String,
        verdict: AdvisorVerdict = .go,
        fatalFlaw: String = "",
        howToFix: String = "",
        firstStep: String,
        firstStepDone: Bool = false,
        createdAt: Date = Date(),
        completedAt: Date? = nil,
        status: MissionStatus = .active,
        reviewNote: String = "",
        messages: [AdvisorMessage] = []
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.verdict = verdict
        self.fatalFlaw = fatalFlaw
        self.howToFix = howToFix
        self.firstStep = firstStep
        self.firstStepDone = firstStepDone
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.status = status
        self.reviewNote = reviewNote
        self.messages = messages
    }

    public var shortTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 16 else { return trimmed }
        return String(trimmed.prefix(15)) + "…"
    }
}

public struct WatchMissionSnapshot: Codable, Equatable, Sendable {
    public let missionID: String
    public let title: String
    public let firstStep: String
    public let firstStepDone: Bool

    public init(missionID: String = "", title: String = "", firstStep: String = "", firstStepDone: Bool = false) {
        self.missionID = missionID
        self.title = title
        self.firstStep = firstStep
        self.firstStepDone = firstStepDone
    }

    public var isEmpty: Bool {
        missionID.isEmpty || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var shortTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "暂无锁定主线" }
        guard trimmed.count > 16 else { return trimmed }
        return String(trimmed.prefix(15)) + "…"
    }
}

// MARK: - API DTOs

public struct AdvisorMissionContextDTO: Encodable, Sendable {
    public let title: String
    public let summary: String
    public let firstStep: String
    public let verdict: String
    public let fatalFlaw: String

    enum CodingKeys: String, CodingKey {
        case title
        case summary
        case firstStep = "first_step"
        case verdict
        case fatalFlaw = "fatal_flaw"
    }

    public init(mission: FocusMission) {
        self.title = mission.title
        self.summary = mission.summary
        self.firstStep = mission.firstStep
        self.verdict = mission.verdict.rawValue
        self.fatalFlaw = mission.fatalFlaw
    }
}

public struct AdvisorHistoryItemDTO: Encodable, Sendable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct AdvisorChatPayload: Encodable, Sendable {
    public let mode: String
    public let message: String
    public let imageBase64: String?
    public let imageMimeType: String
    public let currentMission: AdvisorMissionContextDTO?
    public let history: [AdvisorHistoryItemDTO]
    public let customProvider: String?
    public let customApiKey: String?
    public let customModel: String?

    enum CodingKeys: String, CodingKey {
        case mode
        case message
        case imageBase64 = "image_base64"
        case imageMimeType = "image_mime_type"
        case currentMission = "current_mission"
        case history
        case customProvider = "custom_provider"
        case customApiKey = "custom_api_key"
        case customModel = "custom_model"
    }

    public init(
        mode: AdvisorMode,
        message: String,
        imageBase64: String? = nil,
        imageMimeType: String = "image/jpeg",
        currentMission: FocusMission? = nil,
        history: [AdvisorHistoryItemDTO] = [],
        customProvider: String? = nil,
        customApiKey: String? = nil,
        customModel: String? = nil
    ) {
        self.mode = mode.rawValue
        self.message = message
        self.imageBase64 = imageBase64
        self.imageMimeType = imageMimeType
        self.currentMission = currentMission.map(AdvisorMissionContextDTO.init)
        self.history = history
        self.customProvider = customProvider
        self.customApiKey = customApiKey
        self.customModel = customModel
    }
}

public struct AdvisorChatResult: Decodable, Sendable {
    public let mode: String
    public let provider: String
    public let model: String
    public let reply: String
    public let evaluation: AdvisorEvaluationResult?
    public let nextStep: String?
    public let visionSupported: Bool
    public let visionNotice: String?

    enum CodingKeys: String, CodingKey {
        case mode
        case provider
        case model
        case reply
        case evaluation
        case nextStep = "next_step"
        case visionSupported = "vision_supported"
        case visionNotice = "vision_notice"
    }
}

public struct BackendHealth: Decodable, Sendable {
    public let status: String
    public let version: String
    public let storage: String
    public let asrProvider: String
    public let asrReady: Bool
    public let advisorProvider: String?
    public let advisorReady: Bool?
    public let time: String

    enum CodingKeys: String, CodingKey {
        case status
        case version
        case storage
        case asrProvider = "asr_provider"
        case asrReady = "asr_ready"
        case advisorProvider = "advisor_provider"
        case advisorReady = "advisor_ready"
        case time
    }
}
