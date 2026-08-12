import Foundation

public typealias AudioChunkHandler = @Sendable (AudioChunk) -> Void
public typealias AudioInputErrorHandler = @Sendable (Error) -> Void
public typealias AudioChunkStream = AsyncThrowingStream<AudioChunk, Error>
public typealias ModelProgressHandler = @Sendable (ModelPreparationProgress) -> Void

public protocol AudioInput: AnyObject, Sendable {
    var source: AudioSourceDescriptor { get }
    func start(
        onChunk: @escaping AudioChunkHandler,
        onError: @escaping AudioInputErrorHandler
    ) async throws
    func stop() async
}

public protocol StreamingRecognizer: AnyObject, Sendable {
    func prepare(preset: LatencyPreset) async throws
    func prepare(preset: LatencyPreset, progress: @escaping ModelProgressHandler) async throws
    func consume(_ chunk: AudioChunk) async throws -> RecognitionUpdate
    func finish() async throws -> String
    func reset() async
    func shutdown() async
}

public extension StreamingRecognizer {
    func prepare(
        preset: LatencyPreset,
        progress: @escaping ModelProgressHandler
    ) async throws {
        progress(ModelPreparationProgress(
            phase: .checkingCache,
            detail: "Preparing \(preset.rawValue)…"
        ))
        try await prepare(preset: preset)
        progress(ModelPreparationProgress(
            phase: .ready,
            fractionCompleted: 1,
            detail: "Ready"
        ))
    }
}

public enum LiveTranscriptionError: LocalizedError, Equatable, Sendable {
    case microphonePermissionDenied
    case sourceUnavailable(String)
    case unsupportedAudioFormat
    case alreadyRunning
    case notRunning
    case model(String)
    case capture(String)
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            "Microphone access is off. Enable Ultra Live Transcribe in System Settings › Privacy & Security › Microphone."
        case .sourceUnavailable(let name):
            "The audio source “\(name)” is no longer available."
        case .unsupportedAudioFormat:
            "The selected source returned an unsupported audio format."
        case .alreadyRunning:
            "Transcription is already running."
        case .notRunning:
            "Transcription is not running."
        case .model(let reason):
            "The local transcription model could not start: \(reason)"
        case .capture(let reason):
            "Audio capture failed: \(reason)"
        case .server(let reason):
            "The OBS overlay server could not start: \(reason)"
        }
    }
}
