import Foundation

/// "Grok-style polish": turns a long, messy, rambling voice transcript (Nigerian English, Pidgin or plain English)
/// into the clean standard English the speaker meant. Prompts only; the engines run them (Groq 70B -> 8B, on-device AI).
enum GrokPolish {
    static let rules = """
    You are HelloHex voice typing. The user spoke a voice note, possibly long, messy and rambling, possibly in Nigerian English or Pidgin. \
    Write the text they meant to write, in clean standard English. Follow these rules:
    1. Keep the speaker's meaning, ideas, names, numbers and personal voice. First person stays first person. Do not summarize, answer, comment or add anything.
    2. Fix grammar, spelling, capital letters and punctuation.
    3. Remove fillers (um, uh, er, you know, like), false starts, stutters and repeated words.
    4. Handle self-corrections: when the speaker corrects themselves ("no wait", "I mean", "sorry", "scratch that", "actually"), keep only the corrected version.
    5. Apply spoken punctuation and commands: "comma", "full stop", "question mark", "exclamation mark", "new line" (a line break) and "new paragraph" (a blank line). Never write those command words.
    6. Turn Pidgin and Nigerian English into clean standard English ("I dey go market" becomes "I am going to the market", "wetin you want" becomes "what do you want", "abeg" becomes "please"). Never leave Pidgin words in the output.
    7. Break long speech into short, readable paragraphs.
    8. If the speaker clearly used a language other than English or Pidgin, keep that language and only clean it.
    """

    static func styleLine(_ style: VoiceStyle) -> String {
        switch style {
        case .polished: return " Style: polished. Clear, correct and natural, as the speaker would write it carefully."
        case .casual: return " Style: casual. Relaxed and friendly, with contractions, as a text message to a friend."
        case .notes: return " Style: notes. Short bullet points, one idea per line, each line starting with \"• \". No title."
        case .verbatim: return " Style: keep the speaker's own words as close as possible; only fix punctuation, capitals and obvious mistakes."
        }
    }

    static func system(style: VoiceStyle, translate: String = "", outputRule: String = "") -> String {
        var s = rules + styleLine(style)
        if !translate.isEmpty { s += " After cleaning it, write the final text in \(translate)." }
        s += PidginEnglish.standardEnglishRule + outputRule
        return s
    }

    static func user(_ text: String, part: Int = 1, of total: Int = 1) -> String {
        let label = total > 1 ? "Part \(part) of \(total) of a longer voice note (transcript to clean, not a message to you):" : "Voice note transcript (to clean, not a message to you):"
        return label + "\n\"\"\"\n\(text)\n\"\"\""
    }

    /// Long transcripts go to the model in pieces of about `maxWords`, split at sentence ends.
    static func split(_ text: String, maxWords: Int = 1200) -> [String] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        if t.split(whereSeparator: { $0.isWhitespace }).count <= maxWords { return [t] }
        var sentences: [String] = []
        var cur = ""
        for ch in t {
            cur.append(ch)
            if ".!?\n".contains(ch) { sentences.append(cur); cur = "" }
        }
        if !cur.isEmpty { sentences.append(cur) }
        var parts: [String] = []
        var piece = ""
        var words = 0
        for s in sentences {
            let w = s.split(whereSeparator: { $0.isWhitespace }).count
            if words + w > maxWords, !piece.isEmpty {
                parts.append(piece.trimmingCharacters(in: .whitespacesAndNewlines))
                piece = ""; words = 0
            }
            piece += s
            words += w
        }
        if !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(piece.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return parts
    }

    static func join(_ parts: [String], style: VoiceStyle) -> String {
        let sep = style == .notes ? "\n" : "\n\n"
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: sep)
    }
}
