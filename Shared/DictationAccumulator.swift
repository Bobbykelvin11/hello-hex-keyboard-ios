import Foundation

/// Keeps everything said during one voice-typing session until Done/Cancel.
///
/// Apple's recognizer often *restarts* its transcription after a pause (iOS 17/18+): the next
/// partial result only contains the new words, or comes back empty. Recognition tasks are also
/// restarted by us (50 s limit, errors, isFinal after silence). Each of those would wipe the text
/// if we just displayed the latest result, so:
/// - every segment keeps its best (longest/latest-revision) partial,
/// - a partial that suddenly shrinks to something unrelated means a new segment started, so the
///   previous one is committed first,
/// - empty partials are ignored,
/// - endSegment() (isFinal, task restart, error) commits the segment.
struct DictationAccumulator: Equatable {
    private(set) var committed = ""
    private(set) var segment = ""

    /// committed + current partial, what the panel shows and what Done inserts.
    var text: String { Self.merge(committed, segment) }
    var isEmpty: Bool { text.isEmpty }

    static func join(_ a: String, _ b: String) -> String {
        let x = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let y = b.trimmingCharacters(in: .whitespacesAndNewlines)
        if x.isEmpty { return y }
        if y.isEmpty { return x }
        return x + " " + y
    }

    private static func norm(_ w: Substring) -> String {
        String(w.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" })
    }

    /// Joins two pieces, dropping words repeated across the boundary
    /// ("…see you at the" + "at the station" -> "…see you at the station").
    /// Only overlaps of 2+ words are removed, so a deliberate "no no" stays.
    static func merge(_ a: String, _ b: String) -> String {
        let at = a.split(whereSeparator: { $0.isWhitespace })
        let bt = b.split(whereSeparator: { $0.isWhitespace })
        guard at.count >= 2, bt.count >= 2 else { return join(a, b) }
        let an = at.map(norm), bn = bt.map(norm)
        var k = min(8, an.count, bn.count)
        while k >= 2 {
            if Array(an.suffix(k)) == Array(bn.prefix(k)) {
                return join(a, bt.dropFirst(k).joined(separator: " "))
            }
            k -= 1
        }
        return join(a, b)
    }

    private static func commonPrefix(_ a: String, _ b: String) -> Int {
        zip(a.lowercased(), b.lowercased()).prefix(while: { $0 == $1 }).count
    }

    /// Is `new` a revision of the current segment (same utterance), rather than a fresh one?
    private func isRevision(_ new: String) -> Bool {
        if new.count >= segment.count { return true }
        // same start and not drastically shorter -> the recognizer just revised the words
        return Self.commonPrefix(segment, new) >= min(3, new.count) && new.count * 2 >= segment.count
    }

    /// A partial (or final) transcription for the current recognition segment.
    mutating func partial(_ raw: String) {
        let new = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { return }              // silence: keep what we have
        if segment.isEmpty || isRevision(new) {
            segment = new
        } else {
            // recognizer restarted its transcript after a pause: keep the old words
            committed = Self.merge(committed, segment)
            segment = new
        }
    }

    /// The current segment ended (isFinal, task restart or error): commit its best text.
    mutating func endSegment(final raw: String? = nil) {
        if let f = raw { partial(f) }
        committed = Self.merge(committed, segment)
        segment = ""
    }

    mutating func reset() {
        committed = ""
        segment = ""
    }
}
