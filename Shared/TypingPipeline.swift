import Foundation

/// Small thread-safe counter used to drop stale background work (latest wins).
final class Generation {
    private let lock = NSLock()
    private var value = 0
    @discardableResult func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isCurrent(_ v: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return v == value }
    /// Invalidates everything in flight.
    func cancel() { next() }
}

/// Latest-wins background work with a short debounce: every `submit` cancels the older ones,
/// `compute` runs on the serial work queue only for the newest request, and `apply` runs on the
/// delivery queue only if no newer request arrived meanwhile. Nothing here blocks the caller.
final class Coalescer {
    private let work: DispatchQueue
    private let deliver: DispatchQueue
    let gen = Generation()
    let delay: TimeInterval

    init(work: DispatchQueue, deliver: DispatchQueue = .main, delay: TimeInterval) {
        self.work = work
        self.deliver = deliver
        self.delay = delay
    }

    func submit<T>(after customDelay: TimeInterval? = nil, compute: @escaping () -> T, apply: @escaping (T) -> Void) {
        let g = gen
        let token = g.next()
        let run = { [deliver] in
            guard g.isCurrent(token) else { return }
            let result = compute()
            guard g.isCurrent(token) else { return }
            deliver.async { if g.isCurrent(token) { apply(result) } }
        }
        let d = customDelay ?? delay
        if d > 0 { work.asyncAfter(deadline: .now() + d, execute: run) } else { work.async(execute: run) }
    }

    func cancel() { gen.cancel() }
}

/// The word being typed: the letters you actually pressed (`raw`) and what the document shows
/// for it (`shown`, possibly live-corrected). Kept locally so no key ever re-reads the host text.
struct LiveWordBuffer {
    private(set) var raw = ""
    private(set) var shown = ""
    private(set) var off = false                     // you undid a live fix in this word
    private(set) var undo: (raw: String, shown: String)?

    mutating func reset(to word: String) {
        raw = word
        shown = word
        off = false
        undo = nil
    }

    /// A letter was typed; `before` is the text before it. Resyncs if the document moved under us.
    mutating func typed<S: StringProtocol>(_ s: String, before: S) {
        let resync = shown.isEmpty ? !TextScan.trailingWord(before).isEmpty : !before.hasSuffix(shown)
        if resync { reset(to: TextScan.trailingWord(before)) }
        raw += s
        shown += s
        undo = nil
    }

    /// Applies a background fix only if it's still about the same letters and the document still
    /// ends with what we showed. Returns how many characters to delete and what to insert.
    mutating func apply(fix: String, forRaw r: String, shown s: String, documentEndsWith: (String) -> Bool) -> (delete: Int, insert: String)? {
        guard !off, r == raw, s == shown, fix != shown, documentEndsWith(shown) else { return nil }
        let edit = (delete: shown.count, insert: fix)
        shown = fix
        undo = fix == raw ? nil : (raw: raw, shown: fix)
        return edit
    }

    /// One backspace right after a fix: put back what was typed and stop fixing this word.
    mutating func takeUndo(documentEndsWith: (String) -> Bool) -> (delete: Int, insert: String, original: String)? {
        guard let u = undo, documentEndsWith(u.shown) else { return nil }
        raw = u.raw
        shown = u.raw
        off = true
        undo = nil
        return (u.shown.count, u.raw, u.raw)
    }

    mutating func clearUndo() { undo = nil }
}

/// Allocation-light scans over the end of the text (the per-key paths never copy the whole context).
enum TextScan {
    static func isWordChar(_ c: Character) -> Bool { c.isLetter || c == "'" || c == "’" }

    static func trailingWord<S: StringProtocol>(_ s: S) -> String {
        var i = s.endIndex
        while i > s.startIndex {
            let p = s.index(before: i)
            if !isWordChar(s[p]) { break }
            i = p
        }
        return String(s[i...])
    }

    /// True when the text ends a sentence (or is empty), ignoring trailing spaces/tabs.
    static func isSentenceStart<S: StringProtocol>(_ before: S) -> Bool {
        var i = before.endIndex
        while i > before.startIndex {
            let p = before.index(before: i)
            let c = before[p]
            if c.isWhitespace && !c.isNewline { i = p; continue }
            return c == "." || c == "!" || c == "?" || c == "\n"
        }
        return true
    }

    /// Sentence start for the word that ends the text (skips the word itself).
    static func isSentenceStart(before text: String, droppingLast n: Int) -> Bool {
        isSentenceStart(text.dropLast(n))
    }
}

/// Fast loaders for the bundled word lists (byte scanning instead of line enumeration).
enum WordLists {
    /// words_en.txt -> [word: rank] (rank = order of first appearance).
    static func ranks(from data: Data) -> [String: Int] {
        var d: [String: Int] = [:]
        d.reserveCapacity(30_000)
        var i = 0
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var start = 0
            for j in 0...buf.count where j == buf.count || buf[j] == 10 {
                var end = j
                if end > start && buf[end - 1] == 13 { end -= 1 }
                if end > start {
                    let w = String(decoding: UnsafeRawBufferPointer(rebasing: buf[start..<end]), as: UTF8.self)
                    if d[w] == nil { d[w] = i; i += 1 }
                }
                start = j + 1
            }
        }
        return d
    }

    /// "word<TAB>next1 next2 next3" lines -> [word: [next]].
    static func table(from data: Data) -> [String: [String]] {
        var t: [String: [String]] = [:]
        t.reserveCapacity(9_000)
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var start = 0
            for j in 0...buf.count where j == buf.count || buf[j] == 10 {
                if j > start {
                    let line = String(decoding: UnsafeRawBufferPointer(rebasing: buf[start..<j]), as: UTF8.self)
                    if let tab = line.firstIndex(of: "\t") {
                        t[String(line[..<tab])] = line[line.index(after: tab)...].split(separator: " ").map(String.init)
                    }
                }
                start = j + 1
            }
        }
        return t
    }
}
