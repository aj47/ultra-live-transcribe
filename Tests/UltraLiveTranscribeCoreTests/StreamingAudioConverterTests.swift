import AVFoundation
import XCTest
@testable import UltraLiveTranscribeCore

final class StreamingAudioConverterTests: XCTestCase {
    func testConverts48kStereoTo16kMonoWithExpectedSampleCount() throws {
        let converter = StreamingAudioConverter()
        let input = try makeStereoBuffer(startFrame: 0, frameCount: 4_800)
        let output = try converter.convert(input)

        XCTAssertEqual(output.format.sampleRate, 16_000)
        XCTAssertEqual(output.format.channelCount, 1)
        XCTAssertEqual(output.format.commonFormat, .pcmFormatFloat32)
        XCTAssertFalse(output.format.isInterleaved)
        // AVAudioConverter keeps a small, OS-version-dependent FIR tail for the
        // next streaming buffer. Verify the ratio without assuming zero latency.
        XCTAssertGreaterThan(Int(output.frameLength), 1_250)
        XCTAssertLessThanOrEqual(Int(output.frameLength), 1_602)
    }

    func testPersistentConverterKeepsSplitBufferContinuityAndCountsBounded() throws {
        let converter = StreamingAudioConverter()
        let first = try converter.convert(try makeStereoBuffer(startFrame: 0, frameCount: 4_800))
        let second = try converter.convert(try makeStereoBuffer(startFrame: 4_800, frameCount: 4_800))
        let tail = try converter.finalize()

        let total = Int(first.frameLength + second.frameLength)
            + tail.reduce(0) { $0 + Int($1.frameLength) }

        let continuousConverter = StreamingAudioConverter()
        let continuous = try continuousConverter.convert(
            try makeStereoBuffer(startFrame: 0, frameCount: 9_600)
        )
        let continuousTail = try continuousConverter.finalize()
        let continuousTotal = Int(continuous.frameLength)
            + continuousTail.reduce(0) { $0 + Int($1.frameLength) }
        XCTAssertEqual(total, continuousTotal, accuracy: 1)
        XCTAssertEqual(total, 3_200, accuracy: 16)
        let firstSamples = try samples(first)
        let secondSamples = try samples(second)
        XCTAssertFalse(firstSamples.isEmpty)
        XCTAssertFalse(secondSamples.isEmpty)
        XCTAssertLessThan(abs(firstSamples.last! - secondSamples.first!), 0.25)
    }

    func testTargetFormatUsesFastPathWithoutCopy() throws {
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 320))
        input.frameLength = 320
        XCTAssertTrue(try StreamingAudioConverter().convert(input) === input)
    }

    private func makeStereoBuffer(startFrame: Int, frameCount: Int) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        ))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(frameCount)
        ))
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<frameCount {
            let phase = 2 * Double.pi * 440 * Double(startFrame + frame) / 48_000
            let value = Float(sin(phase) * 0.5)
            channels[0][frame] = value
            channels[1][frame] = value
        }
        return buffer
    }

    private func samples(_ buffer: AVAudioPCMBuffer) throws -> [Float] {
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}
