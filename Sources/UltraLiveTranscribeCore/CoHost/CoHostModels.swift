import Foundation

public struct CoHostConfig: Codable, Equatable, Sendable {
    public static let defaultBaseURL = "http://localhost:20128/v1"
    public static let legacyDefaultModel = "cheapseek"
    public static let defaultModel = legacyDefaultModel
    /// Model used by the previous cache-pinning experiment. Existing saved
    /// preferences using it return to the user's cheapseek combo.
    public static let previouslyPinnedModel = "openrouter/~deepseek/deepseek-v4-flash-latest"
    public static let defaultInterval: TimeInterval = 30
    public static let intervalRange = 10.0...600.0

    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var intervalSeconds: TimeInterval
    public var enabled: Bool
    /// Attaches a still of the main display to every analysis. Requires the
    /// Screen Recording permission; capture failures fall back to transcript-only.
    public var visionEnabled: Bool

    public init(
        baseURL: String = CoHostConfig.defaultBaseURL,
        apiKey: String = "",
        model: String = CoHostConfig.defaultModel,
        intervalSeconds: TimeInterval = CoHostConfig.defaultInterval,
        enabled: Bool = false,
        visionEnabled: Bool = true
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.visionEnabled = visionEnabled
        self.intervalSeconds = min(
            max(
                intervalSeconds.isFinite ? intervalSeconds : Self.defaultInterval,
                Self.intervalRange.lowerBound
            ),
            Self.intervalRange.upperBound
        )
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case baseURL
        case apiKey
        case model
        case intervalSeconds
        case enabled
        case visionEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let savedModel = try container.decodeIfPresent(String.self, forKey: .model) ?? Self.defaultModel
        let restoredModel = savedModel == Self.previouslyPinnedModel
            ? Self.defaultModel
            : savedModel
        self.init(
            baseURL: try container.decodeIfPresent(String.self, forKey: .baseURL) ?? Self.defaultBaseURL,
            apiKey: try container.decodeIfPresent(String.self, forKey: .apiKey) ?? "",
            model: restoredModel,
            intervalSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .intervalSeconds) ?? Self.defaultInterval,
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
            visionEnabled: try container.decodeIfPresent(Bool.self, forKey: .visionEnabled) ?? true
        )
    }
}

public struct CoHostSnapshot: Codable, Equatable, Sendable {
    public let id: String
    public let timestamp: Date
    public let topic: String
    public let summary: String
    public let question: String

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        topic: String,
        summary: String,
        question: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.topic = topic
        self.summary = summary
        self.question = question
    }
}

public struct CoHostStyle: Codable, Equatable, Sendable {
    public static let positionXRange = 0.0...1.0
    public static let positionYRange = 0.0...1.0
    public static let widthRange = 180.0...1280.0
    public static let heightRange = 60.0...720.0
    public static let fontSizeRange = 10.0...120.0

    /// Horizontal left-edge of the panel as a fraction of canvas width.
    public var positionX: Double
    /// Vertical top-edge of the panel as a fraction of canvas height.
    public var positionY: Double
    /// Width of the panel in overlay pixels.
    public var width: Double
    /// Height of the panel in overlay pixels.
    public var height: Double
    /// Co-host panel font size in overlay pixels.
    public var fontSize: Double
    public var visible: Bool

    public init(
        positionX: Double = 0.02,
        positionY: Double = 0.72,
        width: Double = 300,
        height: Double = 96,
        fontSize: Double = 12.5,
        visible: Bool = true
    ) {
        self.positionX = min(max(positionX.isFinite ? positionX : 0.02, 0), 1)
        self.positionY = min(max(positionY.isFinite ? positionY : 0.72, 0), 1)
        self.width = min(
            max(width.isFinite ? width : 300, Self.widthRange.lowerBound),
            Self.widthRange.upperBound
        )
        self.height = min(
            max(height.isFinite ? height : 96, Self.heightRange.lowerBound),
            Self.heightRange.upperBound
        )
        self.fontSize = min(
            max(fontSize.isFinite ? fontSize : 12.5, Self.fontSizeRange.lowerBound),
            Self.fontSizeRange.upperBound
        )
        self.visible = visible
    }

    private enum CodingKeys: String, CodingKey {
        case positionX
        case positionY
        case width
        case height
        case fontSize
        case visible
    }

    /// Decodes older saved preferences that predate panel sizing.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            positionX: try container.decodeIfPresent(Double.self, forKey: .positionX) ?? 0.02,
            positionY: try container.decodeIfPresent(Double.self, forKey: .positionY) ?? 0.72,
            width: try container.decodeIfPresent(Double.self, forKey: .width) ?? 300,
            height: try container.decodeIfPresent(Double.self, forKey: .height) ?? 96,
            fontSize: try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 12.5,
            visible: try container.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        )
    }
}
