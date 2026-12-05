import Foundation

/// On-device memory of how the user speaks (Nigerian English and Pidgin).
/// Kept in the keyboard/app container (App Group file when the two can share).
struct VoiceMemory: Codable, Equatable {
    var words: [String] = []
    var corrections: [VoiceCorrection] = []
    /// Lowercased phrase → how often it has been used or confirmed.
    var phrases: [String: Int] = [:]

    /// Record words and short phrases from something the user said or kept.
    mutating func noteUsed(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else { return }
        for w in tokens(t) where w.count >= 3 && !Self.stop.contains(w) {
            if !words.contains(where: { $0.lowercased() == w }) {
                words.append(w)
            }
        }
        if words.count > 200 { words = Array(words.suffix(200)) }
        for p in ngrams(tokens(t), minLength: 2, maxLength: 4) {
            phrases[p, default: 0] += 1
        }
        if phrases.count > 400 {
            let keep = phrases.sorted { $0.value > $1.value }.prefix(300)
            phrases = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }

    /// Record an after-the-fact edit of a just-inserted transcript.
    mutating func noteCorrection(from: String, to: String) {
        let a = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !b.isEmpty, a != b, a.count < 400, b.count < 400 else { return }
        corrections.removeAll { $0.from.compare(a, options: [.caseInsensitive]) == .orderedSame }
        corrections.insert(VoiceCorrection(from: a, to: b), at: 0)
        if corrections.count > 80 { corrections = Array(corrections.prefix(80)) }
        noteUsed(b)
    }

    func frequentPhrases(minCount: Int = 2, limit: Int = 25) -> [String] {
        phrases.filter { $0.value >= minCount && $0.key.split(separator: " ").count >= 2 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map(\.key)
    }

    /// Short examples of the user's voice, for AI prompts.
    func styleExamples(limit: Int = 6) -> [String] {
        var out: [String] = []
        for p in frequentPhrases(minCount: 2, limit: limit) {
            if out.count >= limit { break }
            out.append(p)
        }
        for c in corrections.prefix(limit) where out.count < limit {
            out.append(c.to)
        }
        return out
    }

    func hintStrings() -> [String] {
        Array((words + frequentPhrases(minCount: 1, limit: 40) + corrections.flatMap { [$0.from, $0.to] }).prefix(80))
    }

    var isEmpty: Bool { words.isEmpty && corrections.isEmpty && phrases.isEmpty }

    private func tokens(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0 == "'" || $0 == "’") }.map(String.init).filter { !$0.isEmpty }
    }

    private func ngrams(_ words: [String], minLength: Int, maxLength: Int) -> [String] {
        guard words.count >= minLength else { return [] }
        var out: [String] = []
        let upper = Swift.min(maxLength, words.count)
        for n in minLength...upper {
            if words.count < n { break }
            for i in 0...(words.count - n) {
                out.append(words[i..<(i + n)].joined(separator: " "))
            }
        }
        return out
    }

    private static let stop: Set<String> = [
        "the", "and", "for", "you", "that", "this", "with", "have", "was", "are", "but", "not",
        "your", "from", "they", "will", "just", "about", "what", "when", "it's", "its"
    ]
}

enum VoiceMemoryStore {
    static let fileName = "VoiceMemory.json"

    static func fileURL(groupID: String?) -> URL {
        #if os(iOS)
        if let g = groupID, let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) {
            return root.appendingPathComponent(fileName)
        }
        #endif
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let base = root.appendingPathComponent("HelloHex", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(fileName)
    }

    static func load(groupID: String?, defaults: UserDefaults) -> VoiceMemory {
        let urls = [fileURL(groupID: groupID)]
        for u in urls {
            if let d = try? Data(contentsOf: u), let m = try? JSONDecoder().decode(VoiceMemory.self, from: d) {
                return m
            }
        }
        if let d = defaults.data(forKey: "voiceMemory"), let m = try? JSONDecoder().decode(VoiceMemory.self, from: d) {
            return m
        }
        return VoiceMemory()
    }

    static func save(_ memory: VoiceMemory, groupID: String?, defaults: UserDefaults) {
        let data = try? JSONEncoder().encode(memory)
        if let data {
            defaults.set(data, forKey: "voiceMemory")
            try? data.write(to: fileURL(groupID: groupID), options: .atomic)
        }
    }
}
