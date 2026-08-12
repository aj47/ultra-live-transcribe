import Foundation
import Security

/// Stores Twitch OAuth credentials in the user's macOS Keychain.
public struct TwitchTokenStore: Sendable {
    public static let defaultService = "com.techfren.ultralivetranscribe.twitch"

    private let service: String

    public init(service: String = TwitchTokenStore.defaultService) {
        self.service = service
    }

    public func load(clientID: String) -> TwitchTokens? {
        let account = normalizedAccount(clientID)
        guard !account.isEmpty else { return nil }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let tokens = try? JSONDecoder().decode(TwitchTokens.self, from: data) else {
            return nil
        }
        return tokens
    }

    public func save(_ tokens: TwitchTokens, clientID: String) throws {
        let account = normalizedAccount(clientID)
        guard !account.isEmpty else { return }
        let data = try JSONEncoder().encode(tokens)

        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemAdd(
            identity.merging(attributes, uniquingKeysWith: { _, new in new }) as CFDictionary,
            nil
        )
        guard status == errSecDuplicateItem else {
            guard status == errSecSuccess else { throw KeychainError(status: status) }
            return
        }

        let updateStatus = SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
        guard updateStatus == errSecSuccess else { throw KeychainError(status: updateStatus) }
    }

    public func delete(clientID: String) {
        let account = normalizedAccount(clientID)
        guard !account.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    private func normalizedAccount(_ clientID: String) -> String {
        clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public struct KeychainError: Error, LocalizedError, Sendable {
        public let status: OSStatus

        public var errorDescription: String? {
            "The Twitch credentials could not be saved in Keychain (status \(status))."
        }
    }
}
