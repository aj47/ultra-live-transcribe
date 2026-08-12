import AVFoundation
import Foundation

public actor DemoAudioInput: AudioInput {
    public nonisolated let source = AudioSourceDescriptor(
        id: "demo",
        name: "Demo signal",
        detail: "No microphone or model required"
    )

    private var task: Task<Void, Never>?

    public init() {}

    public func start(
        onChunk: @escaping AudioChunkHandler,
        onError _: @escaping AudioInputErrorHandler
    ) async throws {
        task?.cancel()
        task = Task {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else { return }
            var tick: UInt64 = 0
            while !Task.isCancelled {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3_200) else { return }
                buffer.frameLength = 3_200
                if let data = buffer.floatChannelData?[0] {
                    for sample in 0..<Int(buffer.frameLength) {
                        data[sample] = 0
                    }
                }
                let level = 0.18 + 0.42 * abs(sin(Float(tick) * 0.55))
                onChunk(AudioChunk(buffer: buffer, level: level, sequenceNumber: tick))
                tick &+= 1
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    public func stop() async {
        task?.cancel()
        task = nil
    }
}
