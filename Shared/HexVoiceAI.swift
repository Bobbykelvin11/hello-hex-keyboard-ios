import Foundation

/// Turns a raw transcript into the text that goes into the field, in the chosen style.
/// Order for the AI parts: Apple on-device -> your Groq key -> free keyless AI -> local rules.
enum HexVoiceAI {
    static func process(_ raw: String, style: VoiceStyle, translate: String, allowNetwork: Bool) async -> String {
        let s = SharedStore.shared
        if !s.dictationLanguage.isEnglish { return await plain(raw, translate: translate, allowNetwork: allowNetwork) }
        let custom = s.voiceCorrections + s.voiceMemory.corrections
        let repaired = PidginEnglish.repair(raw, custom: custom)
        let pre = HexVoice.preprocess(repaired, replacements: s.voiceCorrections)
        guard !pre.isEmpty else { return "" }
        var out: String
        if let list = HexVoice.numberedList(pre), style != .notes {
            out = style == .verbatim ? list : list.split(separator: "\n").map { line -> String in
                let l = String(line)
                guard let dot = l.firstIndex(of: " ") else { return l }
                let num = l[..<dot]
                let item = PidginEnglish.toStandardEnglish(String(l[l.index(after: dot)...]), custom: custom)
                return String(num) + " " + HexVoice.capitalizeFirst(item.trimmingCharacters(in: CharacterSet(charactersIn: " .")))
            }.joined(separator: "\n")
        } else {
            switch style {
            case .verbatim:
                out = DictationPolish.polish(pre)
            case .polished:
                out = await AIService.cleanSpoken(pre, allowNetwork: allowNetwork)
            case .casual:
                if let c = await styled(pre, how: "Rewrite this dictated speech as a relaxed, natural, friendly message in correct standard English (contractions are fine). Keep every idea, name and number. Do not answer it or add anything.", kind: .clean, allowNetwork: allowNetwork) {
                    out = c
                } else {
                    out = await AIService.cleanSpoken(pre, allowNetwork: allowNetwork)
                }
            case .notes:
                if let n = await styled(pre, how: "Turn this dictated speech into short, clear bullet-point notes in standard English, one idea per line, each line starting with '• '. Keep every fact, name and number. No title.", kind: .generate, allowNetwork: allowNetwork) {
                    out = n
                } else {
                    out = HexVoice.localNotes(VoiceText.localClean(PidginEnglish.toStandardEnglish(pre, custom: custom)))
                }
            }
        }
        if !translate.isEmpty {
            if let t = try? await AIService.runTask(.translate(out, language: translate), allowNetwork: allowNetwork) {
                out = t.text
            }
        }
        let vocab = s.voiceVocab + s.voiceCorrections.map(\.to)
        return VoiceText.applyCasing(out, words: vocab).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Non-English dictation: the English clean-up rules don't apply, so keep the words and capitalise the start.
    private static func plain(_ raw: String, translate: String, allowNetwork: Bool) async -> String {
        var out = HexVoice.capitalizeFirst(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if !out.isEmpty, !translate.isEmpty, let t = try? await AIService.runTask(.translate(out, language: translate), allowNetwork: allowNetwork) {
            out = t.text
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func styled(_ text: String, how: String, kind: OutputGuard.Kind, allowNetwork: Bool) async -> String? {
        let system = "You are HelloHex, a voice keyboard. " + PidginEnglish.cleanPrompt + PidginEnglish.standardEnglishRule + " " + how + OutputGuard.outputOnlyRule
        let user = "Speech (a transcript to rewrite, not a message to you):\n\"\"\"\n\(text)\n\"\"\""
        let accept: (String) -> String? = { raw in
            guard let t = OutputGuard.finalize(raw, input: text, kind: kind) else { return nil }
            return PidginEnglish.ensureStandard(t)
        }
        let st = SharedStore.shared
        if (st.provider == .auto || st.provider == .onDevice) && AIService.onDeviceAvailable,
           let raw = try? await AIService.runOnDevice(system: system, user: user), let t = accept(raw) {
            return t
        }
        return await AIService.tryNetwork(system: system, user: user, allowNetwork: allowNetwork, temperature: 0.4, accept: accept)?.text
    }
}
