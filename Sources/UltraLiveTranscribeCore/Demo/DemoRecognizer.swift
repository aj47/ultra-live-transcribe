import Foundation

public actor DemoRecognizer: StreamingRecognizer {
    private let phrases = [
        "Welcome back everyone",
        "today we are testing truly live captions",
        "the words arrive as I speak",
        "and the overlay stays light enough for a busy stream",
    ]
    private var phraseIndex = 0
    private var wordIndex = 0
    private var prepared = false

    public init() {}

    public func prepare(preset _: LatencyPreset) async throws {
        prepared = true
    }

    public func consume(_ chunk: AudioChunk) async throws -> RecognitionUpdate {
        guard prepared else { throw LiveTranscriptionError.model("Demo recognizer is not ready.") }
        let words = phrases[phraseIndex].split(separator: " ").map(String.init)
        wordIndex = min(wordIndex + 1, words.count)
        let partial = words.prefix(wordIndex).joined(separator: " ")
        if wordIndex == words.count {
            phraseIndex = (phraseIndex + 1) % phrases.count
            wordIndex = 0
            return RecognitionUpdate(partial: "", committed: partial + ".")
        }
        return RecognitionUpdate(partial: partial)
    }

    public func finish() async throws -> String {
        guard wordIndex > 0 else { return "" }
        let words = phrases[phraseIndex].split(separator: " ").prefix(wordIndex)
        wordIndex = 0
        return words.joined(separator: " ")
    }

    public func reset() async {
        wordIndex = 0
    }

    public func shutdown() async {
        prepared = false
        wordIndex = 0
    }
}
