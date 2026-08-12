@preconcurrency import AVFoundation
import Foundation

/// Persistent worker-side conversion to Parakeet's 16 kHz mono Float32 input.
public final class StreamingAudioConverter {
    public static let outputSampleRate = 16_000.0

    public let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    public init() {
        outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.outputSampleRate,
            channels: 1,
            interleaved: false
        )!
    }

    public func convert(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard input.frameLength > 0 else { throw EmptyAudioBufferError() }
        if Self.formatsMatch(input.format, outputFormat) { return input }

        let activeConverter: AVAudioConverter
        if let converter, let inputFormat, Self.formatsMatch(inputFormat, input.format) {
            activeConverter = converter
        } else {
            guard input.format.channelCount > 0,
                  input.format.channelCount <= 2,
                  input.format.sampleRate > 0,
                  let newConverter = AVAudioConverter(from: input.format, to: outputFormat)
            else { throw LiveTranscriptionError.unsupportedAudioFormat }
            newConverter.primeMethod = .none
            newConverter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Normal
            newConverter.sampleRateConverterQuality = AVAudioQuality.medium.rawValue
            converter = newConverter
            inputFormat = input.format
            activeConverter = newConverter
        }

        let ratio = outputFormat.sampleRate / input.format.sampleRate
        let estimatedFrames = max(1, Int(ceil(Double(input.frameLength) * ratio)) + 64)
        guard estimatedFrames <= Int(UInt32.max),
              let output = AVAudioPCMBuffer(
                pcmFormat: outputFormat,
                frameCapacity: AVAudioFrameCount(estimatedFrames)
              )
        else { throw LiveTranscriptionError.unsupportedAudioFormat }

        let feeder = ConverterInputFeeder(buffer: input)
        var conversionError: NSError?
        let status = activeConverter.convert(
            to: output,
            error: &conversionError,
            withInputFrom: feeder.provide
        )
        guard status != .error else {
            throw LiveTranscriptionError.capture(
                "Audio conversion failed: \(conversionError?.localizedDescription ?? "unknown error")"
            )
        }
        guard output.frameLength > 0 else { throw EmptyAudioBufferError() }
        return output
    }

    /// Ends the current resampling stream and returns its small FIR tail. Call
    /// this before finalizing an utterance so samples held by AVAudioConverter
    /// are not discarded at a decoder boundary.
    func finalize() throws -> [AVAudioPCMBuffer] {
        guard let activeConverter = converter else { return [] }
        defer {
            converter = nil
            inputFormat = nil
        }

        var outputs: [AVAudioPCMBuffer] = []
        var conversionError: NSError?
        for _ in 0..<32 {
            guard let output = AVAudioPCMBuffer(
                pcmFormat: outputFormat,
                frameCapacity: 4_096
            ) else { throw LiveTranscriptionError.unsupportedAudioFormat }

            let status = activeConverter.convert(
                to: output,
                error: &conversionError
            ) { _, inputStatus in
                inputStatus.pointee = .endOfStream
                return nil
            }
            guard status != .error else {
                throw LiveTranscriptionError.capture(
                    "Audio conversion finalization failed: \(conversionError?.localizedDescription ?? "unknown error")"
                )
            }
            if output.frameLength > 0 { outputs.append(output) }
            if status == .endOfStream { return outputs }
        }

        throw LiveTranscriptionError.capture(
            "Audio conversion did not finish at the utterance boundary."
        )
    }

    public func reset() {
        converter?.reset()
        converter = nil
        inputFormat = nil
    }

    private static func formatsMatch(_ lhs: AVAudioFormat, _ rhs: AVAudioFormat) -> Bool {
        lhs.sampleRate == rhs.sampleRate
            && lhs.channelCount == rhs.channelCount
            && lhs.commonFormat == rhs.commonFormat
            && lhs.isInterleaved == rhs.isInterleaved
    }
}

private final class ConverterInputFeeder: @unchecked Sendable {
    private let lock = NSLock()
    private let buffer: AVAudioPCMBuffer
    private var provided = false

    init(buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func provide(
        _ packetCount: AVAudioPacketCount,
        _ status: UnsafeMutablePointer<AVAudioConverterInputStatus>
    ) -> AVAudioBuffer? {
        lock.lock()
        defer { lock.unlock() }
        if provided {
            status.pointee = .noDataNow
            return nil
        }
        provided = true
        status.pointee = .haveData
        return buffer
    }
}
