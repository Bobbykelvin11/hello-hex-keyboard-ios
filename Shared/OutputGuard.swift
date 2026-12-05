import Foundation

/// Makes AI output safe to drop into the message field: strips meta text, checks it is real English
/// and on-topic, picks a temperature per tool, and remembers the last result so "again" is different.
/// Pure Foundation (unit-tested on Linux).
enum OutputGuard {
    /// Appended to every tool's system prompt.
    static let outputOnlyRule = " Return ONLY the finished text itself. Never begin with 'Here is', 'Here's', 'Sure', 'Certainly', 'Of course', a title or a label. No quotation marks around it, no notes, options or explanations before or after it, no markdown."

    /// Per-tool temperature: exact fixes are cold, rewrites mild, replies and writing warmer.
    static func temperature(for tool: String) -> Double {
        switch tool.lowercased() {
        case "fixgrammar", "checkgrammar", "grammar", "clean", "polish", "voice": return 0.1
        case "translate", "synonyms": return 0.2
        case "summarize", "shorten": return 0.3
        case "improve", "lengthen", "expand", "paraphrase", "continue", "continuetext": return 0.5
        case "formal", "casual", "friendly", "confident", "professional", "tone": return 0.55
        case "reply", "ask": return 0.7
        case "compose", "write": return 0.8
        default: return 0.6
        }
    }

    private static let preambleStarts = [
        "here is", "here's", "here are", "sure", "certainly", "of course", "okay", "ok,", "absolutely",
        "rewritten", "revised", "corrected", "improved", "translation", "translated", "reply:", "response:",
        "output:", "result:", "answer:", "the corrected", "the rewritten", "the revised", "the improved",
        "below is", "i've ", "i have ", "as requested",
    ]
    private static let trailingMetaStarts = [
        "let me know", "i hope", "hope this", "note:", "notes:", "explanation:", "changes made", "feel free",
        "(note", "this version", "i changed", "i made", "i've ", "changes:",
    ]

    /// Removes preambles, labels, wrapping quotes, markdown and trailing notes.
    static func stripMeta(_ s: String) -> String {
        var t = s
        if let r = t.range(of: "</think>") { t = String(t[r.upperBound...]) }
        t = t.replacingOccurrences(of: "```", with: "")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = t.components(separatedBy: "\n")
        // leading meta line: "Here is the corrected text:" / "Sure! Here's a reply:" / "Rewritten:"
        while lines.count > 1, let first = lines.first {
            let f = first.trimmingCharacters(in: .whitespaces).lowercased()
            if f.isEmpty { lines.removeFirst(); continue }
            let metaWords = ["text", "version", "reply", "response", "message", "rewrit", "correct", "translat", "here", "result", "output", "revis", "improv", "paraphras", "summary"]
            let isLabel = f.hasSuffix(":") && f.count < 90 && metaWords.contains { f.contains($0) }
            if isLabel || (preambleStarts.contains { f.hasPrefix($0) } && (f.hasSuffix(":") || f.hasSuffix("!") || f.count < 60)) {
                lines.removeFirst()
            } else { break }
        }
        // trailing notes
        while lines.count > 1, let last = lines.last {
            let l = last.trimmingCharacters(in: .whitespaces).lowercased()
            if l.isEmpty || trailingMetaStarts.contains(where: { l.hasPrefix($0) }) { lines.removeLast() } else { break }
        }
        t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // inline label on a single line: "Corrected: I am here."
        for p in ["corrected:", "rewritten:", "revised:", "output:", "result:", "reply:", "response:", "translation:", "answer:"] {
            if t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
        }
        // markdown bold / headings
        t = t.replacingOccurrences(of: "**", with: "")
        if t.hasPrefix("# ") { t = String(t.dropFirst(2)) }
        // wrapping quotes
        let pairs: [(String, String)] = [("\"\"\"", "\"\"\""), ("\"", "\""), ("“", "”"), ("'", "'"), ("«", "»")]
        for (a, b) in pairs where t.hasPrefix(a) && t.hasSuffix(b) && t.count > a.count + b.count {
            let inner = String(t.dropFirst(a.count).dropLast(b.count))
            if !inner.contains(a) || a == "\"\"\"" { t = inner.trimmingCharacters(in: .whitespacesAndNewlines) }
            break
        }
        return t
    }

    /// Share of letters that are Latin (A–Z). English output should be almost all Latin.
    static func latinShare(_ s: String) -> Double {
        let letters = s.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return 0 }
        let latin = letters.filter { $0.value < 0x250 }
        return Double(latin.count) / Double(letters.count)
    }

    static let refusals = ["i'm sorry", "i am sorry", "i cannot", "i can't help", "as an ai", "i'm unable", "i am unable", "please provide", "could you provide", "it seems like you"]

    static func words(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") }).map(String.init)
    }

    /// Share of the input's content words that survive in the output (rewrite tools must stay on the text).
    static func overlap(_ input: String, _ output: String) -> Double {
        let stop: Set<String> = ["the", "a", "an", "and", "or", "to", "of", "in", "on", "is", "are", "i", "you", "it", "for", "at", "be", "with"]
        let a = Set(words(input).filter { !stop.contains($0) && $0.count > 2 })
        guard !a.isEmpty else { return 1 }
        let b = Set(words(output))
        return Double(a.intersection(b).count) / Double(a.count)
    }

    /// Kind of tool, for validation.
    enum Kind { case rewrite, generate, translate, clean, polish }

    /// Is this output OK to replace the field with?
    static func acceptable(_ output: String, input: String, kind: Kind) -> Bool {
        let o = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard o.count >= 1, words(o).count >= 1 else { return false }
        let lower = o.lowercased()
        if refusals.contains(where: { lower.hasPrefix($0) }) { return false }
        if kind != .translate && latinShare(o) < 0.9 { return false }
        let inLen = max(1, input.count)
        switch kind {
        case .clean:
            // voice clean-up keeps the same words, give or take punctuation, fillers and Pidgin fixes
            if o.count > inLen * 2 + 40 || o.count * 3 < inLen { return false }
            if overlap(input, o) < 0.4 { return false }
        case .polish:
            // a rambling voice note shrinks a lot once fillers, repeats and false starts go
            if o.count > inLen * 2 + 60 || o.count * 10 < inLen { return false }
            // dropped fillers and repeats lower overlap(input, o), so check the other way: the output must be built from what was said
            if overlap(o, input) < 0.3 { return false }
        case .rewrite:
            if o.count > inLen * 5 + 300 { return false }
            if input.count > 25 && overlap(input, o) < 0.2 { return false }
        case .generate, .translate:
            break
        }
        return true
    }

    /// Fully cleaned + validated, or nil.
    static func finalize(_ raw: String, input: String, kind: Kind) -> String? {
        let t = stripMeta(raw)
        return acceptable(t, input: input, kind: kind) ? t : nil
    }
}

/// The last result per (tool, input), so a second tap asks for — and checks — a genuinely different version.
final class RecentOutputs {
    static let shared = RecentOutputs()
    private let lock = NSLock()
    private var last: [String: String] = [:]

    private func key(_ tool: String, _ input: String) -> String {
        tool + "\u{1}" + input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    func previous(tool: String, input: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return last[key(tool, input)]
    }
    func remember(tool: String, input: String, output: String) {
        lock.lock(); defer { lock.unlock() }
        if last.count > 40 { last.removeAll() }
        last[key(tool, input)] = output
    }
    /// Extra user-prompt text asking for a different version, or "" the first time.
    func variationNote(tool: String, input: String) -> String {
        guard let p = previous(tool: tool, input: input) else { return "" }
        return "\n\nYou already gave this version — write a clearly DIFFERENT one (new wording and sentence structure, same meaning and facts, same length range):\n\"\"\"\n\(p)\n\"\"\""
    }
    /// True if `output` is the same as last time (ignoring case / punctuation).
    func isRepeat(tool: String, input: String, output: String) -> Bool {
        guard let p = previous(tool: tool, input: input) else { return false }
        return OutputGuard.words(p) == OutputGuard.words(output)
    }
}
