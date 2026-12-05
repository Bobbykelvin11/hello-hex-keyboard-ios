import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Free Whisper through Groq's OpenAI-compatible endpoint (the user's own gsk_ key).
// Pure Foundation: the network is injected (AudioUploading), so tests run with a mock and never go online.

/// Which engine the user prefers for voice typing.
enum SpeechEngine: String, CaseIterable, Identifiable {
    case auto, whisper, apple
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Automatic (Whisper when a Groq key is set)"
        case .whisper: return "Whisper (free, Groq key)"
        case .apple: return "Apple speech"
        }
    }
}

/// What a recording is actually transcribed with.
enum SpeechPlan: Equatable { case whisper, apple }

enum SpeechEngineChoice {
    /// Whisper needs the user's own Groq key and Full Access (network). Everything else uses Apple speech on the phone.
    static func select(pref: SpeechEngine, hasGroqKey: Bool, fullAccess: Bool) -> (plan: SpeechPlan, reason: String) {
        switch pref {
        case .apple:
            return (.apple, "Apple speech chosen")
        case .auto, .whisper:
            if !hasGroqKey { return (.apple, "No Groq key") }
            if !fullAccess { return (.apple, "Full Access is off") }
            return (.whisper, pref == .auto ? "Groq key found" : "Whisper chosen")
        }
    }
}

enum GroqSpeechError: Error, Equatable, LocalizedError {
    case noKey, badKey, rateLimited, network(String), server(Int, String), empty

    var errorDescription: String? {
        switch self {
        case .noKey: return "No Groq key"
        case .badKey: return "Groq didn't accept the key"
        case .rateLimited: return "Groq is rate limiting"
        case .network(let m): return "No connection (\(m))"
        case .server(let c, let m): return "Groq error \(c): \(m)"
        case .empty: return "Whisper heard nothing"
        }
    }

    /// Short reason for the badge / toast.
    var short: String {
        switch self {
        case .noKey: return "no key"
        case .badKey: return "bad key"
        case .rateLimited: return "rate limit"
        case .network: return "offline"
        case .server: return "Groq error"
        case .empty: return "no speech"
        }
    }
}

/// multipart/form-data bodies, built to a file so a long recording never sits in memory twice.
enum Multipart {
    static func head(boundary: String, fields: [(String, String)], fileField: String, fileName: String, mime: String) -> Data {
        var d = Data()
        for (k, v) in fields {
            d.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        d.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(fileName)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        return d
    }

    static func tail(boundary: String) -> Data { Data("\r\n--\(boundary)--\r\n".utf8) }

    static func body(boundary: String, fields: [(String, String)], fileField: String, fileName: String, mime: String, file: Data) -> Data {
        var d = head(boundary: boundary, fields: fields, fileField: fileField, fileName: fileName, mime: mime)
        d.append(file)
        d.append(tail(boundary: boundary))
        return d
    }

    /// Streams head + the audio file + tail into `url`.
    static func writeBody(to url: URL, boundary: String, fields: [(String, String)], fileField: String, fileName: String, mime: String, fileURL: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        try out.write(contentsOf: head(boundary: boundary, fields: fields, fileField: fileField, fileName: fileName, mime: mime))
        let input = try FileHandle(forReadingFrom: fileURL)
        defer { try? input.close() }
        while let block = try input.read(upToCount: 1 << 20), !block.isEmpty { try out.write(contentsOf: block) }
        try out.write(contentsOf: tail(boundary: boundary))
    }
}

/// Network seam. The app uses URLSession; tests use a scripted mock.
protocol AudioUploading {
    func upload(_ request: URLRequest, bodyFile: URL) async throws -> (Data, HTTPURLResponse)
}

enum WAVFile {
    static func header(dataBytes: Int, rate: Int = 16_000) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataBytes)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataBytes))
        return d
    }
}

enum GroqSpeech {
    static let endpoint = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!
    static let primaryModel = "whisper-large-v3-turbo"
    static let fallbackModel = "whisper-large-v3"

    struct Options {
        var key: String
        /// ISO-639-1 ("en", "fr"…) or nil to auto-detect.
        var language: String?
        var vocab: [String] = []
        var primaryModel = GroqSpeech.primaryModel
        var fallbackModel = GroqSpeech.fallbackModel
    }

    struct Result: Equatable {
        var text: String
        var model: String
        var chunks: Int
        var usedFallbackModel: Bool
    }

    // MARK: Request

    static func buildRequest(key: String, boundary: String) -> URLRequest {
        var r = URLRequest(url: endpoint)
        r.httpMethod = "POST"
        r.timeoutInterval = 180
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    static func fields(model: String, language: String?, prompt: String) -> [(String, String)] {
        var f: [(String, String)] = [("model", model), ("response_format", "json"), ("temperature", "0")]
        if let l = language, !l.isEmpty { f.append(("language", l)) }
        if !prompt.isEmpty { f.append(("prompt", prompt)) }
        return f
    }

    /// "en-US" -> "en", "fr" -> "fr", "auto" / "" -> nil (let Whisper detect the language).
    static func whisperLanguage(from code: String) -> String? {
        let c = code.trimmingCharacters(in: .whitespaces).lowercased()
        if c.isEmpty || c == "auto" { return nil }
        return String(c.prefix(2))
    }

    static let pidginHint = "Voice note in Nigerian English and Pidgin, spoken freely. Names and words: Chinedu, Adebayo, Ngozi, Emeka, Tunde, Ifeanyi, Abuja, Lagos, Naija, wahala, abeg, oga, wetin, dey, sabi, oya, sha."

    /// Whisper reads only ~224 tokens of prompt, so keep it short: the hint, the user's own words, and the end of the
    /// previous chunk (so a long recording reads as one piece).
    static func promptHint(vocab: [String], previousTail: String, maxChars: Int = 640) -> String {
        let tail = String(previousTail.trimmingCharacters(in: .whitespacesAndNewlines).suffix(180))
        var head = pidginHint
        let extra = vocab.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0.count <= 30 }.prefix(25)
        if !extra.isEmpty { head += " " + extra.joined(separator: ", ") + "." }
        let room = max(0, maxChars - tail.count - 1)
        if head.count > room { head = String(head.prefix(room)) }
        return tail.isEmpty ? head : head + " " + tail
    }

    // MARK: Response

    enum Parsed: Equatable {
        case ok(String)
        case fail(Int, String)
    }

    static func parse(status: Int, data: Data) -> Parsed {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if (200..<300).contains(status) {
            if let t = obj?["text"] as? String { return .ok(t.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if obj == nil, let s = String(data: data, encoding: .utf8), !s.hasPrefix("{") { return .ok(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return .fail(status, "Unexpected response")
        }
        var msg = ""
        if let e = obj?["error"] as? [String: Any] { msg = (e["message"] as? String) ?? "" }
        else if let e = obj?["error"] as? String { msg = e }
        if msg.isEmpty { msg = String(data: data, encoding: .utf8).map { String($0.prefix(160)) } ?? "" }
        return .fail(status, msg)
    }

    /// A problem with the model itself (retired, not found, not allowed), or a Groq outage: try the other model once.
    static func isModelError(status: Int, message: String) -> Bool {
        if status >= 500 { return true }
        let m = message.lowercased()
        guard [400, 403, 404].contains(status) else { return false }
        return m.contains("model")
    }

    // MARK: Transcribe

    /// Transcribes `chunks` in order and joins them. Per chunk: whisper-large-v3-turbo; on a model error
    /// whisper-large-v3 (and later chunks stay on it); a 429 waits (Retry-After) and retries once, then throws `.rateLimited`.
    static func transcribe(chunks: [URL], options: Options, uploader: AudioUploading,
                           sleep: @escaping (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) },
                           tempDir: URL = FileManager.default.temporaryDirectory,
                           progress: ((Int, Int) -> Void)? = nil) async throws -> Result {
        let key = options.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw GroqSpeechError.noKey }
        var model = options.primaryModel
        var usedFallback = false
        var texts: [String] = []
        for (i, chunk) in chunks.enumerated() {
            progress?(i, chunks.count)
            let prompt = promptHint(vocab: options.vocab, previousTail: texts.last ?? "")
            let text: String
            do {
                text = try await one(chunk, model: model, key: key, language: options.language, prompt: prompt, uploader: uploader, sleep: sleep, tempDir: tempDir)
            } catch GroqSpeechError.server(let code, let msg) where model == options.primaryModel && isModelError(status: code, message: msg) {
                model = options.fallbackModel
                usedFallback = true
                text = try await one(chunk, model: model, key: key, language: options.language, prompt: prompt, uploader: uploader, sleep: sleep, tempDir: tempDir)
            }
            if !text.isEmpty { texts.append(text) }
        }
        let joined = texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { throw GroqSpeechError.empty }
        return Result(text: joined, model: model, chunks: chunks.count, usedFallbackModel: usedFallback)
    }

    private static func one(_ chunk: URL, model: String, key: String, language: String?, prompt: String, uploader: AudioUploading,
                            sleep: @escaping (UInt64) async -> Void, tempDir: URL) async throws -> String {
        let boundary = "hellohex-" + UUID().uuidString
        let body = tempDir.appendingPathComponent("hh-mp-\(UUID().uuidString).bin")
        try Multipart.writeBody(to: body, boundary: boundary, fields: fields(model: model, language: language, prompt: prompt),
                                fileField: "file", fileName: "audio.wav", mime: "audio/wav", fileURL: chunk)
        defer { try? FileManager.default.removeItem(at: body) }
        let request = buildRequest(key: key, boundary: boundary)
        var retried = false
        while true {
            let data: Data, response: HTTPURLResponse
            do {
                (data, response) = try await uploader.upload(request, bodyFile: body)
            } catch let e as GroqSpeechError {
                throw e
            } catch {
                throw GroqSpeechError.network((error as NSError).localizedDescription)
            }
            switch parse(status: response.statusCode, data: data) {
            case .ok(let t):
                return t
            case .fail(let status, let message):
                if status == 401 { throw GroqSpeechError.badKey }
                if status == 429 {
                    if retried { throw GroqSpeechError.rateLimited }
                    retried = true
                    let wait = Double(response.value(forHTTPHeaderField: "retry-after") ?? "") ?? 2
                    await sleep(UInt64(min(10, max(1, wait)) * 1_000_000_000))
                    continue
                }
                throw GroqSpeechError.server(status, message)
            }
        }
    }
}

/// Splits a long recording at the quietest spot near the limit so no word is cut.
enum AudioChunker {
    static let rate = 16_000
    /// Up to 10 minutes (about 19 MB of 16 kHz mono WAV) goes in one request.
    static let singleMaxSeconds = 600
    /// Longer recordings are cut around 9 minutes, in a quiet window.
    static let chunkSeconds = 540
    static let searchSeconds = 30
    /// Envelope windows are 100 ms (1,600 samples).
    static let window = 1_600

    static func plan(totalSamples: Int, envelope: [UInt8]) -> [Range<Int>] {
        guard totalSamples > 0 else { return [] }
        let single = singleMaxSeconds * rate
        var out: [Range<Int>] = []
        var start = 0
        while totalSamples - start > single {
            let target = start + chunkSeconds * rate
            var cut = target
            let lo = max(start / window + 1, (target - searchSeconds * rate) / window)
            let hi = min(envelope.count, target / window)
            if lo < hi {
                var best = lo
                for w in lo..<hi where envelope[w] <= envelope[best] { best = w }   // quietest, latest on a tie
                cut = best * window + window / 2
            }
            cut = min(max(cut, start + rate), totalSamples)
            out.append(start..<cut)
            start = cut
        }
        out.append(start..<totalSamples)
        return out
    }
}
