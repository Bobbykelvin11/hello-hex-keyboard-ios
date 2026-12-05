import XCTest
@testable import DictationCore

/// Responsiveness work must not change results: pruned live decoding == original, fast scans ==
/// old string scans, and async live fixes never drop or misplace letters under rapid typing.
final class TypingPipelineTests: XCTestCase {
    static let ranks = AutocorrectTests.ranks
    static let index = LiveCorrectTests.index

    func decode(_ w: String, pruned: Bool) -> String? {
        LiveCorrect.decode(w, sentenceStart: false, index: Self.index, rank: { Self.ranks[$0] }, pruned: pruned)
    }

    func testPrunedDecodeIsIdentical() {
        var inputs: [String] = ["recie", "becua", "wierd", "tomorow", "definately", "seperate", "hellp", "thnaks",
                                "wrok", "jsut", "realy", "freind", "teh", "adn", "thier", "qzx", "zzzz", "abcdefg"]
        for (w, r) in Self.ranks where r < 3000 && w.count >= 3 {
            for i in 3...w.count { inputs.append(String(w.prefix(i))) }
            let c = Array(w)                                    // and a swap typo of each word
            if c.count >= 4 { var t = c; t.swapAt(1, 2); inputs.append(String(t)) }
        }
        var diffs: [String] = []
        for w in Set(inputs) where decode(w, pruned: true) != decode(w, pruned: false) { diffs.append(w) }
        XCTAssertEqual(diffs, [])
        XCTAssertGreaterThan(inputs.count, 10_000)
    }

    func testFastScansMatchOldScans() {
        let samples = ["", " ", "Hello", "Hello. ", "Hello.  ", "hi\n", "hi\n  ", "what?", "wow! ", "a, b", "x \t",
                       "don't", "it’s", "end.\r\n", "multi   space", "9.5 ", "...", "  lead"]
        for s in samples {
            let old = s.trimmingCharacters(in: .whitespaces).last.map { ".!?\n".contains($0) } ?? true
            XCTAssertEqual(TextScan.isSentenceStart(s), old, "isSentenceStart(\(s.debugDescription))")
            let oldWord = String(s.reversed().prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }).reversed())
            XCTAssertEqual(TextScan.trailingWord(s), oldWord)
        }
    }

    func testWordListLoadersMatch() {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/words_en.txt")
        let fast = WordLists.ranks(from: try! Data(contentsOf: url))
        XCTAssertEqual(fast, Self.ranks)
        let t = WordLists.table(from: Data("love\tyou it this\nthank\tyou god me\n".utf8))
        XCTAssertEqual(t["love"], ["you", "it", "this"])
        XCTAssertEqual(t["thank"]?.count, 3)
    }

    /// Simulates the keyboard: a document, the shadow buffer, and live fixes that arrive late.
    func testRapidTypingWhileCorrectionPending() {
        var doc = ""
        var buf = LiveWordBuffer()
        func type(_ ch: Character) {
            let before = doc
            doc.append(ch)
            buf.typed(String(ch), before: before)
        }
        func deliver(fix: String, raw: String, shown: String) -> Bool {
            guard let e = buf.apply(fix: fix, forRaw: raw, shown: shown, documentEndsWith: { doc.hasSuffix($0) }) else { return false }
            doc.removeLast(e.delete)
            doc += e.insert
            return true
        }
        // "teh" typed; its fix is computed, but "r" is typed before it lands -> stale, must be dropped
        for c in "teh" { type(c) }
        let pending = (raw: buf.raw, shown: buf.shown, fix: "the")
        type("r")
        XCTAssertFalse(deliver(fix: pending.fix, raw: pending.raw, shown: pending.shown))
        XCTAssertEqual(doc, "tehr")                                  // nothing lost, nothing replaced
        // the fix for the current letters lands in time -> applied, typing continues on top of it
        XCTAssertTrue(deliver(fix: "ther", raw: buf.raw, shown: buf.shown))
        XCTAssertEqual(doc, "ther")
        type("e")
        XCTAssertEqual(doc, "there")
        XCTAssertEqual(buf.raw, "tehre")                             // raw letters kept for re-decoding
        // a late fix from two keys ago never overwrites newer text
        XCTAssertFalse(deliver(fix: "xx", raw: "tehr", shown: "ther"))
        XCTAssertEqual(doc, "there")
        // the host changed the text under us (e.g. message sent): next key resyncs, no stale replace
        doc = ""
        type("o")
        XCTAssertEqual(buf.raw, "o")
        XCTAssertEqual(doc, "o")
    }

    func testUndoAfterLiveFix() {
        var doc = "I said teh"
        var buf = LiveWordBuffer()
        buf.reset(to: "")
        buf.typed("t", before: "I said ")
        buf.typed("e", before: "I said t")
        buf.typed("h", before: "I said te")
        if let e = buf.apply(fix: "the", forRaw: "teh", shown: "teh", documentEndsWith: { doc.hasSuffix($0) }) {
            doc.removeLast(e.delete); doc += e.insert
        }
        XCTAssertEqual(doc, "I said the")
        let u = buf.takeUndo(documentEndsWith: { doc.hasSuffix($0) })
        XCTAssertEqual(u?.original, "teh")
        doc.removeLast(u!.delete); doc += u!.insert
        XCTAssertEqual(doc, "I said teh")
        XCTAssertTrue(buf.off)                                       // no more fixes for this word
        XCTAssertNil(buf.apply(fix: "the", forRaw: "teh", shown: "teh", documentEndsWith: { doc.hasSuffix($0) }))
    }

    func testCoalescingRunsOnlyTheLatest() {
        let work = DispatchQueue(label: "test.work")
        let deliver = DispatchQueue(label: "test.deliver")
        let c = Coalescer(work: work, deliver: deliver, delay: 0.04)
        let lock = NSLock()
        var computed: [Int] = [], applied: [Int] = []
        let done = expectation(description: "applied")
        for i in 1...20 {                                            // 20 keys typed in a burst
            c.submit(compute: { () -> Int in lock.lock(); computed.append(i); lock.unlock(); return i * 10 },
                     apply: { v in lock.lock(); applied.append(v); lock.unlock(); if v == 200 { done.fulfill() } })
        }
        wait(for: [done], timeout: 2)
        work.sync {}
        deliver.sync {}
        XCTAssertEqual(computed, [20])                               // only the latest request did work
        XCTAssertEqual(applied, [200])
    }

    func testCancelDropsResult() {
        let work = DispatchQueue(label: "test.work2")
        let c = Coalescer(work: work, deliver: work, delay: 0.02)
        var applied = false
        c.submit(compute: { 1 }, apply: { _ in applied = true })
        c.cancel()
        Thread.sleep(forTimeInterval: 0.08)
        work.sync {}
        XCTAssertFalse(applied)
    }
}
