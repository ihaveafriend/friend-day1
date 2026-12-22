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
}
