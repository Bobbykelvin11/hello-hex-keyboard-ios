import Foundation

// Keyboard languages and letter layouts (HelloHex 1.2.0). Pure Foundation so it can be unit-tested.

/// The letter rows of a layout. Rows 1 and 2 may hold up to 10 keys, row 3 up to 9.
enum KeyLayoutID: String, CaseIterable, Codable, Identifiable {
    case qwerty, azerty, qwertz, dvorak, colemak, qwertyEnye, qzerty
    var id: String { rawValue }

    var title: String {
        switch self {
        case .qwerty: return "QWERTY"
        case .azerty: return "AZERTY"
        case .qwertz: return "QWERTZ"
        case .dvorak: return "Dvorak"
        case .colemak: return "Colemak"
        case .qwertyEnye: return "QWERTY + ñ"
        case .qzerty: return "QZERTY"
        }
    }

    /// Three rows of keys, lowercase. Dvorak and Colemak keep an apostrophe / comma / period on the top row.
    var rows: [[String]] {
        func r(_ s: String) -> [String] { s.map { String($0) } }
        switch self {
        case .qwerty:     return [r("qwertyuiop"), r("asdfghjkl"), r("zxcvbnm")]
        case .azerty:     return [r("azertyuiop"), r("qsdfghjklm"), r("wxcvbn")]
        case .qwertz:     return [r("qwertzuiop"), r("asdfghjkl"), r("yxcvbnm")]
        case .qwertyEnye: return [r("qwertyuiop"), r("asdfghjklñ"), r("zxcvbnm")]
        case .qzerty:     return [r("qzertyuiop"), r("asdfghjklm"), r("wxcvbn")]
        case .dvorak:     return [["'", ",", ".", "p", "y", "f", "g", "c", "r", "l"], r("aoeuidhtns"), r("qjkxbmwvz")]
        case .colemak:    return [r("qwfpgjluy'"), r("arstdhneio"), r("zxcvbkm")]
        }
    }

    /// The letters a-z that this layout types (ignores punctuation and ñ).
    var letters: Set<Character> { Set(rows.joined().compactMap { $0.count == 1 && $0.first!.isASCII && $0.first!.isLetter ? $0.first : nil }) }
}

/// A typing language: accents on long-press, the spelling dictionary, and its default layout.
struct KeyLanguage: Identifiable, Equatable {
    let code: String            // "en-US"
    let name: String            // "English (US)"
    let native: String          // "English (US)", "Français"…
    let defaultLayout: KeyLayoutID
    /// UITextChecker language ids to try, best first.
    let spellIDs: [String]
    let starters: [String]      // first words suggested at the start of a sentence
    var id: String { code }
    var isEnglish: Bool { code.hasPrefix("en") }
    var base: String { String(code.prefix(2)) }
    /// Apple speech locales to try for dictation, best first (English keeps Nigerian English first for en-US).
    var speechIDs: [String] {
        switch code {
        case "en-US": return ["en-NG", "en-US"]
        case "en-GB": return ["en-GB"]
        case "fr": return ["fr-FR", "fr-CA"]
        case "de": return ["de-DE"]
        case "es": return ["es-ES", "es-MX"]
        case "pt": return ["pt-PT", "pt-BR"]
        case "it": return ["it-IT"]
        case "nl": return ["nl-NL"]
        default: return ["en-US"]
        }
    }
}

enum KeyLanguages {
    static let all: [KeyLanguage] = [
        KeyLanguage(code: "en-US", name: "English (US)", native: "English (US)", defaultLayout: .qwerty, spellIDs: ["en_US"], starters: ["I", "The", "Thanks"]),
        KeyLanguage(code: "en-GB", name: "English (UK)", native: "English (UK)", defaultLayout: .qwerty, spellIDs: ["en_GB", "en_US"], starters: ["I", "The", "Thanks"]),
        KeyLanguage(code: "fr", name: "French", native: "Français", defaultLayout: .azerty, spellIDs: ["fr_FR", "fr_CA", "fr"], starters: ["Je", "Le", "Merci"]),
        KeyLanguage(code: "de", name: "German", native: "Deutsch", defaultLayout: .qwertz, spellIDs: ["de_DE", "de_CH", "de"], starters: ["Ich", "Die", "Danke"]),
        KeyLanguage(code: "es", name: "Spanish", native: "Español", defaultLayout: .qwerty, spellIDs: ["es_ES", "es_MX", "es"], starters: ["El", "Que", "Gracias"]),
        KeyLanguage(code: "pt", name: "Portuguese", native: "Português", defaultLayout: .qwerty, spellIDs: ["pt_PT", "pt_BR", "pt"], starters: ["O", "Que", "Obrigado"]),
        KeyLanguage(code: "it", name: "Italian", native: "Italiano", defaultLayout: .qwerty, spellIDs: ["it_IT", "it"], starters: ["Il", "Che", "Grazie"]),
        KeyLanguage(code: "nl", name: "Dutch", native: "Nederlands", defaultLayout: .qwerty, spellIDs: ["nl_NL", "nl_BE", "nl"], starters: ["De", "Ik", "Bedankt"]),
    ]

    static let fallback = all[0]

    static func language(_ code: String) -> KeyLanguage {
        if let l = all.first(where: { $0.code == code }) { return l }
        let c = code.replacingOccurrences(of: "_", with: "-").lowercased()
        if let l = all.first(where: { $0.code.lowercased() == c }) { return l }
        if let l = all.first(where: { $0.base == String(c.prefix(2)) }) { return l }
        return fallback
    }

    /// Popup letters on long-press, per language. The first entry is the plain key.
    static func accents(for lang: KeyLanguage) -> [String: [String]] {
        var m: [String: [String]] = [
            "-": ["-", "–", "—", "•"], "$": ["$", "€", "£", "¥", "₦", "₹"], "'": ["'", "’", "‘", "`"],
            "\"": ["\"", "”", "“", "„"], "0": ["0", "°"], "&": ["&", "§"], ".": [".", "…"],
        ]
        func put(_ pairs: [String: String]) { for (k, v) in pairs { m[k] = [k] + v.map { String($0) } } }
        switch lang.base {
        case "fr":
            put(["a": "àâæ", "e": "éèêë", "i": "îï", "o": "ôœ", "u": "ùûü", "c": "ç", "y": "ÿ"])
        case "de":
            put(["a": "äà", "o": "öô", "u": "üú", "s": "ß", "e": "éë"])
            m["\""] = ["\"", "„", "“", "”"]
        case "es":
            put(["a": "á", "e": "é", "i": "í", "o": "ó", "u": "úü", "n": "ñ"])
            m["?"] = ["?", "¿"]; m["!"] = ["!", "¡"]
        case "pt":
            put(["a": "áàâãä", "e": "éê", "i": "í", "o": "óôõ", "u": "úü", "c": "ç"])
        case "it":
            put(["a": "àá", "e": "èé", "i": "ìí", "o": "òó", "u": "ùú"])
        case "nl":
            put(["a": "áä", "e": "éèë", "i": "íï", "o": "óö", "u": "úü"])
        default: // English: broad set, as before
            put(["e": "éèêëē", "a": "àáâäæãå", "o": "ôöòóœøõ", "u": "ûüùúū", "i": "îïíīì", "c": "çćč", "n": "ñń",
                 "s": "ßśš", "y": "ÿ", "z": "žźż", "l": "ł"])
            m["?"] = ["?", "¿"]; m["!"] = ["!", "¡"]
        }
        return m
    }

    /// The language the keyboard types in. "auto" (or empty) follows the dictation language.
    static func resolve(typing: String, dictation: String) -> KeyLanguage {
        if typing.isEmpty || typing == "auto" { return language(dictation) }
        return language(typing)
    }

    /// The layout to use for `lang`: the user's choice, else the language default.
    static func layout(for lang: KeyLanguage, prefs: LanguagePrefs) -> KeyLayoutID {
        if let raw = prefs.layouts[lang.code], let l = KeyLayoutID(rawValue: raw) { return l }
        return lang.defaultLayout
    }
}

/// What the Languages screen saves, and what travels to the keyboard in the settings line.
struct LanguagePrefs: Codable, Equatable {
    var typing: String = "auto"          // "auto" = same as dictation
    var dictation: String = "en-US"
    var layouts: [String: String] = [:]  // language code -> KeyLayoutID raw value

    func resolved() -> KeyLanguage { KeyLanguages.resolve(typing: typing, dictation: dictation) }
    func layout() -> KeyLayoutID { KeyLanguages.layout(for: resolved(), prefs: self) }
}
