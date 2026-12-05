import XCTest
@testable import DictationCore

final class DictationAccumulatorTests: XCTestCase {
    func testGrowingPartialsReplaceEachOther() {
        var a = DictationAccumulator()
        a.partial("Hello")
        a.partial("Hello there")
        a.partial("Hello there how are you")
        XCTAssertEqual(a.text, "Hello there how are you")
    }

    func testEmptyPartialAfterSilenceKeepsText() {
        var a = DictationAccumulator()
        a.partial("I am on my way")
        a.partial("")
        a.partial("   ")
        XCTAssertEqual(a.text, "I am on my way")
    }

    func testRecognizerResetAfterPauseIsAppended() {
        var a = DictationAccumulator()
        a.partial("I am on my way home")
        a.partial("See")                 // new utterance after a pause, transcript restarted
        a.partial("See you soon")
        XCTAssertEqual(a.text, "I am on my way home See you soon")
    }

    func testSmallRevisionIsNotDuplicated() {
        var a = DictationAccumulator()
        a.partial("for tea people came")
        a.partial("forty people came")   // revision of the same words, slightly shorter
        XCTAssertEqual(a.text, "forty people came")
    }

    func testSegmentsAccumulateAcrossFinalsRestartsAndErrors() {
        var a = DictationAccumulator()
        a.partial("First part")
        a.endSegment(final: "First part.")       // isFinal
        a.partial("Second part")
        a.endSegment()                           // 50 s rollover / pause restart
        a.partial("Third")
        a.endSegment(final: nil)                 // error (e.g. no speech 1110)
        a.endSegment(final: "")                  // empty final after silence
        XCTAssertEqual(a.text, "First part. Second part Third")
    }

    func testShrinkingFinalDoesNotLoseWords() {
        var a = DictationAccumulator()
        a.partial("Can you send me the report today")
        a.endSegment(final: "")                  // final came back empty
        XCTAssertEqual(a.committed, "Can you send me the report today")
    }

    func testResetOnlyOnDoneOrCancel() {
        var a = DictationAccumulator()
        a.partial("Keep this")
        a.endSegment()
        XCTAssertFalse(a.isEmpty)
        a.reset()
        XCTAssertTrue(a.isEmpty)
    }
}

final class DictationOverlapTests: XCTestCase {
    func testOverlapAcrossSegmentsIsRemoved() {
        var a = DictationAccumulator()
        a.partial("I will see you at the")
        a.endSegment()
        a.partial("at the station tomorrow")
        XCTAssertEqual(a.text, "I will see you at the station tomorrow")
    }

    func testSingleWordRepeatIsKept() {
        var a = DictationAccumulator()
        a.partial("I said no")
        a.endSegment()
        a.partial("no way")
        XCTAssertEqual(a.text, "I said no no way")
    }
}

final class DictationPolishTests: XCTestCase {
    func testPolishKeepsEveryWordInOrder() {
        let raw = "um so i think we should um meet at the cafe tomorrow uh around noon what do you think"
        let out = DictationPolish.polish(raw)
        XCTAssertTrue(DictationPolish.sameWords(raw, out), out)
        XCTAssertEqual(DictationPolish.words(out),
                       ["so", "i", "think", "we", "should", "meet", "at", "the", "cafe", "tomorrow", "around", "noon", "what", "do", "you", "think"])
    }

    func testPolishFixesCapitalizationAndSpacing() {
        XCTAssertEqual(DictationPolish.polish("hello there , i am here . see you soon"),
                       "Hello there, I am here. See you soon.")
    }

    func testPolishRemovesOnlyFillers() {
        XCTAssertEqual(DictationPolish.polish("Um, I need, uh, two tickets."), "I need, two tickets.")
        XCTAssertEqual(DictationPolish.polish("Umbrella under the bridge"), "Umbrella under the bridge.")
    }

    func testPolishNeverChangesWords() {
        for raw in ["gonna wanna kinda", "their there they're", "I could of went", "its it's", "me and him went"] {
            XCTAssertTrue(DictationPolish.sameWords(raw, DictationPolish.polish(raw)), raw)
        }
    }

    func testSameWordsDetectsChanges() {
        XCTAssertFalse(DictationPolish.sameWords("I could of went", "I could have gone."))
        XCTAssertTrue(DictationPolish.sameWords("i could of went", "I could of went."))
    }
}
