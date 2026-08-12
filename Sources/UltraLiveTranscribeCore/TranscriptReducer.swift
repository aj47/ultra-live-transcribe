import Foundation

/// Bounded rolling transcript state. Limits are measured in UTF-8 bytes.
public struct TranscriptReducer: Sendable {
    public let maximumUTF8Bytes: Int
    public let maximumSegments: Int
    public let maximumPartialUTF8Bytes: Int
    public let overlayWordLimit: Int

    private(set) public var utterances: [String] = []
    private(set) public var partial = ""
    private(set) public var revision = 0

    public init(
        maximumUTF8Bytes: Int = 64 * 1_024,
        maximumSegments: Int = 512,
        maximumPartialUTF8Bytes: Int = 4 * 1_024,
        overlayWordLimit: Int = 16
    ) {
        self.maximumUTF8Bytes = max(1, maximumUTF8Bytes)
        self.maximumSegments = max(1, maximumSegments)
        self.maximumPartialUTF8Bytes = max(1, maximumPartialUTF8Bytes)
        self.overlayWordLimit = max(1, overlayWordLimit)
    }

    public init(maximumCharacters: Int, overlayWordLimit: Int = 16) {
        self.init(
            maximumUTF8Bytes: maximumCharacters,
            maximumSegments: 512,
            maximumPartialUTF8Bytes: min(4 * 1_024, max(1, maximumCharacters)),
            overlayWordLimit: overlayWordLimit
        )
    }

    public var committed: String { utterances.joined(separator: " ") }

    public var displayText: String {
        [overlayCommitted, overlayPartial].filter { !$0.isEmpty }.joined(separator: " ")
    }

    public var overlayPartial: String {
        partial.split(whereSeparator: \Character.isWhitespace)
            .suffix(overlayWordLimit)
            .joined(separator: " ")
    }

    public var overlayCommitted: String {
        let partialCount = overlayPartial.split(whereSeparator: \Character.isWhitespace).count
        let remaining = max(0, overlayWordLimit - partialCount)
        guard remaining > 0 else { return "" }
        return committed.split(whereSeparator: \Character.isWhitespace)
            .suffix(remaining)
            .joined(separator: " ")
    }

    public var committedUTF8Count: Int {
        guard !utterances.isEmpty else { return 0 }
        return utterances.reduce(utterances.count - 1) { $0 + $1.utf8.count }
    }

    @discardableResult
    public mutating func updatePartial(_ text: String) -> Bool {
        let normalized = Self.suffixUTF8(
            Self.normalize(text),
            maximumBytes: maximumPartialUTF8Bytes
        )
        guard normalized != partial else { return false }
        partial = normalized
        revision &+= 1
        return true
    }

    @discardableResult
    public mutating func clearPartial() -> Bool {
        guard !partial.isEmpty else { return false }
        partial = ""
        revision &+= 1
        return true
    }

    @discardableResult
    public mutating func commit(_ text: String? = nil) -> Bool {
        let normalized = Self.suffixUTF8(
            Self.normalize(text ?? partial),
            maximumBytes: maximumUTF8Bytes
        )
        guard !normalized.isEmpty else { return clearPartial() }

        let appended = utterances.last != normalized
        if appended { utterances.append(normalized) }
        let clearedPartial = !partial.isEmpty
        partial = ""
        trimToLimits()
        if appended || clearedPartial {
            revision &+= 1
            return true
        }
        return false
    }

    public mutating func clear() {
        utterances.removeAll(keepingCapacity: true)
        partial = ""
        revision &+= 1
    }

    private mutating func trimToLimits() {
        if utterances.count > maximumSegments {
            utterances.removeFirst(utterances.count - maximumSegments)
        }
        while utterances.count > 1, committedUTF8Count > maximumUTF8Bytes {
            utterances.removeFirst()
        }
        if utterances.count == 1, committedUTF8Count > maximumUTF8Bytes {
            utterances[0] = Self.suffixUTF8(
                utterances[0],
                maximumBytes: maximumUTF8Bytes
            )
        }
    }

    private static func normalize(_ text: String) -> String {
        text.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
    }

    private static func suffixUTF8(_ text: String, maximumBytes: Int) -> String {
        guard text.utf8.count > maximumBytes else { return text }
        let bytes = Array(text.utf8.suffix(maximumBytes))
        var firstScalarByte = 0
        while firstScalarByte < bytes.count,
              (bytes[firstScalarByte] & 0b1100_0000) == 0b1000_0000 {
            firstScalarByte += 1
        }
        guard firstScalarByte < bytes.count else { return "" }
        return String(decoding: bytes[firstScalarByte...], as: UTF8.self)
    }
}
