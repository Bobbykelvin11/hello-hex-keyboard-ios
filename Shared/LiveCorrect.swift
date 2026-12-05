import Foundation

/// Sorted word list for fast "is this a valid start of a word?" questions (binary search).
struct PrefixIndex {
    private let words: [String]
    private let ranks: [Int]

    init(ranks dict: [String: Int]) {
        let sorted = dict.sorted { $0.key < $1.key }
        words = sorted.map(\.key)
        ranks = sorted.map(\.value)
    }

    var isEmpty: Bool { words.isEmpty }

    private func lowerBound(_ p: String) -> Int {
        var lo = 0, hi = words.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if words[mid] < p { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// True if any word starts with `p` (one binary search).
    func hasPrefix(_ p: String) -> Bool {
        let i = lowerBound(p)
        return i < words.count && words[i].hasPrefix(p)
    }

    /// The most common word that starts with `p` and is longer than it (for completions).
    func bestCompletion(_ p: String, limit: Int = 4000) -> (word: String, rank: Int)? {
        var i = lowerBound(p)
        var best: (word: String, rank: Int)?
        var seen = 0
        while i < words.count, words[i].hasPrefix(p), seen < limit {
            if words[i].count > p.count, best == nil || ranks[i] < best!.rank { best = (words[i], ranks[i]) }
            i += 1
            seen += 1
        }
        return best
    }

    /// Best (lowest) frequency rank of any word starting with `p` (including `p` itself unless `strict`).
    func bestRank(_ p: String, strict: Bool = false, limit: Int = 4000) -> Int? {
        var i = lowerBound(p)
        var best: Int?
        var seen = 0
        while i < words.count, words[i].hasPrefix(p), seen < limit {
            if !(strict && words[i].count == p.count), best == nil || ranks[i] < best! { best = ranks[i] }
            i += 1
            seen += 1
        }
        return best
    }
}

/// Live autocorrect: corrects the word WHILE it is typed.
///
/// The keyboard keeps the raw letters you actually typed and re-decodes the whole raw word after
/// every key, so an early guess is repaired by later letters ("cant" -> "can't" -> "canteen").
/// It is conservative: anything that is a real word or the start of a common word is left alone.
enum LiveCorrect {
    /// Prefixes whose best completion is rarer than this don't count as "valid" (tehran, thierry).
    static let prefixRank = 15_000
    /// A table typo is only fixed mid-word when no common longer word starts with it ("im" -> image).
    static let tableBlockRank = 8_000

    /// Same candidates as SpellCore.edits1 (same order and flags), minus those that cannot be the start
    /// of any word: an edit at position i keeps letters 0..<i, so if those already start no word the
    /// candidate is skipped without a lookup. Results are identical; ~5-10x less work.
    static func prunedEdits(_ w: String, index: PrefixIndex) -> [(String, Bool)] {
        let c = Array(w)
        var k = 0                                    // letters 0..<k start some word
        while k < c.count, index.hasPrefix(String(c[0...k])) { k += 1 }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        var out: [(String, Bool)] = []
        out.reserveCapacity(60 * (k + 1))
        for i in 0..<c.count where i <= k {
            var d = c; d.remove(at: i); out.append((String(d), false))
            if i + 1 < c.count { var t = c; t.swapAt(i, i + 1); out.append((String(t), true)) }
            for a in alphabet where a != c[i] {
                var r = c; r[i] = a
                out.append((String(r), SpellCore.neighbours[c[i]]?.contains(a) ?? false))
            }
        }
        for i in 0...c.count where i <= k {
            for a in alphabet {
                var n = c; n.insert(a, at: i)
                let doubled = (i > 0 && c[i - 1] == a) || (i < c.count && c[i] == a)
                out.append((String(n), doubled))
            }
        }
        return out
    }

    /// Returns what the current word should show, or nil to leave the raw letters as typed.
    static func decode(_ raw: String, sentenceStart: Bool, index: PrefixIndex, rank: (String) -> Int?, pruned: Bool = true) -> String? {
        guard !raw.isEmpty, raw.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        if let f = raw.first, f.isUppercase, !sentenceStart, raw.count > 1 { return nil }   // names
        if raw.count > 1 && raw == raw.uppercased() { return nil }                            // acronyms
        if raw.dropFirst().contains(where: { $0.isUppercase }) { return nil }                 // iPhone
        let lower = raw.lowercased()
        func valid(_ s: String) -> Bool { (index.bestRank(s) ?? Int.max) < prefixRank || rank(s) != nil }
        func capped(_ s: String) -> String {
            guard sentenceStart, let f = s.first, f.isLowercase else { return s }
            return s.prefix(1).uppercased() + s.dropFirst()
        }

        if raw.count >= 3 {
            // 1. well-known typos / missing apostrophes, unless a common word starts this way
            // ("didn" is left alone: you may be about to type the apostrophe yourself)
            if let fix = SpellCore.typos[lower] ?? SpellCore.contractions[lower], !fix.lowercased().hasPrefix(lower + "'") {
                if (index.bestRank(lower, strict: true) ?? Int.max) >= tableBlockRank {
                    return capped(SpellCore.matchCase(fix, like: raw))
                }
            }
            // 2. a real word or the start of one: never touch it
            if !valid(lower) {
                // 3. one slip away from the start of a common word: transposed letters, a neighbouring key,
                //    a doubled or missed letter. Pick the most likely; give up when it's a close call.
                var scored: [(String, Int)] = []
                for (cand, adj) in (pruned ? prunedEdits(lower, index: index) : SpellCore.edits1(lower)) {
                    guard let r = index.bestRank(cand), r < prefixRank else { continue }
                    var score = r
                    if !adj { score += 3_000 }
                    if SpellCore.isDoubling(lower, cand) { score -= 1_000 }
                    if cand.first != lower.first { score += 4_000 }
                    scored.append((cand, score))
                }
                scored.sort { $0.1 < $1.1 }
                if let best = scored.first, best.1 < 9_000 {
                    let second = scored.dropFirst().first(where: { $0.0 != best.0 })?.1 ?? Int.max
                    if second == Int.max || second - best.1 >= 1_500 || second > best.1 * 2 {
                        return capped(SpellCore.matchCase(best.0, like: raw))
                    }
                }
            }
        }
        // 4. capital at the start of a sentence
        let c = capped(raw)
        return c == raw ? nil : c
    }
}
