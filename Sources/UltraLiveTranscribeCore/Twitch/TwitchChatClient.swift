import Foundation

public enum TwitchAPIError: Error, Equatable, LocalizedError, Sendable {
    case invalidClientID
    case invalidChannel
    case invalidResponse
    case emptyResponse
    case emptyMessage
    case messageTooLong
    case notConnected
    case unauthorized
    case authorizationPending
    case slowDown
    case deviceCodeExpired
    case authorizationDenied
    case messageDropped(String)
    case http(status: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .invalidClientID:
            return "Enter a valid Twitch Client ID first."
        case .invalidChannel:
            return "Enter a valid Twitch channel login."
        case .invalidResponse:
            return "Twitch returned an unexpected response."
        case .emptyResponse:
            return "Twitch returned no usable data."
        case .emptyMessage:
            return "The co-host question was empty."
        case .messageTooLong:
            return "Twitch chat messages are limited to 500 characters."
        case .notConnected:
            return "Connect a Twitch account before posting chat messages."
        case .unauthorized:
            return "The Twitch authorization expired or was revoked. Reconnect Twitch."
        case .authorizationPending:
            return "Twitch authorization is still pending."
        case .slowDown:
            return "Twitch asked the app to slow down authorization polling."
        case .deviceCodeExpired:
            return "The Twitch authorization code expired. Connect again to get a new code."
        case .authorizationDenied:
            return "Twitch authorization was denied."
        case let .messageDropped(reason):
            return "Twitch did not send the chat message\(reason.isEmpty ? "." : ": \(reason)")"
        case let .http(status, message):
            return "Twitch returned HTTP \(status)\(message.isEmpty ? "." : ": \(message)")"
        }
    }

    public var isUnauthorized: Bool {
        if case .unauthorized = self { return true }
        return false
    }
}

/// Small Helix/OAuth client for the Twitch chat send-message flow.
public actor TwitchChatClient {
    public static let defaultOAuthBaseURL = URL(string: "https://id.twitch.tv/oauth2")!
    public static let defaultAPIBaseURL = URL(string: "https://api.twitch.tv/helix")!
    public static let chatScope = "user:write:chat"

    private let session: URLSession
    private let oauthBaseURL: URL
    private let apiBaseURL: URL

    public init(
        session: URLSession = .shared,
        oauthBaseURL: URL = TwitchChatClient.defaultOAuthBaseURL,
        apiBaseURL: URL = TwitchChatClient.defaultAPIBaseURL
    ) {
        self.session = session
        self.oauthBaseURL = oauthBaseURL
        self.apiBaseURL = apiBaseURL
    }

    public func beginDeviceAuthorization(clientID: String) async throws -> TwitchDeviceAuthorization {
        let clientID = try normalizedClientID(clientID)
        var request = URLRequest(url: oauthBaseURL.appendingPathComponent("device"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formData([
            "client_id": clientID,
            "scopes": TwitchChatClient.chatScope
        ])

        let response = try await perform(request)
        try ensureSuccess(response)
        let payload = try decode(DeviceAuthorizationResponse.self, from: response.data)
        guard let verificationURI = URL(string: payload.verificationURI),
              !payload.deviceCode.isEmpty,
              !payload.userCode.isEmpty else {
            throw TwitchAPIError.invalidResponse
        }

        return TwitchDeviceAuthorization(
            deviceCode: payload.deviceCode,
            userCode: payload.userCode,
            verificationURI: verificationURI,
            expiresIn: TimeInterval(payload.expiresIn),
            pollingInterval: max(1, TimeInterval(payload.interval))
        )
    }

    public func pollDeviceAuthorization(
        clientID: String,
        deviceCode: String
    ) async throws -> TwitchTokens {
        let clientID = try normalizedClientID(clientID)
        var request = URLRequest(url: oauthBaseURL.appendingPathComponent("token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formData([
            "client_id": clientID,
            "scopes": TwitchChatClient.chatScope,
            "device_code": deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
        ])

        let response = try await perform(request)
        if !(200...299).contains(response.status) {
            throw tokenError(for: response)
        }
        let payload = try decode(OAuthTokenResponse.self, from: response.data)
        return try makeTokens(from: payload, fallbackRefreshToken: nil)
    }

    public func refreshAccessToken(
        clientID: String,
        refreshToken: String
    ) async throws -> TwitchTokens {
        let clientID = try normalizedClientID(clientID)
        guard !refreshToken.isEmpty else { throw TwitchAPIError.unauthorized }

        var request = URLRequest(url: oauthBaseURL.appendingPathComponent("token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formData([
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ])

        let response = try await perform(request)
        if !(200...299).contains(response.status) {
            throw response.status == 401 ? TwitchAPIError.unauthorized : tokenError(for: response)
        }
        let payload = try decode(OAuthTokenResponse.self, from: response.data)
        return try makeTokens(from: payload, fallbackRefreshToken: refreshToken)
    }

    public func validate(accessToken: String, clientID: String) async throws -> TwitchUser {
        let clientID = try normalizedClientID(clientID)
        var request = URLRequest(url: oauthBaseURL.appendingPathComponent("validate"))
        request.httpMethod = "GET"
        request.setValue("OAuth \(accessToken)", forHTTPHeaderField: "Authorization")

        let response = try await perform(request)
        if response.status == 401 { throw TwitchAPIError.unauthorized }
        try ensureSuccess(response)
        let payload = try decode(ValidateResponse.self, from: response.data)
        guard payload.clientID == clientID,
              !payload.userID.isEmpty,
              !payload.login.isEmpty else {
            throw TwitchAPIError.invalidResponse
        }
        return TwitchUser(id: payload.userID, login: payload.login, displayName: payload.login)
    }

    public func resolveChannel(
        login: String,
        accessToken: String,
        clientID: String
    ) async throws -> TwitchUser {
        let login = login.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@#"))
            .lowercased()
        guard !login.isEmpty else { throw TwitchAPIError.invalidChannel }
        let clientID = try normalizedClientID(clientID)

        var components = URLComponents(
            url: apiBaseURL.appendingPathComponent("users"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "login", value: login)]
        guard let url = components?.url else { throw TwitchAPIError.invalidResponse }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        addHelixHeaders(to: &request, clientID: clientID, accessToken: accessToken)

        let response = try await perform(request)
        if response.status == 401 { throw TwitchAPIError.unauthorized }
        try ensureSuccess(response)
        let payload = try decode(UserListResponse.self, from: response.data)
        guard let user = payload.data.first else { throw TwitchAPIError.invalidChannel }
        return TwitchUser(id: user.id, login: user.login, displayName: user.displayName)
    }

    public func sendChatMessage(
        broadcasterID: String,
        senderID: String,
        message: String,
        accessToken: String,
        clientID: String
    ) async throws {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { throw TwitchAPIError.emptyMessage }
        guard message.count <= 500 else { throw TwitchAPIError.messageTooLong }
        let clientID = try normalizedClientID(clientID)
        guard !broadcasterID.isEmpty, !senderID.isEmpty else { throw TwitchAPIError.notConnected }

        var request = URLRequest(url: apiBaseURL.appendingPathComponent("chat/messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        addHelixHeaders(to: &request, clientID: clientID, accessToken: accessToken)
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "broadcaster_id": broadcasterID,
            "sender_id": senderID,
            "message": message
        ])

        let response = try await perform(request)
        if response.status == 401 { throw TwitchAPIError.unauthorized }
        try ensureSuccess(response)
        let payload = try decode(SendMessageResponse.self, from: response.data)
        guard let result = payload.data.first else { throw TwitchAPIError.emptyResponse }
        guard result.isSent else {
            let reason = [result.dropReason?.code, result.dropReason?.message]
                .compactMap { $0 }
                .joined(separator: ": ")
            throw TwitchAPIError.messageDropped(
                reason.isEmpty ? "Twitch rejected the message" : reason
            )
        }
    }

    private struct HTTPResponse: Sendable {
        let status: Int
        let data: Data
    }

    private struct DeviceAuthorizationResponse: Decodable {
        let deviceCode: String
        let expiresIn: Int
        let interval: Int
        let userCode: String
        let verificationURI: String

        enum CodingKeys: String, CodingKey {
            case deviceCode = "device_code"
            case expiresIn = "expires_in"
            case interval
            case userCode = "user_code"
            case verificationURI = "verification_uri"
        }
    }

    private struct OAuthTokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }

    private struct ValidateResponse: Decodable {
        let clientID: String
        let login: String
        let userID: String

        enum CodingKeys: String, CodingKey {
            case clientID = "client_id"
            case login
            case userID = "user_id"
        }
    }

    private struct UserListResponse: Decodable {
        let data: [UserResponse]
    }

    private struct UserResponse: Decodable {
        let id: String
        let login: String
        let displayName: String

        enum CodingKeys: String, CodingKey {
            case id
            case login
            case displayName = "display_name"
        }
    }

    private struct SendMessageResponse: Decodable {
        let data: [SendMessageResult]
    }

    private struct SendMessageResult: Decodable {
        let isSent: Bool
        let dropReason: DropReason?

        enum CodingKeys: String, CodingKey {
            case isSent = "is_sent"
            case dropReason = "drop_reason"
        }
    }

    private struct DropReason: Decodable {
        let code: String?
        let message: String?
    }

    private struct ErrorResponse: Decodable {
        let message: String?
    }

    private func normalizedClientID(_ value: String) throws -> String {
        let clientID = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { throw TwitchAPIError.invalidClientID }
        return clientID
    }

    private func makeTokens(
        from payload: OAuthTokenResponse,
        fallbackRefreshToken: String?
    ) throws -> TwitchTokens {
        guard !payload.accessToken.isEmpty,
              let refreshToken = payload.refreshToken ?? fallbackRefreshToken,
              !refreshToken.isEmpty else {
            throw TwitchAPIError.invalidResponse
        }
        return TwitchTokens(
            accessToken: payload.accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(payload.expiresIn))
        )
    }

    private func formData(_ values: [String: String]) -> Data {
        let body = values
            .sorted { $0.key < $1.key }
            .map { "\(formEncode($0.key))=\(formEncode($0.value))" }
            .joined(separator: "&")
        return Data(body.utf8)
    }

    private func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func addHelixHeaders(
        to request: inout URLRequest,
        clientID: String,
        accessToken: String
    ) {
        request.setValue(clientID, forHTTPHeaderField: "Client-Id")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    }

    private func perform(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                throw TwitchAPIError.invalidResponse
            }
            return HTTPResponse(status: response.statusCode, data: data)
        } catch let error as TwitchAPIError {
            throw error
        } catch {
            throw TwitchAPIError.http(status: -1, message: error.localizedDescription)
        }
    }

    private func ensureSuccess(_ response: HTTPResponse) throws {
        guard (200...299).contains(response.status) else {
            if response.status == 401 { throw TwitchAPIError.unauthorized }
            throw httpError(for: response)
        }
    }

    private func httpError(for response: HTTPResponse) -> TwitchAPIError {
        let message = (try? JSONDecoder().decode(ErrorResponse.self, from: response.data).message) ?? ""
        return .http(status: response.status, message: message)
    }

    private func tokenError(for response: HTTPResponse) -> TwitchAPIError {
        let message = ((try? JSONDecoder().decode(ErrorResponse.self, from: response.data).message) ?? "")
            .lowercased()
        if message.contains("authorization_pending") { return .authorizationPending }
        if message.contains("slow_down") { return .slowDown }
        if message.contains("expired_token") { return .deviceCodeExpired }
        if message.contains("invalid device code") { return .deviceCodeExpired }
        if message.contains("access_denied") { return .authorizationDenied }
        if message.contains("invalid refresh token") { return .unauthorized }
        if response.status == 401 { return .unauthorized }
        return httpError(for: response)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard !data.isEmpty else { throw TwitchAPIError.emptyResponse }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw TwitchAPIError.invalidResponse
        }
    }
}
