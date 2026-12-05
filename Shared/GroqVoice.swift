import Foundation

/// Network side of Whisper voice typing: the URLSession uploader, the Groq chat polish, and the glue
/// (recording -> chunks -> Whisper -> Grok-style polish). Used by the keyboard and the app.
/// Nothing here runs unless the user has saved their own gsk_ key; the pure parts are unit-tested with a mock.

struct URLSessionUploader: AudioUploading {
    var session: URLSession = .shared
    func upload(_ request: URLRequest, bodyFile: URL) async throws -> (Data, HTTPURLResponse) {
        let (data, resp) = try await session.upload(for: request, fromFile: bodyFile)
        guard let http = resp as? HTTPURLResponse else { throw GroqSpeechError.network("No HTTP response") }
        return (data, http)
    }
}

/// Groq chat (llama-3.3-70b-versatile, then llama-3.1-8b-instant) with the user's gsk_ key.
enum GroqChat {
    static let endpoint = URL(string: "https://api.groq.com/openai/v1/chat/completions")!
    static let primary = "llama-3.3-70b-versatile"
    static let fallback = "llama-3.1-8b-instant"

    static func complete(system: String, user: String, key: String, temperature: Double = 0.2) async throws -> String {
        do {
            return try await send(model: primary, system: system, user: user, key: key, temperature: temperature)
        } catch {
            if case GroqSpeechError.badKey = error { throw error }
            return try await send(model: fallback, system: system, user: user, key: key, temperature: temperature)
        }
    }

    private static func send(model: String, system: String, user: String, key: String, temperature: Double) async throws -> String {
        var attempt = 0
        while true {
            var req = URLRequest(url: endpoint, timeoutInterval: 60)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = ["model": model, "temperature": temperature,
                                       "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let data: Data, http: HTTPURLResponse
            do {
                let (d, r) = try await URLSession.shared.data(for: req)
                data = d
                guard let h = r as? HTTPURLResponse else { throw GroqSpeechError.network("No HTTP response") }
                http = h
            } catch let e as GroqSpeechError { throw e } catch { throw GroqSpeechError.network((error as NSError).localizedDescription) }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if http.statusCode == 200,
               let content = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String {
                return content
            }
            if http.statusCode == 401 { throw GroqSpeechError.badKey }
            if (http.statusCode == 429 || http.statusCode >= 500), attempt == 0 {
                attempt += 1
                let wait = Double(http.value(forHTTPHeaderField: "retry-after") ?? "") ?? 1.5
                try? await Task.sleep(nanoseconds: UInt64(min(6, max(1, wait)) * 1_000_000_000))
                continue
            }
            throw http.statusCode == 429 ? GroqSpeechError.rateLimited : GroqSpeechError.server(http.statusCode, ((json?["error"] as? [String: Any])?["message"] as? String) ?? "")
        }
    }
}

enum GroqVoice {
    struct Transcript { var text: String; var model: String; var chunks: Int }

    /// Recording on disk -> (chunked) WAV files -> Whisper, in order. Temp files are always removed.
    static func transcribe(_ recording: PCMRecording, store: SharedStore = .shared,
                           progress: ((Int, Int) -> Void)? = nil) async throws -> Transcript {
        let files = try recording.chunkFiles()
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        let vocab = store.voiceVocab + store.voiceCorrections.map(\.to)
        let opts = GroqSpeech.Options(key: store.groqKey, language: store.whisperLanguage, vocab: vocab)
        let r = try await GroqSpeech.transcribe(chunks: files, options: opts, uploader: URLSessionUploader(), progress: progress)
        return Transcript(text: r.text, model: r.model, chunks: r.chunks)
    }

    /// One WAV file (the app's recordings) -> Whisper. nil when it is over the free tier's 25 MB (no chunking from a file).
    static func transcribe(file: URL, store: SharedStore = .shared) async throws -> Transcript? {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int) ?? 0
        guard size > 0, size <= 24_000_000 else { return nil }
        let vocab = store.voiceVocab + store.voiceCorrections.map(\.to)
        let opts = GroqSpeech.Options(key: store.groqKey, language: store.whisperLanguage, vocab: vocab)
        let r = try await GroqSpeech.transcribe(chunks: [file], options: opts, uploader: URLSessionUploader())
        return Transcript(text: r.text, model: r.model, chunks: 1)
    }
}

extension HexVoiceAI {
    /// Grok-style polish of a Whisper transcript with the user's Groq chat models. Returns nil when it can't be done
    /// (style "As said", no key, offline, rate limit, or the answer failed the output guard), so the caller can
    /// use the normal engine chain (Apple on-device AI, then local rules) on the same text.
    static func polishSpeech(_ raw: String, style: VoiceStyle, translate: String) async -> String? {
        let s = SharedStore.shared
        guard style != .verbatim, s.hasGroqKey else { return nil }
        let custom = s.voiceCorrections + s.voiceMemory.corrections
        let pre = HexVoice.preprocess(PidginEnglish.repair(raw, custom: custom), replacements: s.voiceCorrections)
        guard !pre.isEmpty else { return nil }
        let system = GrokPolish.system(style: style, translate: translate, outputRule: OutputGuard.outputOnlyRule)
        let parts = GrokPolish.split(pre, maxWords: 600)
        var done: [String] = []
        for (i, part) in parts.enumerated() {
            guard let answer = try? await GroqChat.complete(system: system, user: GrokPolish.user(part, part: i + 1, of: parts.count),
                                                            key: s.groqKey, temperature: 0.2),
                  let t = OutputGuard.finalize(answer, input: part, kind: translate.isEmpty ? OutputGuard.Kind.polish : OutputGuard.Kind.translate) else { return nil }
            done.append(PidginEnglish.ensureStandard(t))
        }
        let vocab = s.voiceVocab + s.voiceCorrections.map(\.to)
        let out = VoiceText.applyCasing(GrokPolish.join(done, style: style), words: vocab).trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }

    /// Whisper transcript -> final text: Groq polish first, then the regular chain.
    static func finishWhisper(_ raw: String, style: VoiceStyle, translate: String, allowNetwork: Bool) async -> (text: String, polished: Bool) {
        if allowNetwork, let t = await polishSpeech(raw, style: style, translate: translate) { return (t, true) }
        return (await process(raw, style: style, translate: translate, allowNetwork: allowNetwork), false)
    }
}
