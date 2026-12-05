import Foundation

/// One dictation kept in History (newest first).
struct VoiceEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var raw: String
    var text: String
    var style: String
}

/// HelloHex-only settings on top of the shared store.
extension SharedStore {
    var voiceStyle: VoiceStyle {
        get { VoiceStyle(rawValue: defaults.string(forKey: "hh.voiceStyle") ?? "") ?? .polished }
        set {
            defaults.set(newValue.rawValue, forKey: "hh.voiceStyle")
            // keep the older engine flag in step: As said = keep words, anything else = clean English
            voiceMode = newValue == .verbatim ? .nigerian : .cleanEnglish
        }
    }

    /// Voice engine (1.3.0): Automatic = Whisper when a Groq key is saved, else Apple speech.
    var speechEngine: SpeechEngine {
        get { SpeechEngine(rawValue: defaults.string(forKey: "hh.speechEngine") ?? "") ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: "hh.speechEngine") }
    }
    /// Let Whisper detect the language instead of using the Languages setting.
    var whisperAutoLanguage: Bool {
        get { defaults.bool(forKey: "hh.whisperAuto") }
        set { defaults.set(newValue, forKey: "hh.whisperAuto") }
    }
    /// Whisper needs the user's own free Groq key (they start with gsk_).
    var groqKey: String {
        let k = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.hasPrefix("gsk_") ? k : ""
    }
    var hasGroqKey: Bool { !groqKey.isEmpty }
    /// ISO-639-1 code for Whisper, or nil to auto-detect.
    var whisperLanguage: String? {
        whisperAutoLanguage ? nil : GroqSpeech.whisperLanguage(from: languagePrefs.dictation)
    }
    func speechPlan(fullAccess: Bool) -> (plan: SpeechPlan, reason: String) {
        SpeechEngineChoice.select(pref: speechEngine, hasGroqKey: hasGroqKey, fullAccess: fullAccess)
    }

    /// Push-to-talk: hold the Hex key, talk, let go. Tap still toggles recording.
    var holdToTalk: Bool {
        get { defaults.object(forKey: "hh.holdToTalk") == nil ? true : defaults.bool(forKey: "hh.holdToTalk") }
        set { defaults.set(newValue, forKey: "hh.holdToTalk") }
    }

    /// Live writing check: an optional AI look at the sentence you just finished (never auto-applied).
    var aiLiveCheck: Bool {
        get { defaults.object(forKey: "hh.aiLiveCheck") == nil ? true : defaults.bool(forKey: "hh.aiLiveCheck") }
        set { defaults.set(newValue, forKey: "hh.aiLiveCheck") }
    }

    /// Typing language + layouts (Languages screen). "auto" follows the dictation language.
    var languagePrefs: LanguagePrefs {
        get {
            guard let d = defaults.data(forKey: "hh.languagePrefs"), let p = try? JSONDecoder().decode(LanguagePrefs.self, from: d) else { return LanguagePrefs() }
            return p
        }
        set { if let d = try? JSONEncoder().encode(newValue) { defaults.set(d, forKey: "hh.languagePrefs") } }
    }
    var typingLanguage: KeyLanguage { languagePrefs.resolved() }
    var dictationLanguage: KeyLanguage { KeyLanguages.language(languagePrefs.dictation) }
    var typingLayout: KeyLayoutID { languagePrefs.layout() }

    /// Translate what I say: "" = off, else the target language.
    var voiceTranslate: String {
        get { defaults.string(forKey: "hh.voiceTranslate") ?? "" }
        set { defaults.set(newValue, forKey: "hh.voiceTranslate") }
    }

    var voiceHistory: [VoiceEntry] {
        get {
            guard let d = defaults.data(forKey: "hh.voiceHistory"),
                  let a = try? JSONDecoder().decode([VoiceEntry].self, from: d) else { return [] }
            return a
        }
        set { defaults.set(try? JSONEncoder().encode(Array(newValue.prefix(100))), forKey: "hh.voiceHistory") }
    }

    func addVoiceHistory(raw: String, text: String, style: VoiceStyle) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var h = voiceHistory
        h.insert(VoiceEntry(raw: raw, text: t, style: style.rawValue), at: 0)
        voiceHistory = h
    }

    func clearVoiceHistory() { defaults.removeObject(forKey: "hh.voiceHistory") }

    var onboarded: Bool {
        get { defaults.bool(forKey: "hh.onboarded") }
        set { defaults.set(newValue, forKey: "hh.onboarded") }
    }
}

/// Free Apple ID sideloads strip App Groups, so the app and the keyboard can't share settings.
/// The app copies one line ("HELLOHEX1:" + base64 JSON) and the keyboard pastes it: key, word list, style.
enum SettingsBridge {
    static let prefix = "HELLOHEX1:"

    struct Payload: Codable, Equatable {
        var apiKey: String
        var model: String
        var style: String
        var words: [VoiceCorrection]
        var vocab: [String]
        var replaceField: Bool
        var translate: String
        /// Languages and layouts (1.2.0). Optional so older settings lines still import.
        var langs: LanguagePrefs?
        /// Voice engine (1.3.0): "auto" | "whisper" | "apple", plus Whisper language auto-detect.
        var speech: String?
        var whisperAuto: Bool?
    }

    static func encode(_ p: Payload) -> String {
        let data = (try? JSONEncoder().encode(p)) ?? Data()
        return prefix + data.base64EncodedString()
    }

    static func decode(_ s: String) -> Payload? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix(prefix), let d = Data(base64Encoded: String(t.dropFirst(prefix.count))) else { return nil }
        return try? JSONDecoder().decode(Payload.self, from: d)
    }

    static func export(_ s: SharedStore) -> String {
        encode(Payload(apiKey: s.apiKey, model: s.model, style: s.voiceStyle.rawValue, words: s.voiceCorrections,
                       vocab: s.voiceVocab, replaceField: s.voiceReplacesField, translate: s.voiceTranslate,
                       langs: s.languagePrefs, speech: s.speechEngine.rawValue, whisperAuto: s.whisperAutoLanguage))
    }

    /// Returns a short summary of what was imported, or nil if the text isn't a HelloHex settings line / key.
    @discardableResult
    static func importText(_ text: String, into s: SharedStore) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let p = decode(t) {
            if !p.apiKey.isEmpty { s.apiKey = p.apiKey }
            if !p.model.isEmpty { s.model = p.model }
            if let st = VoiceStyle(rawValue: p.style) { s.voiceStyle = st }
            s.voiceCorrections = p.words
            s.voiceVocab = p.vocab
            s.voiceReplacesField = p.replaceField
            s.voiceTranslate = p.translate
            if let l = p.langs { s.languagePrefs = l }
            if let e = p.speech.flatMap(SpeechEngine.init(rawValue:)) { s.speechEngine = e }
            if let a = p.whisperAuto { s.whisperAutoLanguage = a }
            return "Settings imported: \(p.words.count) words" + (p.apiKey.isEmpty ? "" : ", AI key")
        }
        if t.hasPrefix("gsk_") || t.hasPrefix("sk-") || t.hasPrefix("sk_") {
            s.apiKey = t
            return "AI key saved"
        }
        return nil
    }
}
