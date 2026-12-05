import UIKit
import SwiftUI
import AudioToolbox

/// The text field as FieldWriter sees it.
final class ProxyField: FieldTextProxy {
    let p: UITextDocumentProxy
    init(_ p: UITextDocumentProxy) { self.p = p }
    var beforeText: String? { p.documentContextBeforeInput }
    var afterText: String? { p.documentContextAfterInput }
    func moveCaret(by utf16Offset: Int) { p.adjustTextPosition(byCharacterOffset: utf16Offset) }
    func deleteOne() { p.deleteBackward() }
    func insert(_ text: String) { p.insertText(text) }
}

/// HelloHex keyboard brain: fast typing + autocorrect on space, Hex-style voice in the keyboard,
/// Hello AI-style tools that replace the field (with Undo and "again" for a new version).
final class HHModel: KeyGridDelegate, EmojiPanelDelegate {
    weak var controller: KeyboardViewController?
    weak var grid: KeyGridView?
    let ui = HHState()
    let store = SharedStore.shared
    /// Live Grammarly-style checker (strip above the keys). Created on first use.
    lazy var checker: LiveChecker = LiveChecker(model: self)

    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var shift: ShiftState = .on
    private var page: KBPage = .letters
    private var lastShiftTap: CFTimeInterval = 0
    private var lastSpaceTap: CFTimeInterval = 0
    private var warmed = false

    private var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }

    // MARK: Lifecycle (nothing heavy here: the keyboard must open instantly)

    func willAppear() {
        ui.style = store.voiceStyle
        ui.voiceTranslate = store.voiceTranslate
        ui.holdToTalk = store.holdToTalk
        ui.replaceField = store.voiceReplacesField
        ui.autocorrect = store.autocorrect
        ui.translateLanguage = store.translateLanguage
        ui.hasKey = !store.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        sAutocorrect = store.autocorrect
        sAutoCap = store.autoCapitalize
        sDoubleSpace = store.doubleSpacePeriod
        sHaptics = store.haptics
        sSound = store.sound
        applyLanguage(announce: false)
        ui.liveCheck = store.liveChecks
        ui.aiCheck = store.aiLiveCheck
        checker.enabled = store.liveChecks
        checker.aiEnabled = store.aiLiveCheck
        haptic.prepare()
        if let c = controller { store.recordKeyboardStatus(fullAccess: c.hasFullAccess) }
        syncContext()
        refreshEnvironment()
    }

    /// Word lists and engines load on background queues after the keyboard is on screen.
    func warmUp() {
        guard !warmed else { return }
        warmed = true
        let b = bgEngine, f = fixEngine
        bgQueue.async {
            Lexicon.shared.ensureLoaded()
            _ = Bigrams.shared.next("thank")
            _ = b.predictions(context: "thank ")
        }
        fixQueue.async { _ = f.autocorrection(for: "teh", sentenceStart: false) }
        swipeQueue.async { _ = Lexicon.shared.swipeDecoder() }
        DispatchQueue.global(qos: .utility).async { _ = EmojiData.categories.count }
    }

    func refreshEnvironment() {
        guard let c = controller else { return }
        let dark = c.textDocumentProxy.keyboardAppearance == .dark || c.traitCollection.userInterfaceStyle == .dark
        if ui.isDark != dark { ui.isDark = dark }
        if checker.state.dark != dark { checker.state.dark = dark }
        if ui.fullAccess != c.hasFullAccess { ui.fullAccess = c.hasFullAccess }
        grid?.apply(theme: KeyTheme(dark: dark))
        var title = "return"
        switch c.textDocumentProxy.returnKeyType ?? .default {
        case .go: title = "go"
        case .google, .search, .yahoo: title = "search"
        case .join: title = "join"
        case .next: title = "next"
        case .route: title = "route"
        case .send: title = "send"
        case .done: title = "done"
        case .continue: title = "continue"
        default: title = "return"
        }
        if ui.promptActive { title = "go" }
        fieldAutocorrectOK = autocorrectAllowed(c.textDocumentProxy)
        if let a = c.textDocumentProxy.autocapitalizationType { fieldAutocapOff = a == UITextAutocapitalizationType.none } else { fieldAutocapOff = false }
        grid?.configure(showGlobe: c.needsInputModeSwitchKey, returnTitle: title, returnAccent: title != "return")
        updateAutoShift()
    }

    func gridFeedback() {
        if sHaptics {
            haptic.impactOccurred(intensity: 0.6)
            haptic.prepare()
        }
        if sSound { AudioServicesPlaySystemSound(1104) }   // the system key click (needs Full Access)
    }

    private var toastWork: DispatchWorkItem?
    func showToast(_ t: String, seconds: Double = 2.5) {
        ui.toast = t
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.ui.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    // MARK: Cached context (no proxy reads on the key path)

    private var ctx = ""
    private var lastOwnEdit: CFTimeInterval = 0
    private var hostChangePending = false
    private var fieldAutocorrectOK = true
    private var fieldAutocapOff = false
    private var sAutocorrect = true, sAutoCap = true, sDoubleSpace = true, sHaptics = true, sSound = false
    private let bgQueue = DispatchQueue(label: "hellohex.checks", qos: .userInitiated)
    private var bgEngine = GrammarEngine()
    private lazy var checks = Coalescer(work: bgQueue, deliver: .main, delay: 0.05)
    private let fixQueue = DispatchQueue(label: "hellohex.fix", qos: .userInteractive)
    private var fixEngine = GrammarEngine()
    private let fixGen = Generation()
    private let swipeQueue = DispatchQueue(label: "hellohex.swipe", qos: .userInteractive)
    private let swipeGen = Generation()
    private var swipeCap: ShiftState = .off
    private var cachedCorrection: (word: String, fix: String?)?
    private var lastAutocorrect: (original: String, corrected: String)?
    private var rejected = Set<String>()

    func syncContext() {
        ctx = String((proxy?.documentContextBeforeInput ?? "").suffix(800))
    }

    func hostTextChanged() {
        guard CACurrentMediaTime() - lastOwnEdit > 0.3, !hostChangePending else { return }
        hostChangePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.hostChangePending = false
            guard CACurrentMediaTime() - self.lastOwnEdit > 0.3 else { return }
            self.syncContext()
            self.refreshEnvironment()
            self.scheduleCheck()
        }
    }

    private func ins(_ s: String) {
        proxy?.insertText(s)
        ctx += s
        if ctx.utf16.count > 1600 { ctx = String(ctx.suffix(800)) }
        lastOwnEdit = CACurrentMediaTime()
    }

    private func del(_ n: Int = 1) {
        guard n > 0 else { return }
        for _ in 0..<n { proxy?.deleteBackward() }
        for _ in 0..<n where !ctx.isEmpty { ctx.removeLast() }
        lastOwnEdit = CACurrentMediaTime()
    }

    // MARK: Grid delegate (hot path)

    func gridInsert(_ s: String) {
        if ui.promptActive {
            ui.prompt += s
            if shift == .on { setShift(.off) }
            return
        }
        guard proxy != nil else { return }
        dismissUndoIfTyping()
        let isBoundary = s == " " || s == "\n" || (s.count == 1 && ".,!?;:".contains(s))
        var lateWord: String?
        if isBoundary && sAutocorrect && fieldAutocorrectOK {
            lateWord = applyCachedAutocorrect()
        } else if !isBoundary {
            lastAutocorrect = nil
        }
        let prevIsDigit = ctx.last?.isNumber ?? false
        ins(s)
        if shift == .on { setShift(.off) }
        if page != .letters {
            if s == " " || s == "'" || s == "!" || s == "?" || s == "\"" || ((s == "." || s == ",") && !prevIsDigit) { setPage(.letters) }
        }
        if isBoundary { updateAutoShift() } else { precomputeCorrection() }
        if let w = lateWord { autocorrectLate(word: w, boundary: s) }
        scheduleCheck()
    }

    func gridReplaceLast(with s: String) {
        if ui.promptActive {
            if !ui.prompt.isEmpty { ui.prompt.removeLast() }
            ui.prompt += s
            return
        }
        del(1)
        ins(s)
        precomputeCorrection()
        scheduleCheck()
    }

    func gridSpace() {
        let now = CACurrentMediaTime()
        if !ui.promptActive, sDoubleSpace, now - lastSpaceTap < 0.45,
           ctx.hasSuffix(" "), let prev = ctx.dropLast().last, prev.isLetter || prev.isNumber {
            del(1)
            ins(". ")
            lastSpaceTap = 0
            lastAutocorrect = nil
            updateAutoShift()
            scheduleCheck()
            return
        }
        lastSpaceTap = now
        gridInsert(" ")
        if !ui.promptActive { checker.learn(before: ctx) }
    }

    func gridDelete() {
        if ui.promptActive {
            if !ui.prompt.isEmpty { ui.prompt.removeLast() }
            return
        }
        guard proxy != nil else { return }
        // backspace right after an autocorrect puts your word back (and leaves it alone this session)
        if let ac = lastAutocorrect, let last = ctx.last,
           last == " " || last == "\n" || ".,!?;:".contains(last), ctx.dropLast().hasSuffix(ac.corrected) {
            del(ac.corrected.count + 1)
            ins(ac.original)
            rejected.insert(ac.original.lowercased())
            lastAutocorrect = nil
            scheduleCheck()
            return
        }
        lastAutocorrect = nil
        del(1)
        updateAutoShift()
        precomputeCorrection()
        scheduleCheck()
    }

    func gridDeleteWord() {
        if ui.promptActive {
            var s = ui.prompt
            while let l = s.last, l.isWhitespace { s.removeLast() }
            while let l = s.last, !l.isWhitespace { s.removeLast() }
            ui.prompt = s
            return
        }
        guard proxy != nil else { return }
        lastAutocorrect = nil
        if ctx.isEmpty { proxy?.deleteBackward(); lastOwnEdit = CACurrentMediaTime(); return }
        var count = 0
        var chars = Array(ctx.suffix(60))
        while let l = chars.last, l.isWhitespace { chars.removeLast(); count += 1 }
        if let l = chars.last, !(l.isLetter || l.isNumber) {
            count += 1
        } else {
            while let l = chars.last, l.isLetter || l.isNumber || l == "'" || l == "’" { chars.removeLast(); count += 1 }
        }
        del(max(1, count))
        updateAutoShift()
        scheduleCheck()
    }

    func gridReturn() {
        if ui.promptActive { submitPrompt(); return }
        gridInsert("\n")
    }

    func gridShift() {
        let now = CACurrentMediaTime()
        if now - lastShiftTap < 0.32 { setShift(.locked) } else { setShift(shift == .off ? .on : .off) }
        lastShiftTap = now
    }

    func gridPageToggle() { setPage(page == .letters ? .numbers : .letters) }
    func gridSymbolsToggle() { setPage(page == .symbols ? .numbers : .symbols) }
    func gridGlobe() { controller?.advanceToNextInputMode() }

    // MARK: Typing language + layout (1.2.0)

    private(set) var typingLanguage = KeyLanguages.fallback

    /// Reads the saved language / layout and applies it. Rebuilds the keys only when something changed.
    func applyLanguage(announce: Bool) {
        let prefs = store.languagePrefs
        let lang = prefs.resolved()
        let layout = prefs.layout()
        let changedLang = lang.code != typingLanguage.code
        if changedLang {
            typingLanguage = lang
            bgEngine = GrammarEngine(typing: lang)
            fixEngine = GrammarEngine(typing: lang)
            checker.language = lang
            rejected = []
            cachedCorrection = nil
            lastAutocorrect = nil
            checker.clear()
        }
        grid?.setLayout(layout, accents: KeyLanguages.accents(for: lang))
        grid?.swipeTyping = lang.isEnglish          // the swipe dictionary is English only
        if ui.typingCode != lang.code { ui.typingCode = lang.code }
        if ui.typingName != lang.name { ui.typingName = lang.name }
        if ui.layoutID != layout { ui.layoutID = layout }
        let auto = prefs.typing.isEmpty || prefs.typing == "auto"
        if ui.languageAuto != auto { ui.languageAuto = auto }
        if announce { showToast("\(lang.native) · \(layout.title)") }
        if changedLang { scheduleCheck(delay: 0) }
    }

    func gridGlobeLong() {
        if ui.promptActive || ui.recording { return }
        ui.overlay = .none
        ui.bar = .layouts
    }

    func openLayouts() { gridFeedback(); ui.bar = .layouts }

    func selectLanguage(_ code: String?) {
        gridFeedback()
        var p = store.languagePrefs
        p.typing = code ?? "auto"
        store.languagePrefs = p
        applyLanguage(announce: true)
    }

    func selectLayout(_ id: KeyLayoutID) {
        gridFeedback()
        var p = store.languagePrefs
        p.layouts[p.resolved().code] = id.rawValue
        store.languagePrefs = p
        applyLanguage(announce: true)
    }

    func gridMoveCursor(_ offset: Int) {
        guard !ui.promptActive else { return }
        proxy?.adjustTextPosition(byCharacterOffset: offset)
        lastOwnEdit = 0
        lastAutocorrect = nil
        DispatchQueue.main.async { [weak self] in self?.syncContext(); self?.scheduleCheck() }
    }

    func gridEmoji() {
        gridFeedback()
        controller?.showEmoji(true)
    }

    func gridSwipeBegan() {
        if ui.promptActive {
            if let l = ui.prompt.last { swipeCap = l.isUppercase ? .on : .off; ui.prompt.removeLast() }
            return
        }
        guard proxy != nil else { return }
        swipeCap = shift == .locked ? .locked : ((ctx.last?.isUppercase ?? false) ? .on : .off)
        del(1)
        fixGen.next()
        cachedCorrection = nil
    }

    func gridSwipeEnded(_ path: [CGPoint], keys: [Character: CGPoint], keyWidth: CGFloat) {
        let pts = path.map { SwipePoint(Double($0.x), Double($0.y)) }
        var centres: [Character: SwipePoint] = [:]
        for (k, v) in keys { centres[k] = SwipePoint(Double(v.x), Double(v.y)) }
        let kw = Double(keyWidth)
        let cap = swipeCap
        let g = swipeGen
        let token = g.next()
        swipeQueue.async { [weak self] in
            let words = Lexicon.shared.swipeDecoder()?.decode(pts, keys: centres, keyWidth: kw, limit: 4) ?? []
            DispatchQueue.main.async {
                guard let self = self, g.isCurrent(token), let best = words.first else { return }
                let styled = words.map { (w: String) -> String in
                    if cap == .locked { return w.uppercased() }
                    if cap == .on || w == "i" || w.hasPrefix("i'") { return w.prefix(1).uppercased() + w.dropFirst() }
                    return w
                }
                self.typeSwiped(styled.first ?? best, alternatives: Array(styled.dropFirst()))
            }
        }
    }

    private static let noSpaceAfter: Set<Character> = [" ", "\n", "(", "\"", "“", "-", "/", "@", "#"]

    private func typeSwiped(_ word: String, alternatives: [String]) {
        if ui.promptActive {
            let lead = (ui.prompt.isEmpty || ui.prompt.hasSuffix(" ")) ? "" : " "
            ui.prompt += lead + word
            if shift == .on { setShift(.off) }
            return
        }
        guard proxy != nil else { return }
        var lead = ""
        if let l = ctx.last, !HHModel.noSpaceAfter.contains(l) { lead = " " }
        ins(lead + word)
        lastAutocorrect = nil
        if shift == .on { setShift(.off) }
        cachedCorrection = (word, nil)
        var alts = Array(alternatives.prefix(3))
        while alts.count < 3 { alts.append("") }
        ui.predictions = alts
        ui.correctionIndex = nil
    }

    private func setShift(_ s: ShiftState) {
        shift = s
        grid?.configure(shift: s)
    }

    private func setPage(_ p: KBPage) {
        page = p
        grid?.configure(page: p)
    }

    func updateAutoShift() {
        guard shift != .locked else { return }
        if ui.promptActive {
            setShift(ui.prompt.isEmpty ? .on : .off)
            return
        }
        guard sAutoCap, !fieldAutocapOff else { setShift(.off); return }
        let before = ctx
        if before.isEmpty || before.hasSuffix("\n") { setShift(.on); return }
        if before.hasSuffix(" "), let last = before.last(where: { !($0.isWhitespace && !$0.isNewline) }), ".!?".contains(last) {
            setShift(.on)
        } else {
            setShift(.off)
        }
    }

    // MARK: Emoji panel

    func emojiInsert(_ e: String) {
        store.useEmoji(e)
        if ui.promptActive { ui.prompt += e; return }
        ins(e)
        scheduleCheck()
    }
    func emojiDelete() { gridDelete() }
    func emojiClose() { controller?.showEmoji(false) }
    func emojiFeedback() { gridFeedback() }

    // MARK: Autocorrect (worked out in the background, applied on space)

    private func autocorrectAllowed(_ p: UITextDocumentProxy) -> Bool {
        if let t = p.autocorrectionType, t == .no { return false }
        if p.isSecureTextEntry == true { return false }
        switch p.keyboardType ?? .default {
        case .URL, .emailAddress, .webSearch, .twitter, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad, .namePhonePad: return false
        default: break
        }
        if let ct: UITextContentType = (p.textContentType ?? nil), [UITextContentType.URL, .emailAddress, .username, .password, .oneTimeCode].contains(ct) { return false }
        return true
    }

    static func pendingCorrection(engine: GrammarEngine, before: String, rejected: Set<String>, capStart: Bool) -> (word: String, fix: String)? {
        let word = GrammarEngine.trailingWord(before)
        guard !word.isEmpty, !rejected.contains(word.lowercased()) else { return nil }
        if SharedStore.shared.isPersonal(word) { return nil }
        let token = GrammarEngine.trailingToken(before)
        if token != word, token.contains(where: { "@/#.:_\\".contains($0) || $0.isNumber }) { return nil }
        let start = GrammarEngine.isSentenceStart(String(before.dropLast(word.count)))
        guard let fix = engine.autocorrection(for: word, sentenceStart: start), fix != word else {
            if engine.englishMode, capStart, start, let f = word.first, f.isLowercase, word.allSatisfy({ $0.isLetter || $0 == "'" }),
               Lexicon.shared.rank(word.lowercased()) != nil {
                return (word, word.prefix(1).uppercased() + word.dropFirst())
            }
            return nil
        }
        return (word, fix)
    }

    private func applyCachedAutocorrect() -> String? {
        let word = GrammarEngine.trailingWord(ctx)
        guard !word.isEmpty else { lastAutocorrect = nil; return nil }
        if let cached = cachedCorrection, cached.word == word {
            cachedCorrection = nil
            if let fix = cached.fix, !rejected.contains(word.lowercased()) {
                del(word.count)
                ins(fix)
                lastAutocorrect = (word, fix)
                ui.correctionIndex = nil
            } else {
                lastAutocorrect = nil
            }
            return nil
        }
        lastAutocorrect = nil
        return word
    }

    private func precomputeCorrection() {
        guard sAutocorrect, fieldAutocorrectOK, !ui.promptActive else { return }
        let before = ctx
        let word = GrammarEngine.trailingWord(before)
        guard !word.isEmpty else { return }
        let rej = rejected
        let engine = fixEngine
        let cap = sAutoCap && !fieldAutocapOff
        let g = fixGen
        let token = g.next()
        fixQueue.async { [weak self] in
            guard g.isCurrent(token) else { return }
            let c = HHModel.pendingCorrection(engine: engine, before: before, rejected: rej, capStart: cap)
            let fix: String? = (c?.word == word) ? c?.fix : nil
            DispatchQueue.main.async {
                guard let self = self, GrammarEngine.trailingWord(self.ctx) == word else { return }
                self.cachedCorrection = (word, fix)
            }
        }
    }

    private func autocorrectLate(word: String, boundary: String) {
        let started = CACurrentMediaTime()
        let expected = ctx
        let before = String(ctx.dropLast(boundary.count))
        let rej = rejected
        let engine = fixEngine
        let cap = sAutoCap && !fieldAutocapOff
        fixQueue.async { [weak self] in
            guard let c = HHModel.pendingCorrection(engine: engine, before: before, rejected: rej, capStart: cap), c.word == word else { return }
            DispatchQueue.main.async {
                guard let self = self, CACurrentMediaTime() - started <= 0.6, self.ctx.hasPrefix(expected) else { return }
                let tail = String(self.ctx.dropFirst(expected.count))
                guard tail.count <= 16, !tail.contains("\n") else { return }
                self.del(tail.count + boundary.count + c.word.count)
                self.ins(c.fix + boundary + tail)
                self.lastAutocorrect = tail.isEmpty ? (c.word, c.fix) : nil
            }
        }
    }

    // MARK: Suggestion bar

    private struct CheckResult { let preds: [String]; let corr: Int? }

    func scheduleCheck(delay: Double = 0.05) {
        guard proxy != nil else { return }
        if !ui.promptActive { checker.textChanged(ctx, atStart: !ctx.isEmpty && ctx.utf16.count < 600, network: ui.fullAccess) }
        guard ui.bar == .normal else { return }
        let full = ctx
        let correct = sAutocorrect && fieldAutocorrectOK
        let rej = rejected
        let engine = bgEngine
        let cap = sAutoCap && !fieldAutocapOff
        checks.submit(after: delay, compute: { () -> CheckResult in
            let before = String(full.suffix(400))
            var preds = engine.predictions(context: before)
            var corr: Int?
            if correct, let c = HHModel.pendingCorrection(engine: engine, before: before, rejected: rej, capStart: cap) {
                let others = preds.filter { $0 != c.fix && !$0.hasPrefix("“") }
                preds = ["“\(c.word)”", c.fix] + Array(others.prefix(1))
                corr = 1
            } else {
                preds = preds.filter { !$0.isEmpty && !$0.hasPrefix("“") }
                let lastWord = before.hasSuffix(" ") ? GrammarEngine.trailingWord(String(before.dropLast())) : GrammarEngine.trailingWord(before)
                if let e = SpellCore.emojiFor[lastWord.lowercased()] {
                    preds = Array(preds.filter { $0 != e }.prefix(2))
                    while preds.count < 2 { preds.append("") }
                    preds.append(e)
                }
            }
            while preds.count < 3 { preds.append("") }
            return CheckResult(preds: Array(preds.prefix(3)), corr: corr)
        }, apply: { [weak self] r in
            guard let self = self else { return }
            if self.ui.predictions != r.preds { self.ui.predictions = r.preds }
            if self.ui.correctionIndex != r.corr { self.ui.correctionIndex = r.corr }
        })
    }

    func choosePrediction(_ raw: String) {
        guard !raw.isEmpty, proxy != nil else { return }
        gridFeedback()
        let word = GrammarEngine.trailingWord(ctx)
        if raw.hasPrefix("“") {
            // keep what I typed
            rejected.insert(word.lowercased())
            cachedCorrection = (word, nil)
            ins(" ")
            updateAutoShift()
            scheduleCheck()
            return
        }
        if raw.unicodeScalars.first?.properties.isEmojiPresentation == true {
            ins((ctx.last.map { $0 == " " } ?? true) ? raw + " " : " " + raw + " ")
            scheduleCheck()
            return
        }
        if !ctx.hasSuffix(" ") && !word.isEmpty { del(word.count) }
        ins(raw + " ")
        cachedCorrection = nil
        lastAutocorrect = nil
        updateAutoShift()
        scheduleCheck()
    }

    // MARK: Whole-field read / replace + Undo

    func gatherField() -> (text: String, selected: Bool) {
        guard let p = proxy else { return ("", false) }
        if let sel = p.selectedText, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (sel, true) }
        return (FieldWriter.readAll(ProxyField(p), restoreCaret: true), false)
    }

    private var undoOriginal: String?
    private var undoSelectionOnly = false
    private var undoHide: DispatchWorkItem?

    /// Replace the selection, or the whole field, with `text`; Undo puts the old text back.
    func replaceField(with text: String, original: String, selectionOnly: Bool, label: String) {
        guard let p = proxy else { return }
        if selectionOnly, let sel = p.selectedText, !sel.isEmpty {
            p.insertText(text)
        } else {
            FieldWriter.replaceAll(ProxyField(p), with: text)
        }
        lastOwnEdit = CACurrentMediaTime()
        undoOriginal = original
        undoSelectionOnly = selectionOnly
        syncContext()
        updateAutoShift()
        presentUndo(label)
    }

    func presentUndo(_ label: String) {
        ui.undoLabel = label
        ui.undoVisible = undoOriginal != nil
        undoHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.clearUndo() }
        undoHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w)
    }

    func undoLastChange() {
        gridFeedback()
        guard let orig = undoOriginal, let p = proxy else { clearUndo(); return }
        aiGen.next()
        ui.busy = false
        if undoSelectionOnly, let sel = p.selectedText, !sel.isEmpty { p.insertText(orig) } else { FieldWriter.replaceAll(ProxyField(p), with: orig) }
        lastOwnEdit = CACurrentMediaTime()
        clearUndo()
        lastAI = nil
        syncContext()
        updateAutoShift()
        scheduleCheck()
        showToast("Undone")
    }

    func clearUndo() {
        undoOriginal = nil
        if !ui.engineBadge.isEmpty, !ui.recording { ui.engineBadge = "" }
        if ui.undoVisible { ui.undoVisible = false }
        if ui.canAgain { ui.canAgain = false }
    }

    private func dismissUndoIfTyping() {
        if undoOriginal != nil, !ui.busy { clearUndo(); lastAI = nil }
    }

    // MARK: Hello AI tools

    private let aiGen = Generation()
    /// Last AI run: same tool tapped again on its own output -> a new version from the ORIGINAL text.
    private var lastAI: (tool: HelloTool, extra: String, original: String, output: String, selected: Bool)?
    private var magicRound = 0

    func toggleTools() {
        gridFeedback()
        if ui.recording { finishVoice() }
        if ui.overlay != .none { ui.overlay = .none }
        if ui.promptActive { cancelPrompt() }
        ui.bar = ui.bar == .normal ? .tools : .normal
        if ui.bar == .normal { scheduleCheck(delay: 0) }
    }

    func backToTools() { gridFeedback(); ui.bar = .tools }
    func closeBar() { gridFeedback(); ui.bar = .normal; scheduleCheck(delay: 0) }

    func useTool(_ t: HelloTool) {
        gridFeedback()
        switch t {
        case .tone: ui.bar = .tones
        case .translate: ui.bar = .languages
        case .ask:
            let field = gatherField().text.trimmingCharacters(in: .whitespacesAndNewlines)
            if field.isEmpty { openPrompt(.ask) } else { run(t, extra: "") }
        case .write: openPrompt(.write)
        default: run(t, extra: "")
        }
    }

    func chooseTone(_ tone: WritingTone) { run(.tone, extra: tone.rawValue) }

    func chooseLanguage(_ lang: String) {
        ui.translateLanguage = lang
        store.translateLanguage = lang
        run(.translate, extra: lang)
    }

    /// Tap the result chip again: a different version of the same tool.
    func again() {
        guard let l = lastAI else { return }
        run(l.tool, extra: l.extra)
    }

    func openPrompt(_ k: PromptKind) {
        ui.promptKind = k
        ui.prompt = ""
        ui.promptActive = true
        ui.bar = .normal
        controller?.layoutForState()
        refreshEnvironment()
    }

    func cancelPrompt() {
        ui.promptActive = false
        ui.prompt = ""
        controller?.layoutForState()
        refreshEnvironment()
    }

    func submitPrompt() {
        let q = ui.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = ui.promptKind
        cancelPrompt()
        guard !q.isEmpty else { return }
        switch kind {
        case .ask: run(.ask, extra: q)
        case .write: run(.write, extra: q)
        case .replyWith: run(.reply, extra: q)
        }
    }

    func run(_ tool: HelloTool, extra: String) {
        if ui.recording { cancelVoice() }
        let g = gatherField()
        let visible = g.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let norm: (String) -> String = { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
        var source = visible
        var original = g.text
        var selected = g.selected
        var round = 0
        if let l = lastAI, l.tool == tool, !visible.isEmpty, norm(visible) == norm(l.output) {
            source = l.original.trimmingCharacters(in: .whitespacesAndNewlines)   // again: work from the original
            original = l.original
            selected = l.selected
            magicRound += 1
            round = magicRound
        } else {
            magicRound = 0
        }
        let needsText = !(tool == .write || (tool == .ask && !extra.isEmpty))
        if needsText && source.isEmpty {
            showToast(tool == .reply ? "Paste or type the message you want to reply to first" : "Type or paste some text first")
            return
        }
        ui.bar = .normal
        ui.busy = true
        ui.busyLabel = tool.busyLabel
        ui.canAgain = false
        let gen = aiGen.next()
        let allow = controller?.hasFullAccess ?? false
        let lang = ui.translateLanguage
        let src = source, orig = original, sel = selected, rnd = round
        Task { [weak self] in
            do {
                let out = try await HHModel.perform(tool, text: src, extra: extra, round: rnd, language: lang, allowNetwork: allow)
                await MainActor.run {
                    guard let self = self, self.aiGen.isCurrent(gen) else { return }
                    self.ui.busy = false
                    var final = out.text
                    if tool == .continueText { final = ReplyToolApply.appendContinuation(original: src, addition: out.text) }
                    self.replaceField(with: final, original: orig, selectionOnly: sel, label: tool.title)
                    self.lastAI = (tool, extra, orig, final, sel)
                    self.ui.canAgain = true
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run {
                    guard let self = self, self.aiGen.isCurrent(gen) else { return }
                    self.ui.busy = false
                    self.showToast(msg, seconds: 4)
                }
            }
        }
    }

    func stopAI() {
        aiGen.next()
        ui.busy = false
    }

    /// One place that maps each tool to the shared engines (Apple on-device -> Groq -> free AI -> offline rules).
    static func perform(_ tool: HelloTool, text: String, extra: String, round: Int, language: String, allowNetwork: Bool) async throws -> AIOutput {
        switch tool {
        case .magic:
            let job = SparkleJob.cycle(first: SparkleJob.pick(text, typedByUser: true), round: round)
            let action: WriteAction
            switch job {
            case .summarize: action = .summarize
            case .reply: action = .reply
            case .expand, .rewriteDetailed: action = .lengthen
            case .improve: action = .improve
            }
            return try await AIService.run(action, text: text, prompt: job.instructions(variation: round), allowNetwork: allowNetwork, long: true)
        case .reply:
            return try await AIService.runTask(.reply(message: String(text.suffix(2000)), prefs: TextPrefs(type: .message, length: .short, tone: .friendly), instruction: extra), allowNetwork: allowNetwork)
        case .rewrite:
            return try await AIService.run(.improve, text: text, allowNetwork: allowNetwork)
        case .fix:
            return try await AIService.runTask(.checkGrammar(text), allowNetwork: allowNetwork)
        case .tone:
            let tone = WritingTone(rawValue: extra) ?? .friendly
            return try await AIService.runTask(.tone(tone, text: text), allowNetwork: allowNetwork)
        case .translate:
            return try await AIService.runTask(.translate(text, language: extra.isEmpty ? language : extra), allowNetwork: allowNetwork)
        case .expand:
            return try await AIService.run(.lengthen, text: text, allowNetwork: allowNetwork)
        case .shorten:
            return try await AIService.run(.shorten, text: text, allowNetwork: allowNetwork)
        case .summarize:
            return try await AIService.run(.summarize, text: text, allowNetwork: allowNetwork)
        case .paraphrase:
            return try await AIService.runTask(.paraphrase(text), allowNetwork: allowNetwork)
        case .continueText:
            return try await AIService.runTask(.continueText(text), allowNetwork: allowNetwork)
        case .ask:
            let q = extra.isEmpty ? text : extra
            let context = extra.isEmpty ? "" : String(text.suffix(1000))
            return try await AIService.runTask(.ask(question: q, context: context), allowNetwork: allowNetwork)
        case .write:
            return try await AIService.runTask(.write(prompt: extra, prefs: TextPrefs(type: .message, length: .short, tone: .friendly)), allowNetwork: allowNetwork)
        case .emojify:
            let system = AITask.baseSystem
            let user = "Add a few fitting emoji to this exact text (after phrases or at the end). Keep every word exactly as it is.\n\nText:\n\"\"\"\n\(text)\n\"\"\""
            let (out, err) = await AIService.runGuarded(system: system, user: user, tool: "emojify", input: text, kind: .rewrite, allowNetwork: allowNetwork)
            if let o = out { return o }
            if let e = SpellCore.emojiFor.first(where: { text.lowercased().contains($0.key) })?.value {
                return AIOutput(text: text + " " + e, engine: "Offline rules")
            }
            throw err ?? AIError.needsAI(AIService.needsKeyNotice)
        }
    }

    // MARK: In-keyboard settings

    func toggleSettings() {
        gridFeedback()
        if ui.recording { cancelVoice() }
        ui.overlay = ui.overlay == .settings ? .none : .settings
        ui.bar = .normal
    }

    func toggleHistory() {
        gridFeedback()
        ui.history = store.voiceHistory
        ui.overlay = ui.overlay == .history ? .none : .history
        ui.bar = .normal
    }

    func closeOverlay() { gridFeedback(); ui.overlay = .none }

    func setStyle(_ s: VoiceStyle) {
        gridFeedback()
        store.voiceStyle = s
        ui.style = s
        if ui.bar == .voiceStyles { ui.bar = .normal }
        showToast("Voice style: \(s.title)")
    }

    func setVoiceTranslate(_ lang: String) { store.voiceTranslate = lang; ui.voiceTranslate = lang }
    func setHoldToTalk(_ on: Bool) { store.holdToTalk = on; ui.holdToTalk = on }
    func setReplaceField(_ on: Bool) { store.voiceReplacesField = on; ui.replaceField = on }
    func setAutocorrect(_ on: Bool) { store.autocorrect = on; ui.autocorrect = on; sAutocorrect = on }
    func setLiveCheck(_ on: Bool) {
        store.liveChecks = on; ui.liveCheck = on; checker.enabled = on
        if !on { checker.clear() } else { scheduleCheck(delay: 0) }
    }
    func setAICheck(_ on: Bool) { store.aiLiveCheck = on; ui.aiCheck = on; checker.aiEnabled = on; if !on { checker.state.ai = nil } }

    /// The text before the cursor as the keyboard knows it (no proxy read).
    var currentContext: String { ctx }

    /// Replace just one word or phrase that sits `range` (UTF-16, in the text before the cursor),
    /// in place: hop the caret back, swap the words, hop forward again. False if the text moved on.
    @discardableResult
    func replaceInPlace(range r: NSRange, original: String, replacement: String) -> Bool {
        guard let p = proxy else { return false }
        let ns = ctx as NSString
        guard r.location != NSNotFound, NSMaxRange(r) <= ns.length, ns.substring(with: r) == original else { return false }
        let after = ns.length - NSMaxRange(r)
        if after > 0 { p.adjustTextPosition(byCharacterOffset: -after) }
        for _ in 0..<original.count { p.deleteBackward() }
        p.insertText(replacement)
        if after > 0 { p.adjustTextPosition(byCharacterOffset: after) }
        ctx = ns.replacingCharacters(in: r, with: replacement)
        lastOwnEdit = CACurrentMediaTime()
        cachedCorrection = nil
        lastAutocorrect = nil
        updateAutoShift()
        scheduleCheck(delay: 0)
        return true
    }

    /// Paste a Groq key, or the settings line copied in the HelloHex app (free Apple IDs can't share settings).
    func pasteSettings() {
        gridFeedback()
        guard controller?.hasFullAccess == true else { showToast("Turn on Allow Full Access first"); return }
        guard let t = UIPasteboard.general.string, let msg = SettingsBridge.importText(t, into: store) else {
            showToast("Copy your Groq key (gsk_…) or tap “Copy settings for keyboard” in HelloHex first", seconds: 4)
            return
        }
        willAppear()
        showToast(msg, seconds: 3)
    }

    func insertHistory(_ e: VoiceEntry) {
        gridFeedback()
        ui.overlay = .none
        insertSmart(e.text)
    }

    func clearHistory() {
        store.clearVoiceHistory()
        ui.history = []
    }

    func insertSmart(_ text: String) {
        guard let p = proxy else { return }
        var s = text
        if let last = (p.documentContextBeforeInput ?? "").last, !last.isWhitespace { s = " " + s }
        p.insertText(s)
        lastOwnEdit = CACurrentMediaTime()
        syncContext()
        updateAutoShift()
        scheduleCheck()
    }

    // MARK: Hex voice — records INSIDE the keyboard (tap = start/stop, hold = push-to-talk)

    private var dictation: KeyboardDictation?
    private var webCapture: WebAudioCapture?
    private var micDownAt: CFTimeInterval = 0
    private var holdWork: DispatchWorkItem?
    private var startedByHold = false

    func micDown() {
        micDownAt = CACurrentMediaTime()
        startedByHold = false
        guard !ui.recording else { return }
        gridFeedback()
        guard ui.holdToTalk else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, !self.ui.recording else { return }
            self.startedByHold = true
            self.ui.holding = true
            self.startVoice()
        }
        holdWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: w)
    }

    func micUp() {
        holdWork?.cancel()
        holdWork = nil
        if startedByHold {
            startedByHold = false
            ui.holding = false
            finishVoice()          // push-to-talk: let go = done
            return
        }
        if ui.recording { finishVoice() } else if ui.voiceError != nil { closeVoiceError(); startVoice() } else { startVoice() }
    }

    func startVoice() {
        dictation?.cancel()
        ui.resetVoice()
        resetLive()
        ui.bar = .normal
        ui.overlay = .none
        if ui.promptActive { cancelPrompt() }
        guard let c = controller else { return }
        store.recordKeyboardStatus(fullAccess: c.hasFullAccess)
        guard c.hasFullAccess else {
            ui.phase = .error(.needsFullAccess)
            c.layoutForState()
            return
        }
        if store.micCaptureBroken { startWarmVoice(); return }
        let plan = store.speechPlan(fullAccess: c.hasFullAccess)
        ui.engineBadge = plan.plan == .whisper ? "Whisper" : "Apple"
        ui.phase = .starting
        c.layoutForState()
        // The hidden web view + speech are created only now, on the first mic tap — never at launch.
        let cap: WebAudioCapture
        if let existing = webCapture { cap = existing } else { cap = WebAudioCapture(); webCapture = cap }
        let d = KeyboardDictation(capture: cap, host: c.view)
        d.whisperMode = plan.plan == .whisper
        dictation = d
        let state = ui
        let before = proxy?.documentContextBeforeInput ?? ""
        livePrefix = (before.last.map { !$0.isWhitespace } ?? false) ? " " : ""
        d.onStarted = { _ in
            state.startedAt = Date()
            withAnimation(.easeOut(duration: 0.2)) { state.phase = .listening }
        }
        d.onText = { [weak self] t in
            state.liveText = t
            self?.writeLive(t)
        }
        d.onLevel = { l in state.pushLevel(l) }
        d.onError = { [weak self] e in
            guard let self = self else { return }
            self.dictation = nil
            if e.shouldTryWarm {
                self.store.micCaptureBroken = true
                self.startWarmVoice(reason: e.message)
                return
            }
            state.phase = .error(e)
            self.controller?.layoutForState()
        }
        d.onAutoFinish { [weak self, weak d] text in self?.dictationDone(d, text) }
        d.start()
    }

    /// Recording stopped (✓ or auto-stop): Whisper transcribes the saved file, otherwise Apple's text is used.
    private func dictationDone(_ d: KeyboardDictation?, _ text: String) {
        if let d = d, d.whisperMode, let rec = d.takeRecording() { whisperFinished(rec, appleText: text) } else { voiceFinished(text) }
    }

    func finishVoice() {
        if warmState != .idle { stopWarmRecording(); return }
        guard let d = dictation else { ui.resetVoice(); controller?.layoutForState(); return }
        ui.phase = .finishing
        d.stop { [weak self, weak d] text in self?.dictationDone(d, text) }
    }

    func cancelVoice() {
        holdWork?.cancel()
        if warmState != .idle {
            if warmState != .finishing { warmClientStore?.cancel() }
            warmState = .idle
            warmTimeout?.cancel()
        }
        dictation?.cancel()
        dictation = nil
        voiceGen &+= 1
        voiceTask?.cancel()
        voiceTask = nil
        ui.engineBadge = ""
        ui.resetVoice()
        resetLive()
        controller?.layoutForState()
    }

    func closeVoiceError() {
        ui.resetVoice()
        controller?.layoutForState()
    }

    func retryKeyboardMic() {
        store.micCaptureBroken = false
        closeVoiceError()
        startVoice()
    }

    func copyVoiceDetails() {
        guard let e = ui.voiceError else { return }
        UIPasteboard.general.string = e.message + "\n\n" + e.detail
        showToast("Mic details copied")
    }

    /// Frees the hidden web view when the keyboard goes away.
    func releaseAudio() {
        webCapture?.tearDown()
        webCapture = nil
        warmClientStore?.release()
        warmClientStore = nil
    }

    // live words typed into the field while you talk
    private var liveWritten = ""
    private var livePrefix = ""
    private var liveBroken = false

    private func resetLive() {
        liveWritten = ""
        livePrefix = ""
        liveBroken = false
    }

    private func writeLive(_ raw: String) {
        guard !liveBroken, let p = proxy else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !liveWritten.isEmpty else { return }
        let old = liveWritten.isEmpty ? "" : livePrefix + liveWritten
        let new = text.isEmpty ? "" : livePrefix + text
        if !old.isEmpty {
            let before = p.documentContextBeforeInput ?? ""
            if !before.hasSuffix(String(old.suffix(min(old.count, 40)))) { liveBroken = true; return }
        }
        let common = zip(old, new).prefix(while: { $0.0 == $0.1 }).count
        let drop = old.count - common
        for _ in 0..<drop { p.deleteBackward() }
        let add = String(new.dropFirst(common))
        if !add.isEmpty { p.insertText(add) }
        liveWritten = text
        lastOwnEdit = CACurrentMediaTime()
    }

    private var voiceGen = 0
    private var voiceTask: Task<Void, Never>?

    /// Whisper path: recording file -> Groq Whisper (chunked if long) -> Grok-style polish -> field.
    /// Any failure (no network, rate limit, bad key) falls back to what Apple heard while you talked.
    private func whisperFinished(_ rec: PCMRecording, appleText: String) {
        dictation = nil
        voiceGen &+= 1
        let gen = voiceGen
        let apple = appleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let allow = controller?.hasFullAccess ?? false
        let style = store.voiceStyle
        let translate = store.voiceTranslate
        let state = ui
        state.phase = .finishing
        state.engineBadge = "Whisper"
        state.finishNote = rec.seconds > 90 ? "Transcribing \(Int(rec.seconds / 60) + 1) min…" : "Transcribing…"
        voiceTask = Task { [weak self] in
            var spoken: String?
            var why = ""
            do {
                let t = try await GroqVoice.transcribe(rec) { i, n in
                    if n > 1 { DispatchQueue.main.async { state.finishNote = "Transcribing part \(i + 1) of \(n)…" } }
                }
                spoken = t.text
            } catch {
                why = (error as? GroqSpeechError)?.short ?? "error"
            }
            rec.remove()
            guard !Task.isCancelled else { return }
            let whyText = why
            if let w = spoken {
                await MainActor.run { state.finishNote = "Polishing…" }
                let r = await HexVoiceAI.finishWhisper(w, style: style, translate: translate, allowNetwork: allow)
                await MainActor.run {
                    guard let self = self, self.voiceGen == gen else { return }
                    let final = r.text.isEmpty ? w : r.text
                    self.placeVoiceText(final, raw: w)
                    self.store.addVoiceHistory(raw: w, text: final, style: style)
                    self.store.updateVoiceMemory { $0.noteUsed(final) }
                    self.resetLive()
                    self.ui.resetVoice()
                    self.ui.engineBadge = "Whisper"
                    self.controller?.layoutForState()
                }
            } else {
                await MainActor.run {
                    guard let self = self, self.voiceGen == gen else { return }
                    if apple.isEmpty {
                        self.resetLive()
                        self.ui.engineBadge = ""
                        self.ui.resetVoice()
                        self.controller?.layoutForState()
                        self.showToast("Whisper failed (\(whyText)) and Apple heard nothing — try again", seconds: 4)
                    } else {
                        self.ui.engineBadge = "Apple"
                        self.ui.finishNote = "Whisper \(whyText): using Apple…"
                        self.voiceFinished(apple)
                        self.ui.engineBadge = "Apple"
                    }
                }
            }
        }
    }

    private func voiceFinished(_ text: String) {
        dictation = nil
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            resetLive()
            ui.resetVoice()
            controller?.layoutForState()
            showToast("Didn't catch that — try again")
            return
        }
        writeLive(raw)
        let allow = controller?.hasFullAccess ?? false
        let style = store.voiceStyle
        let translate = store.voiceTranslate
        ui.phase = .finishing
        Task { [weak self] in
            let prepared = await HexVoiceAI.process(raw, style: style, translate: translate, allowNetwork: allow)
            await MainActor.run {
                guard let self = self else { return }
                let final = prepared.isEmpty ? raw : prepared
                self.placeVoiceText(final, raw: raw)
                self.store.addVoiceHistory(raw: raw, text: final, style: style)
                self.store.updateVoiceMemory { $0.noteUsed(final) }
                self.resetLive()
                self.ui.resetVoice()
                self.controller?.layoutForState()
            }
        }
    }

    /// Voice ✓: the cleaned text replaces the whole field once (default), or only the words you just said.
    private func placeVoiceText(_ cleaned: String, raw: String) {
        guard let p = proxy else { return }
        if store.voiceReplacesField {
            let field = FieldWriter.readAll(ProxyField(p), restoreCaret: true)
            let original = liveWritten.isEmpty ? field : (FieldWriter.substitute(in: field, raw: liveWritten, cleaned: "") ?? field)
            let next = VoiceText.finalField(field: field, raw: liveWritten, cleaned: cleaned, replaceWhole: true)
            FieldWriter.replaceAll(ProxyField(p), with: next)
            undoOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : original
        } else if liveWritten.isEmpty {
            let field = FieldWriter.readAll(ProxyField(p), restoreCaret: true)
            insertSmart(cleaned)
            undoOriginal = field
        } else if !liveBroken {
            let field = FieldWriter.readAll(ProxyField(p), restoreCaret: true)
            writeLive(cleaned)
            undoOriginal = FieldWriter.substitute(in: field, raw: cleaned, cleaned: "") ?? field
        } else {
            let field = FieldWriter.readAll(ProxyField(p), restoreCaret: true)
            let next = FieldWriter.substitute(in: field, raw: liveWritten, cleaned: cleaned) ?? field
            FieldWriter.replaceAll(ProxyField(p), with: next)
            undoOriginal = field
        }
        undoSelectionOnly = false
        lastOwnEdit = CACurrentMediaTime()
        syncContext()
        updateAutoShift()
        presentUndo("dictation")
    }

    // MARK: Warm session fallback (only if this iPhone refuses the keyboard mic)

    enum WarmState { case idle, starting, recording, finishing }
    private(set) var warmState: WarmState = .idle
    private var warmClientStore: KeyboardWarm?
    private var warmTimeout: DispatchWorkItem?
    private var warmPasteCount = 0

    private func warmClient() -> KeyboardWarm {
        if let w = warmClientStore { return w }
        let w = KeyboardWarm()
        w.onStarted = { [weak self] in
            guard let self = self, self.warmState == .starting else { return }
            self.warmTimeout?.cancel()
            self.warmState = .recording
            self.ui.startedAt = Date()
            withAnimation(.easeOut(duration: 0.2)) { self.ui.phase = .listening }
        }
        w.onLevel = { [weak self] l in
            guard let self = self, self.warmState == .recording else { return }
            self.ui.pushLevel(CGFloat(l))
        }
        w.onResult = { [weak self] in self?.warmResult() }
        w.onEmpty = { [weak self] in self?.warmEnded("Didn't catch that — try again") }
        w.onFailed = { [weak self] in self?.warmEnded("Voice couldn't transcribe that — try again") }
        w.onCold = { [weak self] in
            guard let self = self, self.warmState != .idle else { return }
            self.warmState = .idle
            self.warmTimeout?.cancel()
            self.ui.phase = .error(.needsWarm("The voice session in HelloHex ended."))
            self.controller?.layoutForState()
        }
        warmClientStore = w
        return w
    }

    func startWarmVoice(reason: String? = nil) {
        dictation?.cancel()
        dictation = nil
        ui.resetVoice()
        ui.viaWarm = true
        ui.phase = .starting
        resetLive()
        guard let c = controller else { return }
        c.layoutForState()
        warmClient().ping { [weak self] alive in
            guard let self = self, self.ui.viaWarm, self.warmState == .idle else { return }
            if alive {
                self.warmState = .starting
                self.warmClient().start()
                self.scheduleWarmTimeout(4) { [weak self] in
                    guard let self = self, self.warmState == .starting else { return }
                    self.warmState = .idle
                    self.ui.phase = .error(.needsWarm("HelloHex didn't answer the voice session."))
                    self.controller?.layoutForState()
                }
            } else {
                self.ui.phase = .error(.needsWarm(reason ?? ""))
                self.controller?.layoutForState()
            }
        }
    }

    private func stopWarmRecording() {
        guard warmState == .starting || warmState == .recording else { return }
        warmState = .finishing
        ui.phase = .finishing
        warmPasteCount = UIPasteboard.general.changeCount
        warmClient().stop()
        scheduleWarmTimeout(120) { [weak self] in
            guard let self = self, self.warmState == .finishing else { return }
            self.warmEnded("Transcribing took too long — try again")
        }
    }

    private func scheduleWarmTimeout(_ seconds: Double, _ work: @escaping () -> Void) {
        warmTimeout?.cancel()
        let item = DispatchWorkItem(block: work)
        warmTimeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func warmEnded(_ toast: String) {
        guard warmState != .idle else { return }
        warmTimeout?.cancel()
        warmState = .idle
        ui.resetVoice()
        controller?.layoutForState()
        showToast(toast, seconds: 3)
    }

    private func warmResult() {
        guard warmState == .finishing else { return }
        warmTimeout?.cancel()
        warmState = .idle
        var text = store.takePendingDictation()
        if text == nil, controller?.hasFullAccess == true, UIPasteboard.general.changeCount != warmPasteCount {
            text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        ui.resetVoice()
        controller?.layoutForState()
        guard let t = text, !t.isEmpty else {
            showToast("Transcribed, but the text didn't reach the keyboard — check Allow Full Access", seconds: 4)
            return
        }
        placeVoiceText(t, raw: t)
        if !store.isShared { store.addVoiceHistory(raw: t, text: t, style: store.voiceStyle) }   // shared store: the app already saved it
    }

    /// Error card button: the one-time trip to the app that starts the voice session (fallback only).
    func enableWarmVoice() {
        gridFeedback()
        showToast("Tap “Start voice session” in HelloHex, then swipe back", seconds: 3)
        if let url = URL(string: "hellohex://warm") { controller?.openContainer(url) }
    }

    func checkWarmOnReturn() {
        if case .error(let e) = ui.phase, case .needsWarm = e {
            warmClient().ping { [weak self] alive in
                guard let self = self, alive, case .error(let e2) = self.ui.phase, case .needsWarm = e2 else { return }
                self.closeVoiceError()
                self.showToast("Voice is on — tap the Hex key to talk", seconds: 3)
            }
        }
    }
}
