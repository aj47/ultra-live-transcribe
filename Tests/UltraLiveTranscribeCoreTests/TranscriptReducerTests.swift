import XCTest
@testable import UltraLiveTranscribeCore

final class TranscriptReducerTests: XCTestCase {
    func testPartialReplacementAndCommit() {
        var reducer = TranscriptReducer(maximumCharacters: 100, overlayWordLimit: 8)

        XCTAssertTrue(reducer.updatePartial("hello   wor"))
        XCTAssertEqual(reducer.partial, "hello wor")
        XCTAssertTrue(reducer.updatePartial("hello world"))
        XCTAssertEqual(reducer.committed, "")

        XCTAssertTrue(reducer.commit())
        XCTAssertEqual(reducer.committed, "hello world")
        XCTAssertEqual(reducer.partial, "")
    }

    func testDuplicateCommitIsNotAppended() {
        var reducer = TranscriptReducer()
        reducer.commit("same phrase")
        reducer.commit("same phrase")
        XCTAssertEqual(reducer.committed, "same phrase")
    }

    func testTrimsOldestCompleteUtterances() {
        var reducer = TranscriptReducer(maximumCharacters: 12)
        reducer.commit("one two")
        reducer.commit("three four")
        reducer.commit("five six")
        XCTAssertLessThanOrEqual(reducer.committed.count, 12)
        XCTAssertEqual(reducer.committed, "five six")
    }

    func testOverlayKeepsLatestWords() {
        var reducer = TranscriptReducer(overlayWordLimit: 4)
        reducer.commit("one two three")
        reducer.updatePartial("four five six")
        XCTAssertEqual(reducer.displayText, "three four five six")
    }

    func testPartialIsBoundedToFourKiBOfUTF8() {
        var reducer = TranscriptReducer()
        reducer.updatePartial(String(repeating: "é", count: 5_000))
        XCTAssertLessThanOrEqual(reducer.partial.utf8.count, 4 * 1_024)
        XCTAssertFalse(reducer.partial.contains("�"))
    }

    func testFinalHistoryIsBoundedBySegmentsAndUTF8Bytes() {
        var reducer = TranscriptReducer()
        for index in 0..<2_000 {
            reducer.commit("segment \(index) " + String(repeating: "word ", count: 12))
        }
        XCTAssertLessThanOrEqual(reducer.utterances.count, 512)
        XCTAssertLessThanOrEqual(reducer.committed.utf8.count, 64 * 1_024)
    }

    func testLongSyntheticSoakStaysBounded() {
        var reducer = TranscriptReducer()
        for index in 0..<20_000 {
            reducer.updatePartial("live \(index) " + String(repeating: "partial ", count: index % 32))
            if index.isMultiple(of: 3) {
                reducer.commit("utterance \(index) " + String(repeating: "bounded ", count: 8))
            }
        }
        XCTAssertLessThanOrEqual(reducer.partial.utf8.count, 4 * 1_024)
        XCTAssertLessThanOrEqual(reducer.utterances.count, 512)
        XCTAssertLessThanOrEqual(reducer.committed.utf8.count, 64 * 1_024)
    }
}
