import Foundation

public enum TaskPriority: String, Codable, CaseIterable, Sendable {
    case p0 = "P0"
    case p1 = "P1"
    case p2 = "P2"

    public var rank: Int {
        switch self {
        case .p0: return 0
        case .p1: return 1
        case .p2: return 2
        }
    }

    public static func parse(_ raw: String?) -> TaskPriority {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .p1
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = TaskPriority(rawValue: value.uppercased()) {
            return exact
        }
        switch value.lowercased() {
        case "高", "high", "紧急", "0": return .p0
        case "低", "low", "2": return .p2
        default: return .p1
        }
    }
}

public struct FriendTask: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var status: String
    public var priority: TaskPriority
    public var rowIndex: Int
    public var skipRank: Int
    public var note: String
    public var source: String
    public var createdAt: String?
    public var completedAt: String?

    public init(
        id: String,
        title: String,
        status: String = "未完成",
        priority: TaskPriority = .p1,
        rowIndex: Int = 0,
        skipRank: Int = 0,
        note: String = "",
        source: String = "",
        createdAt: String? = nil,
        completedAt: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.priority = priority
        self.rowIndex = rowIndex
        self.skipRank = skipRank
        self.note = note
        self.source = source
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    public var isDone: Bool {
        let value = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["已完成", "完成", "已接好休眠", "done", "completed", "closed"].contains(value)
    }

    public var shortTitle: String {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count <= 16 { return text }
        let idx = text.index(text.startIndex, offsetBy: 15)
        return String(text[..<idx]) + "…"
    }

    enum CodingKeys: String, CodingKey {
        case id, title, status, priority, note, source
        case rowIndex = "row_index"
        case skipRank = "skip_rank"
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }
}

public struct MemoryItem: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var source: String
    public var kind: String
    public var createdAt: String

    public init(id: String, text: String, source: String, kind: String, createdAt: String) {
        self.id = id
        self.text = text
        self.source = source
        self.kind = kind
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, text, source, kind
        case createdAt = "created_at"
    }
}

public struct CurrentTaskResponse: Codable, Sendable {
    public var task: FriendTask?
    public var message: String
}

public struct ASRResult: Codable, Sendable {
    public var text: String
    public var rawText: String
    public var provider: String
    public var cleaned: Bool
    public var mock: Bool

    enum CodingKeys: String, CodingKey {
        case text, provider, cleaned, mock
        case rawText = "raw_text"
    }
}

public enum VoiceTier: String, Codable, CaseIterable, Sendable {
    case free
    case pro
}

public enum MainLayout: String, Codable, CaseIterable, Sendable {
    case blocks
    case list
}

public enum FriendDay1Config {
    public static let appGroupID = "group.com.friendday1.app"
    public static let urlScheme = "friendday1"
    public static let defaultBackendURL = "https://day1.richlife.top"
    public static let apiTokenInfoKey = "FriendDay1APIToken"

    public static var bundledAPIToken: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: apiTokenInfoKey) as? String ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "$(FRIEND_DAY1_API_TOKEN)" {
            return ""
        }
        return trimmed
    }
}
