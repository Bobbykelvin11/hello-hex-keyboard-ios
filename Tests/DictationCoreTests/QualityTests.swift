import XCTest
@testable import DictationCore

final class OutputGuardTests: XCTestCase {
    func testStripsPreamblesQuotesAndNotes() {
        XCTAssertEqual(OutputGuard.stripMeta("Here is the corrected text:\n\"I don't know what you mean.\""), "I don't know what you mean.")
        XCTAssertEqual(OutputGuard.stripMeta("Sure! Here's a reply:\n\nSee you at 5.\n\nLet me know if you want changes."), "See you at 5.")
        XCTAssertEqual(OutputGuard.stripMeta("Corrected: I am here."), "I am here.")
        XCTAssertEqual(OutputGuard.stripMeta("**Thanks for coming.**"), "Thanks for coming.")
        XCTAssertEqual(OutputGuard.stripMeta("Dear Ada:\nThanks for the books."), "Dear Ada:\nThanks for the books.")   // real text kept
    }

    func testRejectsEmptyRefusalNonEnglishAndOffTopic() {
        XCTAssertFalse(OutputGuard.acceptable("", input: "hi", kind: .rewrite))
        XCTAssertFalse(OutputGuard.acceptable("I'm sorry, but I can't help with that.", input: "fix this", kind: .rewrite))
        XCTAssertFalse(OutputGuard.acceptable("Привет, как дела у тебя сегодня", input: "hello how are you today", kind: .rewrite))
        XCTAssertTrue(OutputGuard.acceptable("Bonjour, comment ça va ?", input: "hello how are you", kind: .translate))
        XCTAssertFalse(OutputGuard.acceptable("The weather in Paris is lovely in spring.",
                                               input: "please send the invoice for the plumbing repairs by friday", kind: .rewrite))
        XCTAssertTrue(OutputGuard.acceptable("Please send the plumbing repair invoice by Friday.",
                                              input: "pls send the invoice for the plumbing repairs by friday", kind: .rewrite))
    }

    func testVoiceCleanMustKeepTheWords() {
        XCTAssertTrue(OutputGuard.acceptable("I am coming to the office now.", input: "i dey come office now", kind: .clean))
        XCTAssertFalse(OutputGuard.acceptable("Sure, I can help you get to the office. What time works?", input: "i dey come office now abeg wait", kind: .clean))
    }

    func testTemperaturesPerTool() {
        XCTAssertLessThan(OutputGuard.temperature(for: "fixGrammar"), OutputGuard.temperature(for: "reply"))
        XCTAssertLessThan(OutputGuard.temperature(for: "translate"), OutputGuard.temperature(for: "compose"))
    }

    func testAgainAsksForADifferentVersion() {
        let m = RecentOutputs()
        XCTAssertEqual(m.variationNote(tool: "paraphrase", input: "hi there"), "")
        m.remember(tool: "paraphrase", input: "hi there", output: "Hello there!")
        XCTAssertTrue(m.variationNote(tool: "paraphrase", input: "Hi there ").contains("Hello there!"))
        XCTAssertTrue(m.isRepeat(tool: "paraphrase", input: "hi there", output: "hello there"))
        XCTAssertFalse(m.isRepeat(tool: "paraphrase", input: "hi there", output: "Hey, how are you?"))
    }

    func testTaskPromptsDemandOnlyTheResult() {
        let p = AITask.paraphrase("see you tmrw").prompts
        XCTAssertTrue(p.system.contains("Return ONLY the finished text"))
        XCTAssertTrue(p.user.contains("see you tmrw"))
        XCTAssertEqual(AITask.checkGrammar("x").guardKind, .rewrite)
    }
}

final class VoiceQualityTests: XCTestCase {
    func testLocalCleanPunctuatesAndCapitalizes() {
        let out = VoiceText.localClean("um i am coming home now")
        XCTAssertTrue(out.hasPrefix("I"))
        XCTAssertTrue(out.hasSuffix(".") || out.hasSuffix("!") || out.hasSuffix("?"))
        XCTAssertFalse(out.lowercased().contains("um "))
    }

    func testHintsPutYourWordsFirstAndCapAt100() {
        let mine = (0..<10).map { "Name\($0)" }
        let hints = PidginEnglish.recognizerHints(custom: [], personal: mine)
        XCTAssertEqual(Array(hints.prefix(10)), mine)
        XCTAssertLessThanOrEqual(hints.count, 100)
        XCTAssertTrue(hints.contains("wahala"))
    }

    /// ✓ after dictation replaces the field: no old text, no raw words, the clean text exactly once.
    func testVoiceReplacesWholeFieldWithoutDuplicates() {
        let f = FakeField("Hello there i dey come office now")       // old text + raw live words
        let next = VoiceText.finalField(field: f.text, raw: "i dey come office now", cleaned: "I am coming to the office now.", replaceWhole: true)
        FieldWriter.replaceAll(f, with: next)
        XCTAssertEqual(f.text, "I am coming to the office now.")
        XCTAssertEqual(f.text.components(separatedBy: "office").count - 1, 1)
    }

    func testDictatedPartOnlyModeSwapsInPlace() {
        let field = "Hello there, i dey come office now"
        let out = VoiceText.finalField(field: field, raw: "i dey come office now", cleaned: "I am coming to the office now.", replaceWhole: false)
        XCTAssertEqual(out, "Hello there, I am coming to the office now.")
        // raw words already gone and clean text present: never added twice
        let again = VoiceText.finalField(field: out, raw: "zzz", cleaned: "I am coming to the office now.", replaceWhole: false)
        XCTAssertEqual(again, out)
    }
}

final class TypingAwareAutocorrectTests: XCTestCase {
    func testNeighbourKeyCostsLess() {
        XCTAssertLessThan(SpellCore.keyDistance("wprk", "work"), SpellCore.keyDistance("wzrk", "work"))
        XCTAssertLessThan(SpellCore.keyDistance("helo", "hello"), 0.8)          // missed double letter
        XCTAssertLessThan(SpellCore.keyDistance("teh", "the"), 1.0)            // swap
        XCTAssertEqual(SpellCore.keyDistance("same", "same"), 0)
    }

    func testTwoSlipGuessForFiveLetterWord() {
        let ranks = ["thanks": 500, "thinks": 3000]
        // "thnaks" is a swap; guesses from the system spell checker are ranked by typing distance + frequency
        XCTAssertEqual(SpellCore.best(for: "thnaks", rank: { ranks[$0] }, guesses: ["thinks", "thanks"]), "thanks")
        XCTAssertEqual(SpellCore.best(for: "becsue", rank: { ["because": 300][$0] }, guesses: ["because"]), "because")
    }
}
