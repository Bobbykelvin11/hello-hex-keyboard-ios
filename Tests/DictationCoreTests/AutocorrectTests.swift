import XCTest
@testable import DictationCore

/// Autocorrect behaviour on common typos (the same SpellCore the keyboard uses).
final class AutocorrectTests: XCTestCase {
    /// Real bundled frequency list (Shared/words_en.txt), rank = line number.
    static let ranks: [String: Int] = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/words_en.txt")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var d: [String: Int] = [:]
        for (i, w) in text.split(separator: "\n").enumerated() where d[String(w)] == nil { d[String(w)] = i }
        return d
    }()

    func fix(_ w: String, sentenceStart: Bool = false) -> String? {
        if let q = SpellCore.quickFix(w) { return q }
        guard SpellCore.eligible(w, sentenceStart: sentenceStart) else { return nil }
        if let r = Self.ranks[w.lowercased()], r < 22000 { return nil }
        return SpellCore.best(for: w, rank: { Self.ranks[$0] })
    }

    func testWordListLoaded() { XCTAssertGreaterThan(Self.ranks.count, 25_000) }

    func testCommonTypos() {
        let cases: [(String, String)] = [
            ("teh", "the"), ("recieve", "receive"), ("becuase", "because"), ("wierd", "weird"),
            ("adn", "and"), ("im", "I'm"), ("dont", "don't"), ("thier", "their"), ("alot", "a lot"),
            ("tomorow", "tomorrow"), ("i", "I"), ("cant", "can't"), ("didnt", "didn't"),
        ]
        for (typo, want) in cases { XCTAssertEqual(fix(typo), want, typo) }
    }

    func testDictionaryCandidates() {
        // not in the quick table: found by edit distance + frequency
        XCTAssertEqual(fix("wrok"), "work")
        XCTAssertEqual(fix("thnaks"), "thanks")
        XCTAssertEqual(fix("pleese"), "please")
        XCTAssertEqual(fix("helo"), "hello")
        XCTAssertEqual(fix("realy"), "really")
        XCTAssertEqual(fix("finaly"), "finally")
    }

    func testCaseIsKept() {
        XCTAssertEqual(fix("Teh", sentenceStart: true), "The")
        XCTAssertEqual(fix("Becuase", sentenceStart: true), "Because")
        XCTAssertEqual(fix("Dont", sentenceStart: true), "Don't")
    }

    func testNeverTouched() {
        XCTAssertNil(fix("the"))
        XCTAssertNil(fix("NASA"))                       // acronym
        XCTAssertNil(fix("Jonathon"))                   // name mid-sentence
        XCTAssertNil(fix("iPhone"))
        XCTAssertNil(fix("ok"))                         // too short
    }

    func testEmojiSuggestions() {
        XCTAssertEqual(SpellCore.emojiFor["love"], "❤️")
        XCTAssertEqual(SpellCore.emojiFor["haha"], "😂")
    }
}
