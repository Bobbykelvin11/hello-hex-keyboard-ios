import UIKit

/// Grammarly-style live check for the strip above the keys.
/// - Local rules (LiveGrammar) + spelling (UITextChecker) run on a background queue, debounced,
///   and a result is only shown if the text before the cursor hasn't changed underneath it.
/// - After a sentence ends (or a 1.2 s pause) an optional AI check of that sentence only:
///   Groq first when a key is set, else the free AI. It is shown as a chip and never applied by itself.
final class LiveChecker {
    weak var model: HHModel?
    let state = CheckState()
    var enabled = true
    var aiEnabled = true
    /// The typing language. English keeps every English rule; others get spelling only.
    var language = KeyLanguages.fallback

    private let queue = DispatchQueue(label: "hellohex.grammar", qos: .utility)
    private var engineStore: GrammarEngine?          // created on `queue` (keeps keyboard start-up instant)
    private func engine(for lang: KeyLanguage) -> GrammarEngine {
        if let e = engineStore, e.keyLanguage.code == lang.code { return e }
        let e = GrammarEngine(typing: lang)
        engineStore = e
        return e
    }
    private lazy var coalescer = Coalescer(work: queue, deliver: .main, delay: 0.18)
    private var pauseWork: DispatchWorkItem?
    private let aiGen = Generation()
    private var lastAISentence = ""
    private var lastAIAt: CFTimeInterval = 0

    init(model: HHModel) { self.model = model }

    // MARK: Live check

    func textChanged(_ text: String, atStart: Bool, network: Bool) {
        guard enabled else { return }
        if let a = state.ai, !LiveChecker.stillValid(a, in: text) { state.ai = nil }
        let lang = language
        coalescer.submit(compute: { [weak self] () -> [LiveIssue]? in
            guard let self = self else { return nil }
            return LiveChecker.issues(in: text, atStart: atStart, engine: self.engine(for: lang))
        }, apply: { [weak self] found in
            guard let self = self, let found = found, let m = self.model else { return }
            // only if the text hasn't changed underneath (typing on at the end keeps the ranges valid)
            let now = m.currentContext
            guard now.hasPrefix(text) else { return }
            let keep = found.filter { LiveChecker.stillValid($0, in: now) }
            if self.state.issues != keep { self.state.issues = keep }
        })
        scheduleAI(text, network: network)
    }

    /// Spelling first (red), then grammar / clarity (blue); newest first inside each group.
    static func issues(in text: String, atStart: Bool, engine: GrammarEngine) -> [LiveIssue] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var out = engine.englishMode ? LiveGrammar.check(text, typingTail: true, atStart: atStart) : []
        let spell = engine.check(text, ignoreTrailingWord: true).filter { $0.kind == .spelling && !$0.replacement.isEmpty }
        for s in spell where !out.contains(where: { NSIntersectionRange($0.range, s.range).length > 0 }) {
            out.append(LiveIssue(kind: .spelling, range: s.range, original: s.original, replacement: s.replacement, message: s.message))
        }
        out.sort { a, b in
            if a.isSpelling != b.isSpelling { return a.isSpelling }
            return a.range.location > b.range.location
        }
        return Array(out.prefix(12))
    }

    static func stillValid(_ i: LiveIssue, in text: String) -> Bool {
        let ns = text as NSString
        return i.range.location != NSNotFound && NSMaxRange(i.range) <= ns.length && ns.substring(with: i.range) == i.original
    }

    func clear() {
        coalescer.cancel()
        aiGen.cancel()
        pauseWork?.cancel()
        state.issues = []
        state.ai = nil
        state.aiBusy = false
    }

    /// Tap a chip: replace just that word or phrase in place.
    func apply(_ issue: LiveIssue) {
        guard let m = model else { return }
        m.gridFeedback()
        if m.replaceInPlace(range: issue.range, original: issue.original, replacement: issue.replacement) {
            state.issues.removeAll { $0.id == issue.id }
            if issue.fromAI { state.ai = nil; lastAISentence = issue.replacement }
        } else {
            state.issues.removeAll { $0.id == issue.id }
            if issue.fromAI { state.ai = nil }
            m.showToast("The text changed — checking again")
            m.scheduleCheck(delay: 0)
        }
    }

    // MARK: Learning next words

    func learn(before text: String) {
        queue.async {
            let words = text.split(whereSeparator: { $0.isWhitespace }).suffix(2).map(String.init)
            guard words.count == 2, let a = words.first, let b = words.last,
                  a.last.map({ $0.isLetter }) == true, b.last.map({ $0.isLetter }) == true else { return }
            UserBigrams.shared.record(a, b)
        }
    }

    // MARK: AI check of the finished sentence

    private func scheduleAI(_ text: String, network: Bool) {
        pauseWork?.cancel()
        guard aiEnabled, network, language.isEnglish, let last = text.last else { return }
        let body = String(text.reversed().drop(while: { $0.isWhitespace }).reversed())
        guard let end = body.last else { return }
        if ".!?\n".contains(last) || (last == " " && ".!?".contains(end)) {
            runAI(text)
        } else if last == " " {
            let w = DispatchWorkItem { [weak self] in
                guard let self = self, let m = self.model, m.currentContext == text else { return }
                self.runAI(text)
            }
            pauseWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
        }
    }

    private func runAI(_ text: String) {
        let body = String(text.reversed().drop(while: { $0.isWhitespace }).reversed())
        let sentence = LiveGrammar.lastSentence(body)
        guard sentence.split(separator: " ").count >= 3, sentence.count <= 320, sentence != lastAISentence else { return }
        let hasKey = !SharedStore.shared.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let now = CACurrentMediaTime()
        guard now - lastAIAt >= (hasKey ? 2.0 : 20.0) else { return }   // the free AI allows ~1 call / 20 s
        let bns = body as NSString
        let len = (sentence as NSString).length
        let range = NSRange(location: bns.length - len, length: len)
        guard range.location >= 0, bns.substring(with: range) == sentence else { return }
        lastAISentence = sentence
        lastAIAt = now
        let token = aiGen.next()
        state.aiBusy = true
        Task { [weak self] in
            let fixed = await LiveChecker.aiFix(sentence, hasKey: hasKey)
            await MainActor.run {
                guard let self = self, self.aiGen.isCurrent(token) else { return }
                self.state.aiBusy = false
                guard let f = fixed, let m = self.model else { return }
                let issue = LiveIssue(kind: .clarity, range: range, original: sentence, replacement: f, message: "AI suggestion", fromAI: true)
                guard LiveChecker.stillValid(issue, in: m.currentContext) else { return }
                self.state.ai = issue
            }
        }
    }

    static let aiSystem = """
    You are a proofreader. Correct the spelling, grammar and punctuation of the user's sentence in clear standard English. \
    Rewrite Nigerian English or Pidgin phrasing as standard English. Keep the meaning, tone and almost all of the words. \
    Reply with the corrected sentence only: no quotes, no notes. If it is already correct, reply with it unchanged.
    """

    static func aiFix(_ sentence: String, hasKey: Bool) async -> String? {
        var raw: String?
        if hasKey { raw = try? await AIService.runCustom(system: aiSystem, user: sentence, temperature: 0.1) }
        if raw == nil { raw = try? await AIService.runPollinations(system: aiSystem, user: sentence, temperature: 0.1) }
        guard let r = raw else { return nil }
        return cleanAI(r, original: sentence)
    }

    /// Keep a proofreading answer only if it's one clean sentence close to the original.
    static func cleanAI(_ raw: String, original: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nl = t.firstIndex(of: "\n") { t = String(t[..<nl]) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'` ").union(.whitespaces))
        for p in ["Corrected sentence:", "Corrected:", "Correction:", "Here is the corrected sentence:"] where t.lowercased().hasPrefix(p.lowercased()) {
            t = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        guard !t.isEmpty else { return nil }
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        if t == original { return nil }
        let ratio = Double(t.count) / Double(max(1, original.count))
        guard ratio > 0.6, ratio < 1.6 else { return nil }
        // the original ended with a closer? keep one; never add chat-style notes
        if norm(t).isEmpty { return nil }
        return t
    }

    // MARK: Fix all

    func openFixAll() {
        guard let m = model else { return }
        m.gridFeedback()
        let (text, sel) = m.gatherField()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { m.showToast("Type something first"); return }
        state.fixOriginal = text
        state.fixSelected = sel
        state.fixResult = ""
        state.fixBusy = true
        m.ui.overlay = .fixAll
        let ai = state.ai
        let lang = language
        queue.async { [weak self] in
            guard let self = self else { return }
            let eng = self.engine(for: lang)
            var t = text
            if let a = ai, let r = t.range(of: a.original, options: .backwards) { t.replaceSubrange(r, with: a.replacement) }
            let spell = eng.check(t, ignoreTrailingWord: false).filter { $0.kind == .spelling && !$0.replacement.isEmpty }
            t = eng.applyAll(spell, to: t)
            if lang.isEnglish { t = LiveGrammar.fixAll(t) }
            DispatchQueue.main.async {
                self.state.fixResult = t
                self.state.fixBusy = false
            }
        }
    }

    func confirmFixAll() {
        guard let m = model, !state.fixBusy else { return }
        m.gridFeedback()
        m.ui.overlay = .none
        if state.fixResult.isEmpty || state.fixResult == state.fixOriginal { m.showToast("Already looks good"); return }
        m.replaceField(with: state.fixResult, original: state.fixOriginal, selectionOnly: state.fixSelected, label: "Fix all")
        state.issues = []
        state.ai = nil
        m.scheduleCheck(delay: 0.1)
    }
}
