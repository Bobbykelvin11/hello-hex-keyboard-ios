import Foundation

/// One live writing suggestion (Grammarly-style chip): red = spelling, blue = grammar / clarity.
struct LiveIssue: Identifiable, Hashable {
    enum Kind: String { case spelling, grammar, clarity, punctuation }
    let kind: Kind
    /// UTF-16 range in the checked text.
    let range: NSRange
    let original: String
    let replacement: String
    let message: String
    var fromAI = false
    var id: String { "\(kind.rawValue):\(range.location):\(range.length):\(original)>\(replacement)" }
    var isSpelling: Bool { kind == .spelling }
}

/// Fast, offline, Foundation-only grammar rules that run after every word / sentence end.
/// Every rule is conservative: it only fires on high-confidence patterns, and all output is standard English.
enum LiveGrammar {

    // MARK: Public API

    /// Issues in `text`. `typingTail` skips the word still being typed (no letter boundary after it yet).
    /// `atStart` = the text begins at the start of the document (so its first letter should be a capital).
    /// `endPunctuation` = also flag a final sentence with no closing mark (used by Fix all).
    static func check(_ text: String, typingTail: Bool = true, atStart: Bool = true, endPunctuation: Bool = false) -> [LiveIssue] {
        let ns = text as NSString
        guard ns.length > 0 else { return [] }
        var out: [LiveIssue] = []
        func overlaps(_ r: NSRange) -> Bool { out.contains { NSIntersectionRange($0.range, r).length > 0 || $0.range.location == r.location } }
        // The word still being typed (text ends in a letter): leave it alone.
        var tailStart = ns.length
        if typingTail, let last = text.last, last.isLetter || last == "'" || last == "’" {
            let ws = ns.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards)
            tailStart = ws.location == NSNotFound ? 0 : NSMaxRange(ws)
        }
        for rule in rules {
            for m in rule.regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let (r, rep) = rule.fix(m, ns, text) else { continue }
                if NSMaxRange(r) > tailStart || overlaps(r) { continue }
                let orig = ns.substring(with: r)
                if orig == rep { continue }
                out.append(LiveIssue(kind: rule.kind, range: r, original: orig, replacement: rep, message: rule.message))
            }
        }
        // Capital at the very start of the document.
        if atStart, let first = firstLetterRange(ns), NSMaxRange(first) <= tailStart, !overlaps(first) {
            let w = ns.substring(with: first)
            if let c = w.first, c.isLowercase, !w.contains("@"), !w.lowercased().hasPrefix("http") {
                out.append(LiveIssue(kind: .grammar, range: first, original: w, replacement: capFirst(w), message: "Start with a capital letter"))
            }
        }
        // Missing end punctuation on the last sentence (Fix all only).
        if endPunctuation {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let last = trimmed.last, last.isLetter || last.isNumber {
                let tns = trimmed as NSString
                let ws = tns.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards)
                let start = ws.location == NSNotFound ? 0 : NSMaxRange(ws)
                let r = NSRange(location: start, length: tns.length - start)
                let sentence = lastSentence(trimmed)
                let words = sentence.split(separator: " ")
                if words.count >= 3, !overlaps(r) {
                    let w = tns.substring(with: r)
                    let q = questionStarters.contains(words.first.map { $0.lowercased() } ?? "")
                    out.append(LiveIssue(kind: .punctuation, range: r, original: w, replacement: w + (q ? "?" : "."), message: q ? "Add a question mark" : "End the sentence with a period"))
                }
            }
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    static func apply(_ issue: LiveIssue, to text: String) -> String {
        let ns = text as NSString
        guard NSMaxRange(issue.range) <= ns.length, ns.substring(with: issue.range) == issue.original else { return text }
        return ns.replacingCharacters(in: issue.range, with: issue.replacement)
    }

    static func applyAll(_ issues: [LiveIssue], to text: String) -> String {
        var t = text
        var lastStart = Int.max
        for i in issues.sorted(by: { $0.range.location > $1.range.location }) where NSMaxRange(i.range) <= lastStart {
            t = apply(i, to: t)
            lastStart = i.range.location
        }
        return t
    }

    /// Applies every rule until nothing changes (max 3 passes), including end punctuation.
    static func fixAll(_ text: String) -> String {
        var t = text
        for _ in 0..<3 {
            let iss = check(t, typingTail: false, atStart: true, endPunctuation: true)
            if iss.isEmpty { break }
            t = applyAll(iss, to: t)
        }
        return t
    }

    // MARK: Rules

    private struct Rule {
        let regex: NSRegularExpression
        let kind: LiveIssue.Kind
        let message: String
        let fix: (NSTextCheckingResult, NSString, String) -> (NSRange, String)?
    }

    private static func rx(_ p: String) -> NSRegularExpression {
        // Constant patterns; covered by unit tests.
        return try! NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }
    private static func g(_ ns: NSString, _ m: NSTextCheckingResult, _ i: Int) -> String {
        let r = m.range(at: i)
        return r.location == NSNotFound ? "" : ns.substring(with: r)
    }

    static let questionStarters: Set<String> = ["who", "what", "where", "when", "why", "how", "are", "is", "do", "does", "can", "could", "would", "will", "should", "did", "am", "have", "has"]
    static let abbreviations: Set<String> = ["e.g", "i.e", "etc", "mr", "mrs", "ms", "dr", "vs", "st", "jr", "sr", "no", "fig", "approx"]

    /// Missing apostrophes (always safe: none of these spellings is a real word).
    static let apostrophes: [String: String] = [
        "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "cant": "can't", "wont": "won't", "isnt": "isn't",
        "arent": "aren't", "wasnt": "wasn't", "werent": "weren't", "couldnt": "couldn't", "wouldnt": "wouldn't",
        "shouldnt": "shouldn't", "havent": "haven't", "hasnt": "hasn't", "hadnt": "hadn't", "im": "I'm", "ive": "I've",
        "youre": "you're", "theyre": "they're", "thats": "that's", "whats": "what's", "youve": "you've", "theyve": "they've",
        "weve": "we've", "theres": "there's", "heres": "here's", "wheres": "where's", "shes": "she's", "itll": "it'll",
        "youll": "you'll", "theyll": "they'll", "wouldve": "would've", "couldve": "could've", "shouldve": "should've",
        "mustnt": "mustn't", "neednt": "needn't", "lets go": "let's go", "aint": "isn't",
    ]

    /// Common Nigerian-English / Pidgin constructions -> standard English (shown blue, never auto-applied).
    static let standardEnglish: [(String, String, String)] = [
        ("can be able to", "can", "Say “can”"),
        ("could be able to", "could", "Say “could”"),
        ("discuss about", "discuss", "“Discuss” needs no “about”"),
        ("return back", "return", "“Return” already means back"),
        ("revert back", "get back", "Say “get back”"),
        ("repeat again", "repeat", "“Repeat” already means again"),
        ("borrow me", "lend me", "Say “lend me”"),
        ("dash me", "give me", "Say “give me”"),
        ("flash me", "give me a missed call", "Say it in standard English"),
        ("next tomorrow", "the day after tomorrow", "Say it in standard English"),
        ("yesterday night", "last night", "Say “last night”"),
        ("senior brother", "older brother", "Say “older brother”"),
        ("senior sister", "older sister", "Say “older sister”"),
        ("on my way coming", "on my way", "Say “on my way”"),
        ("i am not understanding", "I don't understand", "Say “I don't understand”"),
        ("i'm not understanding", "I don't understand", "Say “I don't understand”"),
        ("pick my call", "answer my call", "Say “answer my call”"),
        ("pick your call", "answer your call", "Say “answer your call”"),
        ("pick the call", "answer the call", "Say “answer the call”"),
        ("off the light", "turn off the light", "Say “turn off the light”"),
        ("on the light", "turn on the light", "Say “turn on the light”"),
        ("off the fan", "turn off the fan", "Say “turn off the fan”"),
        ("on the fan", "turn on the fan", "Say “turn on the fan”"),
        ("abeg", "please", "Say “please”"),
        ("wetin", "what", "Say “what”"),
        ("una", "you all", "Say “you all”"),
        ("well done sir", "thank you, sir", "Say “thank you”"),
        ("i'm coming", "I'll be right back", "In standard English: “I'll be right back”"),
    ]

    private static let rules: [Rule] = {
        var r: [Rule] = []

        // Repeated word: "the the"
        r.append(Rule(regex: rx("\\b([A-Za-z']+)(\\s+)\\1\\b"), kind: .grammar, message: "Repeated word") { m, ns, _ in
            let w = g(ns, m, 1)
            if ["had", "that", "bye", "ha", "no", "yes", "very", "so", "really", "go", "far", "well"].contains(w.lowercased()) { return nil }
            return (m.range, w)
        })
        // Missing apostrophes: dont -> don't, im -> I'm
        let keys = apostrophes.keys.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        r.append(Rule(regex: rx("\\b(\(keys))\\b"), kind: .grammar, message: "Add the apostrophe") { m, ns, _ in
            let w = g(ns, m, 1)
            guard let fix = apostrophes[w.lowercased()] else { return nil }
            return (m.range, fix.hasPrefix("I'") ? fix : matchCase(fix, like: w))
        })
        // i -> I (and i'm, i'll, i've, i'd)
        r.append(Rule(regex: try! NSRegularExpression(pattern: "(?<![\\w.@/-])i(['’](m|ll|ve|d))?(?![\\w.@/-])"), kind: .grammar, message: "Capitalize “I”") { m, ns, _ in
            let w = ns.substring(with: m.range)
            return (m.range, "I" + w.dropFirst())
        })
        // a / an
        r.append(Rule(regex: rx("\\b(a|an)(\\s+)([A-Za-z][A-Za-z'-]*)"), kind: .grammar, message: "Use “a” or “an” by sound") { m, ns, _ in
            let art = g(ns, m, 1), next = g(ns, m, 3)
            guard next.count > 1, next != next.uppercased() || next.count > 4, let wantAn = needsAn(next) else { return nil }
            let want = wantAn ? "an" : "a"
            if art.lowercased() == want { return nil }
            return (m.range(at: 1), matchCase(want, like: art))
        })
        // its -> it's ("its a", "its not" …) and it's own -> its own
        r.append(Rule(regex: rx("\\b(its)(\\s+)(a|an|the|not|been|going|very|so|too|my|your|time|ok|okay|fine|true|just|really|all|over|done|late|cold|hot|raining|me|you|him|her|them|us|getting|always|never|still|only|about|like|good|bad|nice|great)\\b"), kind: .grammar, message: "“It's” means “it is”") { m, ns, _ in
            (m.range(at: 1), matchCase("it's", like: g(ns, m, 1)))
        })
        r.append(Rule(regex: rx("\\b(it['’]s)(\\s+own)\\b"), kind: .grammar, message: "“Its” shows ownership") { m, ns, _ in
            (m.range(at: 1), matchCase("its", like: g(ns, m, 1)))
        })
        // your -> you're
        r.append(Rule(regex: rx("\\b(your)(\\s+)(welcome|a|an|the|so|very|not|going|right|wrong|sure|being|doing|coming|always|too|really|just|amazing|beautiful|awesome|kidding|crazy|late|here|there|correct|lucky|mad|funny|joking|lying|saying|telling|talking|asking|making|getting|trying|looking|thinking|leaving|waiting|playing|working|sleeping|eating|calling|driving|welcome)\\b"), kind: .grammar, message: "“You're” means “you are”") { m, ns, _ in
            (m.range(at: 1), matchCase("you're", like: g(ns, m, 1)))
        })
        // you're -> your before a common noun
        r.append(Rule(regex: rx("\\b(you['’]re)(\\s+)(car|house|phone|number|name|mum|mom|dad|mother|father|wife|husband|friend|friends|family|money|place|own|account|address|email|work|job|office|birthday|life)\\b"), kind: .grammar, message: "“Your” shows ownership") { m, ns, _ in
            (m.range(at: 1), matchCase("your", like: g(ns, m, 1)))
        })
        // their -> they're / there
        r.append(Rule(regex: rx("\\b(their)(\\s+)(going|not|coming|doing|always|so|very|really|here|late|right|wrong|ready|done|all|both)\\b"), kind: .grammar, message: "“They're” means “they are”") { m, ns, _ in
            (m.range(at: 1), matchCase("they're", like: g(ns, m, 1)))
        })
        r.append(Rule(regex: rx("\\b(their|they['’]re)(\\s+)(is|are|was|were|will be|has been|have been)\\b"), kind: .grammar, message: "Use “there” for a place or “there is”") { m, ns, _ in
            (m.range(at: 1), matchCase("there", like: g(ns, m, 1)))
        })
        r.append(Rule(regex: rx("\\b(there|they['’]re)(\\s+)(car|house|own|name|names|friend|friends|phone|phones|family|money|home|parents|children|kids|way|work|job|best|team|mum|mom|dad|office|room)\\b"), kind: .grammar, message: "“Their” shows ownership") { m, ns, _ in
            (m.range(at: 1), matchCase("their", like: g(ns, m, 1)))
        })
        // Verb agreement
        r.append(Rule(regex: rx("\\b(he|she|it)(\\s+)(don['’]?t)\\b"), kind: .grammar, message: "Use “doesn't” with he, she or it") { m, ns, _ in
            (m.range(at: 3), "doesn't")
        })
        r.append(Rule(regex: rx("\\b(they|we|you)(\\s+)(was)\\b"), kind: .grammar, message: "Use “were” with they, we or you") { m, ns, _ in
            (m.range(at: 3), matchCase("were", like: g(ns, m, 3)))
        })
        r.append(Rule(regex: rx("\\b(they|we|you)(\\s+)(is)\\b"), kind: .grammar, message: "Use “are” with they, we or you") { m, ns, _ in
            (m.range(at: 3), matchCase("are", like: g(ns, m, 3)))
        })
        r.append(Rule(regex: rx("(^|[.!?]\\s+|\\s)(I)(\\s+)(is|are)\\b"), kind: .grammar, message: "Use “am” with I") { m, ns, _ in
            (m.range(at: 4), "am")
        })
        r.append(Rule(regex: rx("(\\w+)(\\s+)(he|she|it)(\\s+)(have)\\b"), kind: .grammar, message: "Use “has” with he, she or it") { m, ns, _ in
            let prev = g(ns, m, 1).lowercased()
            if ["does", "did", "will", "would", "can", "could", "should", "may", "might", "must", "let", "make", "to", "doesn't", "didn't", "won't", "can't"].contains(prev) { return nil }
            return (m.range(at: 5), "has")
        })
        r.append(Rule(regex: rx("^(he|she|it)(\\s+)(have)\\b"), kind: .grammar, message: "Use “has” with he, she or it") { m, ns, _ in
            (m.range(at: 3), "has")
        })
        // Capital letter after a sentence end
        r.append(Rule(regex: try! NSRegularExpression(pattern: "(\\S+)([.!?])(\\s+)([a-z][\\w']*)"), kind: .grammar, message: "Start the sentence with a capital") { m, ns, _ in
            let before = g(ns, m, 1).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\"'()"))
            if abbreviations.contains(before) || before.contains("@") || before.contains("/") || before.contains(".") { return nil }
            let w = g(ns, m, 4)
            return (m.range(at: 4), capFirst(w))
        })
        // Space before punctuation: "hello , there" -> "hello, there"
        r.append(Rule(regex: try! NSRegularExpression(pattern: "(\\w)( +)([,.!?;:])(?=\\s|$)"), kind: .punctuation, message: "No space before punctuation") { m, ns, _ in
            let rg = NSRange(location: m.range(at: 2).location, length: m.range(at: 2).length + 1)
            return (rg, g(ns, m, 3))
        })
        // Space before a comma glued to the next word: "there ,friend" -> "there, friend"
        r.append(Rule(regex: try! NSRegularExpression(pattern: "(\\w)( +),([A-Za-z])"), kind: .punctuation, message: "Fix the comma spacing") { m, ns, _ in
            let rg = NSRange(location: m.range(at: 2).location, length: m.range(at: 2).length + 1)
            return (rg, ", ")
        })
        // No space after a comma: "yes,please" -> "yes, please"
        r.append(Rule(regex: try! NSRegularExpression(pattern: "([A-Za-z]),([A-Za-z]{2,})"), kind: .punctuation, message: "Add a space after the comma") { m, ns, _ in
            (m.range, g(ns, m, 1) + ", " + g(ns, m, 2))
        })
        // Double spaces between words
        r.append(Rule(regex: try! NSRegularExpression(pattern: "(?<=\\S)( {2,})(?=\\S)"), kind: .punctuation, message: "Remove the extra space") { m, _, _ in
            (m.range(at: 1), " ")
        })
        // Nigerian English -> standard English
        for (from, to, msg) in standardEnglish {
            let p = "\\b" + NSRegularExpression.escapedPattern(for: from).replacingOccurrences(of: "'", with: "['’]") + "\\b"
            r.append(Rule(regex: rx(p), kind: .clarity, message: msg) { m, ns, text in
                let w = ns.substring(with: m.range)
                // "how far" etc. stay casual; "on/off the light" only as a request at a sentence start or after please.
                if from.hasPrefix("on the") || from.hasPrefix("off the") {
                    let before = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces).lowercased()
                    if !(before.isEmpty || before.hasSuffix(".") || before.hasSuffix("!") || before.hasSuffix("?") || before.hasSuffix("please") || before.hasSuffix("pls")) { return nil }
                }
                if from == "i'm coming" {
                    // only when it ends the message/sentence ("wait, I'm coming.")
                    let after = ns.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces)
                    if !(after.isEmpty || after.hasPrefix(".") || after.hasPrefix("!")) { return nil }
                }
                if from == "una" {
                    // "una" only as Pidgin "you all" next to a verb-ish word
                    let after = ns.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces).lowercased()
                    if !["well", "do", "dey", "go", "come", "don", "fit", "should", "must"].contains(where: { after.hasPrefix($0) }) { return nil }
                }
                _ = text
                return (m.range, to.hasPrefix("I ") || to.hasPrefix("I'") ? to : matchCase(to, like: w))
            })
        }
        return r
    }()

    // MARK: Helpers

    /// true = "an", false = "a", nil = unsure (leave alone).
    static func needsAn(_ word: String) -> Bool? {
        let w = word.lowercased()
        guard let f = w.first, f.isLetter, w.count > 1 else { return nil }
        if ["hour", "honest", "honor", "honour", "heir"].contains(where: { w.hasPrefix($0) }) { return true }
        let aWords: Set<String> = ["unique", "unit", "units", "union", "unicorn", "uniform", "universe", "universal", "university",
                                   "unicycle", "unison", "united", "unix", "use", "used", "useful", "user", "users", "usual", "usually",
                                   "usage", "utility", "utensil", "one", "once", "ewe", "uk", "ufo", "ubiquitous", "uranium", "urinal",
                                   "euro", "european", "eulogy", "uber", "ukulele", "unanimous", "usb", "url"]
        if aWords.contains(w) || w.hasPrefix("eur") || w.hasPrefix("one-") { return false }
        return "aeiou".contains(f)
    }

    static func matchCase(_ replacement: String, like original: String) -> String {
        guard let f = original.first else { return replacement }
        if original.count > 1, original == original.uppercased(), original != original.lowercased() { return replacement.uppercased() }
        if f.isUppercase { return capFirst(replacement) }
        return replacement
    }

    static func capFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.uppercased() + s.dropFirst()
    }

    static func lastSentence(_ text: String) -> String {
        var cut = text.startIndex
        var i = text.startIndex
        while i < text.endIndex {
            let n = text.index(after: i)
            if ".!?\n".contains(text[i]), n < text.endIndex { cut = n }
            i = n
        }
        return String(text[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstLetterRange(_ ns: NSString) -> NSRange? {
        let s = ns as String
        guard let idx = s.firstIndex(where: { !$0.isWhitespace }) else { return nil }
        let rest = s[idx...]
        let end = rest.firstIndex(where: { $0.isWhitespace || ".,!?;:".contains($0) }) ?? rest.endIndex
        let r = NSRange(idx..<end, in: s)
        return r.length > 0 ? r : nil
    }
}

/// Next words the user really types after a word ("see" -> "you"), learned on device.
/// Counts are kept small (top words per word) and saved in the keyboard's own defaults.
final class UserBigrams {
    static let shared = UserBigrams()
    private let lock = NSLock()
    private var table: [String: [String: Int]] = [:]
    private var loaded = false
    private var dirty = 0
    private let key = "hh.userBigrams.v1"
    var defaults: UserDefaults = .standard

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let d = defaults.dictionary(forKey: key) as? [String: [String: Int]] { table = d }
    }

    static func norm(_ w: String) -> String {
        w.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
    }

    func record(_ prev: String, _ next: String) {
        let p = UserBigrams.norm(prev), n = UserBigrams.norm(next)
        guard p.count >= 1, n.count >= 1, p.count < 24, n.count < 24 else { return }
        lock.lock(); defer { lock.unlock() }
        load()
        var row = table[p] ?? [:]
        row[n, default: 0] += 1
        if row.count > 8 {
            // keep the most used words only
            row = Dictionary(uniqueKeysWithValues: row.sorted { $0.value > $1.value }.prefix(6).map { ($0.key, $0.value) })
        }
        table[p] = row
        if table.count > 3000 { table = table.filter { ($0.value.values.max() ?? 0) > 1 } }
        dirty += 1
        if dirty >= 25 { saveLocked() }
    }

    /// Words typed after `prev` at least `min` times, most used first.
    func next(_ prev: String, min: Int = 2) -> [String] {
        let p = UserBigrams.norm(prev)
        lock.lock(); defer { lock.unlock() }
        load()
        guard let row = table[p] else { return [] }
        return row.filter { $0.value >= min }.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { $0.key == "i" || $0.key.hasPrefix("i'") ? "I" + $0.key.dropFirst() : $0.key }
    }

    func save() { lock.lock(); saveLocked(); lock.unlock() }
    private func saveLocked() {
        guard dirty > 0 else { return }
        dirty = 0
        defaults.set(table, forKey: key)
    }
    func reset() { lock.lock(); table = [:]; dirty = 1; saveLocked(); lock.unlock() }

    /// Merge learned words in front of the list-based ones (no duplicates, at most 3).
    static func merge(learned: [String], base: [String]) -> [String] {
        var out: [String] = []
        for w in learned + base where !w.isEmpty && !out.contains(where: { $0.lowercased() == w.lowercased() }) {
            out.append(w)
            if out.count == 3 { break }
        }
        return out
    }
}
