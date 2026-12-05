import XCTest
@testable import DictationCore

final class PidginEnglishTests: XCTestCase {
    func testLooksLikePidgin() {
        XCTAssertTrue(PidginEnglish.looksLikePidgin("how you dey"))
        XCTAssertTrue(PidginEnglish.looksLikePidgin("Abeg come now"))
        XCTAssertTrue(PidginEnglish.looksLikePidgin("No wahala, I dey come"))
        XCTAssertFalse(PidginEnglish.looksLikePidgin("I'll be there soon."))
        XCTAssertFalse(PidginEnglish.looksLikePidgin("The weather is nice today"))
    }

    func testRepairsCommonMishearings() {
        XCTAssertEqual(PidginEnglish.repair("how you day"), "how you dey")
        XCTAssertEqual(PidginEnglish.repair("what in happen"), "wetin happen")
        XCTAssertEqual(PidginEnglish.repair("a bag wait"), "abeg wait")
        XCTAssertTrue(PidginEnglish.repair("I they come").lowercased().contains("dey"))
    }

    func testCustomCorrectionsWin() {
        let custom = [VoiceCorrection(from: "day", to: "dey")]
        XCTAssertEqual(PidginEnglish.repair("good day my guy", custom: custom).lowercased().contains("dey"), true)
    }

    func testPhraseMapHasTheRequestedEntries() {
        var p: [String: String] = [:]
        for (k, v) in PidginEnglish.phrases { p[k.lowercased()] = v }
        XCTAssertGreaterThanOrEqual(PidginEnglish.phrases.count, 150)
        for key in ["how you dey", "no wahala", "wetin", "abeg", "i dey come", "e don do", "sabi", "una"] {
            XCTAssertNotNil(p[key], "missing phrase \(key)")
        }
        let out = PidginEnglish.toStandardEnglish("how you dey? no wahala")
        XCTAssertFalse(out.lowercased().contains("how you dey"))
        XCTAssertTrue(out.lowercased().contains("how are you") || out.lowercased().contains("no problem") || out.count >= 8)
    }

    func testRecognizerHintsIncludePidginAndCustom() {
        let hints = PidginEnglish.recognizerHints(
            custom: [VoiceCorrection(from: "my slangword", to: "dey alright")],
            personal: ["Chinedu"]
        )
        XCTAssertTrue(hints.contains { $0.lowercased() == "dey" })
        XCTAssertTrue(hints.contains { $0.lowercased() == "wetin" })
        XCTAssertTrue(hints.contains { $0.lowercased() == "abeg" })
        XCTAssertTrue(hints.contains { $0.lowercased().contains("slangword") || $0.lowercased().contains("alright") })
        XCTAssertTrue(hints.contains { $0 == "Chinedu" })
        XCTAssertLessThanOrEqual(hints.count, 180)
    }
}

final class VoiceMemoryTests: XCTestCase {
    func testLearnsWordsAndFrequentPhrases() {
        var m = VoiceMemory()
        m.noteUsed("How you dey my guy")
        m.noteUsed("How you dey my guy")
        XCTAssertTrue(m.words.contains { $0.lowercased() == "dey" } || m.phrases.keys.contains { $0.contains("dey") })
        XCTAssertTrue(m.frequentPhrases(minCount: 2).contains { $0.contains("how you dey") || $0.contains("you dey") })
    }

    func testNotesCorrection() {
        var m = VoiceMemory()
        m.noteCorrection(from: "how you day", to: "how you dey")
        XCTAssertEqual(m.corrections.first?.to.lowercased(), "how you dey")
        m.noteCorrection(from: "how you day", to: "how far")
        XCTAssertEqual(m.corrections.count, 1)
        XCTAssertEqual(m.corrections.first?.to, "how far")
    }

    func testStyleExamplesAndHints() {
        var m = VoiceMemory()
        m.noteUsed("I dey kampe")
        m.noteUsed("I dey kampe")
        m.noteCorrection(from: "I they come", to: "I dey come")
        XCTAssertFalse(m.styleExamples().isEmpty)
        XCTAssertFalse(m.hintStrings().isEmpty)
        XCTAssertFalse(m.isEmpty)
    }
}
