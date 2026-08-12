import AVFoundation
import XCTest
@testable import UltraLiveTranscribeCore

final class BoundedAudioQueueTests: XCTestCase {
    private func chunk(seconds: Double) throws -> AudioChunk {
        let rate = 100.0
        let frames = AVAudioFrameCount(seconds * rate)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        return AudioChunk(buffer: buffer)
    }

    func testDropsOldestToStayBounded() async throws {
        let queue = BoundedAudioQueue(maximumDuration: 1)
        _ = await queue.enqueue(try chunk(seconds: 0.6))
        let dropped = await queue.enqueue(try chunk(seconds: 0.6))
        let snapshot = await queue.snapshot()

        XCTAssertEqual(dropped, 1)
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(snapshot.dropped, 1)
        XCTAssertLessThanOrEqual(snapshot.duration, 1)
    }

    func testFinishUnblocksWaiter() async {
        let queue = BoundedAudioQueue()
        let waiter = Task { await queue.next() }
        await Task.yield()
        await queue.finish()
        let result = await waiter.value
        XCTAssertNil(result)
    }

    func testDefaultCapacityKeepsOnlyNewestTwelveBuffers() async throws {
        let queue = BoundedAudioQueue(maximumDuration: 60)
        for sequence in 0..<20 {
            let audio = try chunk(seconds: 0.01)
            _ = await queue.enqueue(AudioChunk(
                buffer: audio.buffer,
                sequenceNumber: UInt64(sequence)
            ))
        }
        let snapshot = await queue.snapshot()
        XCTAssertEqual(snapshot.count, 12)
        XCTAssertEqual(snapshot.dropped, 8)
    }

    func testLongSyntheticSoakNeverExpandsPastCapacity() async throws {
        let queue = BoundedAudioQueue(maximumDuration: 60)
        let audio = try chunk(seconds: 0.01)
        let iterations = 20_000

        for sequence in 0..<iterations {
            _ = await queue.enqueue(AudioChunk(
                buffer: audio.buffer,
                sequenceNumber: UInt64(sequence)
            ))
        }

        let snapshot = await queue.snapshot()
        XCTAssertEqual(snapshot.count, 12)
        XCTAssertEqual(snapshot.dropped, iterations - 12)
        XCTAssertLessThanOrEqual(snapshot.duration, 0.12 + 0.000_001)
    }
}
