import XCTest
@testable import DictationCore

final class HexVoiceTests: XCTestCase {
    func testSpokenPunctuation() {
        XCTAssertEqual(HexVoice.applySpokenPunctuation("see you comma then period"), "see you, then.")
        XCTAssertEqual(HexVoice.applySpokenPunctuation("are you coming question mark"), "are you coming?")
    }
    func testSelfCorrection() {
        XCTAssertEqual(HexVoice.applySelfCorrections("Friday at 3pm, actually 4pm"), "Friday at 4pm")
        XCTAssertEqual(HexVoice.applySelfCorrections("I I think so"), "I think so")
        XCTAssertEqual(HexVoice.applySelfCorrections("I had had enough"), "I had had enough")
    }
    func testNumberedList() {
        let out = HexVoice.numberedList("my plan first buy milk second call mum third pay rent")
        XCTAssertEqual(out, "My plan:\n1. Buy milk\n2. Call mum\n3. Pay rent")
        XCTAssertNil(HexVoice.numberedList("first time here"))
    }
    func testReplacements() {
        XCTAssertEqual(HexVoice.applyReplacements("push to jet hub now", [VoiceCorrection(from: "jet hub", to: "GitHub")]), "push to GitHub now")
    }
    func testNotes() {
        XCTAssertEqual(HexVoice.localNotes("buy milk. call mum"), "• Buy milk\n• Call mum")
    }
}
