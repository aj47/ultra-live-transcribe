import Foundation

public struct CoHostConfig: Codable, Equatable, Sendable {
    public static let defaultBaseURL = "http://localhost:20128/v1"
    public static let defaultModel = "cheapseek"
    public static let defaultInterval: TimeInterval = 30

    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var intervalSeconds: TimeInterval
    public var enabled: Bool

    public init(
        baseURL: String = CoHostConfig.defaultBaseURL,
        apiKey: String = "",
        model: String = CoHostConfig.defaultModel,
        intervalSeconds: TimeInterval = CoHostConfig.defaultInterval,
        enabled: Bool = false
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.intervalSeconds = max(10, intervalSeconds)
        self.enabled = enabled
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

    /// Horizontal left-edge of the panel as a fraction of canvas width.
    public var positionX: Double
    /// Vertical top-edge of the panel as a fraction of canvas height.
    public var positionY: Double
    public var visible: Bool

    public init(
        positionX: Double = 0.02,
        positionY: Double = 0.72,
        visible: Bool = true
    ) {
        self.positionX = min(max(positionX.isFinite ? positionX : 0.02, 0), 1)
        self.positionY = min(max(positionY.isFinite ? positionY : 0.72, 0), 1)
        self.visible = visible
    }
}
