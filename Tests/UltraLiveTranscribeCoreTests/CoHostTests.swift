import XCTest
@testable import UltraLiveTranscribeCore

final class CoHostTests: XCTestCase {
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
