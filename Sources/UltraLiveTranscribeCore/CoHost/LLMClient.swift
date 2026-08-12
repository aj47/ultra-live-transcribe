import Foundation

/// Minimal OpenAI-compatible chat completion client.
/// Targets 9Router at http://localhost:20128/v1 by default.
public actor LLMClient {
    public struct Message: Codable, Sendable {
        public let role: String
        public let content: String
        public init(role: String, content: String) {
            self.role = role
            self.content = content
        }
    }

    private struct Request: Encodable {
        let model: String
        let messages: [Message]
        let temperature: Double
        let max_tokens: Int
    }

    private struct Response: Decodable {
        struct Choice: Decodable {
            struct MessageContent: Decodable {
                let content: String?
                let reasoning: String?
            }
            let message: MessageContent
        }
        let choices: [Choice]
    }

    private let baseURL: String
    private let apiKey: String
    private let model: String
    private let session: URLSession

    public init(baseURL: String, apiKey: String, model: String) {
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        self.model = model
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: config)
    }

    public func complete(
        system: String,
        user: String,
        temperature: Double = 0.7,
        maxTokens: Int = 512
    ) async throws -> String {
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            throw LLMError.badURL(baseURL)
        }
        let body = Request(
            model: model,
            messages: [
                Message(role: "system", content: system),
                Message(role: "user", content: user),
            ],
            temperature: temperature,
            max_tokens: maxTokens
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let detail = String(data: data, encoding: .utf8) ?? "<binary>"
            throw LLMError.httpError(http.statusCode, detail)
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        guard let choice = decoded.choices.first else {
            throw LLMError.emptyResponse
        }
        // Some reasoning models return null content with the answer inside reasoning.
        // Fall through to reasoning so the co-host still works with those models.
        let text = choice.message.content ?? choice.message.reasoning ?? ""
        guard !text.isEmpty else { throw LLMError.emptyResponse }
        return text
    }
}

public enum LLMError: Error, LocalizedError {
    case badURL(String)
    case httpError(Int, String)
    case emptyResponse
    case parseError(String)

    public var errorDescription: String? {
        switch self {
        case .badURL(let u): "Invalid LLM endpoint URL: \(u)"
        case .httpError(let code, let detail): "LLM returned HTTP \(code): \(detail.prefix(120))"
        case .emptyResponse: "LLM returned an empty response"
        case .parseError(let msg): "Could not parse co-host response: \(msg)"
        }
    }
}
