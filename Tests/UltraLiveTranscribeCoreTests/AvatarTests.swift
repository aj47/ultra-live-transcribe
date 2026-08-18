import Foundation
import XCTest
@testable import UltraLiveTranscribeCore

final class AvatarTests: XCTestCase {
    func testAvatarStyleClampsEveryNumericControl() {
        var style = AvatarStyle(
            enabled: true,
            placement: .chat,
            homeX: 9,
            homeY: -4,
            scale: 12,
            frameRate: 900
        )
        XCTAssertEqual(style.homeX, 1)
        XCTAssertEqual(style.homeY, 0)
        XCTAssertEqual(style.scale, 2)
        XCTAssertEqual(style.frameRate, 30)

        style.scale = .nan
        style.homeX = .infinity
        let clamped = style.clamped
        XCTAssertEqual(clamped.scale, 1)
        XCTAssertEqual(clamped.homeX, 1)
        XCTAssertTrue(clamped.enabled)
        XCTAssertEqual(clamped.placement, .chat)

        let zone = AvatarZone(x: 2, y: -1, width: 0, height: 4)
        XCTAssertEqual(zone.x, 1)
        XCTAssertEqual(zone.y, 0)
        XCTAssertEqual(zone.width, 0.03)
        XCTAssertEqual(zone.height, 1)
    }

    func testAvatarIsOffUntilTheUserTurnsItOn() {
        let style = AvatarStyle()
        XCTAssertFalse(style.enabled)
        XCTAssertNil(style.sheet)
        XCTAssertEqual(style.placement, .auto)
    }

    func testDefaultPosesStayInsideTheSheetForBothReferenceLayouts() {
        for (columns, rows) in [(6, 5), (5, 4), (3, 3), (1, 1)] {
            let sheet = AvatarSheet(columns: columns, rows: rows)
            let cellCount = columns * rows
            for (name, frames) in sheet.poses {
                XCTAssertTrue(AvatarSheet.poseNames.contains(name), "unexpected pose \(name)")
                XCTAssertFalse(frames.isEmpty, "\(name) has no frames")
                for frame in frames {
                    XCTAssertTrue(
                        (0..<cellCount).contains(frame),
                        "\(name) frame \(frame) is outside a \(columns)x\(rows) sheet"
                    )
                }
            }
            XCTAssertNotNil(sheet.poses["idle"])
            XCTAssertNotNil(sheet.poses["walk"])
            XCTAssertNotNil(sheet.poses["point"])
        }

        // Row three is the walk cycle on both reference sheets.
        XCTAssertEqual(AvatarSheet(columns: 6, rows: 5).poses["walk"], [12, 13, 14, 15, 16, 17])
        XCTAssertEqual(AvatarSheet(columns: 5, rows: 4).poses["walk"], [10, 11, 12, 13, 14])
    }

    func testSheetDescriptionRejectsUnknownPosesAndOutOfRangeFrames() {
        let sheet = AvatarSheet(
            columns: 4,
            rows: 2,
            poses: [
                "idle": [1],
                "walk": [2, 99, -3],
                "somethingElse": [0],
            ]
        )
        XCTAssertEqual(sheet.poses["idle"], [1])
        XCTAssertEqual(sheet.poses["walk"], [2])
        XCTAssertNil(sheet.poses["somethingElse"])

        let empty = AvatarSheet(columns: 2, rows: 2, poses: ["walk": [42]])
        XCTAssertEqual(empty.poses["idle"], [0])
        XCTAssertEqual(empty.poses["walk"], [0])
    }

    func testSheetGridIsClampedToASaneRange() {
        let sheet = AvatarSheet(columns: 0, rows: 900, revision: -5)
        XCTAssertEqual(sheet.columns, 1)
        XCTAssertEqual(sheet.rows, 12)
        XCTAssertEqual(sheet.revision, 1)
    }

    func testSheetLoaderOnlyAcceptsImages() throws {
        XCTAssertEqual(AvatarSheetLoader.contentType(forExtension: "PNG"), "image/png")
        XCTAssertEqual(AvatarSheetLoader.contentType(forExtension: "webp"), "image/webp")
        XCTAssertEqual(AvatarSheetLoader.contentType(forExtension: "jpeg"), "image/jpeg")
        XCTAssertNil(AvatarSheetLoader.contentType(forExtension: "pdf"))
        XCTAssertNil(AvatarSheetLoader.contentType(forExtension: ""))

        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("avatar-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let secret = directory.appendingPathComponent("secrets.txt")
        try Data("not an image".utf8).write(to: secret)
        XCTAssertThrowsError(try AvatarSheetLoader.load(path: secret.path)) { error in
            XCTAssertEqual(error as? AvatarSheetLoader.LoadError, .unsupportedType("txt"))
        }

        let sheet = directory.appendingPathComponent("cohost.png")
        try Self.onePixelPNG.write(to: sheet)
        let loaded = try AvatarSheetLoader.load(path: sheet.path)
        XCTAssertEqual(loaded.contentType, "image/png")
        XCTAssertEqual(loaded.data, Self.onePixelPNG)
    }

    func testSidecarDescribesTheGridAndPoses() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("avatar-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sheetURL = directory.appendingPathComponent("cohost.png")
        try Self.onePixelPNG.write(to: sheetURL)

        let withoutSidecar = AvatarSheetLoader.describe(path: sheetURL.path)
        XCTAssertEqual(withoutSidecar.columns, 6)
        XCTAssertEqual(withoutSidecar.rows, 5)

        try Data(#"{"columns":4,"rows":3,"poses":{"idle":[0],"walk":[4,5,6,7]}}"#.utf8)
            .write(to: directory.appendingPathComponent("cohost.json"))
        let described = AvatarSheetLoader.describe(path: sheetURL.path, revision: 3)
        XCTAssertEqual(described.columns, 4)
        XCTAssertEqual(described.rows, 3)
        XCTAssertEqual(described.poses["walk"], [4, 5, 6, 7])
        XCTAssertEqual(described.revision, 3)

        // An explicit grid from the app wins over the sidecar.
        let overridden = AvatarSheetLoader.describe(path: sheetURL.path, columns: 6, rows: 5)
        XCTAssertEqual(overridden.columns, 6)
        XCTAssertEqual(overridden.rows, 5)
    }

    func testShippedSheetAndSidecarAgreeWithEachOther() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // UltraLiveTranscribeCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
            .appendingPathComponent("Resources/Avatar")
        let sheetURL = resources.appendingPathComponent("cohost.png")
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: sheetURL.path),
            "Run from a checkout that still has Resources/Avatar."
        )

        let loaded = try AvatarSheetLoader.load(path: sheetURL.path)
        XCTAssertEqual(loaded.contentType, "image/png")
        XCTAssertLessThanOrEqual(loaded.data.count, AvatarSheetLoader.maximumBytes)

        let sheet = AvatarSheetLoader.describe(path: sheetURL.path)
        XCTAssertEqual(sheet.columns, 6)
        XCTAssertEqual(sheet.rows, 5)
        // The artwork walks to the left; saying otherwise moonwalks the avatar.
        XCTAssertEqual(sheet.facing, .left)
        XCTAssertEqual(sheet.poses["walk"], [12, 13, 14, 15, 16, 17])
        for name in ["idle", "walk", "talk", "point", "approve", "wave", "cheer", "shock"] {
            let frames = try XCTUnwrap(sheet.poses[name], "shipped sheet lost \(name)")
            for frame in frames {
                XCTAssertTrue((0..<30).contains(frame), "\(name) frame \(frame) is off the sheet")
            }
        }
    }

    func testAvatarFrameIsItsOwnSSEEvent() throws {
        let style = AvatarStyle(enabled: true, placement: .host, scale: 1.25)
        let frame = try XCTUnwrap(
            String(data: OverlayEventEncoding.avatarFrame(style), encoding: .utf8)
        )
        XCTAssertTrue(frame.hasPrefix("event: avatar\ndata: "))
        XCTAssertTrue(frame.hasSuffix("\n\n"))

        let json = Data(frame.dropFirst("event: avatar\ndata: ".count).utf8)
        let decoded = try JSONDecoder().decode(AvatarStyle.self, from: json)
        XCTAssertEqual(decoded, style)

        // The page is told what to draw, never where the file lives.
        XCTAssertFalse(frame.contains("Path"))
        XCTAssertFalse(frame.contains("/Users/"))
    }

    func testSheetFacingSurvivesTheRoundTripAndDefaultsToRight() throws {
        XCTAssertEqual(AvatarSheet().facing, .right)
        XCTAssertEqual(AvatarSheet(facing: .left).facing, .left)

        let style = AvatarStyle(sheet: AvatarSheet(columns: 6, rows: 5, facing: .left))
        let decoded = try JSONDecoder().decode(
            AvatarStyle.self,
            from: JSONEncoder().encode(style)
        )
        XCTAssertEqual(decoded.sheet?.facing, .left)

        let frame = try XCTUnwrap(
            String(data: OverlayEventEncoding.avatarFrame(style), encoding: .utf8)
        )
        XCTAssertTrue(frame.contains("\"facing\":\"left\""))
    }

    func testSidecarCanDeclareLeftFacingArtwork() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("avatar-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sheetURL = directory.appendingPathComponent("cohost.png")
        try Self.onePixelPNG.write(to: sheetURL)
        XCTAssertEqual(AvatarSheetLoader.describe(path: sheetURL.path).facing, .right)

        try Data(#"{"columns":6,"rows":5,"facing":"left"}"#.utf8)
            .write(to: directory.appendingPathComponent("cohost.json"))
        XCTAssertEqual(AvatarSheetLoader.describe(path: sheetURL.path).facing, .left)
        // An explicit choice in the app still wins over the sidecar.
        XCTAssertEqual(
            AvatarSheetLoader.describe(path: sheetURL.path, facing: .right).facing,
            .right
        )
    }

    func testOverlayPageCarriesTheAvatarWithoutCSSAnimation() {
        let html = OverlayPage.html

        XCTAssertTrue(html.contains("id=\"avatar\""))
        XCTAssertTrue(html.contains("id=\"avatar-sprite\""))
        XCTAssertTrue(html.contains("id=\"avatar-vector\""))
        XCTAssertTrue(html.contains("id=\"avatar-bubble\""))
        XCTAssertTrue(html.contains("id=\"avatar-marker\""))
        XCTAssertTrue(html.contains("id=\"avatar-zone-chat\""))
        XCTAssertTrue(html.contains("id=\"avatar-zone-host\""))
        XCTAssertTrue(html.contains("/avatar/sheet?v="))
        XCTAssertTrue(html.contains("const pickSpot"))
        XCTAssertTrue(html.contains("occupiedRects"))
        XCTAssertTrue(html.contains("beginDelivery"))
        XCTAssertTrue(html.contains("avatarBubbleText.textContent"))
        XCTAssertTrue(html.contains("source.addEventListener(\"avatar\""))
        XCTAssertTrue(html.contains("cancelAnimationFrame"))

        // The jointed stand-in: every joint the rig writes to must exist.
        for joint in [
            "av-root", "av-hips", "av-torso", "av-head",
            "av-leg-far", "av-shin-far", "av-foot-far",
            "av-leg-near", "av-shin-near", "av-foot-near",
            "av-arm-far", "av-fore-far", "av-arm-near", "av-fore-near",
            "av-eye-far", "av-eye-near", "av-brow-far", "av-brow-near",
            "av-mouth", "av-mouth-shape", "av-finger", "av-shadow",
        ] {
            XCTAssertTrue(html.contains("id=\"\(joint)\""), "rig is missing \(joint)")
        }
        XCTAssertTrue(html.contains("const poseFor"))
        XCTAssertTrue(html.contains("case \"walk\""))
        // Artwork already facing the direction of travel must not be mirrored.
        XCTAssertTrue(html.contains("avatarStyle.sheet.facing !== \"left\""))
        XCTAssertTrue(html.contains("SPRITE_CELLS_PER_SECOND"))

        // Motion is driven by one throttled frame loop, never by CSS.
        XCTAssertFalse(html.contains("innerHTML"))
        XCTAssertFalse(html.contains("@keyframes"))
        XCTAssertFalse(html.contains("animation:"))
        XCTAssertFalse(html.contains("transition:"))
    }

    func testSpriteSheetIsServedOnlyWhenConfigured() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("avatar-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sheetURL = directory.appendingPathComponent("cohost.png")
        try Self.onePixelPNG.write(to: sheetURL)

        let port = UInt16.random(in: 26_000...29_999)
        let server = OverlayServer(port: port, keepaliveInterval: 60)
        let sheetEndpoint = URL(string: "http://127.0.0.1:\(port)/avatar/sheet")!

        do {
            try await server.start(initial: TranscriptEvent())

            let (_, missingResponse) = try await URLSession.shared.data(from: sheetEndpoint)
            XCTAssertEqual((missingResponse as? HTTPURLResponse)?.statusCode, 404)

            server.setAvatarSheetPath(sheetURL.path)
            let (data, response) = try await URLSession.shared.data(from: sheetEndpoint)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(http.statusCode, 200)
            XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "image/png")
            XCTAssertEqual(http.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            XCTAssertEqual(data, Self.onePixelPNG)

            // A path that is not an image is refused even once it is configured.
            let text = directory.appendingPathComponent("notes.txt")
            try Data("private".utf8).write(to: text)
            server.setAvatarSheetPath(text.path)
            let (_, refusedResponse) = try await URLSession.shared.data(from: sheetEndpoint)
            XCTAssertEqual((refusedResponse as? HTTPURLResponse)?.statusCode, 404)

            let overlayURL = URL(string: "http://127.0.0.1:\(port)/overlay")!
            let (_, overlayResponse) = try await URLSession.shared.data(from: overlayURL)
            let policy = try XCTUnwrap(
                (overlayResponse as? HTTPURLResponse)?
                    .value(forHTTPHeaderField: "Content-Security-Policy")
            )
            XCTAssertTrue(policy.contains("img-src 'self'"))
            XCTAssertTrue(policy.contains("default-src 'none'"))
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    func testEditorUpdatesTheAvatarSpotAndZones() async throws {
        let port = UInt16.random(in: 22_000...25_999)
        let server = OverlayServer(port: port, keepaliveInterval: 60)
        let updates = AvatarStyleRecorder()
        server.setEditorUpdateHandler { update in
            if let style = update.avatarStyle { updates.append(style) }
        }

        do {
            try await server.start(initial: TranscriptEvent())

            let move = URL(
                string: "http://127.0.0.1:\(port)/editor/update?target=avatar&x=0.31&y=0.62&scale=1.4&enabled=true&placement=host"
            )!
            let (_, moveResponse) = try await URLSession.shared.data(from: move)
            XCTAssertEqual((moveResponse as? HTTPURLResponse)?.statusCode, 204)

            let zone = URL(
                string: "http://127.0.0.1:\(port)/editor/update?target=avatar&zone=chat&x=0.05&y=0.1&w=0.22&h=0.4"
            )!
            let (_, zoneResponse) = try await URLSession.shared.data(from: zone)
            XCTAssertEqual((zoneResponse as? HTTPURLResponse)?.statusCode, 204)

            let unknownZone = URL(
                string: "http://127.0.0.1:\(port)/editor/update?target=avatar&zone=elsewhere&x=0.5"
            )!
            let (_, unknownResponse) = try await URLSession.shared.data(from: unknownZone)
            XCTAssertEqual((unknownResponse as? HTTPURLResponse)?.statusCode, 400)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }

        let collected = updates.all
        XCTAssertEqual(collected.count, 2)
        let moved = try XCTUnwrap(collected.first)
        XCTAssertEqual(moved.homeX, 0.31, accuracy: 0.0001)
        XCTAssertEqual(moved.homeY, 0.62, accuracy: 0.0001)
        XCTAssertEqual(moved.scale, 1.4, accuracy: 0.0001)
        XCTAssertTrue(moved.enabled)
        XCTAssertEqual(moved.placement, .host)

        let zoned = try XCTUnwrap(collected.last)
        XCTAssertEqual(zoned.chatZone.x, 0.05, accuracy: 0.0001)
        XCTAssertEqual(zoned.chatZone.width, 0.22, accuracy: 0.0001)
        XCTAssertEqual(zoned.chatZone.height, 0.4, accuracy: 0.0001)
        // Unrelated settings survive a zone edit.
        XCTAssertEqual(zoned.placement, .host)
        XCTAssertTrue(zoned.enabled)
    }

    /// Smallest valid PNG: a single transparent pixel.
    private static let onePixelPNG = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    )!
}

/// Minimal thread-safe recorder so the editor callback can collect styles from
/// the server's queue while the test reads them afterwards.
private final class AvatarStyleRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var styles: [AvatarStyle] = []

    func append(_ style: AvatarStyle) {
        lock.lock()
        styles.append(style)
        lock.unlock()
    }

    var all: [AvatarStyle] {
        lock.lock()
        defer { lock.unlock() }
        return styles
    }
}
