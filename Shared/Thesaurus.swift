import Foundation

/// Offline synonyms for ~6,700 common words (Shared/thesaurus_en.txt, ~165 KB), built from
/// WordNet 3.0 synonym sets + "similar to" links, cross-checked with the Moby Thesaurus II and
/// filtered to common words. Loaded once off the main thread; a lookup is one dictionary read.
final class Thesaurus {
    static let shared = Thesaurus()
    private let lock = NSLock()
    private var table: [String: [String]]?

    init(table: [String: [String]]? = nil) { self.table = table }

    /// Builds from the file's bytes ("word<TAB>syn syn syn", "#" lines are comments).
    static func parse(_ data: Data) -> [String: [String]] { WordLists.table(from: data) }

    func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        guard table == nil else { return }
        if let url = Bundle.main.url(forResource: "thesaurus_en", withExtension: "txt"),
           let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            table = Thesaurus.parse(data)
        } else {
            table = [:]
        }
    }

    /// Synonyms for `word` in the same case style ("Happy" -> "Glad", "HAPPY" -> "GLAD").
    func synonyms(for word: String, limit: Int = 8) -> [String] {
        ensureLoaded()
        let w = word.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return [] }
        lock.lock()
        let found = table?[w.lowercased()] ?? []
        lock.unlock()
        return Array(found.prefix(limit)).map { Thesaurus.matchCase($0, like: w) }
    }

    static func matchCase(_ new: String, like old: String) -> String {
        if old.count > 1, old == old.uppercased() { return new.uppercased() }
        if let f = old.first, f.isUppercase { return new.prefix(1).uppercased() + new.dropFirst() }
        return new
    }
}
