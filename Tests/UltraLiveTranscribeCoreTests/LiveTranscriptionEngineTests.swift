import AVFoundation
import XCTest
@testable import UltraLiveTranscribeCore

final class LiveTranscriptionEngineTests: XCTestCase, @unchecked Sendable {
    actor FakeInput: AudioInput {
        nonisolated let source: AudioSourceDescriptor
        private var handler: AudioChunkHandler?
        private var errorHandler: AudioInputErrorHandler?

        init(name: String = "Fake input") {
            source = AudioSourceDescriptor(id: "fake:\(name)", name: name)
        }

        func start(
            onChunk: @escaping AudioChunkHandler,
            onError: @escaping AudioInputErrorHandler
        ) async throws {
            handler = onChunk
            errorHandler = onError
        }

        func stop() async {
            handler = nil
            errorHandler = nil
        }

        func emit(_ chunk: AudioChunk) {
            handler?(chunk)
        }

        func fail(_ error: Error) {
            errorHandler?(error)
        }
    }

    actor FailingInput: AudioInput {
        nonisolated let source: AudioSourceDescriptor
        let failure: LiveTranscriptionError

        init(name: String, failure: LiveTranscriptionError) {
            source = AudioSourceDescriptor(id: "failing:\(name)", name: name)
            self.failure = failure
        }

        func start(
            onChunk _: @escaping AudioChunkHandler,
            onError _: @escaping AudioInputErrorHandler
        ) async throws {
            throw failure
        }

        func stop() async {}
    }

    actor FakeRecognizer: StreamingRecognizer {
        var updates: [RecognitionUpdate]
        var finalText: String
        private(set) var prepareCount = 0
        private(set) var shutdownCount = 0
        private(set) var finishCount = 0
        private(set) var resetCount = 0

        init(updates: [RecognitionUpdate], finalText: String = "") {
            self.updates = updates
            self.finalText = finalText
        }

        func prepare(preset _: LatencyPreset) async throws { prepareCount += 1 }

        func consume(_: AudioChunk) async throws -> RecognitionUpdate {
            updates.isEmpty ? RecognitionUpdate() : updates.removeFirst()
        }

        func finish() async throws -> String {
            finishCount += 1
            return finalText
        }
        func reset() async { resetCount += 1 }
        func shutdown() async { shutdownCount += 1 }
    }

    actor GatedRecognizer: StreamingRecognizer {
        private var firstConsumeContinuation: CheckedContinuation<Void, Never>?
        private var shouldBlockFirstConsume = true
        private(set) var consumeCount = 0
        private(set) var resetCount = 0

        func prepare(preset _: LatencyPreset) async throws {}

        func consume(_ chunk: AudioChunk) async throws -> RecognitionUpdate {
            consumeCount += 1
            if shouldBlockFirstConsume {
                shouldBlockFirstConsume = false
                await withCheckedContinuation { continuation in
                    firstConsumeContinuation = continuation
                }
                return RecognitionUpdate(partial: "stale phrase")
            }
            return RecognitionUpdate(partial: "fresh \(chunk.sequenceNumber)")
        }

        func releaseFirstConsume() {
            firstConsumeContinuation?.resume()
            firstConsumeContinuation = nil
        }

        func finish() async throws -> String { "" }
        func reset() async { resetCount += 1 }
        func shutdown() async {}
    }

    actor CancellablePreparationRecognizer: StreamingRecognizer {
        private(set) var prepareCount = 0
        private(set) var shutdownCount = 0

        func prepare(preset _: LatencyPreset) async throws {
            prepareCount += 1
            try await Task.sleep(for: .seconds(60))
        }

        func consume(_: AudioChunk) async throws -> RecognitionUpdate {
            RecognitionUpdate()
        }

        func finish() async throws -> String { "" }
        func reset() async {}
        func shutdown() async { shutdownCount += 1 }
    }

    func testPartialCommitAndCleanStopWithoutHardware() async throws {
        let engine = LiveTranscriptionEngine()
        let input = FakeInput()
        let recognizer = FakeRecognizer(
            updates: [
                RecognitionUpdate(partial: "hello wor"),
                RecognitionUpdate(partial: "", committed: "hello world"),
            ],
            finalText: "final words"
        )

        try await engine.start(input: input, recognizer: recognizer, preset: .balanced)
        await input.emit(try makeChunk(seconds: 0.2))
        try await waitUntil { (await engine.snapshot()).partial == "hello wor" }

        await input.emit(try makeChunk(seconds: 0.2))
        try await waitUntil { (await engine.snapshot()).committed == "hello world" }

        await engine.stop()
        let final = await engine.snapshot()
        let prepareCount = await recognizer.prepareCount
        let shutdownCount = await recognizer.shutdownCount
        XCTAssertEqual(final.state, .idle)
        XCTAssertEqual(final.committed, "hello world final words")
        XCTAssertEqual(prepareCount, 1)
        XCTAssertEqual(shutdownCount, 0, "Stop keeps the single model loaded for a fast restart")

        await engine.shutdown()
        let finalShutdownCount = await recognizer.shutdownCount
        XCTAssertEqual(finalShutdownCount, 1)
    }

    func testClearPublishesEmptyTranscript() async {
        let engine = LiveTranscriptionEngine()
        await engine.clearTranscript()
        let event = await engine.snapshot()
        XCTAssertEqual(event.committed, "")
        XCTAssertEqual(event.partial, "")
        XCTAssertGreaterThan(event.revision, 0)
    }

    func testThirtySecondBoundaryFinishesAndResetsTheUtterance() async throws {
        let engine = LiveTranscriptionEngine()
        let input = FakeInput()
        let recognizer = FakeRecognizer(
            updates: [
                RecognitionUpdate(partial: "one"),
                RecognitionUpdate(partial: "one two"),
                RecognitionUpdate(partial: "one two three"),
            ],
            finalText: "one two three"
        )
        try await engine.start(input: input, recognizer: recognizer, preset: .balanced)
        for sequence in 0..<3 {
            await input.emit(try makeChunk(seconds: 10, sequence: UInt64(sequence)))
        }
        try await waitUntil { await recognizer.finishCount >= 1 }
        let boundaryEvent = await engine.snapshot()
        XCTAssertEqual(boundaryEvent.committed, "one two three")
        let boundaryResetCount = await recognizer.resetCount
        XCTAssertGreaterThanOrEqual(boundaryResetCount, 1)
        await engine.shutdown()
    }

    func testSequenceGapResetsPartialAndReportsRecoverableOverrun() async throws {
        let engine = LiveTranscriptionEngine()
        let input = FakeInput()
        let recognizer = FakeRecognizer(updates: [
            RecognitionUpdate(partial: "stale phrase"),
            RecognitionUpdate(partial: "fresh phrase"),
        ])
        try await engine.start(input: input, recognizer: recognizer, preset: .balanced)
        await input.emit(try makeChunk(seconds: 0.2, sequence: 0))
        try await waitUntil { (await engine.snapshot()).partial == "stale phrase" }

        await input.emit(try makeChunk(seconds: 0.2, sequence: 3))
        try await waitUntil { (await engine.snapshot()).partial == "fresh phrase" }
        let event = await engine.snapshot()
        XCTAssertEqual(event.droppedAudio, 2)
        XCTAssertTrue(event.message?.contains("reset the live phrase") == true)
        let overrunResetCount = await recognizer.resetCount
        XCTAssertGreaterThanOrEqual(overrunResetCount, 1)
        await engine.shutdown()
    }

    func testProductionStreamKeepsTwelveNewestBuffersAndRecoversAfterOverflow() async throws {
        let engine = LiveTranscriptionEngine()
        let input = FakeInput()
        let recognizer = GatedRecognizer()
        try await engine.start(input: input, recognizer: recognizer, preset: .balanced)

        await input.emit(try makeChunk(seconds: 0.01, sequence: 0))
        try await waitUntil { await recognizer.consumeCount == 1 }

        // Inference is deliberately stalled while the real production stream receives
        // 25 more buffers. Its 12-newest policy must retain sequences 14...25.
        for sequence in 1...25 {
            await input.emit(try makeChunk(seconds: 0.01, sequence: UInt64(sequence)))
        }
        await recognizer.releaseFirstConsume()

        try await waitUntil {
            let event = await engine.snapshot()
            return event.droppedAudio == 13 && event.partial == "fresh 25"
        }
        let event = await engine.snapshot()
        XCTAssertEqual(event.droppedAudio, 13)
        XCTAssertTrue(event.message?.contains("reset the live phrase") == true)
        let resetCount = await recognizer.resetCount
        XCTAssertGreaterThanOrEqual(resetCount, 1)
        await engine.shutdown()
    }

    func testClearWhileListeningResetsDecoderAndDoesNotRestoreOldPartial() async throws {
        let engine = LiveTranscriptionEngine()
        let input = FakeInput()
        let recognizer = FakeRecognizer(updates: [
            RecognitionUpdate(partial: "old live words"),
            RecognitionUpdate(partial: "new words"),
        ])
        try await engine.start(input: input, recognizer: recognizer, preset: .balanced)
        await input.emit(try makeChunk(seconds: 0.2, sequence: 0))
        try await waitUntil { (await engine.snapshot()).partial == "old live words" }

        await engine.clearTranscript()
        let clearedEvent = await engine.snapshot()
        XCTAssertEqual(clearedEvent.partial, "")
        let clearFinishCount = await recognizer.finishCount
        let clearResetCount = await recognizer.resetCount
        XCTAssertEqual(clearFinishCount, 1)
        XCTAssertGreaterThanOrEqual(clearResetCount, 1)
        await input.emit(try makeChunk(seconds: 0.2, sequence: 1))
        try await waitUntil { (await engine.snapshot()).partial == "new words" }
        await engine.shutdown()
    }

    func testMicrophonePermissionFailurePublishesActionableState() async {
        let failure = LiveTranscriptionError.microphonePermissionDenied
        let engine = LiveTranscriptionEngine()
        let input = FailingInput(name: "Microphone", failure: failure)
        let recognizer = FakeRecognizer(updates: [])

        do {
            try await engine.start(input: input, recognizer: recognizer, preset: .balanced)
            XCTFail("Expected microphone permission failure")
        } catch {
            XCTAssertEqual(error as? LiveTranscriptionError, failure)
        }

        let event = await engine.snapshot()
        XCTAssertEqual(event.state, .error)
        XCTAssertEqual(event.message, failure.errorDescription)
        await engine.shutdown()
    }

    func testStopDuringModelPreparationCancelsAndCleansUpBeforeReturning() async throws {
        let engine = LiveTranscriptionEngine()
        let input = FakeInput()
        let recognizer = CancellablePreparationRecognizer()
        let startTask = Task {
            try await engine.start(input: input, recognizer: recognizer, preset: .balanced)
        }

        try await waitUntil {
            guard await recognizer.prepareCount == 1 else { return false }
            return (await engine.snapshot()).state == .loadingModel
        }
        await engine.stop()

        do {
            try await startTask.value
            XCTFail("Expected model preparation to be cancelled")
        } catch is CancellationError {
            // Expected: Stop owns cancellation and waits for the preparation task.
        } catch {
            XCTFail("Expected CancellationError, received \(error)")
        }

        let event = await engine.snapshot()
        XCTAssertEqual(event.state, .idle)
        let shutdownCount = await recognizer.shutdownCount
        XCTAssertEqual(shutdownCount, 1)
        await engine.shutdown()
    }

    func testApplicationTerminationStopsCaptureWithSourceError() async throws {
        let engine = LiveTranscriptionEngine()
        let input = FakeInput(name: "OBS")
        let recognizer = FakeRecognizer(updates: [])
        try await engine.start(input: input, recognizer: recognizer, preset: .balanced)

        await input.fail(LiveTranscriptionError.sourceUnavailable("OBS"))
        try await waitUntil { (await engine.snapshot()).state == .error }

        let event = await engine.snapshot()
        XCTAssertTrue(event.message?.contains("OBS") == true)
        await engine.shutdown()
    }

    func testCleanStopAllowsSwitchingToAnotherSource() async throws {
        let engine = LiveTranscriptionEngine()
        let firstInput = FakeInput(name: "Studio mic")
        let secondInput = FakeInput(name: "OBS")
        let recognizer = FakeRecognizer(updates: [
            RecognitionUpdate(partial: "first source"),
            RecognitionUpdate(partial: "second source"),
        ])

        try await engine.start(input: firstInput, recognizer: recognizer, preset: .balanced)
        await firstInput.emit(try makeChunk(seconds: 0.2))
        try await waitUntil { (await engine.snapshot()).partial == "first source" }
        await engine.stop()

        try await engine.start(input: secondInput, recognizer: recognizer, preset: .balanced)
        await secondInput.emit(try makeChunk(seconds: 0.2))
        try await waitUntil { (await engine.snapshot()).partial == "second source" }

        let event = await engine.snapshot()
        XCTAssertEqual(event.state, .capturing)
        XCTAssertEqual(event.message, "Listening to OBS")
        await engine.shutdown()
    }

    func testDemoInputProducesEndToEndTranscriptWithoutHardware() async throws {
        let engine = LiveTranscriptionEngine(maximumTranscriptUTF8Bytes: 20_000)
        try await engine.start(
            input: DemoAudioInput(),
            recognizer: DemoRecognizer(),
            preset: .balanced
        )

        try await waitUntil(timeout: .seconds(3)) {
            !(await engine.snapshot()).committed.isEmpty
        }
        let event = await engine.snapshot()
        XCTAssertEqual(event.state, .capturing)
        XCTAssertFalse(event.displayText.isEmpty)
        await engine.shutdown()
    }

    private func makeChunk(seconds: Double, sequence: UInt64 = 0) throws -> AudioChunk {
        let rate = 100.0
        let frames = AVAudioFrameCount(rate * seconds)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        return AudioChunk(buffer: buffer, level: 0.4, sequenceNumber: sequence)
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @escaping @Sendable () async -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for asynchronous state")
    }
}
