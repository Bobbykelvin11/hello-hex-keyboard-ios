import UIKit

struct WritingIssue: Identifiable, Hashable {
    enum Kind: String {
        case spelling, grammar, punctuation, clarity
        var label: String {
            switch self {
            case .spelling: return "Spelling"
            case .grammar: return "Grammar"
            case .punctuation: return "Punctuation"
            case .clarity: return "Clarity"
            }
        }
    }
    var id: String { "\(range.location):\(range.length):\(original)>\(replacement)" }
    let kind: Kind
    /// Range in the checked text (UTF-16, NSString based).
    let range: NSRange
    let original: String
    let replacement: String
    let message: String
}

/// Offline spelling + grammar checker. Spelling uses UITextChecker, grammar uses hand-written rules.
final class GrammarEngine {
    static let shared = GrammarEngine()

    private let checker = UITextChecker()
    let language: String
    /// English keeps every English rule and word list; other languages use the system dictionary only.
    let englishMode: Bool
    let keyLanguage: KeyLanguage

    private struct Rule {
        let regex: NSRegularExpression
        let kind: WritingIssue.Kind
        let message: String
        /// Returns the range to replace and the replacement, or nil to skip.
        let fix: (NSTextCheckingResult, NSString) -> (NSRange, String)?
    }
    private var rules: [Rule] = []

    init(typing: KeyLanguage = KeyLanguages.fallback) {
        let langs = UITextChecker.availableLanguages
        keyLanguage = typing
        englishMode = typing.isEnglish
        var chosen: String?
        for id in typing.spellIDs where langs.contains(id) { chosen = id; break }
        if chosen == nil { chosen = langs.first(where: { $0.hasPrefix(typing.base) }) }
        language = chosen ?? langs.first(where: { $0 == "en_US" }) ?? langs.first(where: { $0.hasPrefix("en") }) ?? "en_US"
        rules = typing.isEnglish ? GrammarEngine.makeRules() : []
    }

    // MARK: Word tables

    static let contractions = SpellCore.contractions

    static let typos = SpellCore.typos

    static let nextWords: [String: [String]] = [
        "i": ["am", "think", "will"], "thank": ["you", "God", "goodness"], "thanks": ["for", "so", "again"],
        "how": ["are", "is", "do"], "are": ["you", "we", "they"], "you": ["are", "can", "for"],
        "what": ["is", "are", "do"], "i'm": ["not", "going", "so"], "on": ["the", "my", "it"],
        "in": ["the", "a", "my"], "to": ["be", "the", "do"], "see": ["you", "it", "the"],
        "good": ["morning", "night", "luck"], "let": ["me", "us", "it"], "can": ["you", "I", "we"],
        "will": ["be", "you", "do"], "have": ["a", "you", "to"], "it": ["is", "was", "will"],
        "of": ["the", "course", "my"], "for": ["the", "you", "your"], "at": ["the", "home", "work"],
        "the": ["best", "same", "first"], "please": ["let", "send", "call"], "talk": ["to", "soon", "later"],
        "love": ["you", "it", "this"], "miss": ["you", "it", "the"], "is": ["a", "the", "it"],
        "do": ["you", "not", "it"], "where": ["are", "is", "do"], "when": ["you", "I", "is"],
        "are you": ["ok", "free", "coming"], "how's": ["it", "your", "everything"], "happy": ["birthday", "to", "new"],
        "on my": ["way"], "see you": ["soon", "later", "tomorrow"], "let me": ["know", "see", "check"],
        "good morning": ["!", "to", "everyone"], "looking": ["forward", "for", "at"], "forward": ["to"],
    ]

    // MARK: Helpers

    static func trailingWord(_ s: String) -> String { TextScan.trailingWord(s) }

    /// Previous complete word(s) before the cursor, lowercased.
    static func previousWords(_ s: String, count: Int) -> [String] {
        let parts = s.lowercased().split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "’") }).map(String.init)
        return Array(parts.suffix(count))
    }

    /// Scans back from the end only (was: trimming the whole context on every key).
    static func isSentenceStart(_ before: String) -> Bool { TextScan.isSentenceStart(before) }

    static func matchCase(_ new: String, like old: String) -> String { SpellCore.matchCase(new, like: old) }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[y.count]
    }

    static func needsAn(_ word: String) -> Bool? {
        let w = word.lowercased()
        guard w.count >= 1, let f = w.first, f.isLetter else { return nil }
        if word.count > 1 && word == word.uppercased() { return nil } // acronyms depend on pronunciation
        for p in ["hour", "honest", "honor", "honour", "heir", "herb"] where w.hasPrefix(p) { return true }
        if w.hasPrefix("uni") {
            let rest = w.dropFirst(3)
            if let c = rest.first, "mnd".contains(c) { return true }
            return false
        }
        for p in ["use", "usu", "uti", "ure", "eu", "ewe", "one", "once", "ufo", "uk", "ura", "uri"] where w.hasPrefix(p) { return false }
        return "aeiou".contains(f)
    }

    private static func rx(_ p: String, _ ci: Bool = true) -> NSRegularExpression {
        // Patterns are constants; force-try is safe and caught by testing.
        return try! NSRegularExpression(pattern: p, options: ci ? [.caseInsensitive] : [])
    }

    private static func makeRules() -> [Rule] {
        var r: [Rule] = []
        func sub(_ ns: NSString, _ m: NSTextCheckingResult, _ i: Int) -> String {
            let rg = m.range(at: i)
            return rg.location == NSNotFound ? "" : ns.substring(with: rg)
        }

        // Repeated word: "the the"
        r.append(Rule(regex: rx("\\b([A-Za-z']+)\\s+\\1\\b"), kind: .grammar, message: "Repeated word") { m, ns in
            let w = sub(ns, m, 1)
            if ["had", "that", "bye", "ha", "no", "yes", "very", "so", "really", "go"].contains(w.lowercased()) { return nil }
            return (m.range, w)
        })
        // a / an
        r.append(Rule(regex: rx("\\b(an?)\\s+([A-Za-z]+)"), kind: .grammar, message: "Use “a” or “an” to match the sound of the next word") { m, ns in
            let art = sub(ns, m, 1), word = sub(ns, m, 2)
            guard let wantAn = GrammarEngine.needsAn(word) else { return nil }
            let isAn = art.lowercased() == "an"
            if wantAn == isAn { return nil }
            let fixed = wantAn ? "an" : "a"
            return (m.range(at: 1), GrammarEngine.matchCase(fixed, like: art))
        })
        // lowercase i
        r.append(Rule(regex: rx("(?<![A-Za-z'.’])i(?![A-Za-z.])", false), kind: .grammar, message: "Capitalize “I”") { m, _ in
            (m.range, "I")
        })
        // Missing apostrophes
        let cKeys = GrammarEngine.contractions.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        r.append(Rule(regex: rx("\\b(" + cKeys + ")\\b"), kind: .punctuation, message: "Add an apostrophe") { m, ns in
            let w = sub(ns, m, 1)
            guard let c = GrammarEngine.contractions[w.lowercased()] else { return nil }
            return (m.range, GrammarEngine.matchCase(c, like: w))
        })
        // could of -> could have
        r.append(Rule(regex: rx("\\b(could|would|should|must|might)\\s+(of)\\b"), kind: .grammar, message: "Use “have”, not “of”") { m, ns in
            (m.range(at: 2), GrammarEngine.matchCase("have", like: sub(ns, m, 2)))
        })
        // then -> than
        r.append(Rule(regex: rx("\\b(more|less|better|worse|rather|other|greater|smaller|bigger|larger|faster|slower|older|younger|higher|lower|easier|harder|taller|shorter|stronger|cheaper)\\s+(then)\\b"), kind: .grammar, message: "Use “than” for comparisons") { m, _ in
            (m.range(at: 2), "than")
        })
        // your -> you're
        r.append(Rule(regex: rx("\\b(your)\\s+(welcome|right|wrong|going|doing|being|not|so|very|too|awesome|amazing|crazy|kidding|joking|gonna|always|never|the best)\\b"), kind: .grammar, message: "Did you mean “you're” (you are)?") { m, ns in
            (m.range(at: 1), GrammarEngine.matchCase("you're", like: sub(ns, m, 1)))
        })
        // their -> there / they're
        r.append(Rule(regex: rx("\\b(their)\\s+(is|are|was|were)\\b"), kind: .grammar, message: "Did you mean “there”?") { m, ns in
            (m.range(at: 1), GrammarEngine.matchCase("there", like: sub(ns, m, 1)))
        })
        r.append(Rule(regex: rx("\\b(their|there)\\s+(going|coming|doing|not|gonna|always|so|very)\\b"), kind: .grammar, message: "Did you mean “they're” (they are)?") { m, ns in
            (m.range(at: 1), GrammarEngine.matchCase("they're", like: sub(ns, m, 1)))
        })
        // there -> their
        r.append(Rule(regex: rx("\\b(there)\\s+(own|car|house|dog|cat|friends|family|phone|name|names|work|kids|parents|mom|dad|home|job|money)\\b"), kind: .grammar, message: "Did you mean “their” (belongs to them)?") { m, ns in
            (m.range(at: 1), GrammarEngine.matchCase("their", like: sub(ns, m, 1)))
        })
        // its -> it's
        r.append(Rule(regex: rx("\\b(its)\\s+(a|an|the|not|been|going|gonna|so|very|really|just|time|ok|okay|fine|true|over|late|raining|cold|hot)\\b"), kind: .grammar, message: "Did you mean “it's” (it is)?") { m, ns in
            (m.range(at: 1), GrammarEngine.matchCase("it's", like: sub(ns, m, 1)))
        })
        r.append(Rule(regex: rx("\\b(it['’]s)\\s+own\\b"), kind: .grammar, message: "Use “its” for possession") { m, ns in
            (m.range(at: 1), GrammarEngine.matchCase("its", like: sub(ns, m, 1)))
        })
        // alot
        r.append(Rule(regex: rx("\\balot\\b"), kind: .spelling, message: "“A lot” is two words") { m, ns in
            (m.range, GrammarEngine.matchCase("a lot", like: ns.substring(with: m.range)))
        })
        // double spaces
        r.append(Rule(regex: rx("(?<=\\S) {2,}(?=\\S)"), kind: .punctuation, message: "Remove the extra space") { m, _ in
            (m.range, " ")
        })
        // space before punctuation
        r.append(Rule(regex: rx("(?<=[A-Za-z0-9]) +([,.!?;:])(?![)(DPp/\\\\3])"), kind: .punctuation, message: "Remove the space before punctuation") { m, ns in
            (m.range, sub(ns, m, 1))
        })
        // capital at sentence start
        r.append(Rule(regex: rx("(?:^|[.!?]\\s+|\\n\\s*)([a-z])", false), kind: .grammar, message: "Start the sentence with a capital letter") { m, ns in
            let rg = m.range(at: 1)
            // skip abbreviations like e.g. / i.e. / etc. / vs.
            let head = ns.substring(to: m.range.location).lowercased()
            for ab in ["e.g", "i.e", "etc", "vs", "approx", "mr", "mrs", "dr", "st"] where head.hasSuffix(ab) { return nil }
            // skip URLs / emails
            let tail = ns.substring(from: rg.location)
            if let tok = tail.split(separator: " ").first {
                let core = String(tok).trimmingCharacters(in: .punctuationCharacters)
                if core.contains(".") || core.contains("@") || core.contains("/") { return nil }
            }
            return (rg, ns.substring(with: rg).uppercased())
        })
        return r
    }

    // MARK: Checking

    /// - Parameters:
    ///   - ignoreTrailingWord: don't flag the word the user is still typing.
    ///   - endPunctuation: also check that the text ends with punctuation.
    func check(_ text: String, ignoreTrailingWord: Bool = true, endPunctuation: Bool = false) -> [WritingIssue] {
        let ns = text as NSString
        guard ns.length > 0 else { return [] }
        var issues: [WritingIssue] = []
        let full = NSRange(location: 0, length: ns.length)
        let typingTail = ignoreTrailingWord && !(text.last.map { $0.isWhitespace || $0.isPunctuation } ?? true)

        func overlaps(_ r: NSRange) -> Bool {
            issues.contains { NSIntersectionRange($0.range, r).length > 0 || ($0.range.location == r.location) }
        }
        func inTail(_ r: NSRange) -> Bool { typingTail && NSMaxRange(r) >= ns.length }

        for rule in rules {
            for m in rule.regex.matches(in: text, options: [], range: full) {
                guard let res = rule.fix(m, ns) else { continue }
                let rg = res.0, rep = res.1
                if inTail(rg) || overlaps(rg) { continue }
                let orig = ns.substring(with: rg)
                if orig == rep { continue }
                issues.append(WritingIssue(kind: rule.kind, range: rg, original: orig, replacement: rep, message: rule.message))
            }
        }

        // Spelling
        var offset = 0
        var guard_ = 0
        while offset < ns.length && guard_ < 200 {
            guard_ += 1
            let r = checker.rangeOfMisspelledWord(in: text, range: full, startingAt: offset, wrap: false, language: language)
            if r.location == NSNotFound || r.length == 0 { break }
            offset = NSMaxRange(r)
            if inTail(r) || overlaps(r) { continue }
            let word = ns.substring(with: r)
            if SharedStore.shared.isPersonal(word) { continue }
            if word.rangeOfCharacter(from: .decimalDigits) != nil { continue }
            if word.count > 1 && word == word.uppercased() { continue }
            if let f = word.first, f.isUppercase, !GrammarEngine.isSentenceStart(ns.substring(to: r.location)) { continue } // likely a name
            let guesses = checker.guesses(forWordRange: r, in: text, language: language) ?? []
            let lower = word.lowercased()
            let best = (englishMode ? GrammarEngine.typos[lower] : nil) ?? guesses.first
            guard let g = best, g.lowercased() != lower else { continue }
            issues.append(WritingIssue(kind: .spelling, range: r, original: word, replacement: GrammarEngine.matchCase(g, like: word), message: "Possible spelling mistake"))
        }

        // End punctuation
        if endPunctuation {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let last = trimmed.last, last.isLetter || last.isNumber {
                let lastSentence = trimmed.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).last ?? ""
                if lastSentence.split(separator: " ").count >= 3 {
                    let tns = trimmed as NSString
                    let wr = tns.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines, options: .backwards)
                    let start = wr.location == NSNotFound ? 0 : NSMaxRange(wr)
                    let rg = NSRange(location: start, length: tns.length - start)
                    if !overlaps(rg) {
                        let w = tns.substring(with: rg)
                        let isQuestion = ["who", "what", "where", "when", "why", "how", "are", "is", "do", "does", "can", "could", "would", "will", "should", "did"].contains(lastSentence.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map { $0.lowercased() } ?? "")
                        issues.append(WritingIssue(kind: .punctuation, range: rg, original: w, replacement: w + (isQuestion ? "?" : "."), message: isQuestion ? "Add a question mark" : "Add a period at the end"))
                    }
                }
            }
        }
        return issues.sorted { $0.range.location < $1.range.location }
    }

    func apply(_ issue: WritingIssue, to text: String) -> String {
        let ns = text as NSString
        guard NSMaxRange(issue.range) <= ns.length else { return text }
        return ns.replacingCharacters(in: issue.range, with: issue.replacement)
    }

    func applyAll(_ issues: [WritingIssue], to text: String) -> String {
        var t = text
        for i in issues.sorted(by: { $0.range.location > $1.range.location }) { t = apply(i, to: t) }
        return t
    }

    func fixAll(_ text: String, endPunctuation: Bool = false) -> String {
        var t = text
        for _ in 0..<3 {
            let iss = check(t, ignoreTrailingWord: false, endPunctuation: endPunctuation)
            if iss.isEmpty { break }
            t = applyAll(iss, to: t)
        }
        return t
    }

    // MARK: Autocorrect & predictions

    /// Last whitespace-delimited token (used to skip URLs, emails, numbers, @handles).
    static func trailingToken(_ s: String) -> String {
        String(s.reversed().prefix(while: { !$0.isWhitespace }).reversed())
    }

    static func damerau(_ a: String, _ b: String) -> Int { SpellCore.damerau(a, b) }

    /// Automatic correction for the word just finished, or nil to leave it alone.
    func autocorrection(for word: String, sentenceStart: Bool = false) -> String? {
        guard !word.isEmpty else { return nil }
        if SharedStore.shared.isPersonal(word) { return nil }
        if !englishMode { return foreignAutocorrection(for: word) }
        if let q = SpellCore.quickFix(word) { return q }
        guard SpellCore.eligible(word, sentenceStart: sentenceStart) else { return nil }
        let lower = word.lowercased()
        let lex = Lexicon.shared
        lex.ensureLoaded()
        if let r = lex.rank(lower), r < 22000 { return nil }                           // common word or slang
        let ns = word as NSString
        let full = NSRange(location: 0, length: ns.length)
        let miss = checker.rangeOfMisspelledWord(in: word, range: full, startingAt: 0, wrap: false, language: language)
        guard miss.location != NSNotFound else { return nil }
        let guesses = checker.guesses(forWordRange: full, in: word, language: language) ?? []
        return SpellCore.best(for: word, rank: { lex.rank($0) }, guesses: guesses)
    }

    /// Other languages: the system dictionary decides. Only a close, single-word guess is applied.
    private func foreignAutocorrection(for word: String) -> String? {
        guard word.count >= 3, word.count <= 20, word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }) else { return nil }
        if word.count > 1 && word == word.uppercased() { return nil }
        let ns = word as NSString
        let full = NSRange(location: 0, length: ns.length)
        let miss = checker.rangeOfMisspelledWord(in: word, range: full, startingAt: 0, wrap: false, language: language)
        guard miss.location != NSNotFound else { return nil }
        let lower = word.lowercased()
        for g in checker.guesses(forWordRange: full, in: word, language: language) ?? [] {
            let gl = g.lowercased()
            guard gl != lower, !g.contains(" "), abs(g.count - word.count) <= 1 else { continue }
            guard SpellCore.damerau(lower, gl) <= 1 || (SpellCore.damerau(lower, gl) == 2 && word.count >= 6) else { continue }
            guard gl.first == lower.first else { continue }
            return GrammarEngine.matchCase(g, like: word)
        }
        return nil
    }

    func predictions(context: String) -> [String] {
        if !englishMode { return foreignPredictions(context: context) }
        let partial = GrammarEngine.trailingWord(context)
        let personal = SharedStore.shared.personalWords
        if !partial.isEmpty {
            var out: [String] = []
            let lower = partial.lowercased()
            for p in personal where p.lowercased().hasPrefix(lower) && p.lowercased() != lower { out.append(p) }
            if let ac = autocorrection(for: partial, sentenceStart: GrammarEngine.isSentenceStart(String(context.dropLast(partial.count)))), ac != partial { out.append(ac) }
            let ns = partial as NSString
            let comps = checker.completions(forPartialWordRange: NSRange(location: 0, length: ns.length), in: partial, language: language) ?? []
            for c in comps where c.lowercased() != lower {
                let mc = GrammarEngine.matchCase(c, like: partial)
                if !out.contains(mc) { out.append(mc) }
                if out.count >= 3 { break }
            }
            if out.count < 3 && !out.contains(partial) { out.insert("“\(partial)”", at: min(1, out.count)) }
            return Array(out.prefix(3))
        }
        if GrammarEngine.isSentenceStart(context) { return ["I", "The", "Thanks"] }
        let prev2 = GrammarEngine.previousWords(context, count: 2)
        // next-word prediction: words YOU usually type next come first, then the bigram list
        let learned = prev2.last.map { UserBigrams.shared.next($0) } ?? []
        var base: [String] = ["the", "and", "to"]
        if prev2.count == 2, let n = GrammarEngine.nextWords[prev2.joined(separator: " ")] { base = n }
        else if let p = prev2.last, let n = Bigrams.shared.next(p) { base = n }
        else if let p = prev2.last, let n = GrammarEngine.nextWords[p] { base = n }
        return UserBigrams.merge(learned: learned, base: base)
    }

    private func foreignPredictions(context: String) -> [String] {
        let partial = GrammarEngine.trailingWord(context)
        if partial.isEmpty {
            if GrammarEngine.isSentenceStart(context) { return Array(keyLanguage.starters.prefix(3)) }
            let learned = GrammarEngine.previousWords(context, count: 1).last.map { UserBigrams.shared.next($0) } ?? []
            return UserBigrams.merge(learned: learned, base: Array(keyLanguage.starters.map { $0.lowercased() }.prefix(3)))
        }
        var out: [String] = []
        let lower = partial.lowercased()
        for p in SharedStore.shared.personalWords where p.lowercased().hasPrefix(lower) && p.lowercased() != lower { out.append(p) }
        if let ac = foreignAutocorrection(for: partial), ac != partial { out.append(ac) }
        let ns = partial as NSString
        let comps = checker.completions(forPartialWordRange: NSRange(location: 0, length: ns.length), in: partial, language: language) ?? []
        for c in comps where c.lowercased() != lower {
            let mc = GrammarEngine.matchCase(c, like: partial)
            if !out.contains(mc) { out.append(mc) }
            if out.count >= 3 { break }
        }
        if out.count < 3 && !out.contains(partial) { out.insert("“\(partial)”", at: min(1, out.count)) }
        return Array(out.prefix(3))
    }
}


/// Compact English frequency list (rank 0 = most common), bundled as words_en.txt.
/// Word list derived from hermitdave/FrequencyWords (OpenSubtitles 2018).
final class Lexicon {
    static let shared = Lexicon()
    private let lock = NSLock()
    private var loaded = false
    private var ranks: [String: Int] = [:]

    func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        guard !loaded else { return }
        loaded = true
        guard let url = Bundle.main.url(forResource: "words_en", withExtension: "txt"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
        let dict = WordLists.ranks(from: data)              // byte scan: ~3 ms instead of ~50 ms
        ranks = dict
        prefixIndex = PrefixIndex(ranks: dict)
    }

    func rank(_ w: String) -> Int? { ranks[w] }

    /// Swipe-typing decoder over the same word list (built once, on first use, off the main thread).
    private var swipe: SwipeDecoder?
    func swipeDecoder() -> SwipeDecoder? {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        if swipe == nil, !ranks.isEmpty { swipe = SwipeDecoder(ranks: ranks) }
        return swipe
    }

    /// Completion for a partial word from the word list ("recei" -> "receive"), common words only.
    func completion(for partial: String) -> String? {
        guard partial.count >= 2, let idx = index, let c = idx.bestCompletion(partial.lowercased()), c.rank < 20_000 else { return nil }
        return SpellCore.matchCase(c.word, like: partial)
    }

    /// Sorted index for the live (while-typing) autocorrect; nil until the list has loaded.
    private var prefixIndex: PrefixIndex?
    var index: PrefixIndex? { lock.lock(); defer { lock.unlock() }; return prefixIndex }

    /// Live correction for the raw letters of the word being typed (nil = show them as typed).
    func liveFix(_ raw: String, sentenceStart: Bool) -> String? {
        guard let idx = index else { return nil }
        let r = ranks
        return LiveCorrect.decode(raw, sentenceStart: sentenceStart, index: idx, rank: { r[$0] })
    }
}

/// Next-word predictions: for ~8,700 common words, the 3 words that most often follow them
/// (counted from 6 million lines of OpenSubtitles 2018 via OPUS; bundled as bigrams_en.txt, ~180 KB).
final class Bigrams {
    static let shared = Bigrams()
    private let lock = NSLock()
    private var loaded = false
    private var table: [String: [String]] = [:]

    func next(_ word: String) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        if !loaded {
            loaded = true
            if let url = Bundle.main.url(forResource: "bigrams_en", withExtension: "txt"),
               let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                table = WordLists.table(from: data)          // byte scan: ~9 ms instead of ~30 ms
            }
        }
        guard let n = table[word.lowercased().replacingOccurrences(of: "’", with: "'")], !n.isEmpty else { return nil }
        return n.map { (w: String) -> String in
            if w == "i" || w.hasPrefix("i'") { return "I" + w.dropFirst() }
            return w
        }
    }
}
