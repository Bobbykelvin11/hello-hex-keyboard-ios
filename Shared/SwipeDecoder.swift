import Foundation

/// Swipe (glide) typing: turns a finger path over the letter keys into words.
/// Each candidate word's ideal path (through its key centres) is compared with the drawn path
/// after both are resampled to the same number of points (shape + location, as in SHARK²),
/// then mixed with how common the word is. Candidates are limited to words whose first and last
/// letters are near the path's ends and whose every letter passes near the path, so a decode
/// is a few milliseconds on a background queue.
struct SwipePoint: Equatable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    func dist(_ o: SwipePoint) -> Double { ((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y)).squareRoot() }
}

final class SwipeDecoder {
    private struct Entry { let word: String; let rank: Int; let letters: [Character] }
    /// "first letter + last letter" -> words
    private var byEnds: [String: [Entry]] = [:]
    let wordCount: Int

    /// `ranks`: word -> frequency rank (0 = most common). Only a-z words of 2+ letters are used.
    init(ranks: [String: Int], maxRank: Int = 25_000) {
        var n = 0
        for (w, r) in ranks where r < maxRank && w.count >= 2 && w.count <= 18 {
            let letters = Array(w)
            guard letters.allSatisfy({ $0 >= "a" && $0 <= "z" }) else { continue }
            var collapsed: [Character] = []
            for c in letters where collapsed.last != c { collapsed.append(c) }
            byEnds["\(letters.first!)\(letters.last!)", default: []].append(Entry(word: w, rank: r, letters: collapsed))
            n += 1
        }
        wordCount = n
    }

    /// The standard QWERTY letter centres (keys 1 unit wide, rows 1 unit apart), used by tests and
    /// as a fallback; the keyboard passes its real key centres.
    static func qwerty(unit: Double = 1) -> [Character: SwipePoint] {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        let offsets = [0.5, 1.0, 2.0]
        var out: [Character: SwipePoint] = [:]
        for (r, row) in rows.enumerated() {
            for (i, ch) in row.enumerated() {
                out[ch] = SwipePoint((offsets[r] + Double(i)) * unit, (Double(r) + 0.5) * unit * 1.25)
            }
        }
        return out
    }

    static let samples = 32

    /// Best words for a path, most likely first (at most `limit`).
    /// `keys`: letter -> key centre; `keyWidth`: width of one letter key, in the same units.
    func decode(_ path: [SwipePoint], keys: [Character: SwipePoint], keyWidth: Double, limit: Int = 4) -> [String] {
        guard path.count >= 2, keyWidth > 0, !keys.isEmpty else { return [] }
        let pts = SwipeDecoder.resample(path, SwipeDecoder.samples)
        let first = path[0], last = path[path.count - 1]
        func near(_ p: SwipePoint, _ n: Int) -> [Character] {
            keys.map { ($0.key, $0.value.dist(p)) }.filter { $0.1 < keyWidth * 1.6 }.sorted { $0.1 < $1.1 }.prefix(n).map(\.0)
        }
        let starts = near(first, 3), ends = near(last, 3)
        // how close the path ever gets to each key (for the "every letter is on the path" check)
        var minDist: [Character: Double] = [:]
        for (ch, c) in keys {
            var best = Double.greatestFiniteMagnitude
            for p in path { let d = p.dist(c); if d < best { best = d } }
            minDist[ch] = best
        }
        let pathLen = SwipeDecoder.length(path)
        var scored: [(String, Double)] = []
        for s in starts {
            for e in ends {
                for entry in byEnds["\(s)\(e)"] ?? [] {
                    var ok = true
                    for ch in entry.letters where (minDist[ch] ?? .greatestFiniteMagnitude) > keyWidth * 1.05 { ok = false; break }
                    guard ok else { continue }
                    let tpl = entry.letters.compactMap { keys[$0] }
                    guard tpl.count == entry.letters.count else { continue }
                    let tLen = SwipeDecoder.length(tpl)
                    // a straight 2-key word can't explain a long winding path (and vice versa)
                    if tLen > 0, pathLen / max(tLen, keyWidth) > 2.6 { continue }
                    if pathLen > 0, tLen / max(pathLen, keyWidth) > 2.6 { continue }
                    let t = SwipeDecoder.resample(tpl.count == 1 ? [tpl[0], tpl[0]] : tpl, SwipeDecoder.samples)
                    var loc = 0.0
                    for i in 0..<SwipeDecoder.samples { loc += pts[i].dist(t[i]) }
                    loc /= Double(SwipeDecoder.samples) * keyWidth
                    // every letter should have a path point near it, in order
                    let order = SwipeDecoder.orderPenalty(entry.letters.map { keys[$0]! }, pts, keyWidth)
                    let freq = log(Double(entry.rank) + 30) * 0.075
                    scored.append((entry.word, loc + order + freq))
                }
            }
        }
        scored.sort { $0.1 < $1.1 }
        var out: [String] = []
        for (w, _) in scored where !out.contains(w) {
            out.append(w)
            if out.count == limit { break }
        }
        return out
    }

    /// Letters must be visited in order: walk along the path and charge for letters the path
    /// only reaches out of order.
    static func orderPenalty(_ letters: [SwipePoint], _ pts: [SwipePoint], _ kw: Double) -> Double {
        var j = 0
        var pen = 0.0
        for c in letters {
            var best = Double.greatestFiniteMagnitude, bestJ = j
            var k = j
            while k < pts.count {
                let d = pts[k].dist(c)
                if d < best { best = d; bestJ = k }
                k += 1
            }
            pen += min(best / kw, 2)
            j = bestJ
        }
        return pen / Double(max(letters.count, 1)) * 0.6
    }

    static func length(_ p: [SwipePoint]) -> Double {
        var l = 0.0
        if p.count > 1 { for i in 1..<p.count { l += p[i].dist(p[i - 1]) } }
        return l
    }

    /// `n` points evenly spaced along the polyline.
    static func resample(_ p: [SwipePoint], _ n: Int) -> [SwipePoint] {
        guard p.count > 1 else { return Array(repeating: p.first ?? SwipePoint(0, 0), count: n) }
        let total = length(p)
        guard total > 0 else { return Array(repeating: p[0], count: n) }
        let step = total / Double(n - 1)
        var out = [p[0]]
        out.reserveCapacity(n)
        var acc = 0.0
        var prev = p[0]
        var i = 1
        while i < p.count && out.count < n {
            let cur = p[i]
            let d = prev.dist(cur)
            if d > 0 && acc + d >= step {
                let t = (step - acc) / d
                let q = SwipePoint(prev.x + t * (cur.x - prev.x), prev.y + t * (cur.y - prev.y))
                out.append(q)
                prev = q
                acc = 0
            } else {
                acc += d
                prev = cur
                i += 1
            }
        }
        while out.count < n { out.append(p[p.count - 1]) }
        return out
    }
}
