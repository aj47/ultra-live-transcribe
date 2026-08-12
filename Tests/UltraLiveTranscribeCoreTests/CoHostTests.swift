import XCTest
@testable import UltraLiveTranscribeCore

final class CoHostTests: XCTestCase {
    func testCoHostStyleClampsSizeAndReadsLegacySavedStyle() throws {
        let oversized = CoHostStyle(width: 1, height: 1_000)
        XCTAssertEqual(oversized.width, CoHostStyle.widthRange.lowerBound)
        XCTAssertEqual(oversized.height, CoHostStyle.heightRange.upperBound)

        let largeFont = CoHostStyle(fontSize: 64)
        XCTAssertEqual(largeFont.fontSize, 64)
        XCTAssertEqual(
            CoHostStyle(fontSize: 200).fontSize,
            CoHostStyle.fontSizeRange.upperBound
        )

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
