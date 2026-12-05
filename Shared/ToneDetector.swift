import Foundation

struct ToneResult: Equatable {
    let label: String
    let emoji: String
    /// Suggested opposite tone action to offer, if any.
    let suggestion: WriteAction?
}

/// Lightweight, offline tone detector ("Sounds: Friendly 😊").
enum ToneDetector {
    private static let lists: [(String, String, WriteAction?, [String])] = [
        ("Frustrated", "😤", .friendly, ["annoyed", "ridiculous", "unacceptable", "angry", "frustrated", "still haven't", "why haven't", "fed up", "sick of", "wtf", "seriously?", "again?!", "terrible service"]),
        ("Apologetic", "😔", .confident, ["sorry", "apologize", "apologies", "my bad", "my fault", "unfortunately", "regret"]),
        ("Urgent", "⏰", .friendly, ["asap", "urgent", "urgently", "immediately", "right now", "as soon as possible", "deadline", "today!", "by eod", "time-sensitive"]),
        ("Tentative", "🤔", .confident, ["maybe", "perhaps", "i think", "i guess", "sort of", "kind of", "hopefully", "not sure", "possibly", "might", "i feel like", "just wondering", "if that's ok"]),
        ("Formal", "🎩", .casual, ["dear", "regards", "sincerely", "please find", "kindly", "furthermore", "therefore", "however", "would like to", "request", "accordingly", "pursuant", "at your earliest convenience"]),
        ("Casual", "😎", .professional, ["lol", "haha", "gonna", "wanna", "gotta", "yeah", "hey", "cool", "dude", "bro", "omg", "btw", "lmao", "nah", "yep", "kinda", "sup"]),
        ("Confident", "💪", nil, ["will", "definitely", "certainly", "i'm sure", "i am confident", "clearly", "absolutely", "i know", "guaranteed", "without a doubt", "let's do"]),
        ("Friendly", "😊", nil, ["thanks", "thank you", "appreciate", "glad", "happy", "love", "great", "awesome", "hope you", "excited", "wonderful", "cheers", "have a nice", "take care"]),
    ]

    static func detect(_ text: String) -> ToneResult? {
        let t = " " + text.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        let words = t.split(whereSeparator: { $0.isWhitespace }).count
        guard words >= 4 else { return nil }
        var best: (String, String, WriteAction?, Double)?
        for (label, emoji, sug, keys) in lists {
            var score = 0.0
            for k in keys {
                var searchRange = t.startIndex..<t.endIndex
                while let r = t.range(of: k, options: [], range: searchRange) {
                    let before = r.lowerBound > t.startIndex ? t[t.index(before: r.lowerBound)] : " "
                    let after = r.upperBound < t.endIndex ? t[r.upperBound] : " "
                    if !before.isLetter && !after.isLetter { score += 1 }
                    searchRange = r.upperBound..<t.endIndex
                }
            }
            if label == "Friendly" {
                score += Double(t.filter { $0 == "!" }.count) * 0.5
                score += Double(text.unicodeScalars.filter { $0.properties.isEmojiPresentation }.count) * 0.7
            }
            if label == "Urgent" && t.contains("!!") { score += 1 }
            if label == "Frustrated" && (t.contains("?!") || t.contains("!!!")) { score += 1 }
            if score > 0 && (best == nil || score > best!.3) { best = (label, emoji, sug, score) }
        }
        if let b = best { return ToneResult(label: b.0, emoji: b.1, suggestion: b.2) }
        return words >= 8 ? ToneResult(label: "Neutral", emoji: "😐", suggestion: .friendly) : nil
    }
}
