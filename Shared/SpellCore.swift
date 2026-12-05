import Foundation

/// Pure (Foundation-only) autocorrect core: word tables, candidate generation and scoring.
/// Shared by the keyboard's GrammarEngine and unit-tested with `swift test`.
enum SpellCore {
    static let contractions: [String: String] = [
        "dont": "don't", "cant": "can't", "wont": "won't", "im": "I'm", "ive": "I've",
        "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't", "arent": "aren't",
        "werent": "weren't", "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't",
        "havent": "haven't", "hasnt": "hasn't", "hadnt": "hadn't", "youre": "you're", "theyre": "they're",
        "thats": "that's", "whats": "what's", "shes": "she's", "theres": "there's", "wheres": "where's",
        "youve": "you've", "theyve": "they've", "weve": "we've", "youll": "you'll", "theyll": "they'll",
        "wouldve": "would've", "couldve": "could've", "shouldve": "should've", "aint": "ain't",
        "heres": "here's", "whos": "who's", "doesn": "doesn't", "didn": "didn't",
    ]

    static let typos: [String: String] = [
        "teh": "the", "adn": "and", "recieve": "receive", "recieved": "received", "wierd": "weird",
        "definately": "definitely", "definatly": "definitely", "seperate": "separate", "occured": "occurred",
        "untill": "until", "wich": "which", "becuase": "because", "becasue": "because", "beleive": "believe",
        "thier": "their", "freind": "friend", "freinds": "friends", "tommorow": "tomorrow", "tomorow": "tomorrow",
        "goverment": "government", "enviroment": "environment", "accomodate": "accommodate", "alot": "a lot",
        "realy": "really", "truely": "truly", "hte": "the", "taht": "that", "waht": "what",
        "jsut": "just", "knwo": "know", "konw": "know", "ot": "to", "fo": "of", "yuo": "you", "ur": "your",
        "pls": "please", "plz": "please", "thx": "thanks", "becaus": "because", "probaly": "probably",
        "basicly": "basically", "finaly": "finally", "begining": "beginning", "calender": "calendar",
        "embarass": "embarrass", "existance": "existence", "foriegn": "foreign", "occassion": "occasion",
        "publically": "publicly", "neccessary": "necessary", "necesary": "necessary", "sucess": "success",
    ]

    static let neighbours: [Character: String] = [
        "q": "wa", "w": "qeas", "e": "wrds", "r": "etdf", "t": "ryfg", "y": "tugh", "u": "yihj", "i": "uojk", "o": "ipkl", "p": "ol",
        "a": "qwsz", "s": "awedxz", "d": "serfcx", "f": "drtgvc", "g": "ftyhbv", "h": "gyujnb", "j": "huikmn", "k": "jiolm", "l": "kop",
        "z": "asx", "x": "zsdc", "c": "xdfv", "v": "cfgb", "b": "vghn", "n": "bhjm", "m": "njk",
    ]

    /// Optimal-string-alignment distance (counts a swap of two letters as one edit).
    static func damerau(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1 && j > 1 && x[i - 1] == y[j - 2] && x[i - 2] == y[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[x.count][y.count]
    }

    private static let alphabet = Array("abcdefghijklmnopqrstuvwxyz")

    /// All strings one edit away (delete, swap, replace, insert).
    static func edits1(_ w: String) -> [(String, Bool)] {
        let c = Array(w)
        var out: [(String, Bool)] = []   // (candidate, isAdjacentKeyReplace)
        for i in 0..<c.count {
            var d = c; d.remove(at: i); out.append((String(d), false))
            if i + 1 < c.count { var t = c; t.swapAt(i, i + 1); out.append((String(t), true)) }
            for a in alphabet where a != c[i] {
                var r = c; r[i] = a
                out.append((String(r), neighbours[c[i]]?.contains(a) ?? false))
            }
        }
        for i in 0...c.count {
            for a in alphabet {
                var n = c; n.insert(a, at: i)
                // doubling a letter ("helo" -> "hello") is a very common slip: treat like a neighbour key
                let doubled = (i > 0 && c[i - 1] == a) || (i < c.count && c[i] == a)
                out.append((String(n), doubled))
            }
        }
        return out
    }


    static func matchCase(_ new: String, like old: String) -> String {
        guard !new.isEmpty, let f = old.first else { return new }
        if new == "I" || new.hasPrefix("I'") { return new }
        if old.count > 1 && old == old.uppercased() && old.rangeOfCharacter(from: .letters) != nil { return new.uppercased() }
        if f.isUppercase { return new.prefix(1).uppercased() + new.dropFirst() }
        return new
    }


    /// Fixes that never need a dictionary: i -> I, contractions, well-known typos.
    static func quickFix(_ word: String) -> String? {
        let lower = word.lowercased()
        if word == "i" { return "I" }
        if let c = contractions[lower] { return matchCase(c, like: word) }
        if let t = typos[lower], t != lower { return matchCase(t, like: word) }
        return nil
    }

    /// Words we never auto-change: short, non-ASCII, acronyms, names mid-sentence, camelCase.
    static func eligible(_ word: String, sentenceStart: Bool) -> Bool {
        guard word.count >= 3, word.allSatisfy({ $0.isLetter && $0.isASCII }) else { return false }
        if word == word.uppercased() { return false }
        if let f = word.first, f.isUppercase, !sentenceStart { return false }
        if word.dropFirst().contains(where: { $0.isUppercase }) { return false }
        return true
    }

    /// True when `cand` is `w` with one letter doubled.
    static func isDoubling(_ w: String, _ cand: String) -> Bool {
        let a = Array(w), b = Array(cand)
        guard b.count == a.count + 1 else { return false }
        for i in 0..<b.count where i > 0 && b[i] == b[i - 1] {
            var t = b; t.remove(at: i)
            if t == a { return true }
        }
        return false
    }

    /// Best replacement among 1-edit dictionary words and spell-checker guesses.
    /// Score = edit distance first, then word frequency, with bonuses for neighbouring-key typos.
    /// Typing-aware edit distance: a neighbouring key, swapped letters or a doubled / missed double
    /// letter cost less than an unrelated letter. (Optimal string alignment with weights.)
    static func keyDistance(_ typed: String, _ cand: String) -> Double {
        let a = Array(typed), b = Array(cand)
        if a.isEmpty { return Double(b.count) * 0.8 }
        if b.isEmpty { return Double(a.count) * 0.8 }
        var d = Array(repeating: Array(repeating: 0.0, count: b.count + 1), count: a.count + 1)
        for i in 1...a.count { d[i][0] = d[i - 1][0] + 0.8 }
        for j in 1...b.count { d[0][j] = d[0][j - 1] + 0.8 }
        for i in 1...a.count {
            for j in 1...b.count {
                let extra = (i >= 2 && a[i - 1] == a[i - 2]) ? 0.5 : 0.8          // typed a letter too many
                let missed = (j >= 2 && b[j - 1] == b[j - 2]) ? 0.5 : 0.8         // missed a (double) letter
                let sub: Double = a[i - 1] == b[j - 1] ? 0 : ((neighbours[a[i - 1]]?.contains(b[j - 1]) ?? false) ? 0.6 : 1.0)
                d[i][j] = min(d[i - 1][j] + extra, d[i][j - 1] + missed, d[i - 1][j - 1] + sub)
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 0.6)
                }
            }
        }
        return d[a.count][b.count]
    }

    static func best(for word: String, rank: (String) -> Int?, guesses: [String] = []) -> String? {
        let lower = word.lowercased()
        var best: (word: String, score: Int)?
        func consider(_ cand: String, distance: Int, adjacent: Bool) {
            var score = distance * 50_000 + (rank(cand) ?? 40_000)
            if adjacent { score -= 6_000 }
            if isDoubling(lower, cand) { score -= 3_000 }   // "helo" -> "hello" beats "help"
            if cand.first == lower.first { score -= 2_000 }
            // typing-aware tie-break between candidates at the same edit distance
            score += Int(keyDistance(lower, cand) * 4_000)
            if best == nil || score < best!.score { best = (cand, score) }
        }
        for (cand, adj) in edits1(lower) where rank(cand) != nil {
            consider(cand, distance: 1, adjacent: adj)
        }
        // spell-checker guesses: up to 2 edits for words of 5+ letters when the slips are typing-like
        for g in guesses.prefix(6) {
            let gl = g.lowercased()
            guard !gl.contains(" "), gl.allSatisfy({ $0.isLetter || $0 == "'" }) else { continue }
            let d = damerau(lower, gl)
            let ok = d <= 1 || (d == 2 && (word.count >= 6 || (word.count >= 5 && keyDistance(lower, gl) <= 1.6)))
            if ok { consider(gl, distance: d, adjacent: false) }
        }
        guard let b = best, b.word != lower else { return nil }
        return matchCase(b.word, like: word)
    }

    /// Emoji offered in the suggestion bar for common words.
    static let emojiFor: [String: String] = [
        "love": "❤️", "loved": "❤️", "heart": "❤️", "haha": "😂", "hahaha": "😂", "lol": "😂", "lmao": "🤣",
        "happy": "😊", "smile": "😊", "sad": "😢", "cry": "😭", "crying": "😭", "angry": "😠", "mad": "😠",
        "kiss": "😘", "kisses": "😘", "hug": "🤗", "hugs": "🤗", "miss": "🥺", "please": "🙏", "pray": "🙏",
        "thanks": "🙏", "thank": "🙏", "yes": "👍", "ok": "👌", "okay": "👌", "cool": "😎", "fire": "🔥",
        "hot": "🔥", "lit": "🔥", "party": "🎉", "congrats": "🎉", "congratulations": "🎉", "birthday": "🎂",
        "cake": "🎂", "gift": "🎁", "sleep": "😴", "tired": "😴", "night": "🌙", "goodnight": "🌙", "morning": "☀️",
        "sun": "☀️", "rain": "🌧️", "coffee": "☕", "food": "🍔", "pizza": "🍕", "beer": "🍺", "wine": "🍷",
        "money": "💰", "cash": "💵", "music": "🎵", "song": "🎵", "dance": "💃", "car": "🚗", "home": "🏠",
        "work": "💼", "phone": "📱", "beautiful": "😍", "gorgeous": "😍", "cute": "🥰", "baby": "👶", "babe": "😘",
        "dog": "🐶", "cat": "🐱", "flower": "🌸", "flowers": "💐", "rose": "🌹", "star": "⭐", "wow": "😮",
        "omg": "😱", "think": "🤔", "thinking": "🤔", "sorry": "😔", "strong": "💪", "win": "🏆",
        "game": "🎮", "ball": "⚽", "football": "⚽", "basketball": "🏀", "travel": "✈️", "plane": "✈️",
        "beach": "🏖️", "christmas": "🎄", "eyes": "👀", "clap": "👏", "perfect": "💯", "hundred": "💯",
        "sick": "🤒", "yum": "😋", "delicious": "😋", "hello": "👋", "hi": "👋", "bye": "👋", "deal": "🤝",
    ]
}
