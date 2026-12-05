import Foundation

/// Pure text helpers for HelloHex Voice (Hex-style dictation). Linux-testable.
enum VoiceText {
    /// Whisper adds tags like [BLANK_AUDIO] or (music); drop them and tidy spaces.
    static func cleanWhisper(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\((?:music|applause|laughs?|silence|noise|inaudible)[^)]*\\)", with: " ",
                                   options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Custom word list: names and terms keep the exact spelling the user typed in.
    static func applyCasing(_ text: String, words: [String]) -> String {
        var t = text
        for raw in words {
            let w = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.isEmpty else { continue }
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: w) + "(?![\\p{L}\\p{N}])"
            t = t.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: w),
                                       options: [.regularExpression, .caseInsensitive])
        }
        return t
    }

    /// What the field should contain after ✓. Whole-field mode (default): only the cleaned dictation —
    /// the existing text and the raw live words are both replaced. Dictated-part mode: the raw words are
    /// swapped for the cleaned text in place (or added once if they can't be found). Never duplicates.
    static func finalField(field: String, raw: String, cleaned: String, replaceWhole: Bool) -> String {
        let c = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if replaceWhole { return c }
        let r = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.isEmpty, let i = field.range(of: r, options: .backwards) {
            return field.replacingCharacters(in: i, with: c)
        }
        if field.contains(c) { return field }                       // already there: never add it twice
        let base = field.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? c : field.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) + " " + c
    }

    /// Fast local clean-up when no AI answers: Pidgin -> standard English, fillers, punctuation,
    /// capitals and safe grammar fixes. Never adds or invents words.
    static func localClean(_ text: String) -> String {
        var t = PidginEnglish.ensureStandard(DictationPolish.polish(text))
        let fixed = AutoGrammar.correct(t, addEndPunctuation: true)
        if AutoGrammar.isConservativeChange(t, fixed) { t = fixed }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if let f = t.first, f.isLowercase { t = f.uppercased() + t.dropFirst() }
        if let l = t.last, l.isLetter || l.isNumber { t += "." }
        return t
    }

    /// Hints for Apple's recognizer: Pidgin/Nigerian words for understanding, plus the custom list.
    static func hints(custom: [VoiceCorrection], vocab: [String]) -> [String] {
        Array(PidginEnglish.recognizerHints(custom: custom, personal: vocab).prefix(100))
    }
}
