import AVFoundation
import Foundation

public struct AudioSourceDescriptor: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let detail: String?

    public init(id: String, name: String, detail: String? = nil) {
        self.id = id
        self.name = name
        self.detail = detail
    }
}

public enum LatencyPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case fastest = "160ms"
    case balanced = "320ms"
    case efficient = "1280ms"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fastest: "Low latency"
        case .balanced: "Balanced"
        case .efficient: "Eco"
        }
    }

    public var detail: String {
        switch self {
        case .fastest: "160 ms · closest to word-by-word"
        case .balanced: "320 ms · recommended"
        case .efficient: "1280 ms · lowest energy"
        }
    }
}

public enum ModelPreparationPhase: String, Codable, Sendable {
    case checkingCache
    case listing
    case downloading
    case compiling
    case loading
    case ready
}

public struct ModelPreparationProgress: Codable, Equatable, Sendable {
    public var phase: ModelPreparationPhase
    public var fractionCompleted: Double?
    public var detail: String

    public init(
        phase: ModelPreparationPhase,
        fractionCompleted: Double? = nil,
        detail: String
    ) {
        self.phase = phase
        self.fractionCompleted = fractionCompleted.map { max(0, min($0, 1)) }
        self.detail = detail
    }
}

public enum OverlayTextAlignment: String, CaseIterable, Codable, Sendable, Identifiable {
    case leading
    case center
    case trailing

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .leading: "Left"
        case .center: "Center"
        case .trailing: "Right"
        }
    }

    public var cssValue: String {
        switch self {
        case .leading: "left"
        case .center: "center"
        case .trailing: "right"
        }
    }
}

public struct OverlayStyle: Codable, Equatable, Sendable {
    public static let lineRange = 1...4
    public static let fontSizeRange = 28...96
    public static let backgroundOpacityRange = 0.0...0.8
    public static let captionWidthRange = 0.2...1.0
    public static let positionXRange = 0.0...1.0
    public static let positionYRange = 0.0...1.0

    public var lineCount: Int
    public var fontSize: Int
    public var alignment: OverlayTextAlignment
    public var backgroundOpacity: Double
    /// Horizontal center of the caption box, as a fraction of canvas width (0 = left, 1 = right).
    public var positionX: Double
    /// Vertical anchor (bottom of box) as a fraction of canvas height (0 = top, 1 = bottom).
    public var positionY: Double
    /// Width of the caption viewport as a fraction of canvas width.
    public var captionWidth: Double

    public init(
        lineCount: Int = 2,
        fontSize: Int = 60,
        alignment: OverlayTextAlignment = .center,
        backgroundOpacity: Double = 0,
        positionX: Double = 0.5,
        positionY: Double = 0.94,
        captionWidth: Double = 0.70
    ) {
        self.lineCount = min(max(lineCount, Self.lineRange.lowerBound), Self.lineRange.upperBound)
        self.fontSize = min(max(fontSize, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
        self.alignment = alignment
        self.backgroundOpacity = min(
            max(backgroundOpacity.isFinite ? backgroundOpacity : 0, Self.backgroundOpacityRange.lowerBound),
            Self.backgroundOpacityRange.upperBound
        )
        self.positionX = min(max(positionX.isFinite ? positionX : 0.5, Self.positionXRange.lowerBound), Self.positionXRange.upperBound)
        self.positionY = min(max(positionY.isFinite ? positionY : 0.94, Self.positionYRange.lowerBound), Self.positionYRange.upperBound)
        self.captionWidth = min(max(captionWidth.isFinite ? captionWidth : 0.70, Self.captionWidthRange.lowerBound), Self.captionWidthRange.upperBound)
    }

    public var clamped: Self {
        Self(
            lineCount: lineCount,
            fontSize: fontSize,
            alignment: alignment,
            backgroundOpacity: backgroundOpacity,
            positionX: positionX,
            positionY: positionY,
            captionWidth: captionWidth
        )
    }
}

public enum SessionState: String, Codable, Sendable {
    case idle
    case loadingModel
    case ready
    case capturing
    case stopping
    case error
}

/// Immutable ownership wrapper for audio crossing concurrency domains.
public final class AudioChunk: @unchecked Sendable {
    public let buffer: AVAudioPCMBuffer
    public let duration: TimeInterval
    public let level: Float
    public let sequenceNumber: UInt64
    public let captureUptimeNanoseconds: UInt64

    public init(
        buffer: AVAudioPCMBuffer,
        level: Float = 0,
        sequenceNumber: UInt64 = 0,
        captureUptimeNanoseconds: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) {
        self.buffer = buffer
        self.duration = buffer.format.sampleRate > 0
            ? Double(buffer.frameLength) / buffer.format.sampleRate
            : 0
        self.level = max(0, min(level, 1))
        self.sequenceNumber = sequenceNumber
        self.captureUptimeNanoseconds = captureUptimeNanoseconds
    }
}

public struct TranscriptEvent: Codable, Equatable, Sendable {
    public var revision: Int
    public var state: SessionState
    public var committed: String
    public var partial: String
    public var displayText: String
    public var overlayCommitted: String
    public var overlayPartial: String
    public var overlayStyle: OverlayStyle
    public var droppedAudio: Int
    public var level: Float
    public var message: String?
    public var modelProgress: ModelPreparationProgress?

    public init(
        revision: Int = 0,
        state: SessionState = .idle,
        committed: String = "",
        partial: String = "",
        displayText: String = "",
        overlayCommitted: String = "",
        overlayPartial: String = "",
        overlayStyle: OverlayStyle = OverlayStyle(),
        droppedAudio: Int = 0,
        level: Float = 0,
        message: String? = nil,
        modelProgress: ModelPreparationProgress? = nil
    ) {
        self.revision = revision
        self.state = state
        self.committed = committed
        self.partial = partial
        self.displayText = displayText
        self.overlayCommitted = overlayCommitted
        self.overlayPartial = overlayPartial
        self.overlayStyle = overlayStyle.clamped
        self.droppedAudio = droppedAudio
        self.level = level
        self.message = message
        self.modelProgress = modelProgress
    }
}

public struct OverlaySnapshot: Codable, Equatable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case revision
        case state
        case committed
        case partial
        case style
        case cohost
        case cohostStyle
    }

    public var revision: Int
    public var state: SessionState
    public var committed: String
    public var partial: String
    public var style: OverlayStyle
    public var cohost: CoHostSnapshot?
    public var cohostStyle: CoHostStyle

    public init(event: TranscriptEvent) {
        revision = event.revision
        state = event.state
        committed = event.overlayCommitted
        partial = event.overlayPartial
        style = event.overlayStyle.clamped
        cohost = nil
        cohostStyle = CoHostStyle()
    }

    public init(event: TranscriptEvent, cohost: CoHostSnapshot?, cohostStyle: CoHostStyle) {
        revision = event.revision
        state = event.state
        committed = event.overlayCommitted
        partial = event.overlayPartial
        style = event.overlayStyle.clamped
        self.cohost = cohost
        self.cohostStyle = cohostStyle
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        revision = try container.decode(Int.self, forKey: .revision)
        state = try container.decode(SessionState.self, forKey: .state)
        committed = try container.decode(String.self, forKey: .committed)
        partial = try container.decode(String.self, forKey: .partial)
        style = try container.decode(OverlayStyle.self, forKey: .style)
        cohost = try container.decodeIfPresent(CoHostSnapshot.self, forKey: .cohost)
        cohostStyle = try container.decodeIfPresent(CoHostStyle.self, forKey: .cohostStyle)
            ?? CoHostStyle()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Transcript and health responses intentionally retain the original
        // five-field contract. Co-host data has its own SSE event and is only
        // included when this snapshot explicitly carries a co-host payload.
        try container.encode(revision, forKey: .revision)
        try container.encode(state, forKey: .state)
        try container.encode(committed, forKey: .committed)
        try container.encode(partial, forKey: .partial)
        try container.encode(style, forKey: .style)
        if let cohost {
            try container.encode(cohost, forKey: .cohost)
            try container.encode(cohostStyle, forKey: .cohostStyle)
        }
    }
}

public struct RecognitionUpdate: Equatable, Sendable {
    public var partial: String?
    public var committed: String?

    public init(partial: String? = nil, committed: String? = nil) {
        self.partial = partial
        self.committed = committed
    }
}
