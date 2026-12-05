import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum WriteAction: String, CaseIterable, Identifiable {
    case reply, compose, improve, shorten, lengthen, formal, casual, friendly, confident, professional, summarize, translate, fixGrammar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reply: return "Write a reply"
        case .compose: return "Compose"
        case .improve: return "Improve"
        case .shorten: return "Shorten"
        case .lengthen: return "Lengthen"
        case .formal: return "Formal"
        case .casual: return "Casual"
        case .friendly: return "Friendly"
        case .confident: return "Confident"
        case .professional: return "Professional"
        case .summarize: return "Summarize"
        case .translate: return "Translate"
        case .fixGrammar: return "Fix all"
        }
    }

    var icon: String {
        switch self {
        case .reply: return "arrowshape.turn.up.left.fill"
        case .compose: return "square.and.pencil"
        case .improve: return "wand.and.stars"
        case .shorten: return "arrow.down.right.and.arrow.up.left"
        case .lengthen: return "arrow.up.left.and.arrow.down.right"
        case .formal: return "building.columns"
        case .casual: return "face.smiling"
        case .friendly: return "hand.wave"
        case .confident: return "bolt.fill"
        case .professional: return "briefcase.fill"
        case .summarize: return "list.bullet"
        case .translate: return "globe"
        case .fixGrammar: return "checkmark.seal.fill"
        }
    }

    /// Tone / rewrite tools (work offline too).
    static let toneSet: [WriteAction] = [.improve, .shorten, .formal, .casual, .friendly, .confident, .fixGrammar]
    /// AI panel quick actions.
    static let aiQuick: [WriteAction] = [.reply, .compose, .improve, .shorten, .lengthen, .formal, .casual, .friendly, .confident, .professional, .summarize, .translate, .fixGrammar]

    var needsText: Bool { self != .compose }

    func instruction(language: String) -> String {
        switch self {
        case .reply: return "Reply directly and specifically to this exact message. Address every point and question it contains. Do not invent topics, people or details that are not in the message. Output only the reply in standard English."
        case .compose: return "Write the text described in the request."
        case .improve: return "Improve this exact text: fix grammar, spelling and punctuation, and make it clearer and more fluent. Preserve the exact meaning and every detail. Do not invent topics or answer it as if it were a question."
        case .shorten: return "Make this exact text shorter and more concise without losing key information or inventing anything."
        case .lengthen: return "Expand this exact text with a little more detail and context, keeping the same tone, meaning and details. Do not invent new topics."
        case .formal: return "Rewrite this exact text in a formal tone. Keep the meaning and details."
        case .casual: return "Rewrite this exact text in a relaxed, casual tone. Keep the meaning and details."
        case .friendly: return "Rewrite this exact text in a warm, friendly tone. Keep the meaning and details."
        case .confident: return "Rewrite this exact text so it sounds confident and direct. Remove hedging words. Keep the meaning and details."
        case .professional: return "Rewrite this exact text in a clear, polished, professional tone suitable for work. Keep the meaning and details."
        case .summarize: return "Summarize this exact text in one or two short sentences. Use only facts that appear in it. Do not invent topics."
        case .translate: return "Translate this exact text into \(language). Keep names and formatting."
        case .fixGrammar: return "Fix only grammar, spelling, punctuation and capitalization in this exact text. Remove filler words like um, uh and you know. Change nothing else. Do not invent content."
        }
    }
}

struct AIOutput {
    let text: String
    let engine: String
    /// All written output is forced to standard English (no Pidgin) on the way out.
    init(text: String, engine: String) {
        self.text = PidginEnglish.ensureStandard(text)
        self.engine = engine
    }
}

enum AIError: LocalizedError {
    case needsAI(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .needsAI(let m): return m
        case .network(let m): return m
        }
    }
}

enum AIService {

    static var onDeviceAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    static var onDeviceStatus: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Ready (Apple Intelligence)"
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return "This iPhone doesn't support Apple Intelligence"
                case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence in Settings"
                case .modelNotReady: return "Apple Intelligence is still downloading"
                @unknown default: return "Not available"
                }
            }
        }
        return "Needs iOS 26 with Apple Intelligence"
        #else
        return "Not included in this build"
        #endif
    }

    /// Short description of which engine will run.
    static func engineSummary(allowNetwork: Bool) -> String {
        let s = SharedStore.shared
        switch s.provider {
        case .offline: return "Offline rules"
        case .onDevice:
            if onDeviceAvailable { return "Apple on-device AI" }
            if s.hasCustomEndpoint && allowNetwork { return "Your API (Apple AI unavailable)" }
            return "Offline rules (Apple AI unavailable)"
        case .custom:
            if !s.hasCustomEndpoint { return "Offline rules (no API set)" }
            return allowNetwork ? "Your API (\(s.model.isEmpty ? "default model" : s.model))" : "Offline rules (turn on Full Access for your API)"
        case .auto:
            if onDeviceAvailable { return "Apple on-device AI" }
            if s.hasCustomEndpoint && allowNetwork { return "Your API (\(s.model.isEmpty ? "default model" : s.model))" }
            return "Offline rules"
        }
    }

    /// Inputs may be Pidgin; outputs are always standard English. No style imitation.
    static func nigerianStyleHint(for text: String) -> String {
        PidginEnglish.standardEnglishRule
    }

    static func buildPrompt(_ action: WriteAction, text: String, prompt: String, language: String, long: Bool) -> (String, String) {
        var system = "You are HelloHex, a writing assistant built into a phone keyboard. Follow the task exactly. Output only the final text: no quotes, no explanations, no preamble, no markdown. Work from the exact message quoted in the user turn: keep its meaning, names, facts and details. Do not invent topics that are not in that message. Answer in the same language as the input unless asked to translate."
        system += OutputGuard.outputOnlyRule
        system += nigerianStyleHint(for: text)
        if long { system += " Longer, detailed output is fine when it helps, as long as it stays on this exact message." }
        var user = action.instruction(language: language)
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if action == .compose {
            user += "\n\nRequest: \(p)"
            if !text.isEmpty { user += "\n\nContext (text already written, verbatim):\n\"\"\"\n\(text)\n\"\"\"" }
        } else {
            if !p.isEmpty { user += "\nExtra instructions: \(p)" }
            user += "\n\nThis is the exact message (verbatim — reply to or work on only this text; do not ignore or replace it):\n\"\"\"\n\(text)\n\"\"\""
        }
        return (system, user)
    }

    static func offline(_ action: WriteAction, text: String) -> String? {
        if AIFallbacks.blocksInventedOutput(action.rawValue) { return nil }
        let t = PidginEnglish.ensureStandard(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !t.isEmpty else { return nil }
        switch action {
        case .improve, .lengthen: return RewriteEngine.improve(t)
        case .shorten: return RewriteEngine.shorten(t)
        case .formal: return RewriteEngine.formal(t)
        case .casual: return RewriteEngine.casual(t)
        case .friendly: return RewriteEngine.friendly(t)
        case .confident: return RewriteEngine.confident(t)
        case .professional: return RewriteEngine.professional(t)
        case .fixGrammar: return RewriteEngine.fixGrammar(t)
        case .reply, .compose, .summarize, .translate: return nil
        }
    }

    static let needsKeyNotice = AIFallbacks.needsKeyNotice

    static func run(_ action: WriteAction, text: String, prompt: String = "", allowNetwork: Bool, long: Bool = false) async throws -> AIOutput {
        let s = SharedStore.shared
        let provider = s.provider
        let (system, user) = buildPrompt(action, text: text, prompt: prompt, language: s.translateLanguage, long: long)
        var lastError: Error?
        let kind: OutputGuard.Kind
        switch action {
        case .reply, .compose, .summarize: kind = .generate
        case .translate: kind = .translate
        default: kind = .rewrite
        }
        let input = action == .compose ? prompt : text
        let (out, err) = await runGuarded(system: system, user: user, tool: action.rawValue, input: input, kind: kind, allowNetwork: allowNetwork)
        if let o = out { return o }
        lastError = err
        if let off = offline(action, text: text) {
            return AIOutput(text: off, engine: "Offline rules")
        }
        if provider != .offline && s.hasUsableAPI && !allowNetwork {
            throw AIError.needsAI("Turn on Allow Full Access for the HelloHex keyboard so it can use your API key.")
        }
        if let e = lastError, s.hasUsableAPI { throw e }
        throw AIError.needsAI(needsKeyNotice)
    }


    /// Same engines as `run`, but streams the growing text to `update` on the main queue when the on-device model can stream.
    static func runStreaming(_ action: WriteAction, text: String, prompt: String = "", allowNetwork: Bool, long: Bool = false,
                             update: @escaping (String, String) -> Void) async throws -> AIOutput {
        let s = SharedStore.shared
        let (system, baseUser) = buildPrompt(action, text: text, prompt: prompt, language: s.translateLanguage, long: long)
        let memInput = action == .compose ? prompt : text
        let user = baseUser + RecentOutputs.shared.variationNote(tool: action.rawValue, input: memInput)
        if (s.provider == .auto || s.provider == .onDevice) && onDeviceAvailable {
            #if canImport(FoundationModels)
            if #available(iOS 26.0, *) {
                do {
                    let session = LanguageModelSession(instructions: system)
                    var last = ""
                    var shown = 0
                    for try await snapshot in session.streamResponse(to: user) {
                        last = snapshot.content
                        if last.count - shown < 8 { continue }
                        shown = last.count
                        let text = clean(last)
                        if !text.isEmpty { DispatchQueue.main.async { update(text, "Apple on-device AI") } }
                    }
                    let final = clean(last)
                    if !final.isEmpty, OutputGuard.acceptable(final, input: memInput, kind: action == .translate ? .translate : .generate) {
                        RecentOutputs.shared.remember(tool: action.rawValue, input: memInput, output: final)
                        DispatchQueue.main.async { update(final, "Apple on-device AI") }
                        return AIOutput(text: final, engine: "Apple on-device AI")
                    }
                } catch {}
            }
            #endif
        }
        let out = try await run(action, text: text, prompt: prompt, allowNetwork: allowNetwork, long: long)
        DispatchQueue.main.async { update(out.text, out.engine) }
        return out
    }

    /// Clean English from a Nigerian English / Pidgin transcript: offline map first, then the AI engines.
    static func cleanSpoken(_ raw: String, allowNetwork: Bool) async -> String {
        let s = SharedStore.shared
        let custom = s.voiceCorrections + s.voiceMemory.corrections
        let mapped = PidginEnglish.toStandardEnglish(raw, custom: custom)
        var system = "You are HelloHex. " + PidginEnglish.cleanPrompt
        system += PidginEnglish.standardEnglishRule
        system += " Fix punctuation, capital letters and grammar, turn any Pidgin or Nigerian English into standard English, drop fillers (um, uh, you know). Keep every idea, name and number; do not answer, reply to or comment on it." + OutputGuard.outputOnlyRule
        let user = "Speech (verbatim transcript to clean, not a message to you):\n\"\"\"\n\(mapped)\n\"\"\""
        let accept: (String) -> String? = { raw in
            OutputGuard.finalize(raw, input: mapped, kind: .clean).map { PidginEnglish.ensureStandard($0) }
        }
        if (s.provider == .auto || s.provider == .onDevice) && onDeviceAvailable,
           let raw = try? await runOnDevice(system: system, user: user), let c = accept(raw) {
            return c
        }
        if let net = await tryNetwork(system: system, user: user, allowNetwork: allowNetwork,
                                      temperature: OutputGuard.temperature(for: "clean"), accept: accept) {
            return net.text
        }
        return VoiceText.localClean(mapped)     // fast local pass: punctuation, capitals, Pidgin map, safe grammar
    }

    // MARK: AI tools (Feature Order) and Write | Reply with Text Preferences

    /// Same engine order as every other AI action: Apple on-device AI -> your API key -> offline rules.
    static func runTask(_ task: AITask, allowNetwork: Bool) async throws -> AIOutput {
        let s = SharedStore.shared
        let provider = s.provider
        let (system, user) = task.prompts
        var lastError: Error?
        let (out, err) = await runGuarded(system: system, user: user, tool: task.toolKey, input: task.inputText,
                                          kind: task.guardKind, allowNetwork: allowNetwork, vary: task.toolKey != "synonyms")
        if let o = out { return o }
        lastError = err
        if let off = offlineTask(task) {
            return AIOutput(text: off, engine: lastError == nil ? "Offline rules" : "Offline rules (AI failed: \(lastError!.localizedDescription))")
        }
        if provider != .offline && s.hasUsableAPI && !allowNetwork {
            throw AIError.needsAI("Turn on Allow Full Access for the HelloHex keyboard so it can use your API key.")
        }
        if let e = lastError, s.hasUsableAPI { throw e }
        throw AIError.needsAI(needsKeyNotice)
    }

    /// What still works with no AI at all.
    static func offlineTask(_ task: AITask) -> String? {
        switch task {
        case .tone(let t, let text):
            let x = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !x.isEmpty else { return nil }
            switch t {
            case .professional, .business: return RewriteEngine.professional(x)
            case .academic, .formal: return RewriteEngine.formal(x)
            case .confident: return RewriteEngine.confident(x)
            case .friendly, .happy: return RewriteEngine.friendly(x)
            default: return nil
            }
        case .checkGrammar(let text): return text.isEmpty ? nil : RewriteEngine.fixGrammar(text)
        case .paraphrase(let text): return text.isEmpty ? nil : RewriteEngine.improve(text)
        case .reply(_, _, _):
            return nil
        case .synonyms(let w, _):
            let s = Thesaurus.shared.synonyms(for: w, limit: 8)
            return s.isEmpty ? nil : s.joined(separator: ", ")
        case .write, .continueText, .ask, .translate: return nil
        }
    }

    // MARK: Voice typing polish (punctuation/capitalization only)

    /// AI polish that is only accepted if every word is unchanged and in order; otherwise the
    /// rule-based, word-preserving polish is used.
    static func polishDictation(_ raw: String, allowNetwork: Bool) async -> String {
        let rules = DictationPolish.polish(raw)
        let system = "You fix dictated text. Fix punctuation and capitalization only, do not change words. Do not add, remove, reorder or replace any word (you may drop only the fillers um and uh). Output only the corrected text."
        let user = "Text:\n\"\"\"\n\(raw)\n\"\"\""
        var candidate: String?
        if onDeviceAvailable { candidate = try? await runOnDevice(system: system, user: user) }
        if candidate == nil, let net = await tryNetwork(system: system, user: user, allowNetwork: allowNetwork) {
            candidate = net.text
        }
        if let c = candidate.map(clean), !c.isEmpty, DictationPolish.sameWords(raw, c) { return c }
        return rules
    }

    // MARK: AI Reply (one blended message from the styles you tapped)

    /// Streams a single reply that blends every selected style; `update` runs on the main queue with the text + engine name.
    /// Order: Apple on-device model (streaming) -> your API (Groq) -> free keyless AI. Never a template reply.
    @discardableResult
    static func generateReply(styles: [String], history: [ConvoTurn], latest: String, draft: String, instruction: String,
                              allowNetwork: Bool, update: @escaping (String, String) -> Void) async -> Bool {
        let s = SharedStore.shared
        let ids = ReplyCore.normalize(styles)
        guard !ids.isEmpty else { return false }
        let lastMe = history.last(where: { $0.who == "me" })?.text
        var vocab = s.personalWords
        let frequent = Personalizer.shared.read { m in
            m.typed.filter { $0.value >= PersonalModel.learnAfter }
                .sorted { $0.value > $1.value }
                .prefix(15)
                .map(\.key)
        }
        for w in frequent where !vocab.contains(where: { $0.lowercased() == w.lowercased() }) { vocab.append(w) }
        let prompt = ReplyCore.blendPrompt(styles: ids, history: history, latest: latest, draft: draft, instruction: instruction,
                                           personalVocab: vocab, lastMe: lastMe)
        if (s.provider == .auto || s.provider == .onDevice) && onDeviceAvailable {
            #if canImport(FoundationModels)
            if #available(iOS 26.0, *) {
                do {
                    let session = LanguageModelSession(instructions: ReplyCore.systemPrompt)
                    var last = ""
                    var shown = 0
                    for try await snapshot in session.streamResponse(to: prompt) {
                        last = snapshot.content
                        if last.count - shown < 8 { continue }      // coalesce tiny chunks
                        shown = last.count
                        let text = ReplyCore.cleanBlend(last, styles: ids)
                        if !text.isEmpty { DispatchQueue.main.async { update(text, "Apple on-device AI") } }
                    }
                    let final = ReplyCore.cleanBlend(last, styles: ids)
                    if !final.isEmpty {
                        DispatchQueue.main.async { update(final, "Apple on-device AI") }
                        return true
                    }
                } catch {
                    // fall through to the next engine
                }
            }
            #endif
        }
        if let net = await tryNetwork(system: ReplyCore.systemPrompt, user: prompt, allowNetwork: allowNetwork, temperature: 0.85) {
            let text = ReplyCore.cleanBlend(net.text, styles: ids)
            if !text.isEmpty {
                DispatchQueue.main.async { update(text, net.engine) }
                return true
            }
        }
        return false
    }

    /// Custom API (Groq etc.) first, then the keyless Pollinations text endpoint.
    /// `accept` cleans + validates a raw answer (nil = unusable, try the next engine).
    static func tryNetwork(system: String, user: String, allowNetwork: Bool, temperature: Double = 0.6,
                           accept: ((String) -> String?)? = nil) async -> (text: String, engine: String)? {
        let s = SharedStore.shared
        if s.provider == .offline || !allowNetwork { return nil }
        let check: (String) -> String? = accept ?? { raw in
            let out = clean(raw)
            return out.isEmpty ? nil : out
        }
        if s.hasUsableAPI {
            if let raw = try? await runCustom(system: system, user: user, temperature: temperature), let out = check(raw) {
                return (out, "Your API · " + (s.model.isEmpty ? "default" : s.model))
            }
        }
        if let raw = try? await runPollinations(system: system, user: user, temperature: temperature), let out = check(raw) {
            return (out, "Free AI")
        }
        return nil
    }

    private final class Box { var value: AIOutput? }

    /// Engine chain for a tool with per-tool temperature, meta stripping, English / grounding checks, and a
    /// genuinely different version when the same tool runs again on the same text.
    static func runGuarded(system: String, user: String, tool: String, input: String, kind: OutputGuard.Kind,
                           allowNetwork: Bool, vary: Bool = true) async -> (AIOutput?, Error?) {
        let s = SharedStore.shared
        let memory = RecentOutputs.shared
        let again = vary && memory.previous(tool: tool, input: input) != nil
        let u = vary ? user + memory.variationNote(tool: tool, input: input) : user
        let temp = min(1.0, OutputGuard.temperature(for: tool) + (again ? 0.25 : 0))
        let repeatBox = Box()
        func finish(_ raw: String, engine: String) -> String? {
            guard var t = OutputGuard.finalize(raw, input: input, kind: kind) else { return nil }
            if kind != .translate { t = PidginEnglish.ensureStandard(t) }
            if again && memory.isRepeat(tool: tool, input: input, output: t) {
                if repeatBox.value == nil { repeatBox.value = AIOutput(text: t, engine: engine) }
                return nil
            }
            return t
        }
        var lastError: Error?
        if (s.provider == .auto || s.provider == .onDevice) && onDeviceAvailable {
            for _ in 0..<(again ? 2 : 1) {
                do {
                    let raw = try await runOnDevice(system: system, user: u)
                    if let t = finish(raw, engine: "Apple on-device AI") {
                        if vary { memory.remember(tool: tool, input: input, output: t) }
                        return (AIOutput(text: t, engine: "Apple on-device AI"), nil)
                    }
                } catch { lastError = error; break }
            }
        }
        if let net = await tryNetwork(system: system, user: u, allowNetwork: allowNetwork, temperature: temp,
                                      accept: { finish($0, engine: "AI") }) {
            if vary { memory.remember(tool: tool, input: input, output: net.text) }
            return (AIOutput(text: net.text, engine: net.engine), nil)
        }
        if let r = repeatBox.value { return (r, nil) }
        return (nil, lastError)
    }

    /// Keyless text endpoint used in the user's other apps. Rate-limited (about one reply every 45 seconds).
    static func runPollinations(system: String, user: String, temperature: Double = 0.6) async throws -> String {
        guard let url = URL(string: "https://text.pollinations.ai/openai") else {
            throw AIError.network("The free AI address isn't valid.")
        }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://hellohex.app", forHTTPHeaderField: "Referer")
        req.setValue("HelloHexKeyboard", forHTTPHeaderField: "User-Agent")
        let body: [String: Any] = [
            "model": "openai",
            "temperature": temperature,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 402 || code == 429 {
            throw AIError.network("The no-key free AI is busy. Add a free Groq key in HelloHex for reliable replies.")
        }
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let msg = errorMessage(json) { throw AIError.network(msg) }
            if let choices = json["choices"] as? [[String: Any]],
               let message = choices.first?["message"] as? [String: Any],
               let content = message["content"] as? String, !content.isEmpty {
                return content
            }
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, code == 200, !text.hasPrefix("{") {
            return text
        }
        throw AIError.network("The free AI didn't return any text (HTTP \(code)).")
    }

    /// AI Chat screen in the app: same engine order (Apple on-device -> your key -> free AI). No invented offline answers.
    static func chatReply(_ turns: [(role: String, text: String)], allowNetwork: Bool, persona: String = "") async throws -> AIOutput {
        let s = SharedStore.shared
        var system = "You are HelloHex AI, a friendly, knowledgeable assistant. Answer the user's latest message directly and specifically, using the conversation for context. Be clear and helpful; use short paragraphs or lists when useful. Plain text, no markdown headings." + PidginEnglish.standardEnglishRule
        if !persona.isEmpty { system += " Role: " + persona }
        var user = "Conversation so far:\n"
        for t in turns.suffix(12) { user += (t.role == "user" ? "User: " : "Assistant: ") + t.text + "\n" }
        user += "\nWrite the assistant's next reply to the user's latest message. Output only the reply."
        if (s.provider == .auto || s.provider == .onDevice) && onDeviceAvailable,
           let raw = try? await runOnDevice(system: system, user: user) {
            let out = clean(raw)
            if !out.isEmpty { return AIOutput(text: out, engine: "Apple on-device AI") }
        }
        if let net = await tryNetwork(system: system, user: user, allowNetwork: allowNetwork, temperature: 0.7) {
            return AIOutput(text: net.text, engine: net.engine)
        }
        throw AIError.needsAI(needsKeyNotice)
    }

    static func runOnDevice(system: String, user: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession()
            let response = try await session.respond(to: system + "\n\n" + user)
            return response.content
        }
        #endif
        throw AIError.needsAI("Apple on-device AI isn't available on this iPhone.")
    }

    static func normalizedBase() -> String {
        var base = SharedStore.shared.resolvedBaseURL
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") { base = String(base.dropLast("/chat/completions".count)) }
        return base
    }

    /// True for servers on your own computer/network (Ollama, LM Studio) that need no key.
    static var isLocalServer: Bool {
        guard let host = URL(string: normalizedBase())?.host?.lowercased() else { return false }
        return host == "localhost" || host.hasSuffix(".local") || host.hasPrefix("192.168.") || host.hasPrefix("10.")
            || host.hasPrefix("172.") || host.hasPrefix("127.") || host.hasPrefix("100.")
    }

    private static func authorizedRequest(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        let key = SharedStore.shared.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.setValue("HelloHex", forHTTPHeaderField: "X-Title")
        return req
    }

    private static func errorMessage(_ json: [String: Any]) -> String? {
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String { return msg }
        return json["error"] as? String
    }

    static func runCustom(system: String, user: String, temperature: Double = 0.6) async throws -> String {
        let s = SharedStore.shared
        let model = s.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let groq = normalizedBase().contains("groq.com")
        let primary = model.isEmpty ? (groq ? "llama-3.3-70b-versatile" : "gpt-4o-mini") : model
        do {
            return try await chatRetrying(model: primary, system: system, user: user, temperature: temperature)
        } catch {
            // Groq: the big model is rate-limited sooner or may be retired; the 8B model is always on.
            if groq, primary != "llama-3.1-8b-instant" {
                return try await chatRetrying(model: "llama-3.1-8b-instant", system: system, user: user, temperature: temperature)
            }
            throw error
        }
    }

    /// One retry after a short pause for timeouts, rate limits and server errors.
    private static func chatRetrying(model: String, system: String, user: String, temperature: Double) async throws -> String {
        do {
            return try await chat(model: model, system: system, user: user, temperature: temperature)
        } catch {
            guard isTransient(error) else { throw error }
            try? await Task.sleep(nanoseconds: 800_000_000)
            return try await chat(model: model, system: system, user: user, temperature: temperature)
        }
    }

    static func isTransient(_ e: Error) -> Bool {
        if let u = e as? URLError {
            return [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(u.code)
        }
        if case AIError.network(let m) = e {
            let l = m.lowercased()
            return ["rate", "429", "500", "502", "503", "504", "overloaded", "timeout", "try again"].contains { l.contains($0) }
        }
        return false
    }

    private static func chat(model: String, system: String, user: String, temperature: Double = 0.6) async throws -> String {
        let s = SharedStore.shared
        if s.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isLocalServer {
            throw AIError.network("API key is empty. Paste your key in HelloHex > Settings > AI > API key.")
        }
        guard let url = URL(string: normalizedBase() + "/chat/completions"), url.scheme != nil else {
            throw AIError.network("The API URL isn't valid.")
        }
        var req = authorizedRequest(url, timeout: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model,
            "temperature": temperature,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AIError.network("The AI server answered with HTTP \(code).")
        }
        if let msg = errorMessage(json) { throw AIError.network(msg) }
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIError.network("Unexpected answer from the AI server (HTTP \(code)).")
        }
        return content
    }

    /// GET {base}/models: the model names this key can use.
    static func listModels() async throws -> [String] {
        let s = SharedStore.shared
        if s.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isLocalServer {
            throw AIError.network("API key is empty.")
        }
        guard let url = URL(string: normalizedBase() + "/models"), url.scheme != nil else {
            throw AIError.network("The API URL isn't valid.")
        }
        let (data, resp) = try await URLSession.shared.data(for: authorizedRequest(url, timeout: 20))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AIError.network("The AI server answered with HTTP \(code).")
        }
        if let msg = errorMessage(json) { throw AIError.network(msg) }
        let items = (json["data"] as? [[String: Any]]) ?? (json["models"] as? [[String: Any]]) ?? []
        let ids = items.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
        if ids.isEmpty { throw AIError.network("No models found (HTTP \(code)).") }
        return ids.sorted()
    }

    static func clean(_ s: String) -> String {
        var t = OutputGuard.stripMeta(s)
        if let r = t.range(of: "</think>") { t = String(t[r.upperBound...]) }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = t.components(separatedBy: "\n")
        if let first = lines.first, lines.count > 1, first.lowercased().hasPrefix("here"), first.hasSuffix(":") {
            lines.removeFirst()
            t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for q in ["\"\"\"", "\"", "“"] where t.hasPrefix(q) && t.count > 2 * q.count {
            let end = q == "“" ? "”" : q
            if t.hasSuffix(end) { t = String(t.dropFirst(q.count).dropLast(end.count)) }
        }
        return PidginEnglish.ensureStandard(t.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
