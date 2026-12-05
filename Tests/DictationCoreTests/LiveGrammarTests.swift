import XCTest
@testable import DictationCore

final class LiveGrammarTests: XCTestCase {
    private func fixed(_ s: String) -> String { LiveGrammar.applyAll(LiveGrammar.check(s, typingTail: false), to: s) }

    func testArticlesAndI() {
        XCTAssertEqual(fixed("I saw a apple and an car."), "I saw an apple and a car.")
        XCTAssertEqual(fixed("It was an university and a hour."), "It was a university and an hour.")
        XCTAssertEqual(fixed("Yes i think i'm ready."), "Yes I think I'm ready.")
        XCTAssertEqual(fixed("I.e. this stays."), "I.e. this stays.")
    }

    func testHomophones() {
        XCTAssertEqual(fixed("Its a good day."), "It's a good day.")
        XCTAssertEqual(fixed("The dog wagged it's own tail."), "The dog wagged its own tail.")
        XCTAssertEqual(fixed("Your welcome."), "You're welcome.")
        XCTAssertEqual(fixed("Is this you're car?"), "Is this your car?")
        XCTAssertEqual(fixed("Their going home."), "They're going home.")
        XCTAssertEqual(fixed("Their is a problem."), "There is a problem.")
        XCTAssertEqual(fixed("I love there house."), "I love their house.")
    }

    func testAgreementAndRepeats() {
        XCTAssertEqual(fixed("He don't know."), "He doesn't know.")
        XCTAssertEqual(fixed("They was late."), "They were late.")
        XCTAssertEqual(fixed("We is here."), "We are here.")
        XCTAssertEqual(fixed("Today she have a car."), "Today she has a car.")
        XCTAssertEqual(fixed("Does she have a car?"), "Does she have a car?")
        XCTAssertEqual(fixed("I saw the the man."), "I saw the man.")
        XCTAssertEqual(fixed("Bye bye."), "Bye bye.")
    }

    func testCapitalsSpacesApostrophes() {
        XCTAssertEqual(fixed("hello. how are you? fine"), "Hello. How are you? Fine")
        XCTAssertEqual(fixed("I dont know and im tired."), "I don't know and I'm tired.")
        XCTAssertEqual(fixed("Hello  there ,friend."), "Hello there, friend.")
        XCTAssertEqual(fixed("Call Dr. smith now."), "Call Dr. smith now.")
        XCTAssertEqual(fixed("See e.g. this."), "See e.g. this.")
    }

    func testNigerianEnglish() {
        XCTAssertEqual(fixed("Please borrow me your pen."), "Please lend me your pen.")
        XCTAssertEqual(fixed("We will discuss about it next tomorrow."), "We will discuss it the day after tomorrow.")
        XCTAssertEqual(fixed("Abeg pick my call."), "Please answer my call.")
        XCTAssertEqual(fixed("You can be able to come."), "You can come.")
        XCTAssertEqual(fixed("I saw him yesterday night."), "I saw him last night.")
        XCTAssertEqual(fixed("He was on the light."), "He was on the light.")
        XCTAssertEqual(fixed("Please on the light."), "Please turn on the light.")
    }

    func testTypingTailAndKinds() {
        // the word still being typed is left alone
        XCTAssertTrue(LiveGrammar.check("hello its", typingTail: true).allSatisfy { $0.original != "its" })
        let iss = LiveGrammar.check("i dont know ", typingTail: true)
        XCTAssertTrue(iss.contains { $0.original == "i" && $0.replacement == "I" })
        XCTAssertTrue(iss.contains { $0.original == "dont" && $0.replacement == "don't" })
        XCTAssertTrue(LiveGrammar.check("abeg come ").contains { $0.kind == .clarity })
        // not at the document start: no capital for the first word
        XCTAssertTrue(LiveGrammar.check("hello there ", atStart: false).isEmpty)
    }

    func testFixAllAddsEndPunctuation() {
        XCTAssertEqual(LiveGrammar.fixAll("i dont know what your saying"), "I don't know what you're saying.")
        XCTAssertEqual(LiveGrammar.fixAll("how are you doing today"), "How are you doing today?")
        XCTAssertEqual(LiveGrammar.fixAll("Hi"), "Hi")
    }

    func testApplyRefusesStaleRange() {
        let iss = LiveGrammar.check("its a test", typingTail: false)
        XCTAssertFalse(iss.isEmpty)
        XCTAssertEqual(LiveGrammar.apply(iss[0], to: "XYZ a test"), "XYZ a test")
    }

    func testUserBigrams() {
        let suite = "hh.test.\(UUID().uuidString)"
        let b = UserBigrams()
        b.defaults = UserDefaults(suiteName: suite)!
        for _ in 0..<3 { b.record("see", "you") }
        b.record("see", "it")
        XCTAssertEqual(b.next("see"), ["you"])
        XCTAssertEqual(b.next("See", min: 1), ["you", "it"])
        XCTAssertEqual(UserBigrams.merge(learned: ["you"], base: ["You", "the", "it", "a"]), ["you", "the", "it"])
    }
}
