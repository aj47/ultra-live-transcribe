import FluidAudio
@preconcurrency import CoreML
import Foundation

/// Local, true-streaming speech recognition backed by FluidAudio's Parakeet EOU model.
///
/// Native audio is converted by one persistent worker-side AVAudioConverter so the
/// FluidAudio manager always receives its 16 kHz mono Float32 fast path.
public actor ParakeetRecognizer: StreamingRecognizer {
    private var manager: StreamingEouAsrManager?
    private var preparedPreset: LatencyPreset?
    private var lastPartial = ""
    private let audioConverter = StreamingAudioConverter()

    // FluidAudio model loading awaits Core ML and network work. The generation makes
    // shutdown authoritative if it happens while `prepare` is suspended.
    private var generation = 0
    private var isPreparing = false

    public init() {}

    /// Protocol entry point used by the transcription engine.
    public func prepare(preset: LatencyPreset) async throws {
        try await prepare(preset: preset, progress: { _ in })
    }

    /// Progress-reporting overload for UI clients that want model download details.
    public func prepare(
        preset: LatencyPreset,
        progress: @escaping ModelProgressHandler
    ) async throws {
        if isPreparing {
            throw LiveTranscriptionError.model("The model is already being prepared.")
        }

        if let manager, preparedPreset == preset {
            await manager.reset()
            audioConverter.reset()
            lastPartial = ""
            progress(ModelPreparationProgress(
                phase: .ready,
                fractionCompleted: 1,
                detail: "Parakeet \(preset.rawValue) loaded"
            ))
            return
        }

        generation &+= 1
        let preparationGeneration = generation
        isPreparing = true

        let previousManager = manager
        manager = nil
        preparedPreset = nil
        lastPartial = ""

        if let previousManager {
            await previousManager.cleanup()
        }

        guard generation == preparationGeneration else {
            throw CancellationError()
        }

        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let newManager = StreamingEouAsrManager(
            configuration: configuration,
            chunkSize: Self.chunkSize(for: preset)
        )

        do {
            progress(ModelPreparationProgress(
                phase: .checkingCache,
                detail: "Checking the local Parakeet \(preset.rawValue) cache…"
            ))
            try Task.checkCancellation()
            try await newManager.loadModels(
                progressHandler: { download in
                    progress(Self.progress(from: download))
                }
            )
            try Task.checkCancellation()

            guard generation == preparationGeneration else {
                throw CancellationError()
            }

            manager = newManager
            preparedPreset = preset
            isPreparing = false
            Self.removeRedundantModelSources(for: preset)
            progress(ModelPreparationProgress(
                phase: .ready,
                fractionCompleted: 1,
                detail: "Parakeet \(preset.rawValue) ready"
            ))
        } catch {
            await newManager.cleanup()
            if generation == preparationGeneration {
                isPreparing = false
                manager = nil
                preparedPreset = nil
            }
            throw Self.recognizerError(error, context: "Model preparation failed")
        }
    }

    public func consume(_ chunk: AudioChunk) async throws -> RecognitionUpdate {
        guard let manager else {
            throw LiveTranscriptionError.model("The recognizer has not been prepared.")
        }

        do {
            try Task.checkCancellation()
            let converted = AudioChunk(buffer: try audioConverter.convert(chunk.buffer))
            try await manager.appendAudio(converted.buffer)
            try await manager.processBufferedAudio()
            try Task.checkCancellation()

            let partial = Self.normalize(await manager.getPartialTranscript())
            if await manager.eouDetected {
                // Finish processes FluidAudio's held overlap/tail before caches reset.
                try await appendConverterTail(to: manager)
                let finalized = Self.normalize(try await manager.finish())
                await manager.reset()
                audioConverter.reset()
                lastPartial = ""
                return RecognitionUpdate(
                    partial: "",
                    committed: finalized.isEmpty ? (partial.isEmpty ? nil : partial) : finalized
                )
            }

            guard partial != lastPartial else {
                return RecognitionUpdate()
            }
            lastPartial = partial
            return RecognitionUpdate(partial: partial)
        } catch {
            throw Self.recognizerError(error, context: "Streaming inference failed")
        }
    }

    public func finish() async throws -> String {
        guard let manager else { return "" }

        do {
            try Task.checkCancellation()
            try await appendConverterTail(to: manager)
            let transcript = Self.normalize(try await manager.finish())
            // FluidAudio's finish clears tokens, while reset also clears encoder and
            // decoder caches. Do both so the prepared recognizer is safe to reuse.
            await manager.reset()
            audioConverter.reset()
            lastPartial = ""
            return transcript
        } catch {
            await manager.reset()
            audioConverter.reset()
            lastPartial = ""
            throw Self.recognizerError(error, context: "Final transcription failed")
        }
    }

    public func reset() async {
        lastPartial = ""
        audioConverter.reset()
        if let manager {
            await manager.reset()
        }
    }

    public func shutdown() async {
        generation &+= 1
        isPreparing = false
        lastPartial = ""
        audioConverter.reset()
        preparedPreset = nil

        let activeManager = manager
        manager = nil
        if let activeManager {
            await activeManager.cleanup()
        }
    }

    private nonisolated static func chunkSize(for preset: LatencyPreset) -> StreamingChunkSize {
        switch preset {
        case .fastest:
            .ms160
        case .balanced:
            .ms320
        case .efficient:
            .ms1280
        }
    }

    private func appendConverterTail(to manager: StreamingEouAsrManager) async throws {
        let tail = try audioConverter.finalize().map { AudioChunk(buffer: $0) }
        for chunk in tail {
            try await manager.appendAudio(chunk.buffer)
        }
    }

    private nonisolated static func progress(from progress: DownloadProgress) -> ModelPreparationProgress {
        switch progress.phase {
        case .listing:
            ModelPreparationProgress(
                phase: .listing,
                fractionCompleted: progress.fractionCompleted,
                detail: "Listing Parakeet model files…"
            )
        case .downloading(let completedFiles, let totalFiles):
            ModelPreparationProgress(
                phase: .downloading,
                fractionCompleted: progress.fractionCompleted,
                detail: "Downloading model \(completedFiles) of \(totalFiles)…"
            )
        case .compiling(let modelName):
            ModelPreparationProgress(
                phase: .compiling,
                fractionCompleted: progress.fractionCompleted,
                detail: "Compiling \(modelName)…"
            )
        }
    }

    private nonisolated static func normalize(_ transcript: String) -> String {
        transcript.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
    }

    /// FluidAudio 0.15.5 downloads compiled `.mlmodelc` bundles plus matching
    /// `.mlpackage` sources for this repository. Once every compiled model has
    /// loaded successfully, those source copies are redundant and nearly double
    /// the selected variant's cache. Limit cleanup to the three known package
    /// names inside the exact selected-variant directory.
    private nonisolated static func removeRedundantModelSources(for preset: LatencyPreset) {
        guard let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return }

        let variantDirectory = applicationSupport
            .appendingPathComponent("FluidAudio", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent("parakeet-eou-streaming", isDirectory: true)
            .appendingPathComponent("parakeet-eou-streaming", isDirectory: true)
            .appendingPathComponent(preset.rawValue, isDirectory: true)
            .standardizedFileURL

        let fileManager = FileManager.default
        for packageName in [
            "streaming_encoder.mlpackage",
            "decoder.mlpackage",
            "joint_decision.mlpackage",
        ] {
            let packageURL = variantDirectory
                .appendingPathComponent(packageName, isDirectory: true)
                .standardizedFileURL
            guard packageURL.deletingLastPathComponent() == variantDirectory,
                  fileManager.fileExists(atPath: packageURL.path)
            else { continue }
            try? fileManager.removeItem(at: packageURL)
        }
    }

    private nonisolated static func recognizerError(_ error: Error, context: String) -> Error {
        if error is CancellationError {
            return error
        }
        if let error = error as? LiveTranscriptionError {
            return error
        }
        return LiveTranscriptionError.model("\(context): \(error.localizedDescription)")
    }
}
