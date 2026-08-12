import Foundation

/// A bounded FIFO between real-time capture callbacks and inference.
///
/// Audio is limited by both duration and count. The duration ceiling prevents
/// latency from growing without bound, while the count ceiling also protects
/// against malformed or zero-length producer buffers.
public actor BoundedAudioQueue {
    public let maximumDuration: TimeInterval
    public let maximumCount: Int

    private var chunks: [AudioChunk] = []
    private var queuedDuration: TimeInterval = 0
    private var waiters: [CheckedContinuation<AudioChunk?, Never>] = []
    private var finished = false
    private(set) public var droppedCount = 0

    public init(maximumDuration: TimeInterval = 5, maximumCount: Int = 12) {
        self.maximumDuration = max(0.001, maximumDuration)
        self.maximumCount = max(1, maximumCount)
    }

    @discardableResult
    public func enqueue(_ chunk: AudioChunk) -> Int {
        guard !finished else { return 0 }
        if !waiters.isEmpty {
            waiters.removeFirst().resume(returning: chunk)
            return 0
        }

        var droppedNow = 0
        chunks.append(chunk)
        queuedDuration += chunk.duration

        while chunks.count > 1,
              (queuedDuration > maximumDuration || chunks.count > maximumCount) {
            queuedDuration -= chunks.removeFirst().duration
            droppedNow += 1
        }
        droppedCount += droppedNow
        return droppedNow
    }

    public func next() async -> AudioChunk? {
        if !chunks.isEmpty {
            let chunk = chunks.removeFirst()
            queuedDuration -= chunk.duration
            return chunk
        }
        guard !finished else { return nil }
        return await withCheckedContinuation { waiters.append($0) }
    }

    public func discardAll() {
        chunks.removeAll(keepingCapacity: true)
        queuedDuration = 0
    }

    public func finish() {
        guard !finished else { return }
        finished = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume(returning: nil) }
    }

    public func reset() {
        chunks.removeAll(keepingCapacity: true)
        queuedDuration = 0
        droppedCount = 0
        finished = false
    }

    public func snapshot() -> (count: Int, duration: TimeInterval, dropped: Int) {
        (chunks.count, max(0, queuedDuration), droppedCount)
    }
}
