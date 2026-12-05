import Foundation

/// Offline, rule-based rewriting. Always available, no network, tiny memory.
enum RewriteEngine {

    // MARK: Core helpers

    /// Replace whole words/phrases (case-insensitive), keeping the original capitalization.
    static func replace(_ text: String, _ pairs: [(String, String)]) -> String {
        var t = text
        for (from, to) in pairs {
            let pattern = "(?<![\\w'’])" + NSRegularExpression.escapedPattern(for: from) + "(?![\\w'’])"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let matches = re.matches(in: t, range: NSRange(location: 0, length: (t as NSString).length))
            for m in matches.reversed() {
                let ns = t as NSString
                let orig = ns.substring(with: m.range)
                t = ns.replacingCharacters(in: m.range, with: GrammarEngine.matchCase(to, like: orig))
            }
        }
        return t
    }

    static func normalizeQuotes(_ s: String) -> String {
        s.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
    }

    static func capitalizeSentences(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "(^|[.!?]\\s+|\\n\\s*)([a-z])", options: []) else { return s }
        var t = s
        for m in re.matches(in: t, range: NSRange(location: 0, length: (t as NSString).length)).reversed() {
            let ns = t as NSString
            let r = m.range(at: 2)
            t = ns.replacingCharacters(in: r, with: ns.substring(with: r).uppercased())
        }
        if let re2 = try? NSRegularExpression(pattern: "(?<![A-Za-z'.])i(?![A-Za-z.])", options: []) {
            t = re2.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: "I")
        }
        return t
    }

    static func tidy(_ s: String) -> String {
        var t = s
        let subs: [(String, String)] = [
            ("[ \\t]{2,}", " "),
            ("[ \\t]+([,.!?;:])", "$1"),
            (",\\s*([.!?])", "$1"),
            ("([.!?])\\s*,", "$1"),
            ("(^|\\n)[\\s,;:]+", "$1"),
            (",{2,}", ","),
            ("([.!?]\\s+)[,;:]\\s*", "$1"),
        ]
        for (p, r) in subs { t = t.replacingOccurrences(of: p, with: r, options: .regularExpression) }
        t = capitalizeSentences(t)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func ensureEndPunctuation(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = t.last else { return t }
        if last.isLetter || last.isNumber { return t + "." }
        return t
    }

    static func removeEmoji(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { sc in
            !(sc.properties.isEmojiPresentation || (sc.properties.isEmoji && sc.value > 0x238C) || sc.value == 0xFE0F || sc.value == 0x200D)
        }))
    }

    static func sentences(_ s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: "[^.!?\\n]+[.!?]*", options: []) else { return [s] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: Word lists

    static let fillers: [(String, String)] = [
        ("you know,", ""), ("you know", ""), ("I mean,", ""), ("like,", ""), ("so yeah", ""), ("um,", ""), ("umm,", ""),
        ("uh,", ""), ("um", ""), ("umm", ""), ("uh", ""), ("uhh", ""), ("uhm", ""), ("er", ""), ("erm", ""), ("ah", ""), ("hmm", ""),
        ("basically", ""), ("literally", ""), ("actually", ""), ("sort of", ""), ("kind of", ""), ("kinda", ""), ("sorta", ""),
    ]

    static let expansions: [(String, String)] = [
        ("don't", "do not"), ("doesn't", "does not"), ("didn't", "did not"), ("can't", "cannot"), ("won't", "will not"),
        ("wouldn't", "would not"), ("couldn't", "could not"), ("shouldn't", "should not"), ("isn't", "is not"),
        ("aren't", "are not"), ("wasn't", "was not"), ("weren't", "were not"), ("haven't", "have not"), ("hasn't", "has not"),
        ("hadn't", "had not"), ("I'm", "I am"), ("I've", "I have"), ("I'll", "I will"), ("I'd", "I would"),
        ("you're", "you are"), ("you've", "you have"), ("you'll", "you will"), ("we're", "we are"), ("we've", "we have"),
        ("we'll", "we will"), ("they're", "they are"), ("they've", "they have"), ("they'll", "they will"),
        ("it's", "it is"), ("that's", "that is"), ("there's", "there is"), ("what's", "what is"), ("let's", "let us"),
        ("he's", "he is"), ("she's", "she is"), ("who's", "who is"), ("here's", "here is"),
    ]

    static let formalWords: [(String, String)] = [
        ("hey there", "Hello"), ("hey", "Hello"), ("hiya", "Hello"), ("yeah", "yes"), ("yep", "yes"), ("yup", "yes"), ("nope", "no"),
        ("gonna", "going to"), ("wanna", "want to"), ("gotta", "have to"), ("kinda", "somewhat"), ("sorta", "somewhat"),
        ("thanks a lot", "thank you very much"), ("thanks", "thank you"), ("thx", "thank you"), ("ty", "thank you"),
        ("pls", "please"), ("plz", "please"), ("asap", "as soon as possible"), ("btw", "by the way"),
        ("fyi", "for your information"), ("info", "information"), ("stuff", "materials"), ("a lot of", "many"),
        ("get back to you", "follow up with you"), ("check out", "review"), ("figure out", "determine"),
        ("find out", "learn"), ("awesome", "excellent"), ("cool", "great"), ("guys", "everyone"), ("ok", "all right"),
        ("okay", "all right"), ("bye", "goodbye"), ("cheers", "best regards"), ("kids", "children"), ("buy", "purchase"),
        ("help me", "assist me"), ("lol", ""), ("lmao", ""), ("haha", ""),
    ]

    static let casualWords: [(String, String)] = [
        ("cannot", "can't"), ("hello", "hey"), ("greetings", "hi"), ("thank you very much", "thanks so much"),
        ("thank you", "thanks"), ("as soon as possible", "ASAP"), ("best regards", "cheers"), ("kind regards", "cheers"),
        ("regards", "cheers"), ("dear", "hi"), ("however", "but"), ("therefore", "so"), ("additionally", "also"),
        ("furthermore", "plus"), ("purchase", "buy"), ("assist", "help"), ("assistance", "help"), ("require", "need"),
        ("approximately", "about"), ("utilize", "use"), ("sufficient", "enough"), ("inform", "tell"), ("obtain", "get"),
        ("commence", "start"), ("terminate", "end"), ("regarding", "about"), ("prior to", "before"),
        ("in addition", "also"), ("nevertheless", "still"), ("children", "kids"), ("I apologize", "sorry"),
    ]

    static let hedges: [(String, String)] = [
        ("I'm not sure, but", ""), ("I'm not sure but", ""), ("I might be wrong, but", ""), ("I might be wrong but", ""),
        ("sorry to bother you, but", ""), ("sorry to bother you", ""), ("I was wondering if you could", "please"),
        ("would it be possible to", "please"), ("could you possibly", "could you"), ("I think that", ""), ("I think", ""),
        ("I feel like", ""), ("I believe", ""), ("I guess", ""), ("maybe", ""), ("perhaps", ""), ("probably", ""),
        ("hopefully", ""), ("just", ""), ("sort of", ""), ("kind of", ""), ("a little bit", ""), ("somewhat", ""),
        ("if that's okay", ""), ("if that's ok", ""), ("if possible", ""), ("I will try to", "I will"),
        ("I'll try to", "I'll"), ("try to", ""), ("I hope to", "I will"), ("a bit", ""),
    ]

    static let wordy: [(String, String)] = [
        ("in order to", "to"), ("due to the fact that", "because"), ("at this point in time", "now"),
        ("in the event that", "if"), ("for the purpose of", "for"), ("a lot of", "many"), ("is able to", "can"),
        ("are able to", "can"), ("I just wanted to", "I want to"), ("I wanted to let you know that", ""),
        ("I wanted to let you know", ""), ("I think that", ""), ("I think", ""), ("just", ""), ("really", ""),
        ("very", ""), ("totally", ""), ("completely", ""), ("that being said,", ""), ("as a matter of fact,", ""),
        ("it is important to note that", ""), ("please note that", ""), ("in my opinion,", ""), ("in my opinion", ""),
        ("with regard to", "about"), ("in regards to", "about"), ("whether or not", "whether"), ("each and every", "every"),
        ("first and foremost", "first"), ("the reason why is that", "because"), ("make a decision", "decide"),
        ("give consideration to", "consider"), ("at the end of the day", ""), ("in the near future", "soon"),
        ("on a daily basis", "daily"), ("a large number of", "many"), ("the majority of", "most"),
    ]

    static let stronger: [(String, String)] = [
        ("very good", "excellent"), ("very bad", "terrible"), ("very big", "huge"), ("very small", "tiny"),
        ("very happy", "delighted"), ("very sad", "heartbroken"), ("very tired", "exhausted"), ("very important", "essential"),
        ("very hard", "difficult"), ("very easy", "effortless"), ("very fast", "rapid"), ("very angry", "furious"),
        ("very scared", "terrified"), ("very smart", "brilliant"), ("very beautiful", "stunning"), ("very cold", "freezing"),
        ("very hot", "scorching"), ("very hungry", "starving"), ("very nice", "lovely"), ("very busy", "swamped"),
        ("really good", "excellent"), ("really bad", "terrible"), ("really important", "crucial"), ("really happy", "thrilled"),
        ("super excited", "thrilled"), ("very excited", "thrilled"),
    ]

    // MARK: Actions

    /// Voice typing clean-up: capitalization, punctuation spacing, um/uh only. Never changes words.
    static func polishDictation(_ s: String) -> String { DictationPolish.polish(s) }

    static func fixGrammar(_ s: String) -> String {
        ensureEndPunctuation(tidy(GrammarEngine.shared.fixAll(normalizeQuotes(s), endPunctuation: true)))
    }

    static func improve(_ s: String) -> String {
        var t = GrammarEngine.shared.fixAll(normalizeQuotes(s), endPunctuation: true)
        t = replace(t, fillers)
        t = replace(t, stronger)
        return ensureEndPunctuation(tidy(t))
    }

    static func shorten(_ s: String) -> String {
        var t = GrammarEngine.shared.fixAll(normalizeQuotes(s))
        t = replace(t, fillers)
        t = replace(t, wordy)
        var seen = Set<String>()
        let unique = sentences(tidy(t)).filter { seen.insert($0.lowercased()).inserted }
        return ensureEndPunctuation(tidy(unique.joined(separator: " ")))
    }

    static func formal(_ s: String) -> String {
        var t = GrammarEngine.shared.fixAll(normalizeQuotes(s))
        t = replace(t, fillers)
        t = replace(t, expansions)
        t = replace(t, formalWords)
        t = removeEmoji(t)
        t = t.replacingOccurrences(of: "!+", with: ".", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\?{2,}", with: "?", options: .regularExpression)
        return ensureEndPunctuation(tidy(t))
    }

    static func professional(_ s: String) -> String {
        var t = formal(s)
        t = replace(t, wordy.filter { $0.0 != "very" && $0.0 != "really" })
        return ensureEndPunctuation(tidy(t))
    }

    static func casual(_ s: String) -> String {
        var t = GrammarEngine.shared.fixAll(normalizeQuotes(s))
        t = replace(t, expansions.map { ($0.1, $0.0) })
        t = replace(t, casualWords)
        return tidy(t)
    }

    static func friendly(_ s: String) -> String {
        var t = casual(s)
        let lower = t.lowercased()
        let greetings = ["hi", "hey", "hello", "good morning", "good afternoon", "good evening", "dear"]
        if !greetings.contains(where: { lower.hasPrefix($0) }) && sentences(t).count >= 2 { t = "Hi! " + t }
        let asks = ["can you", "could you", "would you", "please", "let me know"]
        if asks.contains(where: { lower.contains($0) }) && !lower.contains("thank") {
            t = ensureEndPunctuation(t) + " Thanks so much!"
        } else if t.hasSuffix(".") {
            t = String(t.dropLast()) + "!"
        }
        return tidy(t)
    }

    static func confident(_ s: String) -> String {
        var t = GrammarEngine.shared.fixAll(normalizeQuotes(s))
        t = replace(t, fillers)
        t = replace(t, hedges)
        t = t.replacingOccurrences(of: "\\?{2,}", with: "?", options: .regularExpression)
        return ensureEndPunctuation(tidy(t))
    }

    static func basicSummary(_ s: String) -> String {
        let sents = sentences(normalizeQuotes(s))
        guard sents.count > 2 else { return shorten(s) }
        return shorten(sents.prefix(2).joined(separator: " "))
    }
}
