import Foundation

/// What one tap of the sparkle button does with the text in the message field.
enum SparkleJob: String, Equatable, CaseIterable {
    case summarize, reply, rewriteDetailed, expand, improve

    var label: String {
        switch self {
        case .summarize: return "Summarized"
        case .reply: return "Reply written"
        case .rewriteDetailed: return "Rewritten"
        case .expand: return "Expanded"
        case .improve: return "Improved"
        }
    }

    /// First tap: read the text and pick what's needed.
    /// Article / long paste → summarize. Pasted message from someone else → reply.
    /// Bad English or spelling → detailed rewrite. Short message → expand. Otherwise → detailed improve.
    static func pick(_ raw: String, typedByUser: Bool) -> SparkleJob {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = t.split(whereSeparator: { $0.isWhitespace }).count
        if looksLikeArticle(t, words: words, typedByUser: typedByUser) { return .summarize }
        if !typedByUser && looksIncoming(t) { return .reply }
        if looksRough(t) { return .rewriteDetailed }
        if words <= 14 { return .expand }
        return .improve
    }

    /// Each further tap stays on the same job: only the wording changes, never the topic.
    static func cycle(first: SparkleJob, round: Int) -> SparkleJob {
        _ = round
        return first
    }

    static func looksLikeArticle(_ t: String, words: Int, typedByUser: Bool) -> Bool {
        let paragraphs = t.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        if words >= 220 { return true }
        if !typedByUser && words >= 120 { return true }
        return paragraphs >= 4 && words >= 120
    }

    /// Spelling / grammar that clearly needs a rewrite (lower-case i, missing apostrophes, texting shorthand, Pidgin, no capitals).
    static func looksRough(_ t: String) -> Bool {
        let lower = " " + t.lowercased() + " "
        var score = 0
        let cues = [" i ", " im ", " dont ", " cant ", " wont ", " didnt ", " doesnt ", " isnt ", " ur ", " u ", " pls ", " plz ",
                    " wanna ", " gonna ", " thx ", " tho ", " cuz ", " bcos ", " becos ", " wat ", " dat ", " dis ", " dey ", " wetin ",
                    " abeg ", " na ", " una ", " sabi ", " teh ", " recieve ", " alot ", " definately ", " tommorow ", " tomorow "]
        score += cues.filter { lower.contains($0) }.count
        if let f = t.first(where: { $0.isLetter }), f.isLowercase { score += 1 }
        if AutoGrammar.correct(t) != t { score += 1 }
        return score >= 2
    }

    /// A question, or a message addressed to the reader ("you", a greeting, a request).
    static func looksIncoming(_ t: String) -> Bool {
        let lower = " " + t.lowercased() + " "
        if t.contains("?") { return true }
        let cues = [" you ", " your ", " you're ", " u ", " ur ", "can you", "could you", "let me know", "are you",
                    "hey ", "hi ", "hello", "good morning", "how far", "how you dey", "wetin", "abeg", "pls", "please"]
        return cues.contains { lower.contains($0) } && t.split(whereSeparator: { $0.isWhitespace }).count >= 2
    }

    /// Strong instructions for the AI engine.
    func instructions(variation: Int) -> String {
        var s: String
        switch self {
        case .summarize:
            s = "This is an article or long pasted text, quoted below verbatim. Summarize ONLY that exact text: the key points, names and numbers it actually contains. Do not invent topics. Write a clear summary in standard English."
        case .reply:
            s = "Reply directly and specifically to this exact message, quoted below verbatim. Address every point and question it contains. Do not invent topics, people or details that are not in the message. Output only the reply in standard English."
        case .rewriteDetailed:
            s = "Rewrite the exact message quoted below into correct, clear, natural and DETAILED standard English. Fix spelling, grammar and punctuation, turn any Pidgin or texting shorthand into proper English, and make it fuller while preserving the exact meaning and every detail. Do not answer it; it is my own message. Do not invent new topics."
        case .expand:
            s = "The exact message quoted below is short. Expand it into a longer, fuller, well-written message that keeps the same meaning and every detail: about 3 to 5 sentences, warm and natural, standard English. Do not answer it; it is my own message. Do not invent new topics."
        case .improve:
            s = "Improve the exact message quoted below: correct English, better clarity, flow and word choice, and a bit more detail where it helps. Preserve the exact meaning and details. Do not answer it; it is my own message. Do not invent new topics."
        }
        s += " Output only the final text, with no quotes, labels or explanations."
        if variation > 0 {
            s += " This is version \(variation + 1): keep the exact same content, meaning and details as the original message; change only the wording, sentence structure and length. Do not drift onto a new topic or invent anything."
        }
        return s
    }
}
