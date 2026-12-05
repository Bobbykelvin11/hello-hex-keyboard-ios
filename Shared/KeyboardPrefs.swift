import Foundation

/// Every keyboard toggle (grouped like the Settings screen). Shared by the app's Settings and the
/// in-keyboard settings panel so both always show the same list, titles and defaults.
enum Pref: String, CaseIterable, Identifiable {
    // Group 1
    case emojiKey, suggestEmojis, synonyms, synonymsAfterDelay
    // Group 2
    case swipeTyping, deleteSwipeByWord, completionsBar, inlineCompletions, autoCapitalization, capsLock,
         autocorrection, undoAutocorrection
    // Smart Formatting screen
    case smartFormatting, smartMath, smartUnits, smartPhone, smartDates
    // Group 3
    case characterPreview, showLowercaseKeys
    // Sound & Haptic Feedback screen
    case useSystemFeedback, soundFeedback, hapticFeedback
    // Group 4
    case periodShortcut, personalizedCorrections

    var id: String { rawValue }

    /// UserDefaults key. Settings that existed before v1.8 keep their old keys (nothing resets).
    var key: String {
        switch self {
        case .suggestEmojis: return "emojiPredictions"
        case .autoCapitalization: return "autoCapitalize"
        case .autocorrection: return "autocorrect"
        case .showLowercaseKeys: return "uppercaseLabels"       // stored inverted (see `inverted`)
        case .soundFeedback: return "sound"
        case .hapticFeedback: return "haptics"
        case .periodShortcut: return "doubleSpacePeriod"
        default: return "pref." + rawValue
        }
    }

    /// "Show Lowercase Keys" is the opposite of the older "Uppercase key labels" setting.
    var inverted: Bool { self == .showLowercaseKeys }

    var defaultValue: Bool {
        switch self {
        case .synonymsAfterDelay, .undoAutocorrection, .showLowercaseKeys, .soundFeedback: return false
        default: return true
        }
    }

    var title: String {
        switch self {
        case .emojiKey: return "Emoji Key"
        case .suggestEmojis: return "Suggest Emojis"
        case .synonyms: return "Synonyms"
        case .synonymsAfterDelay: return "Show Synonyms After Delay"
        case .swipeTyping: return "Swipe Typing"
        case .deleteSwipeByWord: return "Delete Swipe by Word"
        case .completionsBar: return "Completions Bar"
        case .inlineCompletions: return "Inline Completions"
        case .autoCapitalization: return "Auto-Capitalization"
        case .capsLock: return "Enable Caps Lock"
        case .autocorrection: return "Autocorrection"
        case .undoAutocorrection: return "Undo Autocorrection"
        case .smartFormatting: return "Smart Formatting"
        case .smartMath: return "Math Results"
        case .smartUnits: return "Unit Conversions"
        case .smartPhone: return "Phone Numbers"
        case .smartDates: return "Dates"
        case .characterPreview: return "Character Preview"
        case .showLowercaseKeys: return "Show Lowercase Keys"
        case .useSystemFeedback: return "Use System Settings"
        case .soundFeedback: return "Sound Feedback"
        case .hapticFeedback: return "Haptic Feedback"
        case .periodShortcut: return "\u{201C}.\u{201D} Shortcut"
        case .personalizedCorrections: return "Personalized Corrections"
        }
    }

    var caption: String? {
        switch self {
        case .synonyms: return "Long-press a word in the suggestion bar to see synonyms."
        case .synonymsAfterDelay: return "After you pause on a finished word, its synonyms appear in the bar."
        case .swipeTyping: return "Glide your finger across the letters to type a word."
        case .deleteSwipeByWord: return "Swipe left from the backspace key to delete word by word."
        case .inlineCompletions: return "The rest of the word you're typing appears in grey in the bar; tap to finish it."
        case .capsLock: return "Double-tap shift to type in all capitals."
        case .undoAutocorrection: return "Tapping the backspace key after autocorrect will undo autocorrection."
        case .smartFormatting: return "Math results, units, phone numbers, and more"
        case .smartMath: return "Type 12*3= to get 36."
        case .smartUnits: return "Type 5 km to get 3.11 mi."
        case .smartPhone: return "Type 5551234567 to get (555) 123-4567."
        case .smartDates: return "Type 11/28/2026 to get November 28, 2026."
        case .showLowercaseKeys: return "Key labels follow shift."
        case .useSystemFeedback: return "Follow iOS Settings > Sounds & Haptics > Keyboard Feedback."
        case .soundFeedback: return "Key clicks need Allow Full Access."
        case .periodShortcut: return "Double-tapping the space bar inserts a period followed by a space."
        case .personalizedCorrections: return "Learns from the corrections you keep or undo and the words you use often. Stays on this iPhone."
        default: return nil
        }
    }

    /// Screens that open from a row (Smart Formatting, Sound & Haptic Feedback).
    static let smartScreen: [Pref] = [.smartFormatting, .smartMath, .smartUnits, .smartPhone, .smartDates]
    static let feedbackScreen: [Pref] = [.useSystemFeedback, .soundFeedback, .hapticFeedback]
    static let feedbackTitle = "Sound & Haptic Feedback"

    /// Main list, in the reference order. `nil` entries are the two sub-screens.
    enum Row: Hashable { case toggle(Pref), smartFormatting, feedback }
    static let groups: [[Row]] = [
        [.toggle(.emojiKey), .toggle(.suggestEmojis), .toggle(.synonyms), .toggle(.synonymsAfterDelay)],
        [.toggle(.swipeTyping), .toggle(.deleteSwipeByWord), .toggle(.completionsBar), .toggle(.inlineCompletions),
         .toggle(.autoCapitalization), .toggle(.capsLock), .toggle(.autocorrection), .toggle(.undoAutocorrection)],
        [.smartFormatting, .toggle(.characterPreview), .toggle(.showLowercaseKeys), .feedback],
        [.toggle(.periodShortcut), .toggle(.personalizedCorrections)],
    ]

    /// Sub-toggles only matter while their parent is on.
    var parent: Pref? {
        switch self {
        case .smartMath, .smartUnits, .smartPhone, .smartDates: return .smartFormatting
        case .soundFeedback, .hapticFeedback: return .useSystemFeedback
        default: return nil
        }
    }
}

/// A snapshot of all toggles (read once when the keyboard appears, never per key).
struct PrefValues: Equatable {
    private var on: [Pref: Bool] = [:]

    init() {}

    subscript(_ p: Pref) -> Bool {
        get { on[p] ?? p.defaultValue }
        set { on[p] = newValue }
    }

    /// Reads every toggle; `raw` returns the stored object for a key (nil if never set).
    static func load(_ raw: (String) -> Any?) -> PrefValues {
        var v = PrefValues()
        for p in Pref.allCases {
            if let b = raw(p.key) as? Bool { v[p] = p.inverted ? !b : b }
        }
        return v
    }

    /// The value to store for a toggle under `p.key`.
    static func stored(_ p: Pref, _ value: Bool) -> Bool { p.inverted ? !value : value }

    /// Is a sub-toggle effectively on (its own switch and its parent's)?
    func smart(_ p: Pref) -> Bool { self[.smartFormatting] && self[p] }

    /// What a key press plays. "Use System Settings": the click is iOS's own input click, which iOS
    /// plays only when Keyboard Clicks are on in Settings; iOS doesn't tell apps the keyboard-haptic
    /// setting, so haptics stay on (the keyboard's default).
    var feedback: (click: Bool, haptic: Bool) {
        if self[.useSystemFeedback] { return (true, true) }
        return (self[.soundFeedback], self[.hapticFeedback])
    }

    /// Sub-rows that are greyed out (disabled) on their screen.
    func isDisabled(_ p: Pref) -> Bool {
        switch p {
        case .soundFeedback, .hapticFeedback: return self[.useSystemFeedback]
        case .smartMath, .smartUnits, .smartPhone, .smartDates: return !self[.smartFormatting]
        default: return false
        }
    }
}
