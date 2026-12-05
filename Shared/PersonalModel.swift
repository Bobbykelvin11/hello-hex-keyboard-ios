import Foundation

/// Personalized corrections: learned on this iPhone only (stored in the keyboard's own settings,
/// never sent anywhere). Words you keep typing become "yours" (never autocorrected, offered as
/// completions), corrections you undo twice stop happening, and suggestions you pick for a word
/// twice become its correction.
struct PersonalModel: Codable, Equatable {
    var typed: [String: Int] = [:]          // lowercased word -> times typed
    var rejected: [String: Int] = [:]       // typed word -> times a correction of it was undone
    var accepted: [String: [String: Int]] = [:]  // typed word -> chosen fix -> times

    static let learnAfter = 3               // a word typed 3 times (not in the word list) is learned
    static let blockAfter = 2               // a correction undone twice is never made again
    static let fixAfter = 2                 // a fix picked twice becomes the correction
    static let maxWords = 3000

    mutating func recordTyped(_ word: String) {
        let w = word.lowercased()
        guard w.count >= 2, w.count <= 30, w.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return }
        typed[w, default: 0] += 1
        if typed.count > PersonalModel.maxWords { trim() }
    }

    mutating func recordRejected(_ word: String) {
        rejected[word.lowercased(), default: 0] += 1
    }

    mutating func recordAccepted(_ word: String, fix: String) {
        let w = word.lowercased()
        guard w != fix.lowercased() else { return }
        accepted[w, default: [:]][fix, default: 0] += 1
    }

    /// Words autocorrect must leave alone: corrections undone `blockAfter` times, and unknown words
    /// you've typed `learnAfter` times (names, slang). `known` = is it in the built-in word list?
    func protectedWords(known: (String) -> Bool) -> Set<String> {
        var s = Set(rejected.filter { $0.value >= PersonalModel.blockAfter }.map(\.key))
        for (w, n) in typed where n >= PersonalModel.learnAfter && !known(w) { s.insert(w) }
        return s
    }

    /// Corrections you've picked yourself (word -> fix).
    var learnedFixes: [String: String] {
        var out: [String: String] = [:]
        for (w, fixes) in accepted {
            if let best = fixes.max(by: { $0.value < $1.value }), best.value >= PersonalModel.fixAfter, (rejected[w] ?? 0) < PersonalModel.blockAfter {
                out[w] = best.key
            }
        }
        return out
    }

    /// Your most-typed word starting with `prefix` (for completions), if you've used it enough.
    func completion(for prefix: String) -> String? {
        let p = prefix.lowercased()
        guard p.count >= 2 else { return nil }
        return typed.filter { $0.key.count > p.count && $0.key.hasPrefix(p) && $0.value >= PersonalModel.learnAfter }
            .max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key
    }

    private mutating func trim() {
        let keep = typed.sorted { $0.value > $1.value }.prefix(PersonalModel.maxWords * 3 / 4)
        typed = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }

    mutating func reset() { self = PersonalModel() }
}

