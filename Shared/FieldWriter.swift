import Foundation

/// The minimal text-field surface a keyboard sees (UITextDocumentProxy in the app, a fake in tests).
protocol FieldTextProxy: AnyObject {
    var beforeText: String? { get }
    var afterText: String? { get }
    func moveCaret(by utf16Offset: Int)
    func deleteOne()
    func insert(_ text: String)
}

/// Every AI result REPLACES the whole field text: move to the end, delete everything, then insert.
enum FieldWriter {
    /// Hard cap on deleteBackward calls so a misbehaving host can never hang the keyboard.
    static let deleteCap = 20_000

    /// Moves the caret to the end of the field (a few passes, the host only shows a window).
    static func moveToEnd(_ p: FieldTextProxy) {
        for _ in 0..<60 {
            let after = p.afterText ?? ""
            if after.isEmpty { return }
            p.moveCaret(by: after.utf16.count)
            if (p.afterText ?? "") == after { return }   // host did not move
        }
    }

    /// Deletes every character in the field. Returns true when both contexts end up empty.
    @discardableResult
    static func clearAll(_ p: FieldTextProxy, cap: Int = deleteCap) -> Bool {
        moveToEnd(p)
        var deleted = 0
        var stalls = 0
        while deleted < cap {
            let before = p.beforeText ?? ""
            let after = p.afterText ?? ""
            if before.isEmpty && after.isEmpty { return true }
            if before.isEmpty {
                // Text remains after the caret: hop to the end and keep deleting.
                p.moveCaret(by: after.utf16.count)
                if (p.beforeText ?? "").isEmpty { stalls += 1; if stalls > 3 { return false } }
                continue
            }
            let n = min(before.count, cap - deleted)
            for _ in 0..<n { p.deleteOne() }
            deleted += n
            if (p.beforeText ?? "") == before { stalls += 1; if stalls > 3 { return false } } else { stalls = 0 }
        }
        let b = p.beforeText ?? "", a = p.afterText ?? ""
        return b.isEmpty && a.isEmpty
    }

    /// Clears the field, then inserts `text`. The original is never kept beside the result.
    static func replaceAll(_ p: FieldTextProxy, with text: String, cap: Int = deleteCap) {
        clearAll(p, cap: cap)
        if !text.isEmpty { p.insert(text) }
    }

    /// Voice cleanup: swap the raw spoken words for the cleaned text inside the full field text.
    static func substitute(in field: String, raw: String, cleaned: String) -> String? {
        guard !raw.isEmpty, let r = field.range(of: raw, options: .backwards) else { return nil }
        var f = field
        f.replaceSubrange(r, with: cleaned)
        return f
    }

    /// Typical iOS keyboard context windows. A hit means we are probably not seeing the whole field.
    static let windowCaps: Set<Int> = [50, 64, 75, 100, 128, 150, 160, 200, 256, 500, 512, 800, 1024]

    static func looksTruncated(before: String, after: String) -> Bool {
        if windowCaps.contains(before.count) || windowCaps.contains(after.count) { return true }
        if windowCaps.contains(before.utf16.count) || windowCaps.contains(after.utf16.count) { return true }
        // Hosts often cap around 100 characters; walk whenever a side is long enough to be clipped.
        if before.count >= 80 || after.count >= 80 { return true }
        return false
    }

    /// Read the whole field. Uses before+after when they look complete; otherwise walks the caret
    /// to the start, collects every window to the end, then puts the caret back.
    /// Never concatenates overlapping windows (that used to duplicate the text).
    static func readAll(_ p: FieldTextProxy, restoreCaret: Bool = true) -> String {
        let before = p.beforeText ?? ""
        let after = p.afterText ?? ""
        if !looksTruncated(before: before, after: after) { return before + after }
        var movedBack = 0
        for _ in 0..<80 {
            let b = p.beforeText ?? ""
            if b.isEmpty { break }
            let n = b.utf16.count
            if n == 0 { break }
            p.moveCaret(by: -n)
            let now = p.beforeText ?? ""
            if now == b { break }
            movedBack += n
        }
        let leftover = p.beforeText ?? ""
        var parts: [String] = []
        for _ in 0..<80 {
            let a = p.afterText ?? ""
            if a.isEmpty { break }
            let n = a.utf16.count
            if n == 0 { break }
            parts.append(a)
            p.moveCaret(by: n)
            if (p.afterText ?? "") == a { break }
        }
        let text = leftover + parts.joined()
        if restoreCaret {
            let origin = leftover.utf16.count + movedBack
            let end = text.utf16.count
            let delta = origin - end
            if delta != 0 { p.moveCaret(by: delta) }
        }
        return text
    }
}
