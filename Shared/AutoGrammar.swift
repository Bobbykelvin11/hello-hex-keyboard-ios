import Foundation

/// Conservative, offline sentence fixes for Auto Grammar.
/// Fast, Foundation-only, and careful with slang: only high-confidence edits.
enum AutoGrammar {
    /// Apply safe fixes. When `addEndPunctuation` is true, a complete sentence with no closer gets a period.
    static func correct(_ raw: String, addEndPunctuation: Bool = false) -> String {
        var t = raw
        t = collapseDoubleWords(t)
        t = applyContractions(t)
        t = applyHomophones(t)
        t = capitalizeAndI(t)
        t = applySubjectVerb(t)
        t = tidySpaces(t)
        if addEndPunctuation { t = ensureEndPunctuation(t) }
        return t
    }

    /// The completed sentence just behind the cursor, if it's safe to edit (not mid-word).
    /// `idleAfterSpace` is the 1.2s-after-space trigger; otherwise a `.` `!` `?` or newline just ended a sentence.
    static func targetSentence(beforeCursor: String, idleAfterSpace: Bool) -> (text: String, trailing: String, addPunct: Bool)? {
        guard !beforeCursor.isEmpty else { return nil }
        if let last = beforeCursor.last, last.isLetter || last.isNumber { return nil } // mid-word
        var trailing = ""
        var body = beforeCursor
        while let c = body.last, c.isWhitespace {
            trailing.insert(c, at: trailing.startIndex)
            body.removeLast()
        }
        guard !body.isEmpty else { return nil }

        if idleAfterSpace {
            guard trailing.contains(where: { $0 == " " || $0 == "\n" }) else { return nil }
            let sentence = lastSentence(in: body)
            guard looksComplete(sentence) else { return nil }
            let ends = sentence.last.map { ".!?".contains($0) } ?? false
            return (sentence, trailing, !ends)
        }

        guard let last = body.last, ".!?\n".contains(last) else { return nil }
        let sentence = lastSentence(in: body)
        guard sentence.filter({ $0.isLetter }).count >= 1 else { return nil }
        return (sentence, trailing, false)
    }

    /// Last sentence in `text`, including its end punctuation if present.
    static func lastSentence(in text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return trimmed }
        var cut = trimmed.startIndex
        var i = trimmed.startIndex
        while i < trimmed.endIndex {
            let c = trimmed[i]
            let next = trimmed.index(after: i)
            if ".!?".contains(c) {
                var probe = next
                while probe < trimmed.endIndex && trimmed[probe].isWhitespace { probe = trimmed.index(after: probe) }
                if probe < trimmed.endIndex { cut = probe }
            } else if c == "\n" {
                var probe = next
                while probe < trimmed.endIndex && trimmed[probe].isWhitespace { probe = trimmed.index(after: probe) }
                if probe < trimmed.endIndex { cut = probe }
            }
            i = next
        }
        let s = String(trimmed[cut...]).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? trimmed : s
    }

    /// A short complete thought — not a dangling clause ending in and/or/the/a…
    static func looksComplete(_ sentence: String) -> Bool {
        let t = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = t.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard words.count >= 2 else { return false }
        let last = words.last!.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",;:—-"))
        let dangling: Set<String> = ["and", "or", "but", "the", "a", "an", "to", "for", "of", "with", "at", "in", "on", "if", "when", "because"]
        if dangling.contains(last) { return false }
        return true
    }

    /// True when `fixed` is a conservative rewrite of `original` (same idea, similar length).
    static func isConservativeChange(_ original: String, _ fixed: String) -> Bool {
        let a = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = fixed.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty || a == b { return false }
        if abs(a.count - b.count) > max(12, a.count / 3) { return false }
        let wa = Set(words(a))
        let wb = Set(words(b))
        guard !wa.isEmpty else { return false }
        let overlap = wa.intersection(wb).count
        return overlap * 2 >= wa.count
    }

    // MARK: Rules

    static func capitalizeAndI(_ s: String) -> String {
        var t = s
        // Capitalize the first letter of the sentence.
        if let i = t.firstIndex(where: { $0.isLetter }) {
            let ch = t[i]
            if ch.isLowercase { t.replaceSubrange(i...i, with: String(ch).uppercased()) }
        }
        // Standalone pronoun i (not in slang like iOS, or mid-word).
        if let re = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9'])i(?![A-Za-z0-9'])", options: []) {
            t = re.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: "I")
        }
        // After sentence punctuation.
        if let re = try? NSRegularExpression(pattern: "([.!?]\\s+)([a-z])", options: []) {
            let ns = t as NSString
            let ms = re.matches(in: t, range: NSRange(location: 0, length: ns.length))
            for m in ms.reversed() {
                let r = m.range(at: 2)
                guard r.location != NSNotFound else { continue }
                t = (t as NSString).replacingCharacters(in: r, with: ns.substring(with: r).uppercased())
            }
        }
        return t
    }

    static func applyContractions(_ s: String) -> String {
        // High-confidence missing apostrophes only. Do not touch slang (gonna, wanna, id as noun, its as possessive).
        let pairs: [(String, String)] = [
            ("don't", "don't"), ("dont", "don't"),
            ("can't", "can't"), ("cant", "can't"),
            ("won't", "won't"), ("wont", "won't"),
            ("isn't", "isn't"), ("isnt", "isn't"),
            ("aren't", "aren't"), ("arent", "aren't"),
            ("wasn't", "wasn't"), ("wasnt", "wasn't"),
            ("weren't", "weren't"), ("werent", "weren't"),
            ("haven't", "haven't"), ("havent", "haven't"),
            ("hasn't", "hasn't"), ("hasnt", "hasn't"),
            ("hadn't", "hadn't"), ("hadnt", "hadn't"),
            ("doesn't", "doesn't"), ("doesnt", "doesn't"),
            ("didn't", "didn't"), ("didnt", "didn't"),
            ("couldn't", "couldn't"), ("couldnt", "couldn't"),
            ("wouldn't", "wouldn't"), ("wouldnt", "wouldn't"),
            ("shouldn't", "shouldn't"), ("shouldnt", "shouldn't"),
            ("I'm", "I'm"), ("im", "I'm"),
            ("I've", "I've"), ("ive", "I've"),
            ("I'd", "I'd"), ("i'd", "I'd"),
            ("I'll", "I'll"), ("ill", "I'll"), // "ill" as sick is mid-sentence lowercase; we only fix at start via capitalize? Skip bare "ill"
            ("you're", "you're"), ("youre", "you're"),
            ("they're", "they're"), ("theyre", "they're"),
            ("we're", "we're"),
            ("let's", "let's"),
        ]
        var t = s
        // Skip bare "ill" (sick) — only I'll when clearly "Ill " at sentence start is handled by I'm-style list? Remove ill.
        let safe = pairs.filter { $0.0.lowercased() != "ill" }
        for (from, to) in safe {
            t = replaceWord(t, from, to)
        }
        // "lets go/do/get/see" → let's
        if let re = try? NSRegularExpression(pattern: "\\b([Ll]ets)\\s+(go|do|get|see|try|make|start)\\b", options: []) {
            t = replaceMatches(t, re) { orig in
                let rest = orig.drop { $0 != " " }
                let lead = orig.hasPrefix("L") && orig.first?.isUppercase == true ? "Let's" : "let's"
                return lead + rest
            }
        }
        // "its a/the/my/an/not" → it's (not possessive "its color")
        if let re = try? NSRegularExpression(pattern: "\\b([Ii]ts)\\s+(a|an|the|my|not|been|going|time)\\b", options: []) {
            t = replaceMatches(t, re) { orig in
                let lead = orig.hasPrefix("I") ? "It's" : "it's"
                let rest = orig.drop { $0 != " " }
                return lead + rest
            }
        }
        return t
    }

    static func applyHomophones(_ s: String) -> String {
        var t = s
        // their is/are/was/were → there
        t = replacePattern(t, "\\b([Tt]heir)\\s+(is|are|was|were)\\b") { orig, groups in
            let lead = groups[0].hasPrefix("T") && groups[0].first?.isUppercase == true ? "There" : "there"
            return lead + " " + groups[1]
        }
        // their/there going/coming/doing/not → they're (high confidence)
        t = replacePattern(t, "\\b([Tt]heir|[Tt]here)\\s+(going|coming|doing|not|gonna)\\b") { orig, groups in
            let lead = groups[0].first?.isUppercase == true ? "They're" : "they're"
            return lead + " " + groups[1]
        }
        return t
    }

    static func applySubjectVerb(_ s: String) -> String {
        var t = s
        let pairs: [(String, String)] = [
            ("\\bI\\s+is\\b", "I am"),
            ("\\bI\\s+are\\b", "I am"),
            ("\\bI\\s+was\\s+are\\b", "I was"),
            ("\\b([Hh]e|[Ss]he|[Ii]t)\\s+are\\b", "$1 is"),
            ("\\b([Tt]hey|[Ww]e)\\s+is\\b", "$1 are"),
            ("\\b([Tt]hey|[Ww]e)\\s+was\\b", "$1 were"),
            ("\\b([Hh]e|[Ss]he|[Ii]t)\\s+were\\b", "$1 was"),
        ]
        for (p, r) in pairs {
            t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        return t
    }

    /// Collapse accidental double words, but never "had had" / "that that" which can be grammatical.
    static func collapseDoubleWords(_ s: String) -> String {
        let allowed: Set<String> = ["had", "that", "hadhad"]
        guard let re = try? NSRegularExpression(pattern: "\\b([A-Za-z']+)\\s+\\1\\b", options: [.caseInsensitive]) else { return s }
        return replaceMatches(s, re) { orig in
            let w = orig.split(whereSeparator: { $0.isWhitespace }).first.map { String($0).lowercased() } ?? ""
            if allowed.contains(w) { return orig }
            // Keep the first occurrence's spelling/case.
            return orig.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? orig
        }
    }

    static func tidySpaces(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[ \\t]+([,.!?;:])", with: "$1", options: .regularExpression)
        return t
    }

    static func ensureEndPunctuation(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let last = t.last else { return s }
        if last.isLetter || last.isNumber { return t + "." }
        return s.hasSuffix(" ") || s.hasSuffix("\n") ? t : t // keep as-is if already punctuated; trailing space handled by caller
    }

    // MARK: Helpers

    static func words(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !($0.isLetter || $0 == "'") }).map(String.init)
    }

    static func replaceWord(_ text: String, _ from: String, _ to: String) -> String {
        let pattern = "(?<![A-Za-z0-9'])" + NSRegularExpression.escapedPattern(for: from) + "(?![A-Za-z0-9'])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        return replaceMatches(text, re) { orig in
            matchCase(to, like: orig)
        }
    }

    static func replaceMatches(_ text: String, _ re: NSRegularExpression, _ build: (String) -> String) -> String {
        var t = text
        let ns = t as NSString
        let ms = re.matches(in: t, range: NSRange(location: 0, length: ns.length))
        for m in ms.reversed() {
            let orig = (t as NSString).substring(with: m.range)
            t = (t as NSString).replacingCharacters(in: m.range, with: build(orig))
        }
        return t
    }

    static func replacePattern(_ text: String, _ pattern: String, _ build: (String, [String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        var t = text
        let ns = t as NSString
        let ms = re.matches(in: t, range: NSRange(location: 0, length: ns.length))
        for m in ms.reversed() {
            var groups: [String] = []
            for i in 1..<m.numberOfRanges {
                let r = m.range(at: i)
                groups.append(r.location == NSNotFound ? "" : (t as NSString).substring(with: r))
            }
            let orig = (t as NSString).substring(with: m.range)
            t = (t as NSString).replacingCharacters(in: m.range, with: build(orig, groups))
        }
        return t
    }

    static func matchCase(_ replacement: String, like original: String) -> String {
        if original == original.uppercased(), original.count > 1 { return replacement.uppercased() }
        if let f = original.first, f.isUppercase {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        return replacement
    }
}
