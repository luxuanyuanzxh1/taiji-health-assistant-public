import XCTest
@testable import TaijiVoice

final class SpeechBoundaryTests: XCTestCase {
    func testPauseAfterShortSpeechAndResetPauseWhenSpeechResumes() {
        var turn = SpeechBoundary()
        for _ in 0..<40 { turn.observe(0.1) }
        XCTAssertFalse(turn.isComplete)
        for _ in 0..<3 { turn.observe(0.8) }
        XCTAssertTrue(turn.hasSpeech)
        for _ in 0..<27 { turn.observe(0.1) }
        XCTAssertFalse(turn.isComplete)
        turn.observe(0.8)
        for _ in 0..<27 { turn.observe(0.1) }
        XCTAssertFalse(turn.isComplete)
        turn.observe(0.1)
        XCTAssertTrue(turn.isComplete)
    }

    func testIsolatedClicksDoNotStartSpeech() {
        var turn = SpeechBoundary()
        for _ in 0..<30 {
            turn.observe(0.9); turn.observe(0.9); turn.observe(0.1)
        }
        XCTAssertFalse(turn.hasSpeech)
        XCTAssertFalse(turn.isComplete)
    }
}
