@preconcurrency import AVFoundation
@preconcurrency import AudioToolbox
import Foundation

/// Captures one explicitly selected Core Audio input with AVAudioEngine.
/// The real-time tap only copies, meters, and submits an owned audio buffer.
public final class MicrophoneAudioInput: AudioInput, @unchecked Sendable {
    public let source: AudioSourceDescriptor

    private let stateQueue = DispatchQueue(
        label: "com.techfren.ultralivetranscribe.microphone.state",
        qos: .userInitiated
    )
    private let stateQueueKey = DispatchSpecificKey<UInt8>()
    private var engine: AVAudioEngine?
    private var configurationToken: NSObjectProtocol?
    private var onChunk: AudioChunkHandler?
    private var onError: AudioInputErrorHandler?
    private var sequenceNumber: UInt64 = 0
    private var tapInstalled = false
    private var running = false

    public init(source: AudioSourceDescriptor) {
        self.source = source
        stateQueue.setSpecific(key: stateQueueKey, value: 1)
    }

    deinit {
        if DispatchQueue.getSpecific(key: stateQueueKey) != nil {
            tearDownLocked()
        } else {
            stateQueue.sync { tearDownLocked() }
        }
    }

    public func start(
        onChunk: @escaping AudioChunkHandler,
        onError: @escaping AudioInputErrorHandler
    ) async throws {
        try await Self.ensurePermission()
        try await withCheckedThrowingContinuation { continuation in
            stateQueue.async { [self] in
                do {
                    guard !running else { throw LiveTranscriptionError.alreadyRunning }
                    self.onChunk = onChunk
                    self.onError = onError
                    sequenceNumber = 0
                    try configureAndStartLocked()
                    running = true
                    if let engine { armConfigurationObservationLocked(for: engine) }
                    continuation.resume()
                } catch {
                    tearDownLocked()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { continuation in
            stateQueue.async { [self] in
                tearDownLocked()
                continuation.resume()
            }
        }
    }

    private static func ensurePermission() async throws {
        let granted = await microphonePermissionGranted()
        guard granted else { throw LiveTranscriptionError.microphonePermissionDenied }
    }

    /// TCC presentation is main-actor work on macOS. AVAudioApplication is the
    /// native record-permission API on macOS 14+; using AVCaptureDevice here can
    /// leave its callback pending in an audio-only app with no capture session.
    @MainActor
    private static func microphonePermissionGranted() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission {
                    continuation.resume(returning: $0)
                }
            }
        @unknown default:
            return false
        }
    }

    private func configureAndStartLocked() throws {
        guard let deviceID = AudioSourceDiscovery.deviceID(forUID: source.id) else {
            throw LiveTranscriptionError.sourceUnavailable(source.name)
        }

        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode
        do {
            try inputNode.auAudioUnit.setDeviceID(deviceID)
        } catch {
            throw LiveTranscriptionError.capture(
                "Could not open \(source.name): \(error.localizedDescription)"
            )
        }

        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0,
              format.channelCount > 0,
              format.channelCount <= 2
        else { throw LiveTranscriptionError.unsupportedAudioFormat }

        inputNode.installTap(
            onBus: 0,
            bufferSize: 1_024,
            format: format
        ) { [weak self] buffer, _ in
            self?.receive(buffer)
        }
        tapInstalled = true
        engine = newEngine
        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            throw LiveTranscriptionError.capture(
                "Could not start \(source.name): \(error.localizedDescription)"
            )
        }
        guard newEngine.isRunning else {
            throw LiveTranscriptionError.capture("The selected input did not start.")
        }
    }

    /// AVAudioEngine can emit a configuration notification while its initial
    /// device graph settles (notably for the built-in 44.1 kHz microphone).
    /// Arm route-change handling after that startup window so a valid start is
    /// not immediately torn down as a false disconnect.
    private func armConfigurationObservationLocked(for observedEngine: AVAudioEngine) {
        stateQueue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self, weak observedEngine] in
            guard let self,
                  let observedEngine,
                  running,
                  engine === observedEngine,
                  configurationToken == nil
            else { return }

            configurationToken = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: observedEngine,
                queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                self.report(
                    AudioSourceDiscovery.deviceID(forUID: self.source.id) == nil
                        ? LiveTranscriptionError.sourceUnavailable(self.source.name)
                        : LiveTranscriptionError.capture(
                            "The device configuration changed. Stop and start transcription to reconnect."
                        )
                )
            }
        }
    }

    private func receive(_ sourceBuffer: AVAudioPCMBuffer) {
        do {
            let buffer = try AudioBufferUtilities.copyPCMBuffer(from: sourceBuffer)
            let level = AudioBufferUtilities.normalizedLevel(of: buffer)
            let sequence = sequenceNumber
            sequenceNumber &+= 1
            onChunk?(
                AudioChunk(
                    buffer: buffer,
                    level: level,
                    sequenceNumber: sequence
                )
            )
        } catch is EmptyAudioBufferError {
            return
        } catch {
            onError?(error)
        }
    }

    private func report(_ error: Error) {
        stateQueue.async { [weak self] in
            guard let self, running else { return }
            onError?(error)
        }
    }

    private func tearDownLocked() {
        running = false
        if let configurationToken {
            NotificationCenter.default.removeObserver(configurationToken)
        }
        configurationToken = nil
        if tapInstalled, let engine {
            engine.inputNode.removeTap(onBus: 0)
        }
        tapInstalled = false
        engine?.stop()
        engine?.reset()
        engine = nil
        onChunk = nil
        onError = nil
        sequenceNumber = 0
    }
}
