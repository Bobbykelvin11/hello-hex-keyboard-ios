import Foundation

/// The 8 AI tools in the keyboard's AI panel. Their order is set on the Feature Order screen.
enum AITool: String, CaseIterable, Codable, Identifiable {
    case reply, toneChanger, continueText, checkGrammar, askAI, translate, paraphrase, findSynonyms

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reply: return "Reply"
        case .toneChanger: return "Tone Changer"
        case .continueText: return "Continue Text"
        case .checkGrammar: return "Check Grammar"
        case .askAI: return "Ask AI"
        case .translate: return "Translate"
        case .paraphrase: return "Paraphrase"
        case .findSynonyms: return "Find Synonyms"
        }
    }

    var icon: String {
        switch self {
        case .reply: return "arrowshape.turn.up.left.fill"
        case .toneChanger: return "theatermasks.fill"
        case .continueText: return "text.append"
        case .checkGrammar: return "checkmark.seal.fill"
        case .askAI: return "bubble.left.and.text.bubble.right.fill"
        case .translate: return "globe"
        case .paraphrase: return "arrow.triangle.2.circlepath"
        case .findSynonyms: return "character.book.closed.fill"
        }
    }

    /// Saved order -> full list: unknown names dropped, duplicates removed, missing tools appended.
    static func normalize(_ raw: [String]) -> [AITool] {
        var out: [AITool] = []
        for r in raw { if let t = AITool(rawValue: r), !out.contains(t) { out.append(t) } }
        for t in AITool.allCases where !out.contains(t) { out.append(t) }
        return out
    }

    /// Same as List's onMove: moves the items at `offsets` to before `destination`.
    static func move(_ list: [AITool], from offsets: IndexSet, to destination: Int) -> [AITool] {
        var l = list
        let moving = offsets.sorted().map { l[$0] }
        for i in offsets.sorted(by: >) { l.remove(at: i) }
        let before = offsets.filter { $0 < destination }.count
        l.insert(contentsOf: moving, at: max(0, min(l.count, destination - before)))
        return l
    }
}

// MARK: Text Preferences (Write | Reply)

enum TextType: String, CaseIterable, Codable, Identifiable {
    case email, message
    var id: String { rawValue }
    var title: String { self == .email ? "Email" : "Text Message" }
}

enum TextLength: String, CaseIterable, Codable, Identifiable {
    case short, medium, long
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var guide: String {
        switch self {
        case .short: return "Keep it short: 1-2 sentences (an email: 2-4 sentences)."
        case .medium: return "Medium length: 3-5 sentences (an email: 1-2 short paragraphs)."
        case .long: return "Longer and detailed: several sentences (an email: 3-4 paragraphs)."
        }
    }
}

enum WritingTone: String, CaseIterable, Codable, Identifiable {
    case formal, friendly, confident, funny, professional, business, academic, happy, flirty, romantic, sad, angry, sarcastic, witty
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var emoji: String {
        switch self {
        case .formal: return "🎩"
        case .funny: return "🤣"
        case .professional: return "🧐"
        case .business: return "💼"
        case .academic: return "📚"
        case .confident: return "💪"
        case .friendly: return "😊"
        case .happy: return "😄"
        case .flirty: return "😘"
        case .romantic: return "🥰"
        case .sad: return "😢"
        case .angry: return "😠"
        case .sarcastic: return "🤓"
        case .witty: return "😂"
        }
    }
    var guide: String {
        switch self {
        case .formal: return "formal, polite and correct"
        case .funny: return "funny and lighthearted, with gentle humor"
        case .professional: return "professional, polished and courteous"
        case .business: return "businesslike, concise and to the point"
        case .academic: return "academic, precise and well-structured"
        case .confident: return "confident and direct, with no hedging"
        case .friendly: return "warm and friendly"
        case .happy: return "cheerful and upbeat"
        case .flirty: return "playful and flirty (tasteful)"
        case .romantic: return "romantic, sweet and affectionate"
        case .sad: return "sad and heartfelt"
        case .angry: return "firm and clearly upset, but not abusive"
        case .sarcastic: return "dry and sarcastic (light, not mean)"
        case .witty: return "witty and funny"
        }
    }
}

struct TextPrefs: Codable, Equatable {
    var type: TextType = .message
    var length: TextLength = .short
    var tone: WritingTone = .friendly

    init(type: TextType = .message, length: TextLength = .short, tone: WritingTone = .friendly) {
        self.type = type; self.length = length; self.tone = tone
    }

    var summary: String { "\(type.title) · \(length.title) · \(tone.emoji) \(tone.title)" }
}

// MARK: Prompts for every AI task (used with Apple on-device AI, then your key; offline fallbacks live in AIService)

enum AITask: Equatable {
    case write(prompt: String, prefs: TextPrefs)
    case reply(message: String, prefs: TextPrefs, instruction: String)
    case tone(WritingTone, text: String)
    case continueText(String)
    case checkGrammar(String)
    case ask(question: String, context: String)
    case translate(String, language: String)
    case paraphrase(String)
    case synonyms(word: String, sentence: String)

    var title: String {
        switch self {
        case .write: return "Write"
        case .reply: return "Reply"
        case .tone(let t, _): return "\(t.emoji) \(t.title)"
        case .continueText: return AITool.continueText.title
        case .checkGrammar: return AITool.checkGrammar.title
        case .ask: return AITool.askAI.title
        case .translate(_, let l): return "Translate to \(l)"
        case .paraphrase: return AITool.paraphrase.title
        case .synonyms: return AITool.findSynonyms.title
        }
    }

    static let baseSystem = "You are HelloHex, a writing assistant built into a phone keyboard. Output only the final text: no quotes, no explanations, no preamble, no markdown. Keep names and facts. Work only on the exact text given between the triple quotes; never add new topics." + PidginEnglish.standardEnglishRule + OutputGuard.outputOnlyRule

    /// Key for temperature and "again" memory.
    var toolKey: String {
        switch self {
        case .write: return "write"
        case .reply: return "reply"
        case .tone: return "tone"
        case .continueText: return "continue"
        case .checkGrammar: return "checkgrammar"
        case .ask: return "ask"
        case .translate: return "translate"
        case .paraphrase: return "paraphrase"
        case .synonyms: return "synonyms"
        }
    }

    /// The text the tool works on (for grounding checks).
    var inputText: String {
        switch self {
        case .write(let p, _): return p
        case .reply(let m, _, _): return m
        case .tone(_, let t), .continueText(let t), .checkGrammar(let t), .paraphrase(let t): return t
        case .ask(let q, _): return q
        case .translate(let t, _): return t
        case .synonyms(let w, _): return w
        }
    }

    var guardKind: OutputGuard.Kind {
        switch self {
        case .tone, .checkGrammar, .paraphrase: return .rewrite
        case .translate: return .translate
        default: return .generate
        }
    }

    var prompts: (system: String, user: String) {
        let sys = AITask.baseSystem
        switch self {
        case .write(let p, let prefs):
            var u = "Write \(prefs.type == .email ? "an email" : "a text message") about the request below, in a \(prefs.tone.guide) tone. \(prefs.length.guide)"
            if prefs.type == .email { u += " Include a greeting and a sign-off; put a subject line first as 'Subject: ...' then a blank line." }
            u += "\n\nRequest: \(p)"
            return (sys, u)
        case .reply(let m, let prefs, let instr):
            var u = "Reply directly and specifically to this exact message as \(prefs.type == .email ? "an email" : "a text message"), as the person who received it, in a \(prefs.tone.guide) tone. \(prefs.length.guide) Address every point and question it contains. Do not invent topics."
            if prefs.type == .email { u += " Include a greeting and a sign-off." }
            if !instr.isEmpty { u += "\nWhat to say: \(instr)" }
            u += "\n\nMessage:\n\"\"\"\n\(m)\n\"\"\""
            return (sys, u)
        case .tone(let t, let text):
            return (sys, "Rewrite the text in a \(t.guide) tone. Keep the meaning and about the same length.\n\nText:\n\"\"\"\n\(text)\n\"\"\"")
        case .continueText(let text):
            return (sys + " Write only the continuation, not the original text.",
                    "Continue the text naturally for one or two sentences, in the same voice and language.\n\nText:\n\"\"\"\n\(text)\n\"\"\"")
        case .checkGrammar(let text):
            return (sys, "Fix only grammar, spelling, punctuation and capitalization. Change nothing else.\n\nText:\n\"\"\"\n\(text)\n\"\"\"")
        case .ask(let q, let ctx):
            var u = "Answer the question helpfully and concisely, ready to paste into a message."
            if !ctx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { u += "\nContext (text being written):\n\"\"\"\n\(ctx)\n\"\"\"" }
            u += "\n\nQuestion: \(q)"
            return ("You are HelloHex, a helpful assistant inside a phone keyboard. Answer in plain text without markdown.", u)
        case .translate(let text, let lang):
            return (sys, "Translate the text into \(lang). Keep names, emoji and formatting.\n\nText:\n\"\"\"\n\(text)\n\"\"\"")
        case .paraphrase(let text):
            return (sys, "Paraphrase the text: say the same thing with different wording and sentence structure. Keep the meaning, tone and length.\n\nText:\n\"\"\"\n\(text)\n\"\"\"")
        case .synonyms(let w, let sentence):
            var u = "Give 6 single-word or short synonyms for \"\(w)\""
            if !sentence.isEmpty { u += " as used in: \"\(sentence)\"" }
            u += ". Output them on one line, separated by commas, nothing else."
            return (sys, u)
        }
    }

    /// Splits an AI synonym answer ("big, large, huge") into clean words.
    static func parseSynonyms(_ s: String, excluding w: String) -> [String] {
        let parts = s.replacingOccurrences(of: "\n", with: ",").split(separator: ",")
        var out: [String] = []
        for p in parts {
            var t = p.trimmingCharacters(in: .whitespacesAndNewlines)
            while let f = t.first, f == "-" || f == "•" || f.isNumber || f == "." || f == ")" || f == " " { t.removeFirst() }
            t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”. "))
            if !t.isEmpty, t.count <= 30, t.lowercased() != w.lowercased(), !out.contains(t) { out.append(t) }
        }
        return Array(out.prefix(8))
    }
}

/// Translate targets (the last one picked is remembered).
enum Languages {
    static let all = ["Spanish", "French", "German", "Italian", "Portuguese", "Chinese (Simplified)", "Japanese", "Korean",
                      "Arabic", "Hindi", "Russian", "Turkish", "Dutch", "Polish", "Swahili", "Yoruba", "Igbo", "Hausa",
                      "Indonesian", "Vietnamese", "Filipino", "Greek", "Hebrew", "Ukrainian", "English"]
}


// MARK: AI Reply panel helpers (the 7 tools next to the reply styles)

extension AITool {
    /// Tools shown in the AI Reply panel: every tool except Reply, in the saved Feature Order.
    static func replyPanelTools(_ order: [AITool]) -> [AITool] {
        normalize(order.map(\.rawValue)).filter { $0 != .reply }
    }
}

/// What a Reply-panel tool works on: a generated draft, or the copied incoming message when there is no draft yet (e.g. Translate).
enum ReplyToolTarget: Equatable {
    case draft(id: String, text: String)
    case incoming(String)

    var text: String {
        switch self {
        case .draft(_, let t): return t
        case .incoming(let t): return t
        }
    }
}

enum ReplyToolApply {
    /// Selected draft if it has text, else the first ready draft, else the incoming message.
    static func target(tool: AITool, selectedID: String?, drafts: [(id: String, text: String)], incoming: String) -> ReplyToolTarget? {
        let ready = drafts.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let selected = selectedID.flatMap { id in ready.first { $0.id == id } } ?? ready.first
        if let s = selected { return .draft(id: s.id, text: s.text) }
        let src = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        return src.isEmpty ? nil : .incoming(src)
    }

    /// Continue Text should add on to the draft; if the model repeated the original, keep only the new tail.
    static func appendContinuation(original: String, addition: String) -> String {
        let o = original.trimmingCharacters(in: .whitespacesAndNewlines)
        var a = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return original }
        if !o.isEmpty, a.hasPrefix(o), a.count > o.count {
            a = String(a.dropFirst(o.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !a.isEmpty else { return original }
        if o.isEmpty { return a }
        return o.last!.isWhitespace ? o + a : o + " " + a
    }

    /// Last letter-word in `text`, and the text with that word swapped (keeps capitalization and a trailing space).
    static func replaceLastWord(_ text: String, with new: String) -> (word: String, text: String)? {
        var trailing = ""
        var chars = Array(text)
        while let l = chars.last, l.isWhitespace {
            trailing.insert(l, at: trailing.startIndex)
            chars.removeLast()
        }
        var word = ""
        while let l = chars.last, l.isLetter || l == "'" {
            word.insert(l, at: word.startIndex)
            chars.removeLast()
        }
        guard !word.isEmpty else { return nil }
        var out = new
        if let f = word.first, f.isUppercase { out = new.prefix(1).uppercased() + new.dropFirst() }
        return (word, String(chars) + out + trailing)
    }
}
