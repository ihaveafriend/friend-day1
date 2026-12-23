import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIClientError: LocalizedError {
    case invalidURL
    case badStatus(Int, String)
    case decoding

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "后端地址格式无效"
        case .badStatus(let code, let detail):
            return detail.isEmpty ? "服务返回异常状态码（\(code)）" : detail
        case .decoding:
            return "服务返回数据解析失败"
        }
    }
}

public final class APIClient: @unchecked Sendable {
    public static let shared = APIClient()

    private let session: URLSession
    private let store: AppGroupStore

    public init(session: URLSession = .shared, store: AppGroupStore = .shared) {
        self.session = session
        self.store = store
    }

    private var baseURLString: String {
        store.backendURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    public func healthCheck() async throws -> BackendHealth {
        guard let url = URL(string: baseURLString + "/api/health") else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        do {
            return try JSONDecoder().decode(BackendHealth.self, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }

    public func advisorChat(_ payload: AdvisorChatPayload) async throws -> AdvisorChatResult {
        guard let url = URL(string: baseURLString + "/api/advisor/chat") else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 50
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(to: &request)
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        do {
            return try JSONDecoder().decode(AdvisorChatResult.self, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }


    // MARK: - v0.5.1 streaming advisor chat (SSE)

    private struct AdvisorStreamEvent: Decodable {
        let type: String
        let stage: String?
        let text: String?
        let payload: AdvisorChatResult?
        let detail: String?
    }

    /// Streams `POST /api/advisor/chat/stream`, calling `onStatus` on the main actor for every live
    /// status event. Falls back to the classic `POST /api/advisor/chat` if streaming is unavailable.
    public func advisorChatStreaming(
        _ payload: AdvisorChatPayload,
        onStatus: @escaping @MainActor (String) -> Void
    ) async throws -> AdvisorChatResult {
        #if canImport(FoundationNetworking)
        return try await advisorChat(payload)
        #else
        do {
            if let result = try await streamAdvisorChat(payload, onStatus: onStatus) {
                return result
            }
        } catch let error as APIClientError {
            if case .badStatus(let code, _) = error, code == 401 || code == 400 {
                throw error
            }
        } catch {
            // network hiccup on the stream: fall through to the non-streaming endpoint
        }
        await onStatus("正在整理回答…")
        return try await advisorChat(payload)
        #endif
    }

    #if !canImport(FoundationNetworking)
    private func streamAdvisorChat(
        _ payload: AdvisorChatPayload,
        onStatus: @escaping @MainActor (String) -> Void
    ) async throws -> AdvisorChatResult? {
        guard let url = URL(string: baseURLString + "/api/advisor/chat/stream") else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        applyAuth(to: &request)
        request.httpBody = try JSONEncoder().encode(payload)

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIClientError.decoding }
        guard (200..<300).contains(http.statusCode) else {
            throw APIClientError.badStatus(http.statusCode, "")
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard contentType.contains("text/event-stream") else { return nil }

        let decoder = JSONDecoder()
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let jsonText = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = jsonText.data(using: .utf8),
                  let event = try? decoder.decode(AdvisorStreamEvent.self, from: data) else { continue }
            switch event.type {
            case "status":
                if let text = event.text, !text.isEmpty {
                    await onStatus(text)
                }
            case "done":
                if let result = event.payload { return result }
                throw APIClientError.decoding
            case "error":
                throw APIClientError.badStatus(502, event.detail ?? "军师暂时没能回答")
            default:
                continue
            }
        }
        return nil
    }
    #endif

    public func advisorNudges(_ payload: AdvisorNudgesPayload) async throws -> AdvisorNudgesResult {
        guard let url = URL(string: baseURLString + "/api/advisor/nudges") else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(to: &request)
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        do {
            return try JSONDecoder().decode(AdvisorNudgesResult.self, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }

    public func transcribe(
        audio: Data,
        filename: String = "voice.m4a",
        contentType: String = "audio/mp4"
    ) async throws -> ASRResult {
        guard let url = URL(string: baseURLString + "/api/asr/transcribe") else {
            throw APIClientError.invalidURL
        }
        let boundary = "FriendDay1-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        applyAuth(to: &request)

        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField("detect_intent", "false")
        appendField("source", "主App")

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(contentType)\r\n\r\n".data(using: .utf8)!)
        body.append(audio)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        do {
            return try JSONDecoder().decode(ASRResult.self, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }

    private func applyAuth(to request: inout URLRequest) {
        let token = store.apiToken
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIClientError.badStatus(0, "无响应")
        }
        guard (200...299).contains(http.statusCode) else {
            var detail = ""
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msg = obj["detail"] as? String {
                detail = msg
            }
            throw APIClientError.badStatus(http.statusCode, detail)
        }
    }

    // MARK: - v0.5 Agent Workbench APIs

    private func sendJSON<T: Decodable>(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 20
    ) async throws -> T {
        guard let url = URL(string: baseURLString + path) else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        applyAuth(to: &request)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }

    private struct BatchDeleteResp: Decodable { let deleted_count: Int }
    private struct ClearDoneResp: Decodable { let cleared_count: Int }
    private struct DeleteResp: Decodable { let deleted: Bool }

    public func listMemories() async throws -> [AgentMemoryItem] {
        try await sendJSON(path: "/api/memories")
    }

    public func createMemory(category: String, fact: String) async throws -> AgentMemoryItem {
        let payload = try JSONSerialization.data(withJSONObject: ["category": category, "fact": fact])
        return try await sendJSON(path: "/api/memories", method: "POST", body: payload)
    }

    public func deleteMemory(id: String) async throws {
        let _: DeleteResp = try await sendJSON(path: "/api/memories/\(id)", method: "DELETE")
    }

    public func batchDeleteMemories(ids: [String]) async throws -> Int {
        let payload = try JSONSerialization.data(withJSONObject: ["ids": ids])
        let resp: BatchDeleteResp = try await sendJSON(path: "/api/memories/batch-delete", method: "POST", body: payload)
        return resp.deleted_count
    }

    public func slimMemories() async throws -> AgentMemorySlimResponse {
        try await sendJSON(path: "/api/memories/slim", method: "POST", body: Data("{}".utf8), timeout: 35)
    }

    public func listSmallTasks() async throws -> [SmallTaskItem] {
        try await sendJSON(path: "/api/small-tasks")
    }

    public func createSmallTask(title: String) async throws -> SmallTaskItem {
        let payload = try JSONSerialization.data(withJSONObject: ["title": title])
        return try await sendJSON(path: "/api/small-tasks", method: "POST", body: payload)
    }

    public func updateSmallTask(id: String, done: Bool) async throws -> SmallTaskItem {
        let payload = try JSONSerialization.data(withJSONObject: ["done": done])
        return try await sendJSON(path: "/api/small-tasks/\(id)", method: "PATCH", body: payload)
    }

    public func deleteSmallTask(id: String) async throws {
        let _: DeleteResp = try await sendJSON(path: "/api/small-tasks/\(id)", method: "DELETE")
    }

    public func clearDoneSmallTasks() async throws -> Int {
        let resp: ClearDoneResp = try await sendJSON(path: "/api/small-tasks/clear-done", method: "POST", body: Data("{}".utf8))
        return resp.cleared_count
    }

    public func listKnowledge(category: String? = nil, query: String? = nil) async throws -> [KnowledgeArticle] {
        var components = URLComponents(string: baseURLString + "/api/knowledge")
        var items: [URLQueryItem] = []
        if let category, !category.isEmpty {
            items.append(URLQueryItem(name: "category", value: category))
        }
        if let query, !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        if !items.isEmpty { components?.queryItems = items }
        guard let url = components?.url else { throw APIClientError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        do {
            return try JSONDecoder().decode([KnowledgeArticle].self, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }

    public func listIntel() async throws -> [IntelEntry] {
        try await sendJSON(path: "/api/intel")
    }

    public func scoutIntel(topic: String? = nil) async throws -> IntelEntry {
        var dict: [String: Any] = [:]
        if let topic, !topic.isEmpty { dict["topic"] = topic }
        let payload = try JSONSerialization.data(withJSONObject: dict)
        return try await sendJSON(path: "/api/intel/scout", method: "POST", body: payload, timeout: 40)
    }
}
