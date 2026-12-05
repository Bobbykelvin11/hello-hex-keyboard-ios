import XCTest
@testable import DictationCore

final class AIToolsTests: XCTestCase {
    func testToolOrder() {
        XCTAssertEqual(AITool.allCases.map(\.title), ["Reply", "Tone Changer", "Continue Text", "Check Grammar", "Ask AI", "Translate", "Paraphrase", "Find Synonyms"])
        XCTAssertEqual(AITool.normalize([]), AITool.allCases)
        let saved = AITool.normalize(["askAI", "reply", "bogus", "askAI"])
        XCTAssertEqual(saved.prefix(2), [.askAI, .reply])
        XCTAssertEqual(saved.count, 8)
        // drag "Find Synonyms" (last) to the top, and "Reply" (first) below "Ask AI"
        var l = AITool.move(AITool.allCases, from: IndexSet(integer: 7), to: 0)
        XCTAssertEqual(l.first, .findSynonyms)
        l = AITool.move(AITool.allCases, from: IndexSet(integer: 0), to: 5)
        XCTAssertEqual(l, [.toneChanger, .continueText, .checkGrammar, .askAI, .reply, .translate, .paraphrase, .findSynonyms])
        XCTAssertEqual(Set(l), Set(AITool.allCases))
    }

    func testTextPrefs() {
        XCTAssertEqual(WritingTone.allCases.count, 14)
        XCTAssertEqual(WritingTone.allCases.map(\.emoji).joined(), "🎩😊💪🤣🧐💼📚😄😘🥰😢😠🤓😂")
        let p = TextPrefs(type: .email, length: .long, tone: .romantic)
        let d = try! JSONEncoder().encode(p)
        XCTAssertEqual(try! JSONDecoder().decode(TextPrefs.self, from: d), p)
        XCTAssertEqual(TextType.message.title, "Text Message")
    }

    func testPromptsUsePreferences() {
        let w = AITask.write(prompt: "ask my boss for Friday off", prefs: TextPrefs(type: .email, length: .short, tone: .professional)).prompts.user
        XCTAssertTrue(w.contains("an email") && w.contains("professional") && w.contains("Subject:") && w.contains("Friday off"))
        let r = AITask.reply(message: "Dinner tonight?", prefs: TextPrefs(type: .message, length: .medium, tone: .flirty), instruction: "say yes").prompts.user
        XCTAssertTrue(r.contains("text message") && r.contains("flirty") && r.contains("Dinner tonight?") && r.contains("say yes"))
        XCTAssertFalse(r.contains("Subject:"))
        XCTAssertTrue(AITask.translate("hi", language: "French").prompts.user.contains("French"))
        XCTAssertTrue(AITask.ask(question: "capital of Peru?", context: "").prompts.user.contains("capital of Peru?"))
        XCTAssertTrue(AITask.tone(.witty, text: "ok").prompts.user.contains("witty"))
    }

    func testParseSynonyms() {
        XCTAssertEqual(AITask.parseSynonyms("big, large, huge, Big", excluding: "big"), ["large", "huge"])
        XCTAssertEqual(AITask.parseSynonyms("1. glad\n2. joyful\n- cheerful.", excluding: "happy"), ["glad", "joyful", "cheerful"])
    }

    func testReplyPanelTools() {
        XCTAssertEqual(AITool.replyPanelTools([]).map(\.title),
                       ["Tone Changer", "Continue Text", "Check Grammar", "Ask AI", "Translate", "Paraphrase", "Find Synonyms"])
        XCTAssertFalse(AITool.replyPanelTools([]).contains(.reply))
        XCTAssertEqual(AITool.replyPanelTools([.findSynonyms, .reply, .askAI]),
                       [.findSynonyms, .askAI, .toneChanger, .continueText, .checkGrammar, .translate, .paraphrase])
        XCTAssertEqual(AITool.replyPanelTools([.findSynonyms, .reply, .askAI]).count, 7)
    }

    func testReplyToolTarget() {
        let drafts = [("romantic", "Can't wait 💕"), ("friendly", "Haha same")]
        XCTAssertEqual(ReplyToolApply.target(tool: .paraphrase, selectedID: "friendly", drafts: drafts, incoming: "Dinner?"),
                       .draft(id: "friendly", text: "Haha same"))
        XCTAssertEqual(ReplyToolApply.target(tool: .translate, selectedID: nil, drafts: [], incoming: "Dinner?"),
                       .incoming("Dinner?"))
        XCTAssertEqual(ReplyToolApply.target(tool: .paraphrase, selectedID: "missing", drafts: drafts, incoming: "Dinner?"),
                       .draft(id: "romantic", text: "Can't wait 💕"))
        XCTAssertNil(ReplyToolApply.target(tool: .toneChanger, selectedID: nil, drafts: [], incoming: ""))
        XCTAssertNil(ReplyToolApply.target(tool: .toneChanger, selectedID: nil, drafts: [("romantic", "")], incoming: "  "))
    }

    func testReplyDraftEdits() {
        XCTAssertEqual(ReplyToolApply.appendContinuation(original: "Sounds good.", addition: "What time works?"),
                       "Sounds good. What time works?")
        XCTAssertEqual(ReplyToolApply.appendContinuation(original: "Sounds good.", addition: "Sounds good. What time works?"),
                       "Sounds good. What time works?")
        XCTAssertEqual(ReplyToolApply.appendContinuation(original: "Sounds good.", addition: ""), "Sounds good.")
        let r = ReplyToolApply.replaceLastWord("See you tonight ", with: "soon")
        XCTAssertEqual(r?.word, "tonight")
        XCTAssertEqual(r?.text, "See you soon ")
        XCTAssertEqual(ReplyToolApply.replaceLastWord("See you Tonight", with: "soon")?.text, "See you Soon")
        XCTAssertNil(ReplyToolApply.replaceLastWord("   ", with: "soon"))
    }
}
