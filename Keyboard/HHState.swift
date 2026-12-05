import SwiftUI
import UIKit

/// What the bar above the keys shows.
enum BarMode: Equatable { case normal, tools, tones, languages, voiceStyles, layouts }

/// What covers the keys (nil = keys).
enum KeyOverlay: Equatable { case none, history, settings, fixAll }

enum PromptKind: Equatable { case ask, write, replyWith }

enum VoicePhase: Equatable { case idle, starting, listening, finishing, error(DictationError) }

/// Hello AI-style tools in the keyboard (every result REPLACES the field; tap again = new version).
enum HelloTool: String, CaseIterable, Identifiable {
    case magic, reply, rewrite, fix, tone, translate, expand, shorten, summarize, paraphrase, emojify, continueText, ask, write
    var id: String { rawValue }
    var title: String {
        switch self {
        case .magic: return "Magic"
        case .reply: return "Reply"
        case .rewrite: return "Rewrite"
        case .fix: return "Fix grammar"
        case .tone: return "Tone"
        case .translate: return "Translate"
        case .expand: return "Expand"
        case .shorten: return "Shorten"
        case .summarize: return "Summarize"
        case .paraphrase: return "Paraphrase"
        case .emojify: return "Emojify"
        case .continueText: return "Continue"
        case .ask: return "Ask AI"
        case .write: return "Write for me"
        }
    }
    var icon: String {
        switch self {
        case .magic: return "sparkles"
        case .reply: return "arrowshape.turn.up.left.fill"
        case .rewrite: return "wand.and.stars"
        case .fix: return "checkmark.seal.fill"
        case .tone: return "theatermasks.fill"
        case .translate: return "globe"
        case .expand: return "arrow.up.left.and.arrow.down.right"
        case .shorten: return "arrow.down.right.and.arrow.up.left"
        case .summarize: return "list.bullet"
        case .paraphrase: return "arrow.triangle.2.circlepath"
        case .emojify: return "face.smiling.inverse"
        case .continueText: return "text.append"
        case .ask: return "bubble.left.and.text.bubble.right.fill"
        case .write: return "square.and.pencil"
        }
    }
    var busyLabel: String {
        switch self {
        case .magic: return "Working magic…"
        case .reply: return "Writing a reply…"
        case .fix: return "Fixing grammar…"
        case .tone: return "Changing the tone…"
        case .translate: return "Translating…"
        case .ask: return "Thinking…"
        case .write: return "Writing…"
        default: return "\(title)…"
        }
    }
}

final class HHState: ObservableObject {
    @Published var bar: BarMode = .normal
    @Published var overlay: KeyOverlay = .none
    @Published var predictions: [String] = ["", "", ""]
    @Published var correctionIndex: Int?
    @Published var isDark = false
    @Published var fullAccess = false
    @Published var toast: String?

    // AI
    @Published var busy = false
    @Published var busyLabel = ""
    @Published var undoVisible = false
    @Published var undoLabel = ""
    @Published var canAgain = false
    @Published var promptActive = false
    @Published var prompt = ""
    @Published var promptKind: PromptKind = .ask
    @Published var translateLanguage = "Spanish"
    @Published var hasKey = false

    // Voice
    @Published var phase: VoicePhase = .idle
    @Published var levels: [CGFloat] = Array(repeating: 0.05, count: 28)
    @Published var startedAt: Date?
    @Published var liveText = ""
    @Published var holding = false
    @Published var viaWarm = false
    /// "Whisper" or "Apple": which engine is (or was) doing the voice typing. Cleared with the Undo chip.
    @Published var engineBadge = ""
    /// What the keyboard is doing after you tap ✓ ("Transcribing…", "Polishing…").
    @Published var finishNote = ""
    @Published var style: VoiceStyle = .polished
    @Published var voiceTranslate = ""
    @Published var holdToTalk = true
    @Published var replaceField = true
    @Published var autocorrect = true
    @Published var liveCheck = true
    // typing language + layout (1.2.0)
    @Published var typingCode = "en-US"
    @Published var typingName = "English (US)"
    @Published var layoutID: KeyLayoutID = .qwerty
    @Published var languageAuto = true
    @Published var aiCheck = true
    @Published var history: [VoiceEntry] = []

    var recording: Bool {
        switch phase {
        case .starting, .listening, .finishing: return true
        default: return false
        }
    }
    var voiceError: DictationError? {
        if case .error(let e) = phase { return e }
        return nil
    }

    func pushLevel(_ l: CGFloat) {
        var a = levels
        a.removeFirst()
        a.append(max(0.05, min(1, l)))
        levels = a
    }
    func resetVoice() {
        phase = .idle
        levels = Array(repeating: 0.05, count: 28)
        startedAt = nil
        liveText = ""
        holding = false
        viaWarm = false
        finishNote = ""
    }
}

/// The live writing-check strip (its own object so a check result never re-renders the bar or keys).
final class CheckState: ObservableObject {
    @Published var issues: [LiveIssue] = []
    @Published var ai: LiveIssue?
    @Published var aiBusy = false
    @Published var dark = false
    @Published var visible = true
    // Fix all card
    @Published var fixBusy = false
    @Published var fixOriginal = ""
    @Published var fixResult = ""
    @Published var fixSelected = false

    var all: [LiveIssue] { ai.map { issues + [$0] } ?? issues }
    var count: Int { issues.count + (ai == nil ? 0 : 1) }
}
