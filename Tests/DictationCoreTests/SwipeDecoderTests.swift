import XCTest
@testable import DictationCore

final class SwipeDecoderTests: XCTestCase {
    static let decoder = SwipeDecoder(ranks: AutocorrectTests.ranks)
    let keys = SwipeDecoder.qwerty()

    /// A finger path through the word's keys: straight segments, 6 points each, with a little wobble
    /// and a deterministic random offset at every key (fingers never hit centres).
    func path(_ word: String, noise: Double = 0.0, seed: UInt64 = 1) -> [SwipePoint] {
        var rng = seed
        func rnd() -> Double { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Double(rng >> 33) / Double(1 << 31) - 0.5 }
        let centres = word.compactMap { keys[$0] }.map { SwipePoint($0.x + rnd() * noise, $0.y + rnd() * noise) }
        var out: [SwipePoint] = [centres[0]]
        for i in 1..<centres.count {
            let a = centres[i - 1], b = centres[i]
            for s in 1...6 {
                let t = Double(s) / 6
                out.append(SwipePoint(a.x + (b.x - a.x) * t + rnd() * noise * 0.3, a.y + (b.y - a.y) * t + rnd() * noise * 0.3))
            }
        }
        return out
    }

    func top(_ w: String, noise: Double = 0, seed: UInt64 = 1) -> [String] {
        Self.decoder.decode(path(w, noise: noise, seed: seed), keys: keys, keyWidth: 1)
    }

    func testCleanPathsDecodeToTheWord() {
        for w in ["hello", "world", "thanks", "keyboard", "great", "love", "tomorrow", "please", "really", "people", "about", "because", "you", "the", "and"] {
            XCTAssertEqual(top(w).first, w, "clean swipe of \(w): \(top(w))")
        }
    }

    func testNoisyPathsMostlyDecode() {
        let common = AutocorrectTests.ranks.filter { $0.value < 1500 && $0.key.count >= 3 && $0.key.allSatisfy { $0 >= "a" && $0 <= "z" } }.map(\.key).sorted()
        var hit1 = 0, hit4 = 0
        var misses: [String] = []
        for (i, w) in common.enumerated() {
            let r = top(w, noise: 0.5, seed: UInt64(i + 7))
            if r.first == w { hit1 += 1 } else { misses.append("\(w)->\(r.first ?? "-")") }
            if r.contains(w) { hit4 += 1 }
        }
        let a1 = Double(hit1) / Double(common.count), a4 = Double(hit4) / Double(common.count)
        print("SWIPE top1 \(a1) top4 \(a4) n=\(common.count) misses: \(misses.prefix(40))")
        XCTAssertGreaterThan(a1, 0.80)
        XCTAssertGreaterThan(a4, 0.93)
    }

    func testAlternativesAndEdgeCases() {
        XCTAssertEqual(Self.decoder.decode([], keys: keys, keyWidth: 1), [])
        XCTAssertLessThanOrEqual(top("thanks").count, 4)
        XCTAssertGreaterThan(Self.decoder.wordCount, 20_000)
        // to / too have the same path: the common one wins, the other is an alternative
        XCTAssertEqual(top("to").first, "to")
    }

    func testResample() {
        let r = SwipeDecoder.resample([SwipePoint(0, 0), SwipePoint(10, 0)], 11)
        XCTAssertEqual(r.count, 11)
        XCTAssertEqual(r[5].x, 5, accuracy: 1e-9)
        XCTAssertEqual(r[10].x, 10, accuracy: 1e-9)
    }
}
