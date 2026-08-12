@preconcurrency import AVFoundation
import CoreAudio
import Foundation

enum AudioBufferUtilities {
    static func copyPCMBuffer(from source: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard source.frameLength > 0,
              let copy = AVAudioPCMBuffer(
                pcmFormat: source.format,
                frameCapacity: source.frameLength
              )
        else { throw EmptyAudioBufferError() }
        copy.frameLength = source.frameLength

        let sourceBuffers = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let destinationBuffers = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard sourceBuffers.count == destinationBuffers.count else {
            throw LiveTranscriptionError.unsupportedAudioFormat
        }

        for index in sourceBuffers.indices {
            let sourceBuffer = sourceBuffers[index]
            var destinationBuffer = destinationBuffers[index]
            guard let sourceData = sourceBuffer.mData,
                  let destinationData = destinationBuffer.mData
            else { throw EmptyAudioBufferError() }
            let byteCount = min(
                Int(sourceBuffer.mDataByteSize),
                Int(destinationBuffer.mDataByteSize)
            )
            memcpy(destinationData, sourceData, byteCount)
            destinationBuffer.mDataByteSize = UInt32(byteCount)
            destinationBuffers[index] = destinationBuffer
        }
        return copy
    }

    /// Samples at most about 256 values per buffer to keep the tap inexpensive.
    static func normalizedLevel(of buffer: AVAudioPCMBuffer) -> Float {
        let audioBuffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let asbd = buffer.format.streamDescription.pointee
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let bits = Int(asbd.mBitsPerChannel)
        var peak: Float = 0

        for audioBuffer in audioBuffers {
            guard let data = audioBuffer.mData, audioBuffer.mDataByteSize > 0 else { continue }
            switch (isFloat, bits) {
            case (true, 32):
                let count = Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.stride
                let values = data.assumingMemoryBound(to: Float.self)
                for index in Swift.stride(from: 0, to: count, by: max(1, count / 256)) {
                    peak = max(peak, abs(values[index]))
                }
            case (true, 64):
                let count = Int(audioBuffer.mDataByteSize) / MemoryLayout<Double>.stride
                let values = data.assumingMemoryBound(to: Double.self)
                for index in Swift.stride(from: 0, to: count, by: max(1, count / 256)) {
                    peak = max(peak, Float(abs(values[index])))
                }
            case (false, 16):
                let count = Int(audioBuffer.mDataByteSize) / MemoryLayout<Int16>.stride
                let values = data.assumingMemoryBound(to: Int16.self)
                for index in Swift.stride(from: 0, to: count, by: max(1, count / 256)) {
                    peak = max(peak, abs(Float(values[index])) / Float(Int16.max))
                }
            case (false, 32):
                let count = Int(audioBuffer.mDataByteSize) / MemoryLayout<Int32>.stride
                let values = data.assumingMemoryBound(to: Int32.self)
                for index in Swift.stride(from: 0, to: count, by: max(1, count / 256)) {
                    peak = max(peak, abs(Float(values[index])) / Float(Int32.max))
                }
            default:
                continue
            }
        }
        return max(0, min(peak * 3, 1))
    }

    static func statusDescription(_ status: OSStatus) -> String {
        guard status != noErr else { return "noErr" }
        let raw = UInt32(bitPattern: status)
        let bytes: [UInt8] = [
            UInt8((raw >> 24) & 0xff),
            UInt8((raw >> 16) & 0xff),
            UInt8((raw >> 8) & 0xff),
            UInt8(raw & 0xff),
        ]
        if bytes.allSatisfy({ (32...126).contains($0) }),
           let fourCC = String(bytes: bytes, encoding: .ascii) {
            return "OSStatus \(status) ('\(fourCC)')"
        }
        return "OSStatus \(status)"
    }
}

struct EmptyAudioBufferError: Error {}
