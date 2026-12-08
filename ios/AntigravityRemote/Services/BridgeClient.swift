import Foundation

enum BridgeClientError: LocalizedError {
    case invalidURL
    case missingToken
    case httpError(Int, String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Invalid server URL. Enter a full URL such as https://your-host.ts.net or http://192.168.1.10:8787."
        case .missingToken:
            "Missing bridge authentication token."
        case .httpError(let code, let message):
            "Server error (\(code)): \(message)"
        case .decodingError(let message):
            "Unexpected server response: \(message)"
        }
    }
}

struct BridgeClient: Sendable {
    let baseURLString: String
    let token: String

    private var session: URLSession {
        URLSession.shared
    }

    private func makeRequest(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 30
    ) throws -> URLRequest {
        let cleaned = baseURLString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        guard !cleaned.isEmpty, let url = URL(string: cleaned + path) else {
            throw BridgeClientError.invalidURL
        }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeClientError.missingToken
        }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private func performJSON<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BridgeClientError.httpError(0, "No HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let errPayload = try? JSONDecoder().decode(ErrorEventPayload.self, from: data)
            let msg = errPayload?.error ?? String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw BridgeClientError.httpError(http.statusCode, msg)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw BridgeClientError.decodingError(error.localizedDescription)
        }
    }

    // MARK: - REST Endpoints

    func health() async throws -> HealthResponse {
        let req = try makeRequest(path: "/api/health")
        return try await performJSON(req, as: HealthResponse.self)
    }

    func listModels(forceRefresh: Bool = false) async throws -> [ModelOption] {
        let path = forceRefresh ? "/api/models?refresh=1" : "/api/models"
        let req = try makeRequest(path: path)
        return try await performJSON(req, as: ModelsResponse.self).models
    }

    func listConversations() async throws -> [ConversationSummary] {
        let req = try makeRequest(path: "/api/conversations")
        return try await performJSON(req, as: ConversationsResponse.self).conversations
    }

    func getConversation(id: String) async throws -> ConversationDetail {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/api/conversations/\(encoded)")
        return try await performJSON(req, as: ConversationDetailResponse.self).conversation
    }

    func createConversation(
        title: String,
        model: String,
        mode: String,
        workspacePath: String?
    ) async throws -> ConversationDetail {
        var payload: [String: Any] = [
            "title": title,
            "model": model,
            "mode": mode
        ]
        if let workspacePath, !workspacePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["workspacePath"] = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let req = try makeRequest(path: "/api/conversations", method: "POST", body: body)
        return try await performJSON(req, as: ConversationDetailResponse.self).conversation
    }

    func updateConversation(
        id: String,
        title: String? = nil,
        model: String? = nil,
        mode: String? = nil
    ) async throws -> ConversationDetail {
        var payload: [String: Any] = [:]
        if let title { payload["title"] = title }
        if let model { payload["model"] = model }
        if let mode { payload["mode"] = mode }

        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let body = try JSONSerialization.data(withJSONObject: payload)
        let req = try makeRequest(path: "/api/conversations/\(encoded)", method: "PATCH", body: body)
        return try await performJSON(req, as: ConversationDetailResponse.self).conversation
    }

    func deleteConversation(id: String) async throws {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/api/conversations/\(encoded)", method: "DELETE")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Delete failed"
            throw BridgeClientError.httpError((response as? HTTPURLResponse)?.statusCode ?? 0, msg)
        }
    }

    func cancelTurn(conversationId: String) async throws {
        let encoded = conversationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? conversationId
        let req = try makeRequest(path: "/api/conversations/\(encoded)/cancel", method: "POST")
        _ = try await session.data(for: req)
    }

    // MARK: - Native SSE Streaming

    func streamMessage(
        conversationId: String,
        prompt: String,
        model: String?,
        mode: String?
    ) -> AsyncThrowingStream<BridgeSSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var payload: [String: Any] = ["prompt": prompt]
                    if let model, !model.isEmpty { payload["model"] = model }
                    if let mode, !mode.isEmpty { payload["mode"] = mode }

                    let encoded = conversationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? conversationId
                    let body = try JSONSerialization.data(withJSONObject: payload)
                    var req = try makeRequest(
                        path: "/api/conversations/\(encoded)/messages",
                        method: "POST",
                        body: body,
                        timeout: 600
                    )
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")

                    let (bytes, response) = try await session.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else {
                        throw BridgeClientError.httpError(0, "No HTTP response")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var bodyText = ""
                        for try await line in bytes.lines {
                            bodyText += line
                        }
                        throw BridgeClientError.httpError(http.statusCode, bodyText)
                    }

                    let decoder = JSONDecoder()
                    var currentEvent = "message"

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if line.hasPrefix(":") { continue }

                        if line.hasPrefix("event:") {
                            currentEvent = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            let rawJson = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                            guard let data = rawJson.data(using: .utf8) else { continue }

                            switch currentEvent {
                            case "user_message":
                                if let msg = try? decoder.decode(ChatMessage.self, from: data) {
                                    continuation.yield(.userMessage(msg))
                                }
                            case "session":
                                if let sessionInfo = try? decoder.decode(SessionEventPayload.self, from: data) {
                                    continuation.yield(.session(sessionInfo))
                                }
                            case "thought":
                                if let delta = try? decoder.decode(DeltaEventPayload.self, from: data) {
                                    continuation.yield(.thought(delta.delta))
                                }
                            case "delta":
                                if let delta = try? decoder.decode(DeltaEventPayload.self, from: data) {
                                    continuation.yield(.delta(delta.delta))
                                }
                            case "step":
                                if let step = try? decoder.decode(AgentStep.self, from: data) {
                                    continuation.yield(.step(step))
                                }
                            case "done":
                                if let done = try? decoder.decode(DoneEventPayload.self, from: data) {
                                    continuation.yield(.done(done))
                                }
                            case "error":
                                if let err = try? decoder.decode(ErrorEventPayload.self, from: data) {
                                    continuation.yield(.error(err.error))
                                }
                            default:
                                break
                            }
                        }
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
