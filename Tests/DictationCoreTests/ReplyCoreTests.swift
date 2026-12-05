import XCTest
@testable import DictationCore

final class ReplyCoreTests: XCTestCase {
    func testDefaultStyles() {
        XCTAssertEqual(ReplyCore.styles.count, 14)
        XCTAssertEqual(ReplyCore.styles.map(\.id), [
            "romantic", "keepgoing", "friendly", "detailed", "flirty", "short", "professional",
            "humanreply", "engaging", "latereply", "goodmorning", "howsday", "mydayupdate", "greetings"
        ])
        XCTAssertEqual(ReplyCore.styles.suffix(7).map(\.title), [
            "Human Reply", "Engaging", "Sorry for the Late Reply", "Good Morning", "How's Your Day",
            "My Day Update", "Greetings"
        ])
        XCTAssertEqual(ReplyCore.styles.suffix(7).map(\.icon), [
            "person.fill", "bubble.left.and.text.bubble.right", "clock.arrow.circlepath", "sun.max.fill", "hand.wave",
            "text.bubble", "hand.raised"
        ])
        XCTAssertEqual(ReplyCore.normalize([]), [])
        XCTAssertEqual(ReplyCore.normalize(["myreply"]), ["humanreply"])   // old key carries On over
        XCTAssertEqual(ReplyCore.defaultSelection, [
            "romantic", "keepgoing", "friendly", "detailed",
            "humanreply", "engaging", "latereply", "goodmorning", "howsday", "mydayupdate", "greetings"
        ])
        XCTAssertFalse(ReplyCore.defaultSelection.contains("flirty"))
        XCTAssertEqual(ReplyCore.normalize(ReplyCore.defaultSelection), ReplyCore.defaultSelection)
    }

    func testSetOnOffHasNoLimit() {
        var s = ReplyCore.defaultSelection
        s = ReplyCore.set("flirty", on: true, in: s)
        XCTAssertEqual(s.count, 12)
        XCTAssertTrue(s.contains("flirty"))
        s = ReplyCore.set("short", on: true, in: s)
        s = ReplyCore.set("professional", on: true, in: s)
        XCTAssertEqual(s, ReplyCore.styles.map(\.id))          // all 14 can be on
        XCTAssertEqual(s.count, 14)
        XCTAssertEqual(ReplyCore.set("romantic", on: false, in: ["romantic"]), [])
        XCTAssertEqual(ReplyCore.toggle("short", in: ["short"]), [])
        XCTAssertEqual(ReplyCore.toggle("romantic", in: []), ["romantic"])
        XCTAssertEqual(ReplyCore.set("bogus", on: true, in: ["friendly"]), ["friendly"])
    }

    func testMigrateEnablesNewStylesOnce() {
        let old = ["romantic", "keepgoing", "friendly", "detailed"]
        let first = ReplyCore.migrateEnabled(old, migratedV110: false, migratedV1101: false)
        XCTAssertEqual(first, old + ReplyCore.addedInV110 + ReplyCore.addedInV1101)
        // already on 1.10 with My Reply on: rename carries On over, and the two new styles turn on once
        let fromMyReply = ReplyCore.migrateEnabled(["romantic", "myreply"], migratedV110: true, migratedV1101: false)
        XCTAssertEqual(fromMyReply, ["romantic", "humanreply", "mydayupdate", "greetings"])
        XCTAssertFalse(fromMyReply.contains("myreply"))
        // My Reply was off: Human Reply stays off; new styles still turn on once
        let myReplyOff = ReplyCore.migrateEnabled(["romantic"], migratedV110: true, migratedV1101: false)
        XCTAssertEqual(myReplyOff, ["romantic", "mydayupdate", "greetings"])
        XCTAssertFalse(myReplyOff.contains("humanreply"))
        // already fully migrated: don't turn anything back on
        let after = ReplyCore.migrateEnabled(["romantic"], migratedV110: true, migratedV1101: true)
        XCTAssertEqual(after, ["romantic"])
        XCTAssertEqual(ReplyCore.migrateEnabled(ReplyCore.defaultSelection, migratedV110: false, migratedV1101: false), ReplyCore.defaultSelection)
    }

    func testCanOpenWithoutMessage() {
        XCTAssertTrue(ReplyCore.canOpenWithoutMessage(["goodmorning"]))
        XCTAssertTrue(ReplyCore.canOpenWithoutMessage(["howsday", "short"]))
        XCTAssertTrue(ReplyCore.canOpenWithoutMessage(["mydayupdate"]))
        XCTAssertTrue(ReplyCore.canOpenWithoutMessage(["greetings"]))
        XCTAssertFalse(ReplyCore.canOpenWithoutMessage(["romantic", "friendly"]))
        XCTAssertFalse(ReplyCore.canOpenWithoutMessage([]))
    }

    func testMemoryDedupesAndExpires() {
        var h: [ConvoTurn] = []
        h = ReplyCore.remember(h, who: "them", text: "Hey how was your day?", now: 100)
        h = ReplyCore.remember(h, who: "them", text: "hey how was  your day?", now: 110)
        XCTAssertEqual(h.count, 1)
        h = ReplyCore.remember(h, who: "me", text: "Long but good!", now: 120)
        XCTAssertEqual(h.count, 2)
        XCTAssertEqual(ReplyCore.transcript(h), "Them: Hey how was your day?\nMe: Long but good!")
        h = ReplyCore.remember(h, who: "them", text: "New day", now: 120 + 13 * 3600)
        XCTAssertEqual(h.map(\.text), ["New day"])
        for i in 0..<40 { h = ReplyCore.remember(h, who: i % 2 == 0 ? "me" : "them", text: "m\(i)", now: 200_000 + Double(i)) }
        XCTAssertEqual(h.count, ReplyCore.maxTurns)
    }

    func testPromptHasHistoryStylesAndFormat() {
        let h = [ConvoTurn(who: "them", text: "I miss you", time: 1), ConvoTurn(who: "me", text: "I miss you more", time: 2)]
        let p = ReplyCore.prompt(styles: ["romantic", "keepgoing", "friendly", "detailed"], history: h, latest: "What are you doing tonight?", draft: "", instruction: "ask her out")
        XCTAssertTrue(p.contains("Them: I miss you\nMe: I miss you more"))
        XCTAssertTrue(p.contains("What are you doing tonight?"))
        XCTAssertTrue(p.contains("ask her out"))
        XCTAssertTrue(p.contains("Romantic: <reply>"))
        XCTAssertTrue(p.contains("Keep it going: <reply>"))
        XCTAssertFalse(p.contains("Professional: <reply>"))
        XCTAssertFalse(ReplyCore.systemPrompt.contains("As an AI,"))
        let mine = ReplyCore.prompt(styles: ["humanreply"], history: h, latest: "Dinner?", draft: "", instruction: "",
                                    personalVocab: ["dude", "lol"], lastMe: "yeah I'm down lol")
        XCTAssertTrue(mine.contains("dude") && mine.contains("yeah I'm down lol") && mine.contains("real person texting"))
        let greetP = ReplyCore.prompt(styles: ["greetings"], history: [], latest: "", draft: "", instruction: "", hour: 15)
        XCTAssertTrue(greetP.contains("afternoon") && greetP.contains("Greetings: <reply>"))
        let bare = ReplyCore.prompt(styles: ["goodmorning"], history: [], latest: "", draft: "", instruction: "")
        XCTAssertTrue(bare.contains("no incoming message"))
        XCTAssertTrue(bare.contains("Good Morning: <reply>"))
        XCTAssertFalse(bare.contains("Their latest message"))
    }

    func testParse() {
        let raw = """
        **Romantic:** "Aww you're the sweetest 🥰 I can't wait to see you."
        Keep it going: Haha same! So what's the plan
        for tonight?
        - Friendly: Sounds fun!
        3. Detailed: I had such a long day.
        Human Reply: Yeah I'm down, let's do it.
        Engaging: Ooh nice, what time were you thinking?
        Sorry for the Late Reply: Sorry I'm just getting back to you — yes I'm free.
        Good Morning: Good morning ☀️ just saw this, hope your day's starting well.
        How's Your Day: Glad you texted. How's the rest of your day going?
        My Day Update: Day's been busy but good, just finished a few things.
        Greetings: Hey, good afternoon — hope you're doing well.
        """
        let ids = ["romantic", "keepgoing", "friendly", "detailed", "humanreply", "engaging", "latereply", "goodmorning", "howsday", "mydayupdate", "greetings"]
        let r = ReplyCore.parse(raw, styles: ids)
        XCTAssertEqual(r["romantic"], "Aww you're the sweetest 🥰 I can't wait to see you.")
        XCTAssertEqual(r["keepgoing"], "Haha same! So what's the plan for tonight?")
        XCTAssertEqual(r["friendly"], "Sounds fun!")
        XCTAssertEqual(r["detailed"], "I had such a long day.")
        XCTAssertEqual(r["humanreply"], "Yeah I'm down, let's do it.")
        XCTAssertEqual(r["engaging"], "Ooh nice, what time were you thinking?")
        XCTAssertEqual(r["latereply"], "Sorry I'm just getting back to you — yes I'm free.")
        XCTAssertEqual(r["goodmorning"], "Good morning ☀️ just saw this, hope your day's starting well.")
        XCTAssertEqual(r["howsday"], "Glad you texted. How's the rest of your day going?")
        XCTAssertEqual(r["mydayupdate"], "Day's been busy but good, just finished a few things.")
        XCTAssertEqual(r["greetings"], "Hey, good afternoon — hope you're doing well.")
        // old "My Reply:" label still maps to Human Reply
        let alias = ReplyCore.parse("My Reply: yeah I'm down lol", styles: ["humanreply"])
        XCTAssertEqual(alias["humanreply"], "yeah I'm down lol")
    }

    func testTemplatesCoverSelectionAndUseTheMessage() {
        let t = ReplyCore.templates("hey?", styles: ["flirty", "short", "professional"])
        XCTAssertEqual(Set(t.keys), ["flirty", "short", "professional"])
        let all = ReplyCore.templates("Want to get dinner tonight?", styles: ReplyCore.styles.map(\.id))
        XCTAssertEqual(Set(all.keys), Set(ReplyCore.styles.map(\.id)))
        XCTAssertTrue(all["latereply"]!.lowercased().contains("sorry"))
        XCTAssertTrue(all["latereply"]!.contains("dinner tonight") || all["latereply"]!.lowercased().contains("sorry"))
        XCTAssertTrue(all["goodmorning"]!.lowercased().contains("morning"))
        XCTAssertTrue(all["howsday"]!.lowercased().contains("day"))
        XCTAssertTrue(all["engaging"]!.contains("?"))
        // empty incoming: Good Morning and How's Your Day still produce a standalone message
        XCTAssertTrue(all["mydayupdate"]!.lowercased().contains("day"))
        let bare = ReplyCore.templates("", styles: ["goodmorning", "howsday", "latereply", "humanreply", "engaging", "mydayupdate", "greetings"], hour: 8)
        XCTAssertEqual(bare.count, 7)
        XCTAssertTrue(bare["goodmorning"]!.lowercased().contains("morning"))
        XCTAssertTrue(bare["howsday"]!.contains("?"))
        XCTAssertTrue(bare["mydayupdate"]!.lowercased().contains("day"))
        XCTAssertTrue(bare["greetings"]!.lowercased().contains("hope you're doing well") || bare["greetings"]!.lowercased().contains("hope you’re doing well"))
        let aft = ReplyCore.templates("", styles: ["greetings"], hour: 15)["greetings"]!
        XCTAssertTrue(aft.lowercased().contains("afternoon"))
        let eve = ReplyCore.templates("", styles: ["greetings"], hour: 20)["greetings"]!
        XCTAssertTrue(eve.lowercased().contains("evening"))
        let morn = ReplyCore.templates("", styles: ["greetings"], hour: 8)["greetings"]!
        XCTAssertFalse(morn.lowercased().contains("afternoon"))
        XCTAssertFalse(morn.lowercased().contains("evening"))
        XCTAssertTrue(morn.hasPrefix("Hey") || morn.hasPrefix("Hi"))
        // with a message, My Day Update replies and then gives the update
        let upd = ReplyCore.templates("Want to get dinner tonight?", styles: ["mydayupdate"])["mydayupdate"]!
        XCTAssertTrue(upd.lowercased().contains("day") || upd.lowercased().contains("busy"))
        XCTAssertTrue(upd.lowercased().contains("dinner") || upd.lowercased().contains("texted") || upd.lowercased().contains("question") || upd.lowercased().contains("saw"))
        // same seed keeps the same wording; different messages can differ
        XCTAssertEqual(ReplyCore.templates("hello there!", styles: ["engaging"])["engaging"],
                       ReplyCore.templates("hello there!", styles: ["engaging"])["engaging"])
        let a = ReplyCore.templates("I got a new puppy today", styles: ["engaging"])["engaging"]!
        let b = ReplyCore.templates("The flight was delayed again", styles: ["engaging"])["engaging"]!
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(a.contains("puppy") || a.contains("?"))
    }

    func testBlendOrderAndTemplates() {
        XCTAssertEqual(ReplyCore.blendOrder(["engaging", "humanreply", "latereply"]),
                       ["latereply", "humanreply", "engaging"])
        XCTAssertEqual(ReplyCore.blendOrder(["howsday", "greetings", "friendly"]),
                       ["greetings", "friendly", "howsday"])
        XCTAssertEqual(ReplyCore.blendOrder(["myreply", "engaging"]), ["humanreply", "engaging"]) // remapped
        XCTAssertEqual(ReplyCore.role(for: "greetings"), .opener)
        XCTAssertEqual(ReplyCore.role(for: "humanreply"), .body)
        XCTAssertEqual(ReplyCore.role(for: "keepgoing"), .closer)

        let dinner = "Want to get dinner tonight?"
        let blended = ReplyCore.blendTemplate(dinner, styles: ["humanreply", "engaging", "latereply"])
        XCTAssertFalse(blended.isEmpty)
        XCTAssertTrue(blended.lowercased().contains("sorry"))
        XCTAssertTrue(blended.contains("?"))
        // one message, not a labelled list
        XCTAssertFalse(blended.contains("Human Reply:"))
        XCTAssertFalse(blended.contains("Engaging:"))
        // no duplicated sentences
        let sents = ReplyCore.sentences(blended)
        let norms = sents.map { ReplyCore.normalizedSentence($0) }
        XCTAssertEqual(norms.count, Set(norms).count)

        let greet = ReplyCore.blendTemplate("", styles: ["greetings", "engaging"], hour: 15)
        XCTAssertTrue(greet.lowercased().contains("afternoon"))
        XCTAssertTrue(greet.contains("?"))
        XCTAssertLessThanOrEqual(greet.lowercased().components(separatedBy: "hope you're doing well").count - 1, 1)

        // empty selection -> empty text (the panel shows a hint instead)
        XCTAssertEqual(ReplyCore.blendTemplate("hi", styles: []), "")

        // joinUnique drops repeats
        XCTAssertEqual(ReplyCore.joinUnique(["Sorry I'm late. How are you?", "Sorry I'm late. What's up?"]),
                       "Sorry I'm late. How are you? What's up?")
    }

    func testBlendPromptIsSingleReply() {
        let p = ReplyCore.blendPrompt(styles: ["humanreply", "engaging", "latereply"], history: [],
                                      latest: "Dinner tonight?", draft: "", instruction: "keep it short",
                                      personalVocab: ["dude"], lastMe: "yeah I'm down")
        XCTAssertTrue(p.contains("ONE single reply") || p.lowercased().contains("blends all"))
        XCTAssertTrue(p.contains("Human Reply") && p.contains("Engaging") && p.contains("Sorry for the Late Reply"))
        XCTAssertTrue(p.contains("keep it short"))
        XCTAssertTrue(p.contains("dude") && p.contains("yeah I'm down"))
        XCTAssertFalse(p.contains("Human Reply: <reply>"))
        XCTAssertFalse(p.contains("Write 3 different replies"))
        let g = ReplyCore.blendPrompt(styles: ["greetings"], history: [], latest: "", draft: "", instruction: "", hour: 20)
        XCTAssertTrue(g.contains("evening"))
        XCTAssertTrue(g.contains("no incoming message"))
    }

    func testCleanBlendMergesLabelledLines() {
        XCTAssertEqual(ReplyCore.cleanBlend("  Just a normal reply.  ", styles: ["friendly"]), "Just a normal reply.")
        let raw = """
        Human Reply: Yeah I'm down, let's do it.
        Engaging: What time were you thinking?
        """
        let merged = ReplyCore.cleanBlend(raw, styles: ["humanreply", "engaging"])
        XCTAssertTrue(merged.contains("Yeah I'm down"))
        XCTAssertTrue(merged.contains("What time were you thinking?"))
        XCTAssertFalse(merged.contains("Human Reply:"))
    }
}
