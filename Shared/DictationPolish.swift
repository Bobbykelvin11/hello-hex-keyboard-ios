import Foundation

/// Word-preserving clean-up for voice typing: capitalization, punctuation spacing, sentence
/// spacing and removing only the fillers "um"/"uh". It never changes, adds, removes or reorders
/// any other word (`sameWords` is used to verify AI polish against this rule).
enum DictationPolish {
    static let fillers: Set<String> = ["um", "umm", "ummm", "uh", "uhh", "uhhh", "uhm", "erm"]

    /// Lowercased words without punctuation, fillers dropped. Used for comparisons.
    static func words(_ s: String) -> [String] {
        s.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map { token in
                String(token.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" || $0 == "’" }
                    .map(Character.init)).replacingOccurrences(of: "’", with: "'")
            }
            .filter { !$0.isEmpty && !fillers.contains($0) }
    }

    /// True when `b` has exactly the same words, in the same order, as `a` (case/punctuation ignored).
    static func sameWords(_ a: String, _ b: String) -> Bool { words(a) == words(b) }

    static func polish(_ raw: String) -> String {
        // 1. drop filler tokens only (with any punctuation glued to them: "um," "Uh...")
        var tokens: [String] = []
        for t in raw.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
            let core = t.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if fillers.contains(core) {
                // keep sentence-ending punctuation that was attached to the filler
                if let last = t.last, ".!?".contains(last), var prev = tokens.popLast() {
                    if let pl = prev.last, ",;:".contains(pl) { prev.removeLast() }
                    if let pl = prev.last, !".!?".contains(pl) { prev.append(last) }
                    tokens.append(prev)
                }
                continue
            }
            tokens.append(t)
        }
        var s = tokens.joined(separator: " ")
        // 2. spacing: no space before punctuation, collapse doubled commas left by removed fillers
        s = s.replacingOccurrences(of: "\\s+([,.!?;:])", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: ",{2,}", with: ",", options: .regularExpression)
        s = s.replacingOccurrences(of: "^[,;:]\\s*", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        // 3. capitalization: sentence starts and the pronoun I
        var out = ""
        var capNext = true
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if capNext && c.isLetter {
                out.append(contentsOf: c.uppercased())
                capNext = false
            } else {
                out.append(c)
                if c.isLetter || c.isNumber { capNext = false }
            }
            if ".!?".contains(c) {
                let next = s.index(after: i)
                if next == s.endIndex || s[next] == " " { capNext = true }
            }
            i = s.index(after: i)
        }
        out = out.replacingOccurrences(of: "(?<![\\p{L}'])i(?=$|[\\s,.!?;:'’])", with: "I", options: .regularExpression)
        // 4. end with punctuation
        if let last = out.last, last.isLetter || last.isNumber { out.append(".") }
        return out
    }
}
