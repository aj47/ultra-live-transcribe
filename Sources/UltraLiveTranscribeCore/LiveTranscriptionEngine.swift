import Foundation

/// Coordinates capture, newest-only buffering, off-main-actor inference, and a
/// bounded rolling transcript. Capture callbacks synchronously yield into a
/// 12-element AsyncThrowingStream; they never create Tasks or run inference.
public actor LiveTranscriptionEngine {
    private enum Lifecycle {
        case idle, starting, running, stopping, failed
    }

    private var reducer: TranscriptReducer
    private var currentEvent: TranscriptEvent
    private var subscribers: [UUID: AsyncStream<TranscriptEvent>.Continuation] = [:]

    private var input: (any AudioInput)?
    private var recognizer: (any StreamingRecognizer)?
    private var preparationTask: Task<Void, Error>?
    private var worker: Task<Void, Never>?
    private var audioContinuation: AudioChunkStream.Continuation?
    private var lifecycle: Lifecycle = .idle
    private var operationGeneration = 0
    private var utteranceGeneration = 0
    private var segmentDuration: TimeInterval = 0
    private var materializedReducerRevision = -1
    private var lastSequenceNumber: UInt64?
    private var discardBeforeUptime: UInt64 = 0
    private var recognizerOperationBusy = false
    private var recognizerOperationWaiters: [CheckedContinuation<Void, Never>] = []
    private var lastPublishedLevel: Float = -1
    private var lastLevelPublish = ContinuousClock.now
    private var lastAudibleInput = ContinuousClock.now
    private var silenceWarningShown = false

    public init(
        maximumTranscriptUTF8Bytes: Int = 64 * 1_024,
        maximumTranscriptSegments: Int = 512,
        maximumPartialUTF8Bytes: Int = 4 * 1_024,
        overlayStyle: OverlayStyle = OverlayStyle()
    ) {
        reducer = TranscriptReducer(
            maximumUTF8Bytes: maximumTranscriptUTF8Bytes,
            maximumSegments: maximumTranscriptSegments,
            maximumPartialUTF8Bytes: maximumPartialUTF8Bytes
        )
        currentEvent = TranscriptEvent(overlayStyle: overlayStyle)
    }

    public func events() -> AsyncStream<TranscriptEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<TranscriptEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(8)
        )
        subscribers[id] = continuation
        continuation.yield(currentEvent)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    public func snapshot() -> TranscriptEvent { currentEvent }

    public func start(
        input newInput: any AudioInput,
        recognizer newRecognizer: any StreamingRecognizer,
        preset: LatencyPreset
    ) async throws {
        guard lifecycle == .idle || lifecycle == .failed else {
            throw LiveTranscriptionError.alreadyRunning
        }

        operationGeneration &+= 1
        let generation = operationGeneration
        lifecycle = .starting
        input = newInput
        recognizer = newRecognizer
        resetUtteranceTracking()
        currentEvent.droppedAudio = 0
        currentEvent.level = 0
        setState(.loadingModel, message: "Preparing Parakeet \(preset.rawValue)…")

        let progressHandler: ModelProgressHandler = { [weak self] progress in
            Task { await self?.receiveModelProgress(progress, generation: generation) }
        }
        let task = Task {
            try await newRecognizer.prepare(preset: preset, progress: progressHandler)
        }
        preparationTask = task

        do {
            try await task.value
            preparationTask = nil
            try Task.checkCancellation()
            guard operationGeneration == generation, lifecycle == .starting else {
                throw CancellationError()
            }

            setState(.ready, message: "Model ready")
            let pair = AudioChunkStream.makeStream(
                of: AudioChunk.self,
                throwing: Error.self,
                bufferingPolicy: .bufferingNewest(12)
            )
            audioContinuation = pair.continuation
            setState(.ready, message: "Opening \(newInput.source.name)…")
            try await newInput.start(
                onChunk: { chunk in pair.continuation.yield(chunk) },
                onError: { error in pair.continuation.finish(throwing: error) }
            )
            guard operationGeneration == generation, lifecycle == .starting else {
                await newInput.stop()
                pair.continuation.finish()
                throw CancellationError()
            }

            lifecycle = .running
            setState(.capturing, message: "Listening to \(newInput.source.name)")
            worker = Task { [weak self] in
                await self?.consume(stream: pair.stream, generation: generation)
            }
        } catch {
            preparationTask = nil
            if operationGeneration == generation {
                await newInput.stop()
                audioContinuation?.finish()
                audioContinuation = nil
                input = nil
                recognizer = nil
                if error is CancellationError {
                    lifecycle = .idle
                    setState(.idle, message: "Stopped")
                } else {
                    await newRecognizer.shutdown()
                    lifecycle = .failed
                    setState(.error, message: error.localizedDescription)
                }
            }
            throw error
        }
    }

    public func stop() async {
        switch lifecycle {
        case .idle:
            currentEvent.level = 0
            if currentEvent.state != .idle { setState(.idle, message: nil) }

        case .starting:
            operationGeneration &+= 1
            lifecycle = .stopping
            setState(.stopping, message: "Cancelling model preparation…")
            let activePreparation = preparationTask
            activePreparation?.cancel()
            preparationTask = nil
            let activeInput = input
            let activeRecognizer = recognizer
            input = nil
            recognizer = nil
            await activeInput?.stop()
            audioContinuation?.finish()
            audioContinuation = nil
            if let activePreparation {
                _ = try? await activePreparation.value
            }
            await activeRecognizer?.shutdown()
            lifecycle = .idle
            currentEvent.level = 0
            setState(.idle, message: "Stopped")

        case .running:
            lifecycle = .stopping
            setState(.stopping, message: "Finishing the current phrase…")
            let activeInput = input
            let activeWorker = worker
            let activeRecognizer = recognizer

            await activeInput?.stop()
            audioContinuation?.finish()
            audioContinuation = nil
            await activeWorker?.value
            worker = nil

            // A capture/inference error reported while Stop drained the stream
            // owns the final state; do not overwrite it with IDLE.
            guard lifecycle == .stopping else { return }

            if let activeRecognizer {
                do {
                    let final = try await finishAndReset(activeRecognizer)
                    if reducer.commit(final) { publish() }
                } catch {
                    lifecycle = .failed
                    currentEvent.level = 0
                    setState(.error, message: error.localizedDescription)
                    return
                }
            }

            input = nil
            resetUtteranceTracking()
            lifecycle = .idle
            currentEvent.level = 0
            setState(.idle, message: "Stopped")

        case .stopping:
            return

        case .failed:
            await input?.stop()
            input = nil
            audioContinuation?.finish()
            audioContinuation = nil
            worker?.cancel()
            worker = nil
            lifecycle = .idle
            currentEvent.level = 0
            setState(.idle, message: "Ready to retry")
        }
    }

    /// Clears history and makes a hard decoder/audio boundary. Any tap chunks
    /// captured before this call are discarded when the worker reaches them.
    public func clearTranscript() async {
        discardBeforeUptime = DispatchTime.now().uptimeNanoseconds
        utteranceGeneration &+= 1
        segmentDuration = 0
        reducer.clear()
        if lifecycle == .running, let recognizer {
            do {
                // Finish and commit exactly once to close the old decoder span,
                // then clear again so Clear remains visually authoritative.
                let final = try await finishAndReset(recognizer)
                _ = reducer.commit(final)
                reducer.clear()
            } catch {
                lifecycle = .failed
                let failedInput = input
                let failedWorker = worker
                input = nil
                audioContinuation?.finish()
                audioContinuation = nil
                failedWorker?.cancel()
                await failedInput?.stop()
                await failedWorker?.value
                worker = nil
                currentEvent.level = 0
                setState(.error, message: error.localizedDescription)
                return
            }
        }
        publish()
    }

    public func setOverlayStyle(_ style: OverlayStyle) {
        let clamped = style.clamped
        guard currentEvent.overlayStyle != clamped else { return }
        currentEvent.overlayStyle = clamped
        publish()
    }

    public func setExternalError(_ message: String) {
        setState(.error, message: message)
    }

    /// Normal Stop keeps one model loaded for fast restart. Process shutdown is
    /// the authoritative path that releases Core ML and closes event streams.
    public func shutdown() async {
        await stop()
        preparationTask?.cancel()
        preparationTask = nil
        audioContinuation?.finish()
        audioContinuation = nil
        worker?.cancel()
        worker = nil
        await input?.stop()
        input = nil
        await recognizer?.shutdown()
        recognizer = nil
        for continuation in subscribers.values { continuation.finish() }
        subscribers.removeAll()
    }

    private func consume(stream: AudioChunkStream, generation: Int) async {
        do {
            for try await chunk in stream {
                guard !Task.isCancelled,
                      operationGeneration == generation,
                      lifecycle == .running || lifecycle == .stopping
                else { break }

                let dropped = sequenceGap(before: chunk.sequenceNumber)
                lastSequenceNumber = chunk.sequenceNumber
                if dropped > 0 {
                    currentEvent.droppedAudio += dropped
                    utteranceGeneration &+= 1
                    segmentDuration = 0
                    if let recognizer { await reset(recognizer) }
                    _ = reducer.clearPartial()
                    currentEvent.message = "Audio fell behind; reset the live phrase after dropping \(dropped) buffer\(dropped == 1 ? "" : "s")."
                    publish(level: chunk.level)
                }

                if chunk.captureUptimeNanoseconds <= discardBeforeUptime { continue }
                guard let recognizer else { break }

                let activeUtteranceGeneration = utteranceGeneration
                let update = try await consume(chunk, with: recognizer)
                guard activeUtteranceGeneration == utteranceGeneration else { continue }
                segmentDuration += chunk.duration
                apply(update)
                updateMeterAndSilenceState(with: chunk)

                if segmentDuration >= 30 {
                    let final = try await finishAndReset(recognizer)
                    if reducer.commit(final) { publish(level: chunk.level) }
                    segmentDuration = 0
                }
            }
        } catch {
            await handleWorkerFailure(error, generation: generation)
        }
    }

    private func sequenceGap(before sequence: UInt64) -> Int {
        let expected = lastSequenceNumber.map { $0 &+ 1 } ?? 0
        guard sequence > expected else { return 0 }
        let gap = sequence - expected
        return gap > UInt64(Int.max) ? Int.max : Int(gap)
    }

    private func apply(_ update: RecognitionUpdate) {
        var changed = false
        if let committed = update.committed, !committed.isEmpty {
            changed = reducer.commit(committed) || changed
            segmentDuration = 0
        }
        if let partial = update.partial {
            changed = reducer.updatePartial(partial) || changed
        }
        if changed { publish() }
    }

    private func updateMeterAndSilenceState(with chunk: AudioChunk) {
        let now = ContinuousClock.now
        if chunk.level >= 0.012 {
            lastAudibleInput = now
            if silenceWarningShown {
                silenceWarningShown = false
                currentEvent.message = input.map { "Listening to \($0.source.name)" }
                publish(level: chunk.level)
                return
            }
        } else if !silenceWarningShown,
                  lastAudibleInput.duration(to: now) >= .seconds(8) {
            silenceWarningShown = true
            currentEvent.message = "No input signal detected. Check the selected device and its level or OBS monitoring route."
            publish(level: chunk.level)
            return
        }

        if lastLevelPublish.duration(to: now) >= .milliseconds(80)
            || abs(chunk.level - lastPublishedLevel) > 0.18 {
            lastLevelPublish = now
            lastPublishedLevel = chunk.level
            publish(level: chunk.level)
        }
    }

    private func handleWorkerFailure(_ error: Error, generation: Int) async {
        guard operationGeneration == generation,
              lifecycle == .running || lifecycle == .stopping
        else { return }
        lifecycle = .failed
        let failedInput = input
        input = nil
        audioContinuation = nil
        worker = nil
        await failedInput?.stop()
        if let recognizer { await reset(recognizer) }
        _ = reducer.clearPartial()
        currentEvent.level = 0
        setState(.error, message: error.localizedDescription)
    }

    private func receiveModelProgress(_ progress: ModelPreparationProgress, generation: Int) {
        guard operationGeneration == generation, lifecycle == .starting else { return }
        currentEvent.modelProgress = progress
        currentEvent.message = progress.detail
        publish()
    }

    private func resetUtteranceTracking() {
        utteranceGeneration &+= 1
        segmentDuration = 0
        lastSequenceNumber = nil
        discardBeforeUptime = 0
        lastPublishedLevel = -1
        lastLevelPublish = .now
        lastAudibleInput = .now
        silenceWarningShown = false
    }

    /// FluidAudio's manager is an actor, but its multi-await consume/finish
    /// operations are reentrant. This small FIFO gate keeps phrase boundaries
    /// from interleaving with an in-flight append/process sequence.
    private func acquireRecognizerOperation() async {
        if !recognizerOperationBusy {
            recognizerOperationBusy = true
            return
        }
        await withCheckedContinuation { recognizerOperationWaiters.append($0) }
    }

    private func releaseRecognizerOperation() {
        if recognizerOperationWaiters.isEmpty {
            recognizerOperationBusy = false
        } else {
            recognizerOperationWaiters.removeFirst().resume()
        }
    }

    private func consume(
        _ chunk: AudioChunk,
        with recognizer: any StreamingRecognizer
    ) async throws -> RecognitionUpdate {
        await acquireRecognizerOperation()
        do {
            try Task.checkCancellation()
            let update = try await recognizer.consume(chunk)
            releaseRecognizerOperation()
            return update
        } catch {
            releaseRecognizerOperation()
            throw error
        }
    }

    private func finishAndReset(_ recognizer: any StreamingRecognizer) async throws -> String {
        await acquireRecognizerOperation()
        do {
            let final = try await recognizer.finish()
            await recognizer.reset()
            releaseRecognizerOperation()
            return final
        } catch {
            releaseRecognizerOperation()
            throw error
        }
    }

    private func reset(_ recognizer: any StreamingRecognizer) async {
        await acquireRecognizerOperation()
        await recognizer.reset()
        releaseRecognizerOperation()
    }

    private func setState(_ state: SessionState, message: String?) {
        currentEvent.state = state
        currentEvent.message = message
        if state != .loadingModel { currentEvent.modelProgress = nil }
        publish()
    }

    private func publish(level: Float? = nil) {
        if let level { currentEvent.level = level }
        currentEvent.revision = max(currentEvent.revision &+ 1, reducer.revision)
        if materializedReducerRevision != reducer.revision {
            materializedReducerRevision = reducer.revision
            currentEvent.committed = reducer.committed
            currentEvent.partial = reducer.partial
            currentEvent.displayText = reducer.displayText
            currentEvent.overlayCommitted = reducer.overlayCommitted
            currentEvent.overlayPartial = reducer.overlayPartial
        }
        for continuation in subscribers.values { continuation.yield(currentEvent) }
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
    }
}
