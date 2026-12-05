import Foundation
import CoreGraphics

/// Which engine runs AI writing.
enum AIProvider: String, CaseIterable, Identifiable {
    case auto, onDevice, custom, offline
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto (best available)"
        case .onDevice: return "Apple on-device (Apple Intelligence)"
        case .custom: return "My API key / URL"
        case .offline: return "Offline rules only"
        }
    }
}

/// Keyboard look. Light is the default (the "lighter" keyboard).
enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Key size (Settings > Look, and the keyboard's own menu). Large is the default.
enum KeySize: String, CaseIterable, Identifiable {
    case normal, large, extraLarge
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "Normal"
        case .large: return "Large"
        case .extraLarge: return "Extra large"
        }
    }
    /// Height of the 4 key rows (the suggestion bar adds 40 pt).
    var gridHeight: CGFloat {
        switch self {
        case .normal: return 224     // 44 pt keys (iOS default)
        case .large: return 240      // ~49 pt keys
        case .extraLarge: return 260 // ~54 pt keys
        }
    }
    var letterSize: CGFloat {
        switch self {
        case .normal: return 25
        case .large: return 26
        case .extraLarge: return 28
        }
    }
}

struct AIPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let baseURL: String
    let model: String
    let note: String

    static let all: [AIPreset] = [
        AIPreset(id: "groq", name: "Groq (free tier)", baseURL: "https://api.groq.com/openai/v1", model: "llama-3.3-70b-versatile", note: "Free key at console.groq.com (falls back to llama-3.1-8b-instant)"),
        AIPreset(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", model: "openrouter/free", note: "Free key at openrouter.ai. openrouter/free picks a free model; ids ending in :free cost nothing."),
        AIPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini", note: "Paid key at platform.openai.com"),
        AIPreset(id: "ollama", name: "Ollama (your computer)", baseURL: "http://192.168.1.10:11434/v1", model: "llama3.2", note: "Put your computer's IP. No key needed."),
        AIPreset(id: "lmstudio", name: "LM Studio (your computer)", baseURL: "http://192.168.1.10:1234/v1", model: "local-model", note: "Start LM Studio's server. No key needed."),
    ]
}

/// Settings shared between the app and the keyboard through an App Group.
/// If the App Group isn't available (some sideload setups), each side falls back to its own storage.
final class SharedStore {
    static let shared = SharedStore()
    static let defaultGroup = "group.com.bobbymedia.hellohex"

    let defaults: UserDefaults
    let groupID: String?

    private init() {
        var candidates: [String] = []
        if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { candidates += alt }
        candidates.append(SharedStore.defaultGroup)
        var found: String?
        for g in candidates where FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) != nil {
            found = g
            break
        }
        groupID = found
        if let g = found, let d = UserDefaults(suiteName: g) {
            defaults = d
        } else {
            defaults = .standard
        }
    }

    var isShared: Bool { groupID != nil }

    private func bool(_ key: String, _ def: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? def : defaults.bool(forKey: key)
    }
    private func string(_ key: String, _ def: String = "") -> String {
        defaults.string(forKey: key) ?? def
    }

    var autocorrect: Bool { get { bool("autocorrect", true) } set { defaults.set(newValue, forKey: "autocorrect") } }
    var autoCapitalize: Bool { get { bool("autoCapitalize", true) } set { defaults.set(newValue, forKey: "autoCapitalize") } }
    var doubleSpacePeriod: Bool { get { bool("doubleSpacePeriod", true) } set { defaults.set(newValue, forKey: "doubleSpacePeriod") } }
    var haptics: Bool { get { bool("haptics", true) } set { defaults.set(newValue, forKey: "haptics") } }
    var sound: Bool { get { bool("sound", false) } set { defaults.set(newValue, forKey: "sound") } }
    var liveChecks: Bool { get { bool("liveChecks", true) } set { defaults.set(newValue, forKey: "liveChecks") } }
    var toneSuggestions: Bool { get { bool("toneSuggestions", true) } set { defaults.set(newValue, forKey: "toneSuggestions") } }
    var polishDictation: Bool { get { bool("polishDictation", true) } set { defaults.set(newValue, forKey: "polishDictation") } }
    /// Auto-fix completed sentences while typing. On by default.
    var autoGrammar: Bool { get { bool("autoGrammar", true) } set { defaults.set(newValue, forKey: "autoGrammar") } }
    /// Clean English is the default output; recognition still prefers a Nigerian English locale.
    var voiceMode: VoiceMode {
        get { VoiceMode(rawValue: string("voiceMode2", VoiceMode.defaultMode.rawValue)) ?? .cleanEnglish }
        set { defaults.set(newValue.rawValue, forKey: "voiceMode2") }
    }
    /// User-edited "heard → meant" list (Settings > My words).
    var voiceCorrections: [VoiceCorrection] {
        get {
            guard let d = defaults.data(forKey: "voiceCorrections"),
                  let a = try? JSONDecoder().decode([VoiceCorrection].self, from: d) else { return [] }
            return a
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "voiceCorrections") }
    }
    func addVoiceCorrection(_ c: VoiceCorrection) {
        let from = c.from.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = c.to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, !to.isEmpty else { return }
        var a = voiceCorrections
        a.removeAll { $0.from.compare(from, options: [.caseInsensitive]) == .orderedSame }
        a.insert(VoiceCorrection(from: from, to: to), at: 0)
        voiceCorrections = a
    }
    func removeVoiceCorrection(_ c: VoiceCorrection) {
        voiceCorrections = voiceCorrections.filter { $0.id != c.id }
    }
    var voiceMemory: VoiceMemory {
        get { VoiceMemoryStore.load(groupID: groupID, defaults: defaults) }
        set { VoiceMemoryStore.save(newValue, groupID: groupID, defaults: defaults) }
    }
    func updateVoiceMemory(_ edit: (inout VoiceMemory) -> Void) {
        var m = voiceMemory
        edit(&m)
        voiceMemory = m
    }
    func clearVoiceMemory() { voiceMemory = VoiceMemory() }
    /// Keyboard mic opens the app's Voice screen (Whisper) instead of in-keyboard live voice.
    /// 1.12.1: OFF by default (new key, so installs that had the 1.12.0 default are migrated to off).
    var voiceViaApp: Bool { get { bool("voiceViaApp2", false) } set { defaults.set(newValue, forKey: "voiceViaApp2") } }
    /// Set when the keyboard process was refused the mic / capture failed: the mic then uses the app's warm session.
    /// Expires after 7 days so a fixed phone goes back to in-keyboard recording.
    var micCaptureBroken: Bool {
        get {
            let t = defaults.double(forKey: "micCaptureBrokenAt")
            return t > 0 && Date().timeIntervalSince1970 - t < 7 * 86400
        }
        set { defaults.set(newValue ? Date().timeIntervalSince1970 : 0, forKey: "micCaptureBrokenAt") }
    }
    var boldKeys: Bool { get { bool("boldKeys", true) } set { defaults.set(newValue, forKey: "boldKeys") } }
    var showTone: Bool { get { bool("showTone", true) } set { defaults.set(newValue, forKey: "showTone") } }
    var uppercaseLabels: Bool { get { bool("uppercaseLabels", true) } set { defaults.set(newValue, forKey: "uppercaseLabels") } }
    var emojiPredictions: Bool { get { bool("emojiPredictions", true) } set { defaults.set(newValue, forKey: "emojiPredictions") } }
    var keySize: KeySize {
        get { KeySize(rawValue: string("keySize", KeySize.large.rawValue)) ?? .large }
        set { defaults.set(newValue.rawValue, forKey: "keySize") }
    }

    // MARK: Emoji
    var recentEmoji: [String] {
        get { defaults.stringArray(forKey: "recentEmoji") ?? [] }
        set { defaults.set(Array(newValue.prefix(30)), forKey: "recentEmoji") }
    }
    func useEmoji(_ e: String) {
        var r = recentEmoji.filter { $0 != e }
        r.insert(e, at: 0)
        recentEmoji = r
    }
    /// Remembered skin tone per base emoji ("👍" -> "👍🏽").
    var emojiTones: [String: String] {
        get { (defaults.dictionary(forKey: "emojiTones") as? [String: String]) ?? [:] }
        set { defaults.set(newValue, forKey: "emojiTones") }
    }

    // MARK: AI Reply
    var replyStyleIDs: [String] {
        get {
            let v110 = defaults.bool(forKey: "replyStylesV110")
            let v1101 = defaults.bool(forKey: "replyStylesV1101")
            let stored = defaults.stringArray(forKey: "replyStyles")
            let ids = ReplyCore.migrateEnabled(stored ?? ReplyCore.defaultSelection, migratedV110: v110, migratedV1101: v1101)
            if !v110 { defaults.set(true, forKey: "replyStylesV110") }
            if !v1101 { defaults.set(true, forKey: "replyStylesV1101") }
            if stored != nil, !v110 || !v1101 { defaults.set(ids, forKey: "replyStyles") }
            return ids
        }
        set { defaults.set(ReplyCore.normalize(newValue), forKey: "replyStyles") }
    }
    /// Rolling conversation memory (stays on this iPhone, cleared from the reply panel).
    var conversation: [ConvoTurn] {
        get {
            guard let d = defaults.data(forKey: "conversation"), let h = try? JSONDecoder().decode([ConvoTurn].self, from: d) else { return [] }
            return ReplyCore.fresh(h, now: Date().timeIntervalSince1970)
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "conversation") }
    }
    func remember(_ who: String, _ text: String) {
        conversation = ReplyCore.remember(conversation, who: who, text: text, now: Date().timeIntervalSince1970)
    }
    func clearConversation() { defaults.removeObject(forKey: "conversation") }


    var theme: AppTheme {
        get { AppTheme(rawValue: string("theme", AppTheme.system.rawValue)) ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "theme") }
    }

    // MARK: Keyboard diagnostics (written by the keyboard, read by the app's Mic diagnostics
    // screen; only visible across both when the App Group is shared)
    func recordKeyboardStatus(fullAccess: Bool) {
        defaults.set(fullAccess, forKey: "kbFullAccess")
        defaults.set(Date().timeIntervalSince1970, forKey: "kbSeenAt")
    }
    var keyboardFullAccess: Bool? { defaults.object(forKey: "kbFullAccess") == nil ? nil : defaults.bool(forKey: "kbFullAccess") }
    var keyboardSeenAt: Date? { let v = defaults.double(forKey: "kbSeenAt"); return v > 0 ? Date(timeIntervalSince1970: v) : nil }
    var keyLatency: String { get { string("kbKeyLatency") } set { defaults.set(newValue, forKey: "kbKeyLatency") } }
    var keyboardMicLog: String { get { string("kbMicLog") } set { defaults.set(newValue, forKey: "kbMicLog") } }

    var provider: AIProvider {
        get {
            if let raw = defaults.string(forKey: "provider"), let p = AIProvider(rawValue: raw) { return p }
            // Not chosen yet: Apple on-device whenever it's available.
            return AIService.onDeviceAvailable ? .onDevice : .auto
        }
        set { defaults.set(newValue.rawValue, forKey: "provider") }
    }
    var baseURL: String { get { string("baseURL") } set { defaults.set(newValue, forKey: "baseURL") } }
    var apiKey: String {
        get {
            if let k = KeyStore.password(), !k.isEmpty { return k }
            let a = string("apiKey")
            if !a.isEmpty { return a }
            return UserDefaults.standard.string(forKey: "ww_apiKey") ?? ""
        }
        set {
            let k = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(k, forKey: "apiKey")
            UserDefaults.standard.set(k, forKey: "ww_apiKey")
            KeyStore.set(k)
            // A pasted Groq key should just work, even if the API URL was never filled in.
            if !k.isEmpty, baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                baseURL = AIPreset.all.first(where: { $0.id == "groq" })?.baseURL ?? "https://api.groq.com/openai/v1"
                if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    model = AIPreset.all.first(where: { $0.id == "groq" })?.model ?? "llama-3.3-70b-versatile"
                }
            }
        }
    }
    var model: String { get { string("model") } set { defaults.set(newValue, forKey: "model") } }
    var translateLanguage: String { get { string("translateLanguage", "Spanish") } set { defaults.set(newValue, forKey: "translateLanguage") } }
    /// The URL the keyboard will actually call: a saved URL, or Groq once a key has been pasted.
    var resolvedBaseURL: String {
        let u = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !u.isEmpty { return u }
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "https://api.groq.com/openai/v1"
        }
        return ""
    }
    var hasCustomEndpoint: Bool { !resolvedBaseURL.isEmpty }
    var hasUsableAPI: Bool {
        let u = resolvedBaseURL
        guard !u.isEmpty else { return false }
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let host = URL(string: u)?.host?.lowercased() else { return false }
        return host == "localhost" || host.hasSuffix(".local") || host.hasPrefix("192.168.") || host.hasPrefix("10.")
            || host.hasPrefix("172.") || host.hasPrefix("127.") || host.hasPrefix("100.")
    }

    // MARK: Keyboard toggles (v1.8: one list shared by the app and the in-keyboard settings)
    var prefs: PrefValues { PrefValues.load { self.defaults.object(forKey: $0) } }
    func setPref(_ p: Pref, _ on: Bool) { defaults.set(PrefValues.stored(p, on), forKey: p.key) }

    // MARK: AI tools order (Feature Order screen) + Text Preferences (Write | Reply)
    var toolOrder: [AITool] {
        get { AITool.normalize(defaults.stringArray(forKey: "aiToolOrder") ?? []) }
        set { defaults.set(newValue.map(\.rawValue), forKey: "aiToolOrder") }
    }
    var textPrefs: TextPrefs {
        get {
            guard let d = defaults.data(forKey: "textPrefs"), let p = try? JSONDecoder().decode(TextPrefs.self, from: d) else { return TextPrefs() }
            return p
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "textPrefs") }
    }

    // MARK: Personal dictionary
    var personalWords: [String] {
        get { defaults.stringArray(forKey: "personalWords") ?? [] }
        set { defaults.set(newValue, forKey: "personalWords"); reloadPersonalWords() }
    }
    /// ✓ after dictation replaces the whole field with the cleaned text (default on); off = only the dictated part.
    var voiceReplacesField: Bool { get { bool("voiceReplacesField", true) } set { defaults.set(newValue, forKey: "voiceReplacesField") } }
    /// The Voice tab's custom word list (names, terms): recognizer hints, exact casing, never autocorrected.
    var voiceVocab: [String] {
        get { defaults.stringArray(forKey: "voiceVocab") ?? [] }
        set { defaults.set(newValue, forKey: "voiceVocab"); reloadPersonalWords() }
    }
    /// Lowercased personal words, cached (the spell checks ask on every word, from background queues).
    private let personalLock = NSLock()
    private var personalCache: Set<String>?
    /// Drops the cache (the app may have edited the list; the keyboard calls this when it appears).
    func reloadPersonalWords() {
        personalLock.lock(); personalCache = nil; personalLock.unlock()
    }
    func addWord(_ w: String) {
        let t = w.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var a = personalWords
        if !a.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
            a.append(t)
            personalWords = a.sorted { $0.lowercased() < $1.lowercased() }
        }
    }
    func removeWord(_ w: String) {
        personalWords = personalWords.filter { $0 != w }
    }
    func isPersonal(_ w: String) -> Bool {
        let l = w.lowercased()
        personalLock.lock()
        defer { personalLock.unlock() }
        if personalCache == nil {
            var set = Set(personalWords.map { $0.lowercased() })
            for v in voiceVocab { for w in v.split(separator: " ") { set.insert(w.lowercased()) } }
            personalCache = set
        }
        return personalCache?.contains(l) ?? false
    }

    // MARK: Dictation hand-off (app -> keyboard)
    func setPendingDictation(_ text: String) {
        defaults.set(text, forKey: "pendingDictation")
        defaults.set(Date().timeIntervalSince1970, forKey: "pendingDictationAt")
        defaults.synchronize()
    }
    func takePendingDictation(maxAge: TimeInterval = 900) -> String? {
        defaults.synchronize()
        guard let t = defaults.string(forKey: "pendingDictation"), !t.isEmpty else { return nil }
        let at = defaults.double(forKey: "pendingDictationAt")
        defaults.removeObject(forKey: "pendingDictation")
        defaults.removeObject(forKey: "pendingDictationAt")
        defaults.synchronize()
        guard Date().timeIntervalSince1970 - at <= maxAge else { return nil }
        return t
    }
    var awaitingDictationAt: Date? {
        get { let v = defaults.double(forKey: "awaitingDictationAt"); return v > 0 ? Date(timeIntervalSince1970: v) : nil }
        set { defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: "awaitingDictationAt") }
    }
    /// Clipboard snapshot taken before opening the Dictate tab, so we only insert if it changed.
    var awaitingDictationClip: String? {
        get { defaults.string(forKey: "awaitingDictationClip") }
        set { defaults.set(newValue, forKey: "awaitingDictationClip") }
    }
}
