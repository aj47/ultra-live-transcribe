import XCTest
@testable import UltraLiveTranscribeCore

final class DeviceSelectionPolicyTests: XCTestCase {
    private final class FakeStore: DeviceSelectionPersisting {
        var selection = PersistedDeviceSelection(uid: nil, exists: false)

        func load() -> PersistedDeviceSelection { selection }

        func save(uid: String) {
            selection = PersistedDeviceSelection(uid: uid, exists: true)
        }
    }

    func testDeviceUIDPersistenceThroughFakeStore() {
        let store = FakeStore()
        XCTAssertEqual(store.load(), PersistedDeviceSelection(uid: nil, exists: false))

        store.save(uid: "blackhole-2ch")

        XCTAssertEqual(
            store.load(),
            PersistedDeviceSelection(uid: "blackhole-2ch", exists: true)
        )
    }

    func testPersistedUIDIsRestoredWhenPresent() {
        XCTAssertEqual(
            DeviceSelectionPolicy.decide(
                persistedUID: "shure",
                hasPersistedSelection: true,
                availableUIDs: ["builtin", "shure"],
                defaultUID: "builtin"
            ),
            .select("shure")
        )
    }

    func testMissingPersistedUIDNeverFallsBackSilently() {
        XCTAssertEqual(
            DeviceSelectionPolicy.decide(
                persistedUID: "blackhole",
                hasPersistedSelection: true,
                availableUIDs: ["builtin"],
                defaultUID: "builtin"
            ),
            .missingPersistedDevice("blackhole")
        )
    }

    func testFirstLaunchUsesCurrentDefaultThenFirstAvailable() {
        XCTAssertEqual(
            DeviceSelectionPolicy.decide(
                persistedUID: nil,
                hasPersistedSelection: false,
                availableUIDs: ["builtin", "shure"],
                defaultUID: "shure"
            ),
            .select("shure")
        )
        XCTAssertEqual(
            DeviceSelectionPolicy.decide(
                persistedUID: nil,
                hasPersistedSelection: false,
                availableUIDs: ["builtin"],
                defaultUID: nil
            ),
            .select("builtin")
        )
    }
}
