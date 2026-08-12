import XCTest
@testable import UltraLiveTranscribeCore

final class TwitchQuestionPublisherTests: XCTestCase {
    func testNewestQueuedQuestionReplacesOlderQuestionDuringCooldown() async throws {
        let recorder = MessageRecorder()
        let publisher = TwitchQuestionPublisher(cooldownSeconds: 0.05)

        await publisher.setSender { message in
            await recorder.append(message)
        }
        await publisher.setEnabled(true)
        await publisher.enqueue(question: "  First question  ", questionID: "first")
        try await waitUntil { await recorder.count == 1 }

        await publisher.enqueue(question: "Second question", questionID: "second")
        await publisher.enqueue(question: "Third question", questionID: "third")
        try await waitUntil { await recorder.count == 2 }

        let messages = await recorder.messages
        XCTAssertEqual(messages, ["First question", "Third question"])
    }

    func testDuplicateQuestionIDIsNotSentTwice() async throws {
        let recorder = MessageRecorder()
        let publisher = TwitchQuestionPublisher(cooldownSeconds: 0.01)

        await publisher.setSender { message in
            await recorder.append(message)
        }
        await publisher.setEnabled(true)
        await publisher.enqueue(question: "Ask this once", questionID: "same")
        await publisher.enqueue(question: "Ask this once again", questionID: "same")

        try await waitUntil { await recorder.count == 1 }
        try await Task.sleep(for: .milliseconds(30))
        let messages = await recorder.messages
        XCTAssertEqual(messages, ["Ask this once"])
    }

    func testCooldownCanBeUpdatedToMatchTheCoHostInterval() async throws {
        let recorder = MessageRecorder()
        let publisher = TwitchQuestionPublisher(cooldownSeconds: 0.02)

        await publisher.setSender { message in
            await recorder.append(message)
        }
        await publisher.setEnabled(true)
        await publisher.enqueue(question: "First question", questionID: "first")
        try await waitUntil { await recorder.count == 1 }

        await publisher.setCooldown(seconds: 0.15)
        await publisher.enqueue(question: "Second question", questionID: "second")
        try await Task.sleep(for: .milliseconds(40))
        let countDuringCooldown = await recorder.count
        XCTAssertEqual(countDuringCooldown, 1)
        try await waitUntil { await recorder.count == 2 }
    }

    func testQuestionsAreCollapsedAndCappedAtTwitchLimit() async throws {
        let recorder = MessageRecorder()
        let publisher = TwitchQuestionPublisher(cooldownSeconds: 0)

        await publisher.setSender { message in
            await recorder.append(message)
        }
        await publisher.setEnabled(true)
        await publisher.enqueue(
            question: "  \(String(repeating: "x", count: 250))\n\t\(String(repeating: "y", count: 250))  ",
            questionID: "long"
        )

        try await waitUntil { await recorder.count == 1 }
        let messages = await recorder.messages
        let message = try XCTUnwrap(messages.first)
        XCTAssertEqual(message.count, 500)
        XCTAssertFalse(message.contains("\n"))
        XCTAssertFalse(message.contains("\t"))
    }

    private func waitUntil(
        timeout: Duration = .seconds(1),
        condition: @escaping @Sendable () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for condition")
    }
}

private actor MessageRecorder {
    private(set) var messages: [String] = []

    var count: Int { messages.count }

    func append(_ message: String) {
        messages.append(message)
    }
}
