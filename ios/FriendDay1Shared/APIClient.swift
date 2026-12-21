import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIClientError: Error {
    case invalidURL
    case badStatus(Int)
    case decoding
}

public final class APIClient: @unchecked Sendable {
    public static let shared = APIClient()

    private let session: URLSession
    private let store: AppGroupStore

    public init(session: URLSession = .shared, store: AppGroupStore = .shared) {
        self.session = session
        self.store = store
    }

    public func refreshTasks() async throws -> [FriendTask] {
        let tasks: [FriendTask] = try await get("/api/tasks")
        store.replaceTasks(tasks)
        return tasks
    }

    public func currentTask() async throws -> FriendTask? {
        let response: CurrentTaskResponse = try await get("/api/tasks/current")
        return response.task
    }

    public func complete(taskID: String) async throws {
        store.complete(taskID: taskID, enqueueRemote: false)
        try await completeRemote(taskID: taskID)
    }

    public func skip(taskID: String) async throws {
        store.skip(taskID: taskID, enqueueRemote: false)
        try await skipRemote(taskID: taskID)
    }

    public func completeRemote(taskID: String) async throws {
        do {
            let _: FriendTask = try await post("/api/tasks/\(taskID)/complete", body: Optional<String>.none)
        } catch {
            store.enqueue(["op": "complete", "id": taskID])
            throw error
        }
    }

    public func skipRemote(taskID: String) async throws {
        do {
            let _: FriendTask = try await post("/api/tasks/\(taskID)/skip", body: Optional<String>.none)
        } catch {
            store.enqueue(["op": "skip", "id": taskID])
            throw error
        }
    }

    public func createTask(title: String, source: String) async throws -> FriendTask {
        struct Body: Encodable { let title: String; let source: String }
        let task: FriendTask = try await post("/api/tasks", body: Body(title: title, source: source))
        var tasks = store.tasks
        if !tasks.contains(where: { $0.id == task.id }) {
            tasks.append(task)
            store.replaceTasks(tasks)
        }
        return task
    }

    public func saveMemory(text: String, source: String) async throws -> MemoryItem {
        store.addMemory(text: text, source: source, enqueueRemote: false)
        return try await saveMemoryRemote(text: text, source: source)
    }

    public func saveMemoryRemote(text: String, source: String) async throws -> MemoryItem {
        struct Body: Encodable { let text: String; let source: String; let kind: String }
        do {
            return try await post("/api/memories", body: Body(text: text, source: source, kind: "voice_memory"))
        } catch {
            store.enqueue(["op": "memory", "text": text, "source": source, "kind": "voice_memory"])
            throw error
        }
    }

    public func listMemories() async throws -> [MemoryItem] {
        let items: [MemoryItem] = try await get("/api/memories")
        store.memories = items
        return items
    }

    public func deleteMemory(id: String) async throws {
        store.deleteMemory(id: id, enqueueRemote: false)
        try await deleteMemoryRemote(id: id)
    }

    public func deleteMemoryRemote(id: String) async throws {
        struct Deleted: Decodable { let deleted: Bool }
        do {
            let _: Deleted = try await delete("/api/memories/\(id)")
        } catch {
            store.enqueue(["op": "memory_delete", "id": id])
            throw error
        }
    }

    public func transcribe(
        audio: Data,
        filename: String = "clip.wav",
        contentType: String = "audio/wav",
        detectIntent: Bool = true,
        source: String = "键盘"
    ) async throws -> ASRResult {
        guard let url = URL(string: store.backendURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/asr/transcribe") else {
            throw APIClientError.invalidURL
        }
        let boundary = "FriendDay1\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        applyAuth(&request)

        var body = Data()
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"detect_intent\"\r\n\r\n")
        body.append(detectIntent ? "true" : "false")
        body.append("\r\n")

        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"source\"\r\n\r\n")
        body.append(source)
        body.append("\r\n")

        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n")
        body.append("Content-Type: \(contentType)\r\n\r\n")
        body.append(audio)
        body.append("\r\n--\(boundary)--\r\n")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        try validate(response)
        guard let result = try? JSONDecoder().decode(ASRResult.self, from: data) else {
            throw APIClientError.decoding
        }
        return result
    }

    public func flushOfflineQueue() async {
        let queue = store.offlineQueue
        guard !queue.isEmpty else { return }
        var remaining: [[String: String]] = []
        for item in queue {
            do {
                switch item["op"] {
                case "complete":
                    if let id = item["id"] {
                        let _: FriendTask = try await post("/api/tasks/\(id)/complete", body: Optional<String>.none)
                    }
                case "skip":
                    if let id = item["id"] {
                        let _: FriendTask = try await post("/api/tasks/\(id)/skip", body: Optional<String>.none)
                    }
                case "memory":
                    struct Body: Encodable { let text: String; let source: String; let kind: String }
                    let _: MemoryItem = try await post(
                        "/api/memories",
                        body: Body(text: item["text"] ?? "", source: item["source"] ?? "主App", kind: item["kind"] ?? "voice_memory")
                    )
                case "memory_delete":
                    if let id = item["id"] {
                        struct Deleted: Decodable { let deleted: Bool }
                        let _: Deleted = try await delete("/api/memories/\(id)")
                    }
                default:
                    break
                }
            } catch {
                remaining.append(item)
            }
        }
        store.offlineQueue = remaining
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try await send(path: path, method: "GET", body: Optional<String>.none)
    }

    private func post<T: Decodable, B: Encodable>(_ path: String, body: B?) async throws -> T {
        try await send(path: path, method: "POST", body: body)
    }

    private func delete<T: Decodable>(_ path: String) async throws -> T {
        try await send(path: path, method: "DELETE", body: Optional<String>.none)
    }

    private func send<T: Decodable, B: Encodable>(path: String, method: String, body: B?) async throws -> T {
        let base = store.backendURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + path) else { throw APIClientError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuth(&request)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        try validate(response)
        if T.self == EmptyResponse.self {
            return EmptyResponse() as! T
        }
        guard let decoded = try? JSONDecoder().decode(T.self, from: data) else {
            throw APIClientError.decoding
        }
        return decoded
    }

    private func applyAuth(_ request: inout URLRequest) {
        let token = store.apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw APIClientError.badStatus(http.statusCode)
        }
    }
}

private struct EmptyResponse: Decodable {}

private extension Data {
    mutating func append(_ string: String) {
        if let data = string.data(using: .utf8) {
            append(data)
        }
    }
}
