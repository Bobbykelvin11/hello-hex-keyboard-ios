import XCTest
@testable import DictationCore

/// The while-you-type path: the keyboard re-decodes the raw letters after every key.
final class LiveCorrectTests: XCTestCase {
    static let ranks = AutocorrectTests.ranks
    static let index = PrefixIndex(ranks: ranks)

    func live(_ raw: String, start: Bool = false) -> String? {
        LiveCorrect.decode(raw, sentenceStart: start, index: Self.index, rank: { Self.ranks[$0] })
    }

    /// What the field shows after typing `word` one letter at a time.
    func typeLive(_ word: String, start: Bool = false) -> (shown: String, steps: [String]) {
        var raw = "", shown = "", steps: [String] = []
        for ch in word {
            raw.append(ch)
            shown = live(raw, start: start) ?? raw
            steps.append(shown)
        }
        return (shown, steps)
    }

    func testFixesAsYouType() {
        XCTAssertEqual(live("teh"), "the")                 // fixed as soon as the h is typed
        XCTAssertEqual(live("dont"), "don't")
        XCTAssertEqual(live("adn"), "and")
        XCTAssertEqual(live("thier"), "their")
        XCTAssertEqual(typeLive("recieve").shown, "receive")
        XCTAssertTrue(typeLive("recieve").steps.contains("recei"))   // fixed mid-word
        XCTAssertEqual(typeLive("becuase").shown, "because")
        XCTAssertEqual(typeLive("wierd").shown, "weird")
        XCTAssertEqual(typeLive("tomorow").shown, "tomorrow")
        XCTAssertEqual(typeLive("alot").shown, "a lot")
    }

    func testNeverBreaksRealWordsOrPrefixes() {
        for w in ["the", "there", "their", "hello", "canteen", "image", "immediately", "recipe", "wired", "weird",
                  "because", "receive", "beautiful", "tomorrow", "and", "android", "with", "within", "about", "people"] {
            let t = typeLive(w)
            XCTAssertEqual(t.shown, w, "\(w) became \(t.shown) via \(t.steps)")
        }
        XCTAssertNil(live("didn"))        // about to type the apostrophe
        XCTAssertNil(live("im"))          // "im" could be "image": fixed at space instead
        XCTAssertNil(live("Jonathon"))    // a name mid-sentence
        XCTAssertNil(live("NASA"))
        XCTAssertNil(live("iPhone"))
    }

    func testCommonWordsNeverChangeWhileTyped() {
        // the 8,000 most common words, typed letter by letter, must show exactly what was typed
        // (apart from apostrophe expansions like dont -> don't)
        let words = Self.ranks.filter { $0.value < 8000 }.keys.filter { $0.count >= 3 && $0.allSatisfy { $0.isASCII && $0.isLetter } }
        var changed: [String] = []
        for w in words where SpellCore.contractions[w] == nil && SpellCore.typos[w] == nil {
            let t = typeLive(w)
            if zip(t.steps, w.indices).contains(where: { $0.0 != String(w[...$0.1]) }) { changed.append(w) }
        }
        XCTAssertEqual(changed, [], "changed while typing: \(changed.prefix(20))")
    }

    func testSentenceCapital() {
        XCTAssertEqual(live("hello", start: true), "Hello")
        XCTAssertEqual(live("teh", start: true), "The")
        XCTAssertEqual(live("h", start: true), "H")
        XCTAssertNil(live("Hello", start: true))
    }
}
