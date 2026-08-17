import CoreGraphics
import XCTest
@testable import UltraLiveTranscribeCore

final class CoHostTests: XCTestCase {
    func testCoHostStyleClampsSizeAndReadsLegacySavedStyle() throws {
        let oversized = CoHostStyle(width: 1, height: 1_000)
        XCTAssertEqual(oversized.width, CoHostStyle.widthRange.lowerBound)
        XCTAssertEqual(oversized.height, CoHostStyle.heightRange.upperBound)
        XCTAssertEqual(CoHostStyle.widthRange.upperBound, 1280)
        XCTAssertEqual(CoHostStyle.heightRange.upperBound, 720)

        let largeFont = CoHostStyle(fontSize: 64)
        XCTAssertEqual(largeFont.fontSize, 64)
        XCTAssertEqual(
            CoHostStyle(fontSize: 200).fontSize,
            CoHostStyle.fontSizeRange.upperBound
        )
        XCTAssertEqual(CoHostStyle.fontSizeRange.upperBound, 120)

        let legacyData = Data(
            #"{"positionX":0.4,"positionY":0.6,"visible":false}"#.utf8
        )
        let legacy = try JSONDecoder().decode(CoHostStyle.self, from: legacyData)
        XCTAssertEqual(legacy.positionX, 0.4, accuracy: 0.0001)
        XCTAssertEqual(legacy.positionY, 0.6, accuracy: 0.0001)
        XCTAssertEqual(legacy.width, 300)
        XCTAssertEqual(legacy.height, 96)
        XCTAssertEqual(legacy.fontSize, 12.5)
        XCTAssertFalse(legacy.visible)
    }

    func testCoHostIntervalSupportsLongCadence() {
        XCTAssertEqual(CoHostConfig(intervalSeconds: 300).intervalSeconds, 300)
        XCTAssertEqual(
            CoHostConfig(intervalSeconds: 10_000).intervalSeconds,
            CoHostConfig.intervalRange.upperBound
        )
    }

    func testCoHostKeepsCheapseekAndRestoresPinnedCacheExperiment() throws {
        let legacyData = Data(
            #"{"baseURL":"http://localhost:20128/v1","apiKey":"","model":"cheapseek","intervalSeconds":30,"enabled":true}"#.utf8
        )
        let config = try JSONDecoder().decode(CoHostConfig.self, from: legacyData)

        XCTAssertEqual(config.model, CoHostConfig.defaultModel)
        XCTAssertEqual(config.model, CoHostConfig.legacyDefaultModel)
        XCTAssertTrue(config.enabled)

        let pinnedData = Data(
            #"{"model":"openrouter/~deepseek/deepseek-v4-flash-latest"}"#.utf8
        )
        let restored = try JSONDecoder().decode(CoHostConfig.self, from: pinnedData)
        XCTAssertEqual(restored.model, CoHostConfig.defaultModel)
    }

    func testCoHostVisionDefaultsOnAndSurvivesSavedPreferences() throws {
        XCTAssertTrue(CoHostConfig().visionEnabled)

        // Preferences saved before vision existed keep the new default.
        let legacyData = Data(#"{"model":"cheapseek","enabled":true}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(CoHostConfig.self, from: legacyData).visionEnabled)

        let disabled = CoHostConfig(visionEnabled: false)
        let roundTripped = try JSONDecoder().decode(
            CoHostConfig.self,
            from: try JSONEncoder().encode(disabled)
        )
        XCTAssertFalse(roundTripped.visionEnabled)
    }

    func testCoHostPromptCarriesContinuityAndScreenshotNotice() {
        let bare = CoHostAgent.buildPrompt(
            transcript: "we are wiring up vision",
            previous: nil,
            hasScreenshot: false
        )
        XCTAssertEqual(bare, "Transcript:\nwe are wiring up vision")

        let withContext = CoHostAgent.buildPrompt(
            transcript: "we are wiring up vision",
            previous: CoHostSnapshot(
                topic: "Live captions",
                summary: "Parakeet runs on device.",
                question: "How low can the latency go?"
            ),
            hasScreenshot: true
        )
        XCTAssertTrue(withContext.contains("Your previous topic: Live captions"))
        XCTAssertTrue(withContext.contains("Your previous question: How low can the latency go?"))
        XCTAssertTrue(withContext.contains("screenshot of the streamer's screen is attached"))
        XCTAssertTrue(withContext.hasSuffix("Transcript:\nwe are wiring up vision"))
    }

    func testScreenCapturerFitsLongestEdgeWithoutUpscaling() {
        let landscape = ScreenCapturer.scaledSize(width: 3_024, height: 1_964, maxDimension: 1_024)
        XCTAssertEqual(landscape.width, 1_024)
        XCTAssertEqual(landscape.height, 665)

        let portrait = ScreenCapturer.scaledSize(width: 1_080, height: 1_920, maxDimension: 1_024)
        XCTAssertEqual(portrait.height, 1_024)
        XCTAssertEqual(portrait.width, 576)

        // A display smaller than the budget is captured as-is.
        let small = ScreenCapturer.scaledSize(width: 800, height: 600, maxDimension: 1_024)
        XCTAssertEqual(small.width, 800)
        XCTAssertEqual(small.height, 600)
    }

    func testScreenCapturerEncodesJPEGAttachmentForPiRPC() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 32,
            height: 20,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 20))
        let image = try XCTUnwrap(context.makeImage())

        let attachment = try ScreenCapturer.encodeJPEG(image, quality: 0.6)
        XCTAssertEqual(attachment.mimeType, "image/jpeg")
        XCTAssertEqual(attachment.pixelWidth, 32)
        XCTAssertEqual(attachment.pixelHeight, 20)

        let decoded = try XCTUnwrap(Data(base64Encoded: attachment.base64Data))
        XCTAssertEqual(Array(decoded.prefix(2)), [0xFF, 0xD8], "expected a JPEG SOI marker")
    }

    func testScreenCapturerCapturesMainDisplay() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RUN_SCREEN_CAPTURE_INTEGRATION"] == "1",
            "Set RUN_SCREEN_CAPTURE_INTEGRATION=1 to capture the real display."
        )

        let attachment = try await ScreenCapturer().captureMainDisplay()
        XCTAssertEqual(attachment.mimeType, "image/jpeg")
        XCTAssertLessThanOrEqual(
            max(attachment.pixelWidth, attachment.pixelHeight),
            ScreenCapturer.defaultMaxDimension
        )
        XCTAssertFalse(attachment.base64Data.isEmpty)
    }

    /// Pi drops images client-side when its model catalog marks the model
    /// text-only, which silently reduces the co-host to transcript-only. Combos
    /// such as cheapseek must advertise `"input": ["text","image"]` so the router
    /// can route the request to a vision-capable member.
    func testPiAgentForwardsImageAttachmentToConfiguredModel() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RUN_PI_COHOST_INTEGRATION"] == "1",
            "Set RUN_PI_COHOST_INTEGRATION=1 to run the live Pi integration test."
        )

        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 64,
            height: 64,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let attachment = try ScreenCapturer.encodeJPEG(
            try XCTUnwrap(context.makeImage()),
            quality: 0.9
        )

        let pi = PiAgentProcess(model: CoHostConfig.defaultModel)
        defer { Task { await pi.stop() } }
        let answer = try await pi.complete(
            "What single color fills the attached image? Answer with one word.",
            images: [attachment]
        )
        XCTAssertTrue(
            answer.lowercased().contains("magenta") || answer.lowercased().contains("pink"),
            "expected the model to see the image, got: \(answer)"
        )
    }

    /// Pi discards a prompt that arrives while it is swapping sessions, so the
    /// vision path must not fire `new_session` and the prompt back to back.
    func testPiAgentAnswersPromptSentRightAfterConversationReset() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RUN_PI_COHOST_INTEGRATION"] == "1",
            "Set RUN_PI_COHOST_INTEGRATION=1 to run the live Pi integration test."
        )

        let pi = PiAgentProcess(model: CoHostConfig.defaultModel)
        defer { Task { await pi.stop() } }
        _ = try await pi.complete("Say ONE and nothing else.")
        await pi.resetConversation()
        let answer = try await pi.complete("Say TWO and nothing else.")
        XCTAssertTrue(
            answer.uppercased().contains("TWO"),
            "expected the post-reset prompt to be answered, got: \(answer)"
        )
    }

    func testPiAgentCoHostProducesSnapshotFromSampleTranscript() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RUN_PI_COHOST_INTEGRATION"] == "1",
            "Set RUN_PI_COHOST_INTEGRATION=1 to run the live Pi integration test."
        )

        let transcript = """
        We are testing an on-device live transcription app. Parakeet runs locally on
        the Neural Engine, and Pi is supposed to act as a co-host that turns the
        transcript into a concise topic, summary, and engaging question. The goal
        is a low-latency, private workflow without sending the transcript to a
        cloud service.
        """
        let agent = CoHostAgent(
            config: CoHostConfig(intervalSeconds: 60, enabled: true)
        )
        await agent.setTranscriptProvider { transcript }
        await agent.start { _ in }

        var snapshot: CoHostSnapshot?
        for _ in 0..<120 {
            snapshot = await agent.latestSnapshot
            if snapshot != nil { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        await agent.stop()

        let result = try XCTUnwrap(snapshot)
        XCTAssertFalse(result.topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(result.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(result.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
