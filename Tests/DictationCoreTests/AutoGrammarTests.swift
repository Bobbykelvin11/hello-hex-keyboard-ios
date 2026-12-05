import XCTest
@testable import DictationCore

final class AutoGrammarTests: XCTestCase {
    func testCapitalizeAndPronounI() {
        XCTAssertEqual(AutoGrammar.correct("hey there"), "Hey there")
        XCTAssertEqual(AutoGrammar.correct("i think i am late"), "I think I am late")
    }

    func testContractions() {
        XCTAssertEqual(AutoGrammar.correct("i dont know"), "I don't know")
        XCTAssertEqual(AutoGrammar.correct("its a date"), "It's a date")
        XCTAssertEqual(AutoGrammar.correct("lets go"), "Let's go")
        // possessive "its" is left alone
        XCTAssertEqual(AutoGrammar.correct("its color is red"), "Its color is red")
        // "ill" as sick is not turned into I'll
        XCTAssertEqual(AutoGrammar.correct("i feel ill today"), "I feel ill today")
    }

    func testHomophonesAndDoubles() {
        XCTAssertEqual(AutoGrammar.correct("their is a cat"), "There is a cat")
        XCTAssertEqual(AutoGrammar.correct("the the cat"), "The cat")
        // grammatical "had had" stays
        let t = AutoGrammar.correct("I had had enough")
        XCTAssertTrue(t.contains("had had"), t)
    }

    func testSubjectVerb() {
        XCTAssertEqual(AutoGrammar.correct("i is ready"), "I am ready")
        XCTAssertEqual(AutoGrammar.correct("they is here"), "They are here")
        XCTAssertEqual(AutoGrammar.correct("she are late"), "She is late")
    }

    func testDoesNotMangleSlang() {
        let slang = AutoGrammar.correct("gonna head out lol")
        XCTAssertTrue(slang.lowercased().contains("gonna"), slang)
        XCTAssertTrue(slang.lowercased().contains("lol"), slang)
        let wanna = AutoGrammar.correct("wanna go later")
        XCTAssertTrue(wanna.lowercased().contains("wanna"), wanna)
    }

    func testTargetSentenceOnTerminator() {
        let r = AutoGrammar.targetSentence(beforeCursor: "Hi. i dont know.", idleAfterSpace: false)
        XCTAssertEqual(r?.text, "i dont know.")
        XCTAssertEqual(r.map { AutoGrammar.correct($0.text) }, "I don't know.")
    }

    func testTargetSentenceIdleAfterSpace() {
        let r = AutoGrammar.targetSentence(beforeCursor: "i dont know ", idleAfterSpace: true)
        XCTAssertEqual(r?.text, "i dont know")
        XCTAssertEqual(r?.addPunct, true)
        XCTAssertNil(AutoGrammar.targetSentence(beforeCursor: "hel", idleAfterSpace: true), "mid-word must be ignored")
        XCTAssertNil(AutoGrammar.targetSentence(beforeCursor: "and ", idleAfterSpace: true), "one dangling word is not complete")
    }

    func testConservativeChange() {
        XCTAssertTrue(AutoGrammar.isConservativeChange("i dont know", "I don't know"))
        XCTAssertFalse(AutoGrammar.isConservativeChange("hey", "Hello there, I hope you are having a wonderful day."))
    }

    func testEndPunctuation() {
        XCTAssertEqual(AutoGrammar.correct("I am here", addEndPunctuation: true), "I am here.")
        XCTAssertEqual(AutoGrammar.correct("I am here?", addEndPunctuation: true), "I am here?")
    }
}
