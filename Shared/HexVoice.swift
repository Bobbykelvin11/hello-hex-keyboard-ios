import Foundation

/// How dictated text is written (Hex-style styles). Output is always standard English
/// except Verbatim, which keeps your exact words (punctuation + capitals only).
enum VoiceStyle: String, CaseIterable, Codable, Identifiable {
    case polished, casual, notes, verbatim
    var id: String { rawValue }
    var title: String {
        switch self {
        case .polished: return "Polished"
        case .casual: return "Casual"
        case .notes: return "Notes"
        case .verbatim: return "As said"
        }
    }
    var caption: String {
        switch self {
        case .polished: return "Clean, correct standard English"
        case .casual: return "Relaxed and natural, still correct English"
        case .notes: return "Short bullet points"
        case .verbatim: return "Your exact words, with punctuation"
        }
    }
    var icon: String {
        switch self {
        case .polished: return "sparkles"
        case .casual: return "face.smiling"
        case .notes: return "list.bullet"
        case .verbatim: return "quote.bubble"
        }
    }
}

/// Pure, offline voice text rules (unit-tested): spoken punctuation, "actually/I mean" self-corrections,
/// stutter repeats, "first … second …" numbered lists, custom word replacements.
enum HexVoice {
    static let spokenPunctuation: [(String, String)] = [
        ("question mark", "?"), ("exclamation mark", "!"), ("exclamation point", "!"),
        ("full stop", "."), ("period", "."), ("comma", ","), ("colon", ":"), ("semicolon", ";"),
        ("new paragraph", "\n\n"), ("new line", "\n"), ("next line", "\n"),
        ("open bracket", "("), ("close bracket", ")"), ("dash", " -"), ("hyphen", "-"),
    ]

    /// "see you comma then period" -> "see you, then."
    static func applySpokenPunctuation(_ s: String) -> String {
        var t = " " + s + " "
        for (word, mark) in spokenPunctuation {
            let pattern = "(?i)[ ,]*\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b[ ]*"
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let replacement: String
            switch mark {
            case "\n", "\n\n": replacement = mark
            case "(": replacement = " ("
            default: replacement = mark + " "
            }
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
        }
        // tidy spaces before marks and doubled spaces
        t = t.replacingOccurrences(of: " +([,.!?;:)])", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "[ ]{2,}", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// "Friday at 3pm, actually 4pm" -> "Friday at 4pm"; "the the" -> "the".
    static func applySelfCorrections(_ s: String) -> String {
        var t = s
        // "X, actually Y" / "X, I mean Y" / "X, sorry Y" / "X no wait Y": replace the last word(s) before the marker with Y's length
        let markers = ["actually", "i mean", "sorry", "no wait", "scratch that"]
        for m in markers {
            let pattern = "(?i)\\b(\\S+(?: \\S+)?)[,]? " + m + "[,]? (\\S+(?: \\S+)?)"
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            var guardCount = 0
            while let match = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), guardCount < 5 {
                guardCount += 1
                guard let r0 = Range(match.range, in: t), let r1 = Range(match.range(at: 1), in: t), let r2 = Range(match.range(at: 2), in: t) else { break }
                let before = String(t[r1]).split(separator: " ")
                let after = String(t[r2]).split(separator: " ")
                // Only treat it as a correction when the replaced chunk looks like the same kind of thing
                // (both contain digits, or both are single words).
                let digits = before.last.map { $0.contains(where: \.isNumber) } ?? false
                let digitsAfter = after.first.map { $0.contains(where: \.isNumber) } ?? false
                guard digits == digitsAfter else { break }
                let keep = before.count > after.count ? before.prefix(before.count - after.count).joined(separator: " ") + " " : ""
                t.replaceSubrange(r0, with: keep + after.joined(separator: " "))
            }
        }
        // stutters: "I I think" -> "I think" (not "had had")
        let allowed: Set<String> = ["had", "that", "is"]
        var words = t.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var i = 1
        while i < words.count {
            let a = words[i - 1].lowercased(), b = words[i].lowercased()
            if !a.isEmpty, a == b, a.allSatisfy(\.isLetter), !allowed.contains(a) { words.remove(at: i) } else { i += 1 }
        }
        t = words.joined(separator: " ")
        return t
    }

    static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]

    /// "first buy milk second call mum third pay rent" -> numbered list (needs first + second).
    static func numberedList(_ s: String) -> String? {
        let lower = s.lowercased()
        guard lower.contains("first"), lower.contains("second") else { return nil }
        var items: [String] = []
        var rest = s
        var intro = ""
        for (idx, ord) in ordinals.enumerated() {
            guard let r = rest.range(of: "\\b" + ord + "(ly)?\\b[,:]?", options: [.regularExpression, .caseInsensitive]) else {
                if idx < 2 { return nil }
                break
            }
            let head = String(rest[..<r.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:\n"))
            if idx == 0 { intro = head } else { items.append(head) }
            rest = String(rest[r.upperBound...])
        }
        let last = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:\n"))
        items.append(last)
        items = items.filter { !$0.isEmpty }
        guard items.count >= 2 else { return nil }
        var out = intro.isEmpty ? "" : capitalizeFirst(intro) + (intro.hasSuffix(":") ? "\n" : ":\n")
        for (n, it) in items.enumerated() {
            out += "\(n + 1). " + capitalizeFirst(it) + (n == items.count - 1 ? "" : "\n")
        }
        return out
    }

    /// Your word list: "jet hub" -> "GitHub" (whole words, any case).
    static func applyReplacements(_ s: String, _ list: [VoiceCorrection]) -> String {
        var t = s
        for c in list where !c.from.trimmingCharacters(in: .whitespaces).isEmpty {
            let pattern = "(?i)\\b" + NSRegularExpression.escapedPattern(for: c.from.trimmingCharacters(in: .whitespaces)) + "\\b"
            t = t.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: c.to), options: .regularExpression)
        }
        return t
    }

    static func capitalizeFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.uppercased() + s.dropFirst()
    }

    /// Bullet notes offline: one bullet per sentence.
    static func localNotes(_ s: String) -> String {
        let parts = s.replacingOccurrences(of: "\n", with: ". ")
            .split(whereSeparator: { ".!?;".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard parts.count > 1 else { return s }
        return parts.map { "• " + capitalizeFirst($0) }.joined(separator: "\n")
    }

    /// Rules that run before any AI (and are the whole job when there's no AI).
    static func preprocess(_ raw: String, replacements: [VoiceCorrection]) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        t = applyReplacements(t, replacements)
        t = applySpokenPunctuation(t)
        t = applySelfCorrections(t)
        return t
    }
}
