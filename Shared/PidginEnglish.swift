import Foundation

/// Voice Mode and Nigerian Pidgin helpers: recognition hints, ASR repair, and Clean English conversion.
enum VoiceMode: String, CaseIterable, Identifiable, Codable {
    case nigerian, cleanEnglish
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nigerian: return "Keep as said (voice only)"
        case .cleanEnglish: return "Clean English"
        }
    }
    /// Clean English is the default output; recognition still prefers en-NG for the accent.
    static let defaultMode: VoiceMode = .cleanEnglish
}

/// One user-edited voice correction ("heard" → "meant"), stored in Settings > My words.
struct VoiceCorrection: Codable, Equatable, Identifiable {
    var from: String
    var to: String
    var id: String { from.lowercased() + "→" + to.lowercased() }
}

enum PidginEnglish {
    static let cleanPrompt = "Rewrite this Nigerian English/Pidgin speech as clear, natural, correct standard English; keep meaning. Keep names, numbers and the speaker's intent. Never output Pidgin or broken English. Do not add commentary. Output only the rewritten English."

    /// Every written output (sparkle, menu tools, Auto Grammar, offline) must be standard English.
    static let standardEnglishRule = " Always write in clean, correct, standard English with proper grammar, spelling and punctuation. Never write Nigerian Pidgin, slang or broken English, even if the input is written in Pidgin or broken English: understand it, then answer or rewrite it in proper standard English. Do not copy Pidgin words such as dey, wetin, abeg, wahala, sabi, na, una, oya or sef."

    /// Last-line guard for written output: if Pidgin markers slip through, convert them to standard English.
    static func ensureStandard(_ text: String) -> String {
        guard looksLikePidgin(text) else { return text }
        let out = toStandardEnglish(text)
        return out.isEmpty ? text : out
    }

    /// Words that suggest the text is Pidgin (Auto Grammar should leave these sentences alone).
    static let markers: Set<String> = [
        "dey", "wetin", "abeg", "wahala", "sabi", "una", "oya", "shey", "abi", "sef", "sha",
        "comot", "waka", "japa", "pikin", "kampe", "wahala", "ehen", "ehn", "epp", "dem",
        "yarn", "na", "omo"
    ]

    static func looksLikePidgin(_ text: String) -> Bool {
        let ws = text.lowercased().split { !($0.isLetter) }.map(String.init)
        return ws.contains { markers.contains($0) }
    }

    /// Hints for SFSpeechRecognitionRequest.contextualStrings (Pidgin words and short phrases).
    static let contextualStrings: [String] = [
        "dey", "wetin", "abeg", "wahala", "sabi", "oya",
        "una", "na", "sef", "sha", "abi", "shey",
        "chop", "comot", "waka", "gist", "japa", "yarn",
        "pikin", "oga", "dem", "ehen", "ehn", "omo",
        "epp", "kampe", "wahala dey", "no wahala", "how far", "how you dey",
        "I dey kampe", "e be like say", "make we", "I go", "I don come", "I dey come",
        "e don do", "wetin dey happen", "abeg now", "I no sabi", "I dey fine", "where you dey",
        "una well", "no vex", "sharp sharp", "small small", "now now", "I dey house",
        "I dey work", "I dey road", "light don go", "network no dey", "I wan chop", "you don chop",
        "hope say", "na so", "na wa", "for where", "I dey feel you", "how body",
        "I dey alright", "make I", "you sabi", "e dey", "dem dey", "we dey",
        "you dey", "I don reach", "I never", "no be so", "e fine", "e plenty",
    ]

    /// Common speech-to-text mishearings repaired back into Pidgin, applied longest-first.
    static let repairs: [(String, String)] = [
        ("how you day", "how you dey"),
        ("how you they", "how you dey"),
        ("how you the", "how you dey"),
        ("I day come", "I dey come"),
        ("I they come", "I dey come"),
        ("I day fine", "I dey fine"),
        ("I they fine", "I dey fine"),
        ("I day okay", "I dey okay"),
        ("I day alright", "I dey alright"),
        ("I day go", "I dey go"),
        ("I day wait", "I dey wait"),
        ("I day house", "I dey house"),
        ("I day work", "I dey work"),
        ("I day road", "I dey road"),
        ("I day kampe", "I dey kampe"),
        ("I day campay", "I dey kampe"),
        ("I day camper", "I dey kampe"),
        ("you day", "you dey"),
        ("you they", "you dey"),
        ("we day", "we dey"),
        ("we they", "we dey"),
        ("they day", "dem dey"),
        ("them day", "dem dey"),
        ("them they", "dem dey"),
        ("dem day", "dem dey"),
        ("a day", "e dey"),
        ("he day", "e dey"),
        ("it day", "e dey"),
        ("wahala day", "wahala dey"),
        ("what in dey happen", "wetin dey happen"),
        ("what in they happen", "wetin dey happen"),
        ("what in happen", "wetin happen"),
        ("what in you", "wetin you"),
        ("what in", "wetin"),
        ("what thing", "wetin"),
        ("waiting dey", "wetin dey"),
        ("waiting happen", "wetin happen"),
        ("wetting", "wetin"),
        ("we teen", "wetin"),
        ("we tin", "wetin"),
        ("a bag now", "abeg now"),
        ("a bag", "abeg"),
        ("ah beg", "abeg"),
        ("a beg", "abeg"),
        ("I beg now", "abeg now"),
        ("war holla", "wahala"),
        ("wahallah", "wahala"),
        ("no war holla", "no wahala"),
        ("no wahallah", "no wahala"),
        ("o ya", "oya"),
        ("oh ya", "oya"),
        ("I done come", "I don come"),
        ("I done reach", "I don reach"),
        ("I done chop", "I don chop"),
        ("I done see", "I don see"),
        ("I done", "I don"),
        ("you done", "you don"),
        ("he done", "e don"),
        ("e done", "e don"),
        ("it done", "e don"),
        ("a done do", "e don do"),
        ("he done do", "e don do"),
        ("it done do", "e don do"),
        ("I no sadly", "I no sabi"),
        ("I know sadly", "I no sabi"),
        ("I no sorry", "I no sabi"),
        ("I no sari", "I no sabi"),
        ("come out", "comot"),
        ("come ot", "comot"),
        ("walker", "waka"),
        ("walka", "waka"),
        ("I day feel you", "I dey feel you"),
        ("a be like say", "e be like say"),
        ("he be like say", "e be like say"),
        ("it be like say", "e be like say"),
        ("light done go", "light don go"),
        ("light done come", "light don come"),
        ("rain day fall", "rain dey fall"),
        ("I want chop", "I wan chop"),
        ("I want go", "I wan go"),
        ("I want sleep", "I wan sleep"),
        ("how you day do", "how you dey do"),
        ("hope say you day alright", "hope say you dey alright"),
        ("I day coming", "I dey come"),
        ("seh", "shey"),
        ("shay", "shey"),
    ]

    /// Curated Pidgin → standard English map, applied longest-first after ASR repair.
    static let phrases: [(String, String)] = [
        ("hope say you dey alright", "I hope you're alright"),
        ("hope say you dey okay", "I hope you're okay"),
        ("hope you dey alright", "I hope you're alright"),
        ("hope you dey okay", "I hope you're okay"),
        ("how you dey do", "how are you doing"),
        ("how you dey", "how are you"),
        ("how body", "how are you"),
        ("how far now", "how's it going"),
        ("how far", "how's it going"),
        ("I dey kampe", "I'm good"),
        ("I dey just kampe", "I'm doing just fine"),
        ("I dey fine", "I'm fine"),
        ("I dey alright", "I'm alright"),
        ("I dey okay", "I'm okay"),
        ("I dey ok", "I'm okay"),
        ("we dey fine", "we're fine"),
        ("you dey fine", "you're fine"),
        ("una dey fine", "you all are fine"),
        ("wetin dey happen", "what's happening"),
        ("wetin dey go on", "what's going on"),
        ("wetin you dey do", "what are you doing"),
        ("wetin you wan", "what do you want"),
        ("wetin happen", "what happened"),
        ("wetin dey", "what's going on"),
        ("na wetin", "what is it"),
        ("which kain", "what kind of"),
        ("you dey hear me", "can you hear me"),
        ("where you dey", "where are you"),
        ("when you go come", "when will you come"),
        ("when you dey come", "when are you coming"),
        ("I dey come now", "I'm coming now"),
        ("I dey come", "I'm coming"),
        ("I go come", "I will come"),
        ("I go soon come", "I'll come soon"),
        ("I don come", "I'm here"),
        ("I dey go", "I'm going"),
        ("I wan go", "I want to go"),
        ("I go reach", "I'll get there"),
        ("I don reach", "I've arrived"),
        ("I never reach", "I haven't arrived yet"),
        ("I dey your area", "I'm in your area"),
        ("I go dey there", "I'll be there"),
        ("I dey on my way", "I'm on my way"),
        ("I dey waka", "I'm on my way"),
        ("I dey wait", "I'm waiting"),
        ("I dey house", "I'm at home"),
        ("I dey work", "I'm at work"),
        ("I dey road", "I'm on the way"),
        ("I dey market", "I'm at the market"),
        ("I dey sleep", "I'm sleeping"),
        ("I wan sleep", "I want to sleep"),
        ("I don wake", "I'm awake"),
        ("you don come", "you're here"),
        ("you don see", "have you seen"),
        ("you don hear", "have you heard"),
        ("you don chop", "have you eaten"),
        ("you don send", "have you sent it"),
        ("I don chop finish", "I've finished eating"),
        ("I don chop", "I've eaten"),
        ("I never chop", "I haven't eaten yet"),
        ("I wan chop", "I want to eat"),
        ("I dey chop", "I'm eating"),
        ("I dey hungry", "I'm hungry"),
        ("I hungry", "I'm hungry"),
        ("I dey thirsty", "I'm thirsty"),
        ("I wan drink", "I want to drink"),
        ("I go gist you", "I'll tell you"),
        ("you don hear the gist", "have you heard the news"),
        ("I dey yarn", "I'm talking"),
        ("no yarn", "don't talk"),
        ("I no sabi", "I don't know"),
        ("you no sabi", "you don't know"),
        ("I sabi", "I know"),
        ("you sabi", "you know"),
        ("e sabi", "they know"),
        ("I no dey", "I'm not"),
        ("I no go", "I won't"),
        ("I no fit", "I can't"),
        ("I no go fit", "I won't be able to"),
        ("I no get money", "I don't have money"),
        ("I no get", "I don't have"),
        ("I no hear", "I didn't hear"),
        ("I no think so", "I don't think so"),
        ("I get am", "I have it"),
        ("I don see am", "I've seen it"),
        ("you see am", "did you see it"),
        ("I go send am", "I'll send it"),
        ("I go check", "I'll check"),
        ("I go see", "I'll see"),
        ("I go try", "I'll try"),
        ("I go message you", "I'll message you"),
        ("I go call you", "I'll call you"),
        ("you go call me", "will you call me"),
        ("I go see you tomorrow", "I'll see you tomorrow"),
        ("make we go", "let's go"),
        ("make we see", "let's see"),
        ("make we talk", "let's talk"),
        ("make I see", "let me see"),
        ("make I check", "let me check"),
        ("make I know", "let me know"),
        ("make you", "please"),
        ("make we", "let's"),
        ("make I", "let me"),
        ("e be like say", "it seems that"),
        ("e be like", "it seems"),
        ("I think say", "I think that"),
        ("I tell you say", "I told you that"),
        ("e don do", "that's enough"),
        ("e don happen", "it has happened"),
        ("e don spoil", "it's ruined"),
        ("e no good", "it's not good"),
        ("e no go work", "it won't work"),
        ("e go work", "it will work"),
        ("e dey hard", "it's difficult"),
        ("e hard", "it's hard"),
        ("e easy", "it's easy"),
        ("e good", "it's good"),
        ("e fine", "it's fine"),
        ("e plenty", "there's a lot"),
        ("e hot", "it's hot"),
        ("e cold", "it's cold"),
        ("e be so", "that's how it is"),
        ("na so", "that's how it is"),
        ("na him", "that's it"),
        ("na true", "that's true"),
        ("na lie", "that's a lie"),
        ("no be so", "that's not so"),
        ("no be me", "it's not me"),
        ("no wahala", "no problem"),
        ("e no get wahala", "there's no problem"),
        ("wahala dey", "there's a problem"),
        ("no vex", "sorry"),
        ("abeg now", "please"),
        ("abeg", "please"),
        ("I beg", "please"),
        ("una well", "take care"),
        ("una dey", "you all are"),
        ("una see", "you all see"),
        ("I dey feel you", "I understand you"),
        ("I hear you", "I hear you"),
        ("talk true", "tell the truth"),
        ("for where", "no way"),
        ("I need epp", "I need help"),
        ("sharp sharp", "quickly"),
        ("now now", "right now"),
        ("small small", "gradually"),
        ("no be small", "it's not a small thing"),
        ("wait first", "wait a moment"),
        ("come now", "come now"),
        ("leave am", "leave it"),
        ("carry am", "take it"),
        ("bring am", "bring it"),
        ("drop am", "drop it"),
        ("charge am", "charge it"),
        ("off it", "turn it off"),
        ("on it", "turn it on"),
        ("light don go", "the power is out"),
        ("light don come", "the power is back"),
        ("network no dey", "there's no network"),
        ("my battery don go", "my battery is dead"),
        ("traffic dey", "there's traffic"),
        ("rain dey fall", "it's raining"),
        ("sun dey shine", "the sun is shining"),
        ("belly full", "I'm full"),
        ("I wan japa", "I want to leave"),
        ("as e dey go", "as things are going"),
        ("I dey kampe sha", "I'm fine anyway"),
        ("you too much", "you're too much"),
        ("e shock me", "it shocked me"),
        ("I don tire", "I'm tired"),
        ("I dey tire", "I'm getting tired"),
        ("I wan rest", "I want to rest"),
        ("we go see", "we'll see"),
        ("we go talk", "we'll talk"),
        ("I go drop you", "I'll drop you off"),
        ("you don reach", "have you arrived"),
        ("e remain", "it's left"),
        ("how much e be", "how much is it"),
        ("e cost", "it's expensive"),
        ("e cheap", "it's cheap"),
        ("I no get change", "I don't have change"),
        ("hold am", "hold it"),
        ("look am", "look at it"),
        ("hear am", "hear it"),
        ("use am", "use it"),
        ("do am", "do it"),
        ("try am", "try it"),
        ("pack your load", "pack your things"),
        ("I dey come sha", "I'm coming anyway"),
        ("no dey worry", "don't worry"),
        ("no worry", "don't worry"),
        ("God go help us", "God will help us"),
        ("e go better", "it will get better"),
        ("na wa", "wow"),
        ("na wa o", "wow"),
        ("omo", "man"),
        ("wetin", "what"),
        ("wahala", "trouble"),
        ("sabi", "know"),
        ("una", "you all"),
        ("comot", "leave"),
        ("waka", "go"),
        ("chop", "eat"),
        ("gist", "the news"),
        ("yarn", "talk"),
        ("japa", "leave"),
        ("oya", "come on"),
        ("shey", "right"),
        ("abi", "right"),
        ("sef", "even"),
        ("sha", "anyway"),
        ("ehen", "oh"),
        ("ehn", "oh"),
        ("epp", "help"),
        ("dem", "they"),
        ("pikin", "child"),
        ("oga", "boss"),
        ("I dey", "I am"),
        ("you dey", "you are"),
        ("we dey", "we are"),
        ("dem dey", "they are"),
        ("they dey", "they are"),
        ("e dey", "it is"),
        ("una go", "you all will"),
        ("I go", "I will"),
        ("you go", "you will"),
        ("we go", "we will"),
        ("e go", "it will"),
        ("I don", "I have"),
        ("you don", "you have"),
        ("we don", "we have"),
        ("e don", "it has"),
        ("I wan", "I want to"),
        ("you wan", "you want to"),
        ("I fit", "I can"),
        ("you fit", "you can"),
        ("e fit", "it can"),
        ("I never", "I haven't yet"),
        ("you never", "you haven't yet"),
        ("no dey", "don't"),
        ("wetin be", "what is"),
        ("na wetin be", "what is"),
        ("who be", "who is"),
        ("where dey", "where is"),
        ("e be", "it is"),
        ("na me", "it's me"),
        ("na you", "it's you"),
        ("na dem", "it's them"),
        ("my guy", "my friend"),
        ("this guy", "this person"),
        ("dat one", "that one"),
        ("dis one", "this one"),
        ("that kain", "that kind of"),
        ("this kain", "this kind of"),
        ("kain", "kind of"),
        ("plenty", "a lot"),
        ("soft", "take it easy"),
        ("later later", "later"),
        ("I go message", "I'll message"),
        ("e no easy", "it's not easy"),
        ("I dey find", "I'm looking for"),
        ("you dey find", "you're looking for"),
        ("I don find", "I've found"),
        ("e no dey", "it's not there"),
        ("money no dey", "there's no money"),
        ("time no dey", "there's no time"),
        ("chance no dey", "there's no chance"),
        ("I go handle am", "I'll handle it"),
        ("no dread", "don't worry"),
        ("I dey rush", "I'm in a rush"),
        ("I go run", "I'll run"),
        ("you too dey do", "you keep doing that"),
        ("e dey pain me", "it hurts me"),
        ("my head dey pain me", "I have a headache"),
        ("belle dey pain me", "my stomach hurts"),
        ("I wan settle", "I want to pay"),
        ("I go pay", "I'll pay"),
        ("you go pay", "you'll pay"),
        ("e far", "it's far"),
        ("e near", "it's near"),
        ("I dey close", "I'm close"),
        ("I almost reach", "I'm almost there"),
    ]

    /// Repair recognizer mistakes, then apply the user's My words list. Does not translate to standard English.
    static func repair(_ raw: String, custom: [VoiceCorrection] = []) -> String {
        var t = raw
        t = apply(t, pairs: custom.map { ($0.from, $0.to) })
        t = apply(t, pairs: repairs)
        return t
    }

    /// Repair, then convert Pidgin to clear standard English (offline). Custom pairs are applied first.
    static func toStandardEnglish(_ raw: String, custom: [VoiceCorrection] = []) -> String {
        var t = repair(raw, custom: custom)
        t = apply(t, pairs: phrases)
        t = tidy(t)
        return t
    }

    /// Combine Pidgin hints, the user's My words (the "from" side), and personal dictionary words.
    static func recognizerHints(custom: [VoiceCorrection], personal: [String]) -> [String] {
        // Apple works best with up to ~100 hints: your own words first (up to 60), then the Pidgin list.
        var seen = Set<String>()
        var out: [String] = []
        func add(_ list: [String], upTo limit: Int) {
            for w in list where out.count < limit {
                let t = w.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty, t.count <= 40 else { continue }
                if seen.insert(t.lowercased()).inserted { out.append(t) }
            }
        }
        add(custom.map(\.from) + personal, upTo: 60)
        add(contextualStrings, upTo: 100)
        return out
    }

    static func apply(_ text: String, pairs: [(String, String)]) -> String {
        let sorted = pairs.filter { !$0.0.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.0.count != $1.0.count ? $0.0.count > $1.0.count : $0.0.lowercased() < $1.0.lowercased() }
        var t = text
        for (from, to) in sorted {
            t = replacePhrase(t, from, to)
        }
        return t
    }

    static func replacePhrase(_ text: String, _ from: String, _ to: String) -> String {
        let pat = "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: from) + "(?![A-Za-z0-9])"
        guard let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { return text }
        var t = text
        let ms = re.matches(in: t, range: NSRange(location: 0, length: (t as NSString).length))
        for m in ms.reversed() {
            let orig = (t as NSString).substring(with: m.range)
            t = (t as NSString).replacingCharacters(in: m.range, with: matchCase(to, like: orig))
        }
        return t
    }

    static func matchCase(_ replacement: String, like original: String) -> String {
        if original == original.uppercased(), original.count > 1 { return replacement.uppercased() }
        if let f = original.first, f.isUppercase {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        return replacement
    }

    static func tidy(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: "[ \t]{2,}", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[ \t]+([,.!?;:])", with: "$1", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = t.firstIndex(where: { $0.isLetter }), t[i].isLowercase {
            t.replaceSubrange(i...i, with: String(t[i]).uppercased())
        }
        return t
    }
}
