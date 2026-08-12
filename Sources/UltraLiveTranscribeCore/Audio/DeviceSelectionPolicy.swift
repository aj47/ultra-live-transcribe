import Foundation

public struct PersistedDeviceSelection: Equatable, Sendable {
    public let uid: String?
    public let exists: Bool

    public init(uid: String?, exists: Bool) {
        self.uid = uid
        self.exists = exists
    }
}

public protocol DeviceSelectionPersisting: AnyObject {
    func load() -> PersistedDeviceSelection
    func save(uid: String)
}

public final class UserDefaultsDeviceSelectionStore: DeviceSelectionPersisting {
    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = "selectedInputDeviceUID"
    ) {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> PersistedDeviceSelection {
        PersistedDeviceSelection(
            uid: defaults.string(forKey: key),
            exists: defaults.object(forKey: key) != nil
        )
    }

    public func save(uid: String) {
        guard !uid.isEmpty else { return }
        defaults.set(uid, forKey: key)
    }
}

public enum DeviceSelectionDecision: Equatable, Sendable {
    case select(String)
    case missingPersistedDevice(String)
    case noDevices
}

/// Pure selection policy used by the UI and tests. A saved UID is authoritative:
/// if it disappears, the app reports it instead of silently changing microphones.
public enum DeviceSelectionPolicy {
    public static func decide(
        persistedUID: String?,
        hasPersistedSelection: Bool,
        availableUIDs: [String],
        defaultUID: String?
    ) -> DeviceSelectionDecision {
        if hasPersistedSelection, let persistedUID, !persistedUID.isEmpty {
            return availableUIDs.contains(persistedUID)
                ? .select(persistedUID)
                : .missingPersistedDevice(persistedUID)
        }

        if let defaultUID, availableUIDs.contains(defaultUID) {
            return .select(defaultUID)
        }
        if let first = availableUIDs.first {
            return .select(first)
        }
        return .noDevices
    }
}
