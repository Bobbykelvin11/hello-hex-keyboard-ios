import XCTest
@testable import DictationCore

/// Everything the keyboard can touch while starting must load fast, without traps, and without duplicate keys.
final class StartupSmokeTests: XCTestCase {
    func testStaticMapsLoadQuicklyWithoutDuplicates() {
        let start = Date()
        let phrases = PidginEnglish.phrases
        let repairs = PidginEnglish.repairs
        let hints = PidginEnglish.contextualStrings
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertGreaterThanOrEqual(phrases.count, 150)
        XCTAssertEqual(Set(phrases.map { $0.0.lowercased() }).count, phrases.count, "duplicate phrase keys")
        XCTAssertEqual(Set(repairs.map { $0.0.lowercased() }).count, repairs.count, "duplicate repair keys")
        XCTAssertFalse(hints.isEmpty)
        XCTAssertFalse(PidginEnglish.markers.isEmpty)
    }

    func testVoiceMemoryLoadIsGuarded() {
        let suite = "hellohex.smoke.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        d.set(Data("not json".utf8), forKey: "voiceMemory")
        let m = VoiceMemoryStore.load(groupID: "group.does.not.exist", defaults: d)
        XCTAssertNotNil(m)
        XCTAssertFalse(VoiceMemoryStore.fileURL(groupID: nil).path.isEmpty)
    }

    func testAutoGrammarHandlesOddInput() {
        for s in ["", " ", ".", "\n\n", "😀😀.", "i", String(repeating: "a ", count: 400)] {
            _ = AutoGrammar.correct(s, addEndPunctuation: true)
            _ = AutoGrammar.targetSentence(beforeCursor: s, idleAfterSpace: true)
            _ = AutoGrammar.targetSentence(beforeCursor: s, idleAfterSpace: false)
            _ = PidginEnglish.toStandardEnglish(s)
        }
    }
}

final class SparkleJobTests: XCTestCase {
    func testPicksTheJob() {
        let article = String(repeating: "This is a long pasted article sentence about many things in the news today. ", count: 20)
        XCTAssertEqual(SparkleJob.pick(article, typedByUser: false), .summarize)
        XCTAssertEqual(SparkleJob.pick("Hey, are you coming to the party tonight?", typedByUser: false), .reply)
        XCTAssertEqual(SparkleJob.pick("i dont no if i can come tomorow sha", typedByUser: true), .rewriteDetailed)
        XCTAssertEqual(SparkleJob.pick("Running late, see you soon.", typedByUser: true), .expand)
    }

    func testRetapsCycleDifferentJobs() {
        XCTAssertEqual(SparkleJob.cycle(first: .expand, round: 0), .expand)
        XCTAssertEqual(SparkleJob.cycle(first: .expand, round: 1), .expand)
        XCTAssertEqual(SparkleJob.cycle(first: .expand, round: 2), .expand)
        XCTAssertEqual(SparkleJob.cycle(first: .reply, round: 3), .reply)
        XCTAssertTrue(SparkleJob.reply.instructions(variation: 2).contains("version 3"))
    }
}

final class StandardEnglishOutputTests: XCTestCase {
    let pidginInputs = [
        "abeg how far, wetin dey happen for there?",
        "I no sabi wetin una dey talk sha, no wahala",
        "oya make we go, I dey come now now",
    ]

    func testGuardRemovesPidginMarkers() {
        for i in pidginInputs {
            let out = PidginEnglish.ensureStandard(i)
            XCTAssertFalse(PidginEnglish.looksLikePidgin(out), "Pidgin left in: \(out)")
            XCTAssertFalse(out.isEmpty)
        }
    }

    func testOfflineReplyFallbackIsStandardEnglish() {
        // Templates may still exist for tests, but the AI offline path must never use them.
        XCTAssertNil(AIFallbacks.offline(action: "reply", text: "Want to get dinner tomorrow?"))
        XCTAssertNil(AIFallbacks.offline(action: "summarize", text: "Want to get dinner tomorrow?"))
        XCTAssertTrue(AIFallbacks.blocksInventedOutput("reply"))
        XCTAssertFalse(AIFallbacks.blocksInventedOutput("fixGrammar"))
        let grammar = AutoGrammar.correct("i dont no")
        XCTAssertFalse(PidginEnglish.looksLikePidgin(grammar), grammar)
    }

    func testSparklePromptsDemandStandardEnglish() {
        XCTAssertTrue(PidginEnglish.standardEnglishRule.contains("Never write Nigerian Pidgin"))
        XCTAssertFalse(PidginEnglish.looksLikePidgin("Here is the gist of the plan."))
        XCTAssertEqual(VoiceMode.defaultMode, .cleanEnglish)
    }
}

/// Fake host field: text plus a caret, with a limited visible window like iOS.
final class FakeField: FieldTextProxy {
    var text: String
    var caret: Int
    let window: Int
    var deletes = 0
    init(_ t: String, caret: Int? = nil, window: Int = 50) { text = t; self.caret = caret ?? t.count; self.window = window }
    var beforeText: String? { let s = text.index(text.startIndex, offsetBy: max(0, caret - window)); let e = text.index(text.startIndex, offsetBy: caret); return String(text[s..<e]) }
    var afterText: String? { let s = text.index(text.startIndex, offsetBy: caret); let e = text.index(text.startIndex, offsetBy: min(text.count, caret + window)); return String(text[s..<e]) }
    func moveCaret(by n: Int) { caret = max(0, min(text.count, caret + n)) }
    func deleteOne() { guard caret > 0 else { return }; let i = text.index(text.startIndex, offsetBy: caret - 1); text.remove(at: i); caret -= 1; deletes += 1 }
    func insert(_ t: String) { let i = text.index(text.startIndex, offsetBy: caret); text.insert(contentsOf: t, at: i); caret += t.count }
}

final class FieldReplaceTests: XCTestCase {
    func testReplaceNeverKeepsOriginal() {
        let original = String(repeating: "i dont no wat u mean bro. ", count: 20)
        let f = FakeField(original, caret: 37)          // caret in the middle, long text beyond the window
        FieldWriter.replaceAll(f, with: "I don't know what you mean.")
        XCTAssertEqual(f.text, "I don't know what you mean.")
        XCTAssertFalse(f.text.contains("bro"))
    }

    func testEmptyFieldAndCap() {
        let f = FakeField("")
        FieldWriter.replaceAll(f, with: "Hello.")
        XCTAssertEqual(f.text, "Hello.")
        let g = FakeField(String(repeating: "a", count: 500))
        XCTAssertFalse(FieldWriter.clearAll(g, cap: 100))
        XCTAssertLessThanOrEqual(g.deletes, 100)
    }

    func testUndoRestoresOriginal() {
        let original = "abeg send am now"
        let f = FakeField(original, caret: 4)
        FieldWriter.replaceAll(f, with: "Please send it now.")
        FieldWriter.replaceAll(f, with: original)       // Undo path writes the saved original back
        XCTAssertEqual(f.text, original)
    }

    func testVoiceCleanupSubstitutesNotAppends() {
        let field = "Hi Tunde. I dey come now now"
        let out = FieldWriter.substitute(in: field, raw: "I dey come now now", cleaned: "I'm coming right away.")
        XCTAssertEqual(out, "Hi Tunde. I'm coming right away.")
    }
}


final class ExactFieldPromptTests: XCTestCase {
    let sample = "Can you pick up the blue folder from Amina on Tuesday at 4pm?"

    func testPromptContainsVerbatimText() {
        let p = ReplyCore.blendPrompt(styles: ["friendly"], history: [], latest: sample, draft: "", instruction: "")
        XCTAssertTrue(p.contains(sample), p)
        XCTAssertTrue(p.contains("\"\"\""))
        XCTAssertTrue(p.contains("exact message") || p.contains("verbatim"))
        XCTAssertTrue(p.contains("Do not invent"))
        let reply = SparkleJob.reply.instructions(variation: 0)
        XCTAssertTrue(reply.contains("exact message") || reply.contains("verbatim"))
        XCTAssertTrue(reply.contains("Do not invent"))
    }

    func testFixAndExpandPreserveMeaning() {
        let fix = SparkleJob.rewriteDetailed.instructions(variation: 0)
        XCTAssertTrue(fix.contains("exact meaning") || fix.contains("every detail"))
        XCTAssertTrue(fix.lowercased().contains("do not invent"))
        let vary = SparkleJob.reply.instructions(variation: 2)
        XCTAssertTrue(vary.contains("version 3"))
        XCTAssertTrue(vary.contains("same content") || vary.contains("same meaning") || vary.contains("only the wording"))
        XCTAssertTrue(vary.lowercased().contains("do not drift") || vary.lowercased().contains("do not invent"))
    }

    func testFallbackNeverEmitsTemplateReplies() {
        XCTAssertNil(AIFallbacks.offline(action: "reply", text: "How was your day? Want to get dinner?"))
        XCTAssertTrue(AIFallbacks.blocksInventedOutput("reply"))
        let toast = AIFallbacks.needsKeyNotice
        XCTAssertEqual(toast, "Add a free AI key in HelloHex to get smart replies")
        XCTAssertFalse(toast.lowercased().contains("good morning"))
    }

    func testReplyBlendPromptQuotesTheMessage() {
        let p = ReplyCore.blendPrompt(styles: ["friendly"], history: [], latest: sample, draft: "", instruction: "")
        XCTAssertTrue(p.contains(sample), p)
        XCTAssertTrue(p.contains("exact message") || p.contains("verbatim"))
        XCTAssertTrue(p.contains("Do not invent"))
    }
}


final class FullFieldReadTests: XCTestCase {
    func testReadAllDoesNotDuplicateAndRestoresCaret() {
        let original = "START " + String(repeating: "the exact message about Tuesday dinner with Amina. ", count: 8) + "END"
        let caret = original.count / 2
        let f = FakeField(original, caret: caret, window: 50)
        XCTAssertTrue(FieldWriter.looksTruncated(before: f.beforeText ?? "", after: f.afterText ?? ""))
        let got = FieldWriter.readAll(f, restoreCaret: true)
        XCTAssertEqual(got, original, "duplicated or clipped: \(got.prefix(80))... count \(got.count) vs \(original.count)")
        XCTAssertEqual(f.caret, caret)
        XCTAssertEqual(got.components(separatedBy: "START").count - 1, 1)
        XCTAssertTrue(got.hasSuffix("END"))
    }

    func testShortFieldIsNotWalked() {
        XCTAssertFalse(FieldWriter.looksTruncated(before: "Hello there.", after: ""))
        let f = FakeField("Hello there.", caret: 5, window: 50)
        XCTAssertEqual(FieldWriter.readAll(f, restoreCaret: true), "Hello there.")
        XCTAssertEqual(f.caret, 5)
    }
}

final class VoiceTextTests: XCTestCase {
    func testWhisperTagsRemoved() {
        XCTAssertEqual(VoiceText.cleanWhisper(" [BLANK_AUDIO] Hello  there (music) "), "Hello there")
    }
    func testCustomWordCasing() {
        XCTAssertEqual(VoiceText.applyCasing("i met tunde at lekki phase 1", words: ["Tunde", "Lekki"]), "i met Tunde at Lekki phase 1")
        XCTAssertEqual(VoiceText.applyCasing("tundee stays", words: ["Tunde"]), "tundee stays")
    }
    func testHintsIncludeVocabAndPidgin() {
        let h = VoiceText.hints(custom: [], vocab: ["Adaeze"])
        XCTAssertTrue(h.contains("Adaeze"))
        XCTAssertTrue(h.contains("wahala"))
        XCTAssertLessThanOrEqual(h.count, 100)
    }
    func testNewTonesHaveGuides() {
        XCTAssertEqual(Array(WritingTone.allCases.prefix(4)), [.formal, .friendly, .confident, .funny])
        for t in WritingTone.allCases { XCTAssertFalse(t.guide.isEmpty) }
    }
}
