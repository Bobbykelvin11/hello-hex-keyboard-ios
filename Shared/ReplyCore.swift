import Foundation

/// One reply style the user can pick for AI Reply.
struct ReplyStyle: Equatable {
    let id: String
    let title: String
    let icon: String          // SF Symbol
    let guide: String         // what this style means, told to the model
}

/// One line of the remembered conversation: "them" = a message you got, "me" = what you sent.
struct ConvoTurn: Codable, Equatable {
    var who: String
    var text: String
    var time: Double
}

/// Pure (Foundation-only) logic for AI Reply: styles, conversation memory, prompt, parsing.
/// Unit-tested with `swift test`.
enum ReplyCore {
    static let styles: [ReplyStyle] = [
        ReplyStyle(id: "romantic", title: "Romantic", icon: "heart.fill",
                   guide: "affectionate, sweet and tasteful; make them feel special and missed, warm compliments, a soft emoji like 💕 or 🥰 is fine if it fits"),
        ReplyStyle(id: "keepgoing", title: "Keep it going", icon: "bubble.left.and.bubble.right.fill",
                   guide: "keep the conversation alive: react to what they said, share a little something about me, and end with an engaging follow-up question"),
        ReplyStyle(id: "friendly", title: "Friendly", icon: "face.smiling",
                   guide: "warm, relaxed and natural, like texting a good friend"),
        ReplyStyle(id: "detailed", title: "Detailed", icon: "text.alignleft",
                   guide: "a fuller, thoughtful reply (3-5 sentences) that answers everything they said or asked, with real detail and feeling"),
        ReplyStyle(id: "flirty", title: "Flirty", icon: "sparkles",
                   guide: "playful, teasing and charming, confident but respectful, a wink or 😏 is fine"),
        ReplyStyle(id: "short", title: "Short", icon: "bolt.fill",
                   guide: "a quick, natural reply of one short sentence"),
        ReplyStyle(id: "professional", title: "Professional", icon: "briefcase.fill",
                   guide: "polite, clear and professional, but still human"),
        ReplyStyle(id: "humanreply", title: "Human Reply", icon: "person.fill",
                   guide: "sound like a real person texting: casual and natural, with contractions (I'm, don't, yeah); no AI-sounding phrasing, no polish or assistant vibe; use my usual words listed below and match the voice of a recent message I sent if provided"),
        ReplyStyle(id: "engaging", title: "Engaging", icon: "bubble.left.and.text.bubble.right",
                   guide: "draw them in: react to what they said, show real interest, and end with a genuine question they can answer"),
        ReplyStyle(id: "latereply", title: "Sorry for the Late Reply", icon: "clock.arrow.circlepath",
                   guide: "start by briefly apologizing for the slow reply (warm, not dramatic), then actually answer what they said"),
        ReplyStyle(id: "goodmorning", title: "Good Morning", icon: "sun.max.fill",
                   guide: "a warm good-morning message; if they wrote something, greet them and reply to it; if there is no incoming message, write a standalone good morning they would want to receive"),
        ReplyStyle(id: "howsday", title: "How's Your Day", icon: "hand.wave",
                   guide: "check in and ask how their day is going; if they already said something, respond to it first, then ask about their day"),
        ReplyStyle(id: "mydayupdate", title: "My Day Update", icon: "text.bubble",
                   guide: "tell them how my day is going in a natural, first-person way (busy but good, what I just finished or have been up to, nothing invented in dramatic detail); if they wrote something, reply to that first, then share the update; if there is no incoming message, send the update as a standalone text"),
        ReplyStyle(id: "greetings", title: "Greetings", icon: "hand.raised",
                   guide: "a time-aware general greeting: hey or hi, and good afternoon or good evening when it fits the time of day, plus hope you're doing well; if they wrote something, greet them and lightly acknowledge it; if there is no incoming message, just send the greeting"),
    ]
    /// On by default: the original 4, Human Reply, Engaging, Sorry for the Late Reply, Good Morning, How's Your Day, My Day Update and Greetings. Flirty, Short and Professional stay off until you turn them on.
    static let defaultSelection = ["romantic", "keepgoing", "friendly", "detailed", "humanreply", "engaging", "latereply", "goodmorning", "howsday", "mydayupdate", "greetings"]
    /// Style IDs introduced in v1.10 (My Reply was renamed to Human Reply; the old key is remapped).
    static let addedInV110 = ["humanreply", "engaging", "latereply", "goodmorning", "howsday"]
    /// Style IDs introduced in v1.10.1 — enabled once for existing installs that never had them.
    static let addedInV1101 = ["mydayupdate", "greetings"]
    static let maxTurns = 20
    static let idleReset: Double = 12 * 3600

    static func style(_ id: String) -> ReplyStyle? { styles.first { $0.id == id } }

    /// The v1.10 "My Reply" key becomes "Human Reply"; On state carries over.
    static func remap(_ ids: [String]) -> [String] {
        ids.map { $0 == "myreply" ? "humanreply" : $0 }
    }

    /// Valid, de-duplicated styles in the canonical order. Empty is allowed (every style turned off).
    static func normalize(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        let valid = remap(ids).filter { style($0) != nil && seen.insert($0).inserted }
        return styles.map(\.id).filter { valid.contains($0) }
    }

    /// Turn a style on or off. There is no cap; every style can be on at once, or all off.
    static func set(_ id: String, on: Bool, in ids: [String]) -> [String] {
        var cur = normalize(ids)
        if on {
            if style(id) != nil, !cur.contains(id) { cur.append(id) }
        } else {
            cur.removeAll { $0 == id }
        }
        return normalize(cur)
    }

    /// Convenience for older call sites: flip a style on or off (may end up empty).
    static func toggle(_ id: String, in ids: [String]) -> [String] {
        set(id, on: !normalize(ids).contains(id), in: ids)
    }

    /// Good Morning, How's Your Day, My Day Update and Greetings can be written with no incoming message.
    static func canOpenWithoutMessage(_ ids: [String]) -> Bool {
        let openers: Set<String> = ["goodmorning", "howsday", "mydayupdate", "greetings"]
        return normalize(ids).contains(where: { openers.contains($0) })
    }

    /// One-time: turn on styles introduced in v1.10 / v1.10.1, and remap My Reply → Human Reply.
    static func migrateEnabled(_ stored: [String], migratedV110: Bool, migratedV1101: Bool) -> [String] {
        var ids = stored
        if !migratedV110 {
            for id in addedInV110 where !ids.contains(id) && !(id == "humanreply" && ids.contains("myreply")) {
                ids.append(id)
            }
        }
        ids = remap(ids)
        if !migratedV1101 {
            for id in addedInV1101 where !ids.contains(id) { ids.append(id) }
        }
        return normalize(ids)
    }

    // MARK: Conversation memory

    static func squash(_ s: String) -> String {
        s.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Adds a turn unless it is already the latest one from that side; drops stale history.
    static func remember(_ history: [ConvoTurn], who: String, text: String, now: Double) -> [ConvoTurn] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var h = fresh(history, now: now)
        guard !t.isEmpty else { return h }
        let key = squash(t)
        if let lastSame = h.last(where: { $0.who == who }), squash(lastSame.text) == key { return h }
        h.append(ConvoTurn(who: who, text: String(t.prefix(1500)), time: now))
        if h.count > maxTurns { h = Array(h.suffix(maxTurns)) }
        return h
    }

    /// History is forgotten after 12 hours without activity.
    static func fresh(_ history: [ConvoTurn], now: Double) -> [ConvoTurn] {
        guard let last = history.last else { return [] }
        return now - last.time > idleReset ? [] : history
    }

    /// Plain-text chat log for the model, newest at the bottom, clipped to `limit` characters.
    static func transcript(_ history: [ConvoTurn], limit: Int = 3000) -> String {
        var lines: [String] = []
        var total = 0
        for t in history.reversed() {
            let line = (t.who == "me" ? "Me: " : "Them: ") + t.text.replacingOccurrences(of: "\n", with: " ")
            if total + line.count > limit { break }
            total += line.count
            lines.insert(line, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    /// Short, medium or long: replies follow the length and energy of what they sent.
    static func lengthHint(_ message: String) -> String {
        let words = message.split { $0 == " " || $0 == "\n" }.count
        if words <= 6 { return "Their message is short, so most replies can be 1-2 sentences, but Detailed and Keep it going should still be warm and give them something to answer." }
        if words <= 40 { return "Match their energy: 2-3 sentences for most styles, more for Detailed." }
        return "They wrote a lot: answer what they said point by point where it matters; 3-6 sentences is fine."
    }

    static let systemPrompt = """
    You are me, texting from my phone. Write the next message I will send, in first person, as a real person who \
    genuinely cares about the conversation. Sound human and natural: contractions, casual rhythm, the same language \
    as the chat. Never sound like an assistant: no "As an AI", no "I'm here to help", no explanations, \
    no quotes around the reply, no hashtags. Reply directly and specifically to the exact message quoted in the user turn. \
    Address every point and question it contains. Do not invent topics, people or details that are not in that message. \
    Output only the reply in standard English.
    """

    /// The user message for the model: chat history, the latest message, styles and format.
    static func currentHour() -> Int { Calendar.current.component(.hour, from: Date()) }

    /// morning 5-11, afternoon 12-16, evening otherwise (17-4).
    static func timeOfDay(hour: Int) -> String {
        switch hour {
        case 5..<12: return "morning"
        case 12..<17: return "afternoon"
        default: return "evening"
        }
    }

    static func prompt(styles ids: [String], history: [ConvoTurn], latest: String, draft: String, instruction: String,
                       personalVocab: [String] = [], lastMe: String? = nil, hour: Int? = nil) -> String {
        let chosen = normalize(ids).compactMap(style)
        var p = ""
        let log = transcript(history.filter { squash($0.text) != squash(latest) }, limit: 2500)
        if !log.isEmpty { p += "Earlier in this conversation:\n\(log)\n\n" }
        let latestTrim = latest.trimmingCharacters(in: .whitespacesAndNewlines)
        if latestTrim.isEmpty {
            p += "There's no incoming message. Write a standalone message I could send, one per style (a greeting or a check-in is fine).\n\n"
        } else {
            p += "Their latest message (reply to this):\n\"\"\"\n\(String(latestTrim.suffix(2000)))\n\"\"\"\n\n"
            p += lengthHint(latestTrim) + "\n"
        }
        let d = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty && squash(d) != squash(latest) { p += "What I've started typing (build on it): \(String(d.suffix(400)))\n\n" }
        let ins = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ins.isEmpty { p += "My extra instruction for every reply: \(ins)\n\n" }
        if chosen.contains(where: { $0.id == "humanreply" }) {
            let words = personalVocab.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !words.isEmpty { p += "Words and names I actually use (only if they fit naturally): \(words.prefix(20).joined(separator: ", "))\n" }
            if let me = lastMe?.trimmingCharacters(in: .whitespacesAndNewlines), !me.isEmpty {
                p += "A recent message I sent (match this voice): \(String(me.suffix(300)))\n"
            }
            p += "For Human Reply especially: sound like a real person texting — casual, natural, contractions, no AI-sounding phrasing.\n"
        }
        if chosen.contains(where: { $0.id == "greetings" }) {
            let tod = timeOfDay(hour: hour ?? currentHour())
            p += "It's currently \(tod) on my phone. For Greetings, write a time-aware hello: hey or hi"
            if tod == "afternoon" { p += ", say good afternoon" }
            if tod == "evening" { p += ", say good evening" }
            p += ", and hope they're doing well.\n"
        }
        p += "Write \(chosen.count) different replies I could send, one per style:\n"
        for s in chosen { p += "- \(s.title): \(s.guide)\n" }
        p += "\nOutput exactly \(chosen.count) lines in this format and nothing else:\n"
        for s in chosen { p += "\(s.title): <reply>\n" }
        return p
    }

    /// Parses "Title: reply" lines (also while still streaming). Unknown lines continue the previous reply.
    static func parse(_ raw: String, styles ids: [String]) -> [String: String] {
        let chosen = normalize(ids).compactMap(style)
        var out: [String: String] = [:]
        var current: String?
        for line in raw.components(separatedBy: .newlines) {
            var l = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            while let f = l.first, "-•*".contains(f) { l.removeFirst(); l = l.trimmingCharacters(in: .whitespaces) }
            if let f = l.first, f.isNumber, let dot = l.firstIndex(where: { $0 == "." || $0 == ")" }), l.distance(from: l.startIndex, to: dot) <= 2 {
                l = String(l[l.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
            }
            let lower = l.lowercased()
            var matched = false
            for s in chosen {
                for label in parseLabels(s) where lower.hasPrefix(label) {
                    let rest = lower.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
                    guard rest.hasPrefix(":") else { continue }
                    let body = l.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
                    out[s.id] = clean(body)
                    current = s.id
                    matched = true
                    break
                }
                if matched { break }
            }
            if !matched, let c = current, !l.isEmpty { out[c] = clean((out[c] ?? "") + " " + l) }
        }
        return out.filter { !$0.value.isEmpty }
    }

    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for (o, c) in [("\"", "\""), ("“", "”"), ("<", ">")] where t.hasPrefix(o) && t.hasSuffix(c) && t.count > 2 {
            t = String(t.dropFirst().dropLast())
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Offline fallbacks so the panel is never empty.
    /// Title and id, plus the old "My Reply" name so a model still using it maps to Human Reply.
    static func parseLabels(_ s: ReplyStyle) -> [String] {
        var labels = [s.title.lowercased(), s.id]
        if s.id == "humanreply" { labels.append("my reply") }
        return labels
    }

    static func templates(_ message: String, styles ids: [String], personalVocab: [String] = [], lastMe: String? = nil, hour: Int? = nil) -> [String: String] {
        let m = message.lowercased()
        let q = m.contains("?")
        let thanks = m.contains("thank")
        let h = hour ?? currentHour()
        var out: [String: String] = [:]
        for id in normalize(ids) {
            switch id {
            case "romantic":
                out[id] = thanks ? "Anything for you, you know that 💕 You make it so easy to care about you."
                    : "You always know how to make me smile 🥰 I was literally just thinking about you. How's your day going, love?"
            case "keepgoing":
                out[id] = q ? "Ooh good question, let me think about it properly and I'll tell you everything. What about you though, what's on your mind today?"
                    : "Haha I love that! Tell me more, what happened next? My day's been kind of busy but this just made it better."
            case "friendly":
                out[id] = thanks ? "Of course! Happy to help anytime 😊" : "That sounds great! Thanks for telling me 😊"
            case "detailed":
                out[id] = "I really appreciate you sharing that with me. I've been thinking about what you said and I totally get where you're coming from. Let's talk more about it soon, I want to hear everything."
            case "flirty":
                out[id] = "Careful, keep texting me like that and I might start missing you 😏"
            case "short":
                out[id] = q ? "Let me check and get back to you!" : "Sounds good!"
            case "professional":
                out[id] = q ? "Thanks for asking. I'll look into it and get back to you shortly." : "Thank you for the update. I'll follow up shortly."
            case "humanreply":
                out[id] = humanReplyTemplate(message, q: q, thanks: thanks, personalVocab: personalVocab, lastMe: lastMe)
            case "engaging":
                out[id] = engagingTemplate(message, q: q, thanks: thanks)
            case "latereply":
                out[id] = lateReplyTemplate(message, q: q, thanks: thanks)
            case "goodmorning":
                out[id] = goodMorningTemplate(message, q: q)
            case "howsday":
                out[id] = howsDayTemplate(message)
            case "mydayupdate":
                out[id] = myDayUpdateTemplate(message, q: q, thanks: thanks)
            case "greetings":
                out[id] = greetingsTemplate(message, hour: h)
            default: break
            }
        }
        return out
    }

    /// A short, safe echo of what they said, for weaving into a template.
    static func snippet(_ message: String, max: Int = 42) -> String {
        let t = message.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !t.isEmpty else { return "" }
        if t.count <= max { return t }
        let cut = String(t.prefix(max))
        if let sp = cut.lastIndex(of: " ") { return String(cut[..<sp]) + "…" }
        return cut + "…"
    }

    /// Stable pick so the same message keeps the same wording (hashValue is not stable across runs).
    static func pick(_ options: [String], seed: String) -> String {
        guard !options.isEmpty else { return "" }
        var h = 0
        for u in seed.lowercased().unicodeScalars { h = (h &* 31) &+ Int(u.value) }
        return options[(h & 0x7fffffff) % options.count]
    }

    private static func humanReplyTemplate(_ message: String, q: Bool, thanks: Bool, personalVocab: [String], lastMe: String?) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if m.isEmpty {
            return pick(["Hey, just wanted to say hi.", "Hey, what's up?", "Hey — thinking of you, hope you're good."], seed: "myreply-empty")
        }
        let shortMe = (lastMe ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count <= 8 && !(lastMe ?? "").isEmpty
        if thanks {
            return pick(shortMe
                        ? ["Of course, anytime.", "Yeah of course.", "Anytime."]
                        : ["Of course, anytime.", "Yeah of course — happy to.", "Anytime, you know that."], seed: m + "t")
        }
        if q {
            return pick(shortMe
                        ? ["Hmm good question, let me think.", "Oh good question — I'll get back to you.", "Yeah let me think on that."]
                        : ["Hmm good question. Let me think on it and I'll get back to you.", "Oh good question — give me a sec to think, I'll tell you straight.", "Yeah I want to answer that properly, one sec."], seed: m + "q")
        }
        return pick(shortMe
                    ? ["Yeah I hear you.", "True, same.", "Got it, that makes sense."]
                    : ["Yeah I hear you.", "True, I was thinking the same.", "Got it, that makes sense. Thanks for telling me."], seed: m)
    }

    private static func engagingTemplate(_ message: String, q: Bool, thanks: Bool) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if m.isEmpty {
            return pick(["Hey! What's been the highlight of your day so far?", "Hey, what have you been up to today?", "Hi — I'm curious, what's going on with you lately?"], seed: "eng-empty")
        }
        if thanks {
            return pick(["You're so welcome. What else has been going on with you?", "Anytime! So tell me, what's been the best part of your day?", "Of course! What's been on your mind besides this?"], seed: m + "t")
        }
        if q {
            return pick(["That's a good one — I'll think it through. What's got you thinking about that?", "Ooh I like that question. What's the story behind it?", "Good question, let me sit with it. What would you do, honestly?"], seed: m + "q")
        }
        let snip = snippet(m, max: 36)
        if !snip.isEmpty, snip.count <= 36, !snip.contains("…") {
            return pick(["Oh I like this — tell me more about “\(snip)”. What happened next?", "Haha I love that. What made you think of “\(snip)”?", "This is great, I want the rest of the story. How did “\(snip)” go?"], seed: m)
        }
        return pick(["Oh I like this, tell me more — what happened next?", "Haha I love that. What happened after?", "This is great, I want the rest of the story. How did it go?"], seed: m)
    }

    private static func lateReplyTemplate(_ message: String, q: Bool, thanks: Bool) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if m.isEmpty {
            return pick(["Sorry I'm late getting back to you — I still wanted to say hi. How are you?", "Sorry for the delayed reply! Just wanted you to know I didn't forget you. How have you been?", "Ah sorry this took me a bit — how's everything going?"], seed: "late-empty")
        }
        let snip = snippet(m, max: 36)
        let quoted = !snip.isEmpty && snip.count <= 36 && !snip.contains("…")
        if thanks {
            return pick(["Sorry I'm just getting back to you — you're so welcome. I didn't mean to leave you hanging.", "Ah sorry for the delayed reply! Of course, happy to help. Thanks for waiting."], seed: m + "t")
        }
        if q {
            return quoted
                ? pick(["Sorry I'm just getting back to you — I saw your question about “\(snip)”. Let me think on that and I'll answer properly.", "Ah sorry for the delayed reply! Just caught this about “\(snip)”. Give me a moment and I'll get you a real answer."], seed: m + "q")
                : pick(["Sorry I'm just getting back to you — I saw your question. Let me think on that and I'll answer properly.", "Ah sorry for the delayed reply! Just caught this. Give me a moment and I'll get you a real answer."], seed: m + "q")
        }
        return quoted
            ? pick(["Sorry I'm just getting back to you — I just saw “\(snip)” and didn't want to leave you hanging.", "Ah sorry for the delayed reply! Just caught this about “\(snip)”. Thanks for your patience.", "Sorry this took me a bit — just saw “\(snip)”. I'm with you."], seed: m)
            : pick(["Sorry I'm just getting back to you — I just saw this and didn't want to leave you hanging.", "Ah sorry for the delayed reply! Just caught this. Thanks for your patience.", "Sorry this took me a bit — I'm with you."], seed: m)
    }

    private static func goodMorningTemplate(_ message: String, q: Bool) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if m.isEmpty {
            return pick(["Good morning ☀️ hoping your day starts easy. What's on the agenda?", "Morning! Just wanted to say hi and hope you slept well.", "Good morning, thinking of you. Hope today is a kind one."], seed: "gm-empty")
        }
        if q {
            return pick(["Good morning ☀️ just saw this — I'll have a think and get back to you. Hope your morning is off to a good start.", "Morning! Catching up on this now, let me think on your question. How's your morning going?"], seed: m + "q")
        }
        let snip = snippet(m, max: 36)
        if !snip.isEmpty, snip.count <= 36, !snip.contains("…") {
            return pick(["Good morning ☀️ just saw this about “\(snip)”. Hope your morning is off to a good start.", "Morning! Catching up on “\(snip)” now. How's your morning going?"], seed: m)
        }
        return pick(["Good morning ☀️ just saw this — thanks for sending it. Hope your morning is off to a good start.", "Morning! Catching up on this now. How's your morning going?"], seed: m)
    }

    private static func howsDayTemplate(_ message: String) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = m.lowercased()
        if m.isEmpty {
            return pick(["Hey, how's your day going?", "Hey, just checking in — how's your day been so far?", "Hi, hope you're doing well — how's your day going?"], seed: "hd-empty")
        }
        let theyAsked = low.contains("how was your day") || low.contains("how's your day") || low.contains("how is your day") || low.contains("hows your day") || low.contains("how has your day")
        if theyAsked {
            return pick(["It's been a busy one, but I'm good! How about you, how's the rest of your day going?", "Pretty good on my end, thanks for asking. How's your day been so far?", "It's going alright, thank you. How has yours been?"], seed: m)
        }
        return pick(["Glad you texted. How's the rest of your day going?", "Nice to hear from you — how's your day been so far?", "Thanks for this. How's your day going?"], seed: m)
    }

    private static func myDayUpdateTemplate(_ message: String, q: Bool, thanks: Bool) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if m.isEmpty {
            return pick(["Day's been busy but good, just finished a bunch of stuff. How about you?",
                         "Pretty decent day so far — stayed busy, but I'm in a good spot.",
                         "It's been one of those days, busy but fine. Just wrapping a few things up."], seed: "mdu-empty")
        }
        if thanks {
            return pick(["Of course! Day's been busy but good here, just finished a few things.",
                         "Anytime. Mine's been busy but good — just wrapped a few things up."], seed: m + "t")
        }
        let snip = snippet(m, max: 36)
        let quoted = !snip.isEmpty && snip.count <= 36 && !snip.contains("…")
        if q {
            return quoted
                ? pick(["Yeah, let me think on “\(snip)”. Day's been busy but good on my end — just wrapped a few things up.",
                        "Good question about “\(snip)”, I'll come back to it. Pretty decent day here, just finished a few things."], seed: m + "q")
                : pick(["Yeah, let me think on that. Day's been busy but good on my end — just wrapped a few things up.",
                        "Good question, I'll come back to it. Pretty decent day here, just finished a few things."], seed: m + "q")
        }
        if quoted {
            return pick(["Nice, just saw this about “\(snip)”. Day's been busy but good, just finished a few things. How's yours going?",
                         "Glad you texted about “\(snip)”. Pretty decent day so far — stayed busy, but I'm in a good spot."], seed: m)
        }
        return pick(["Nice, glad you texted. Day's been busy but good, just finished a few things. How's yours going?",
                     "Glad you texted. Pretty decent day so far — stayed busy, but I'm in a good spot."], seed: m)
    }

    private static func greetingsTemplate(_ message: String, hour: Int) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let hello = pick(["Hey", "Hi"], seed: m + "\(hour)")
        let well = "hope you're doing well"
        let greet: String
        switch timeOfDay(hour: hour) {
        case "afternoon": greet = "\(hello), good afternoon — \(well)."
        case "evening": greet = "\(hello), good evening, \(well)."
        default: greet = "\(hello), \(well)."
        }
        if m.isEmpty { return greet }
        return String(greet.dropLast()) + " Just saw this."
    }


    // MARK: One blended reply (v1.11) — chips combine into a single message

    enum BlendRole: Equatable { case opener, body, closer }

    /// Greeting or apology first, then the body, then an engaging or day-check closer.
    static func role(for id: String) -> BlendRole {
        switch id {
        case "greetings", "goodmorning", "latereply": return .opener
        case "engaging", "howsday", "keepgoing": return .closer
        default: return .body
        }
    }

    static func blendOrder(_ ids: [String]) -> [String] {
        let n = normalize(ids)
        return n.filter { role(for: $0) == .opener } + n.filter { role(for: $0) == .body } + n.filter { role(for: $0) == .closer }
    }

    static func sentences(_ text: String) -> [String] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        var out: [String] = [], cur = ""
        for ch in t {
            cur.append(ch)
            if ".!?".contains(ch) {
                let trimmed = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { out.append(trimmed) }
                cur = ""
            }
        }
        let tail = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { out.append(tail) }
        return out
    }

    static func normalizedSentence(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber || $0.isWhitespace || $0 == "'" || $0 == "’" }
            .split { $0.isWhitespace }.joined(separator: " ")
    }

    static func isDuplicate(_ sent: String, of existing: [String]) -> Bool {
        let n = normalizedSentence(sent)
        if n.isEmpty { return true }
        for e in existing {
            let m = normalizedSentence(e)
            if n == m { return true }
            if n.count >= 12, m.count >= 12, n.contains(m) || m.contains(n) { return true }
        }
        return false
    }

    /// Joins parts in order, dropping sentences that repeat one already used.
    static func joinUnique(_ parts: [String]) -> String {
        var out: [String] = []
        for p in parts {
            for sent in sentences(p) where !isDuplicate(sent, of: out) { out.append(sent) }
        }
        return out.joined(separator: " ")
    }

    /// Offline fallback for a blended reply: opener, then body, then closer, no duplicated sentences.
    static func blendTemplate(_ message: String, styles ids: [String], personalVocab: [String] = [], lastMe: String? = nil, hour: Int? = nil) -> String {
        let order = blendOrder(ids)
        guard !order.isEmpty else { return "" }
        let table = templates(message, styles: order, personalVocab: personalVocab, lastMe: lastMe, hour: hour)
        var openers: [String] = [], bodies: [String] = [], closers: [String] = []
        for id in order {
            let t = (table[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            switch role(for: id) {
            case .opener:
                let sents = sentences(t)
                if let first = sents.first { openers.append(first) }
                if sents.count > 1 { bodies.append(sents.dropFirst().joined(separator: " ")) }
            case .body:
                bodies.append(t)
            case .closer:
                let sents = sentences(t)
                if let last = sents.last, last.contains("?") {
                    if sents.count > 1 { bodies.append(sents.dropLast().joined(separator: " ")) }
                    closers.append(last)
                } else {
                    closers.append(t)
                }
            }
        }
        return joinUnique(openers + bodies + closers)
    }

    /// Prompt for every AI engine: one message that blends all selected styles (not one reply per style).
    static func blendPrompt(styles ids: [String], history: [ConvoTurn], latest: String, draft: String, instruction: String,
                            personalVocab: [String] = [], lastMe: String? = nil, hour: Int? = nil) -> String {
        let chosen = blendOrder(ids).compactMap(style)
        guard !chosen.isEmpty else { return "" }
        var p = ""
        let log = transcript(history.filter { squash($0.text) != squash(latest) }, limit: 2500)
        if !log.isEmpty { p += "Earlier in this conversation:\n\(log)\n\n" }
        let latestTrim = latest.trimmingCharacters(in: .whitespacesAndNewlines)
        if latestTrim.isEmpty {
            p += "There's no incoming message. Write a standalone message I could send.\n\n"
        } else {
            p += "Reply directly and specifically to this exact message. Address every point and question it contains. Do not invent topics. Output only the reply in standard English.\n\n"
            p += "Their exact message (verbatim — reply only to this):\n\"\"\"\n\(latestTrim)\n\"\"\"\n\n"
            p += lengthHint(latestTrim) + "\n"
        }
        p += "If any earlier conversation is shown, it is optional background only: the reply must still be about the exact message above.\n"
        let d = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty && squash(d) != squash(latest) { p += "What I've started typing (build on it): \(String(d.suffix(400)))\n\n" }
        let ins = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ins.isEmpty { p += "My extra instruction for this reply: \(ins)\n\n" }
        if chosen.contains(where: { $0.id == "humanreply" }) {
            let words = personalVocab.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !words.isEmpty { p += "Words and names I actually use (only if they fit naturally): \(words.prefix(20).joined(separator: ", "))\n" }
            if let me = lastMe?.trimmingCharacters(in: .whitespacesAndNewlines), !me.isEmpty {
                p += "A recent message I sent (match this voice): \(String(me.suffix(300)))\n"
            }
        }
        if chosen.contains(where: { $0.id == "greetings" }) {
            let tod = timeOfDay(hour: hour ?? currentHour())
            p += "It's currently \(tod) on my phone. If Greetings is blended in, open with a time-aware hello (hey or hi"
            if tod == "afternoon" { p += ", good afternoon" }
            if tod == "evening" { p += ", good evening" }
            p += ", hope they're doing well).\n"
        }
        p += "Write ONE single reply I will send that blends all of these styles at once — not one reply per style, no list, no labels:\n"
        for s in chosen { p += "- \(s.title): \(s.guide)\n" }
        p += "\nCombine them naturally in this order when it fits: a greeting or apology opener, then the body, then an engaging question or a check-in about their day. Do not repeat the same sentence or idea. Output only the reply text: no quotes, no preamble, no style names."
        return p
    }

    /// If a model still emits "Style: line" blocks, merge them; otherwise return the cleaned raw reply.
    static func cleanBlend(_ raw: String, styles ids: [String]) -> String {
        let parsed = parse(raw, styles: ids)
        if parsed.count >= 2 {
            return joinUnique(blendOrder(ids).compactMap { parsed[$0] })
        }
        if parsed.count == 1, let v = parsed.values.first, !v.isEmpty { return v }
        return clean(raw)
    }

}
