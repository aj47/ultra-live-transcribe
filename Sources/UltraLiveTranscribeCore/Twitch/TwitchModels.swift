import Foundation

/// Settings for posting co-host questions to a Twitch channel.
///
/// The Twitch Client ID is public application metadata, not a secret. OAuth
/// access and refresh tokens are kept separately in the macOS Keychain.
public struct TwitchChatConfig: Codable, Equatable, Sendable {
    public static let questionCooldownSeconds: TimeInterval = 30

    public var clientID: String
    public var channelLogin: String
    public var postQuestions: Bool

    public init(
        clientID: String = "",
        channelLogin: String = "",
        postQuestions: Bool = false
    ) {
        self.clientID = clientID
        self.channelLogin = channelLogin
        self.postQuestions = postQuestions
    }
}

public struct TwitchDeviceAuthorization: Equatable, Sendable {
    public let deviceCode: String
    public let userCode: String
    public let verificationURI: URL
    public let expiresIn: TimeInterval
    public let pollingInterval: TimeInterval

    public init(
        deviceCode: String,
        userCode: String,
        verificationURI: URL,
        expiresIn: TimeInterval,
        pollingInterval: TimeInterval
    ) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.verificationURI = verificationURI
        self.expiresIn = expiresIn
        self.pollingInterval = pollingInterval
    }
}

public struct TwitchTokens: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date?

    public init(accessToken: String, refreshToken: String, expiresAt: Date? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

public struct TwitchUser: Equatable, Sendable {
    public let id: String
    public let login: String
    public let displayName: String

    public init(id: String, login: String, displayName: String) {
        self.id = id
        self.login = login
        self.displayName = displayName
    }
}

public enum TwitchConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case authorizing(userCode: String, verificationURI: URL)
    case connected(sender: String, channel: String)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var displayText: String {
        switch self {
        case .disconnected:
            return "Not connected"
        case .connecting:
            return "Connecting to Twitch…"
        case .authorizing:
            return "Waiting for Twitch authorization"
        case let .connected(sender, channel):
            return "Connected as \(sender) · posting to #\(channel)"
        case let .error(message):
            return message
        }
    }
}

public struct TwitchPublisherStatus: Equatable, Sendable {
    public let isSending: Bool
    public let hasPendingQuestion: Bool
    public let lastSentAt: Date?
    public let nextAllowedAt: Date?
    public let lastError: String?

    public init(
        isSending: Bool = false,
        hasPendingQuestion: Bool = false,
        lastSentAt: Date? = nil,
        nextAllowedAt: Date? = nil,
        lastError: String? = nil
    ) {
        self.isSending = isSending
        self.hasPendingQuestion = hasPendingQuestion
        self.lastSentAt = lastSentAt
        self.nextAllowedAt = nextAllowedAt
        self.lastError = lastError
    }
}
