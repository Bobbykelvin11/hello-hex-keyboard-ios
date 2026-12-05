import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import DictationCore

/// Scripted network: never goes online. Reads each request's body file when it is sent.
final class MockUploader: AudioUploading {
    struct Reply { var status: Int; var body: String; var headers: [String: String] = [:]; var error: Error? = nil }
    var replies: [Reply]
    private(set) var bodies: [String] = []
    private(set) var requests: [URLRequest] = []
    init(_ replies: [Reply]) { self.replies = replies }

    func upload(_ request: URLRequest, bodyFile: URL) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let d = (try? Data(contentsOf: bodyFile)) ?? Data()
        bodies.append(String(decoding: d, as: UTF8.self))
        let r = replies.isEmpty ? Reply(status: 500, body: "{}") : replies.removeFirst()
        if let e = r.error { throw e }
        let resp = HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        return (Data(r.body.utf8), resp)
    }
}

final class GroqSpeechTests: XCTestCase {
    private func tmpFile(_ bytes: Int = 64) -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("hh-test-\(UUID().uuidString).wav")
        try? Data(repeating: 7, count: bytes).write(to: u)
        return u
    }
    private func ok(_ t: String) -> MockUploader.Reply { .init(status: 200, body: "{\"text\":\"\(t)\"}") }
    private func opts(lang: String? = "en", vocab: [String] = []) -> GroqSpeech.Options { .init(key: "gsk_test", language: lang, vocab: vocab) }

    // MARK: multipart

    func testMultipartBodyHasFieldsFileAndClosingBoundary() {
        let b = Multipart.body(boundary: "XYZ", fields: [("model", "m1"), ("language", "en")], fileField: "file", fileName: "audio.wav", mime: "audio/wav", file: Data("AUDIO".utf8))
        let s = String(decoding: b, as: UTF8.self)
        XCTAssertTrue(s.hasPrefix("--XYZ\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nm1\r\n"))
        XCTAssertTrue(s.contains("name=\"language\"\r\n\r\nen\r\n"))
        XCTAssertTrue(s.contains("name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\nAUDIO\r\n--XYZ--\r\n"))
        XCTAssertTrue(s.hasSuffix("--XYZ--\r\n"))
    }

    func testStreamedBodyFileMatchesInMemoryBody() throws {
        let audio = Data((0..<3000).map { UInt8($0 % 251) })
        let src = tmpFile(0); try audio.write(to: src)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("hh-body-\(UUID().uuidString)")
        let f = [("model", "whisper-large-v3-turbo")]
        try Multipart.writeBody(to: out, boundary: "B", fields: f, fileField: "file", fileName: "audio.wav", mime: "audio/wav", fileURL: src)
        XCTAssertEqual(try Data(contentsOf: out), Multipart.body(boundary: "B", fields: f, fileField: "file", fileName: "audio.wav", mime: "audio/wav", file: audio))
    }

    func testRequestIsAPostToGroqWithBearerKey() {
        let r = GroqSpeech.buildRequest(key: "gsk_abc", boundary: "B1")
        XCTAssertEqual(r.url?.absoluteString, "https://api.groq.com/openai/v1/audio/transcriptions")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer gsk_abc")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "multipart/form-data; boundary=B1")
    }

    func testFieldsAndLanguageMapping() {
        let f = GroqSpeech.fields(model: "whisper-large-v3-turbo", language: "en", prompt: "hint")
        XCTAssertEqual(f.first(where: { $0.0 == "model" })?.1, "whisper-large-v3-turbo")
        XCTAssertEqual(f.first(where: { $0.0 == "language" })?.1, "en")
        XCTAssertEqual(f.first(where: { $0.0 == "response_format" })?.1, "json")
        XCTAssertNil(GroqSpeech.fields(model: "m", language: nil, prompt: "").first(where: { $0.0 == "language" }))
        XCTAssertNil(GroqSpeech.fields(model: "m", language: nil, prompt: "").first(where: { $0.0 == "prompt" }))
        XCTAssertEqual(GroqSpeech.whisperLanguage(from: "en-US"), "en")
        XCTAssertEqual(GroqSpeech.whisperLanguage(from: "fr"), "fr")
        XCTAssertNil(GroqSpeech.whisperLanguage(from: "auto"))
    }

    func testPromptHintBiasesTowardPidginAndStaysShort() {
        let p = GroqSpeech.promptHint(vocab: ["Kelechi", "Ikeja"], previousTail: "and then he said we should go")
        XCTAssertTrue(p.contains("Pidgin")); XCTAssertTrue(p.contains("Kelechi")); XCTAssertTrue(p.hasSuffix("we should go"))
        let long = GroqSpeech.promptHint(vocab: (0..<80).map { "name\($0)" }, previousTail: String(repeating: "word ", count: 200))
        XCTAssertLessThanOrEqual(long.count, 700)
    }

    // MARK: parsing

    func testParseResponses() {
        XCTAssertEqual(GroqSpeech.parse(status: 200, data: Data("{\"text\":\" Hello there \"}".utf8)), .ok("Hello there"))
        XCTAssertEqual(GroqSpeech.parse(status: 200, data: Data("plain text".utf8)), .ok("plain text"))
        XCTAssertEqual(GroqSpeech.parse(status: 429, data: Data("{\"error\":{\"message\":\"Rate limit reached\"}}".utf8)), .fail(429, "Rate limit reached"))
        XCTAssertEqual(GroqSpeech.parse(status: 401, data: Data("{\"error\":{\"message\":\"Invalid API Key\"}}".utf8)), .fail(401, "Invalid API Key"))
        if case .fail(let c, _) = GroqSpeech.parse(status: 200, data: Data("{\"nope\":1}".utf8)) { XCTAssertEqual(c, 200) } else { XCTFail() }
        XCTAssertTrue(GroqSpeech.isModelError(status: 404, message: "The model `x` does not exist"))
        XCTAssertTrue(GroqSpeech.isModelError(status: 400, message: "model has been decommissioned"))
        XCTAssertTrue(GroqSpeech.isModelError(status: 503, message: ""))
        XCTAssertFalse(GroqSpeech.isModelError(status: 400, message: "file too large"))
        XCTAssertFalse(GroqSpeech.isModelError(status: 429, message: "model rate"))
    }

    // MARK: transcribe + fallbacks

    func testSingleChunkSuccessUsesTurboAndSendsPrompt() async throws {
        let up = MockUploader([ok("Good morning, how are you")])
        let r = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(vocab: ["Kelechi"]), uploader: up)
        XCTAssertEqual(r.text, "Good morning, how are you")
        XCTAssertEqual(r.model, "whisper-large-v3-turbo"); XCTAssertFalse(r.usedFallbackModel)
        XCTAssertEqual(up.requests.count, 1)
        XCTAssertTrue(up.bodies[0].contains("whisper-large-v3-turbo"))
        XCTAssertTrue(up.bodies[0].contains("name=\"language\"\r\n\r\nen"))
        XCTAssertTrue(up.bodies[0].contains("Kelechi"))
        XCTAssertEqual(up.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer gsk_test")
    }

    func testAutoDetectSendsNoLanguage() async throws {
        let up = MockUploader([ok("hello")])
        _ = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(lang: nil), uploader: up)
        XCTAssertFalse(up.bodies[0].contains("name=\"language\""))
    }

    func testModelErrorFallsBackToWhisperLargeV3() async throws {
        let up = MockUploader([.init(status: 404, body: "{\"error\":{\"message\":\"The model whisper-large-v3-turbo does not exist\"}}"), ok("fixed")])
        let r = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(), uploader: up)
        XCTAssertEqual(r.text, "fixed"); XCTAssertEqual(r.model, "whisper-large-v3"); XCTAssertTrue(r.usedFallbackModel)
        XCTAssertTrue(up.bodies[1].contains("whisper-large-v3\r\n"))
        XCTAssertFalse(up.bodies[1].contains("turbo"))
    }

    func testRateLimitRetriesOnceThenSucceeds() async throws {
        let up = MockUploader([.init(status: 429, body: "{\"error\":{\"message\":\"slow down\"}}", headers: ["retry-after": "3"]), ok("done")])
        var slept: [UInt64] = []
        let r = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(), uploader: up, sleep: { slept.append($0) })
        XCTAssertEqual(r.text, "done")
        XCTAssertEqual(slept, [3_000_000_000])
        XCTAssertEqual(up.requests.count, 2)
    }

    func testRateLimitTwiceThrowsSoTheCallerCanUseApple() async {
        let limited = MockUploader.Reply(status: 429, body: "{\"error\":{\"message\":\"slow down\"}}")
        let up = MockUploader([limited, limited, limited])
        do { _ = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(), uploader: up, sleep: { _ in }); XCTFail("should throw") }
        catch { XCTAssertEqual(error as? GroqSpeechError, .rateLimited) }
        XCTAssertEqual(up.requests.count, 2)       // one try plus exactly one retry
    }

    func testBadKeyAndNoKeyAndOffline() async {
        let up = MockUploader([.init(status: 401, body: "{\"error\":{\"message\":\"Invalid API Key\"}}")])
        do { _ = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(), uploader: up); XCTFail() }
        catch { XCTAssertEqual(error as? GroqSpeechError, .badKey) }
        XCTAssertEqual(up.requests.count, 1)       // never retried
        do { _ = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: .init(key: "  ", language: "en"), uploader: MockUploader([])); XCTFail() }
        catch { XCTAssertEqual(error as? GroqSpeechError, .noKey) }
        let off = MockUploader([.init(status: 0, body: "", error: URLError(.notConnectedToInternet))])
        do { _ = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(), uploader: off); XCTFail() }
        catch { if case .network = (error as? GroqSpeechError) ?? .empty {} else { XCTFail("\(error)") } }
    }

    func testChunksAreTranscribedInOrderAndCarryContext() async throws {
        let up = MockUploader([ok("First part ends here"), ok("second part"), ok("third")])
        let r = try await GroqSpeech.transcribe(chunks: [tmpFile(), tmpFile(), tmpFile()], options: opts(), uploader: up)
        XCTAssertEqual(r.text, "First part ends here second part third")
        XCTAssertEqual(r.chunks, 3)
        XCTAssertFalse(up.bodies[0].contains("First part ends here"))
        XCTAssertTrue(up.bodies[1].contains("First part ends here"))
        XCTAssertTrue(up.bodies[2].contains("second part"))
    }

    func testSilenceOnlyThrowsEmpty() async {
        let up = MockUploader([ok("")])
        do { _ = try await GroqSpeech.transcribe(chunks: [tmpFile()], options: opts(), uploader: up); XCTFail() }
        catch { XCTAssertEqual(error as? GroqSpeechError, .empty) }
    }

    // MARK: engine selection

    func testEngineSelection() {
        typealias C = SpeechEngineChoice
        XCTAssertEqual(C.select(pref: .auto, hasGroqKey: true, fullAccess: true).plan, .whisper)
        XCTAssertEqual(C.select(pref: .auto, hasGroqKey: false, fullAccess: true).plan, .apple)
        XCTAssertEqual(C.select(pref: .whisper, hasGroqKey: true, fullAccess: true).plan, .whisper)
        XCTAssertEqual(C.select(pref: .whisper, hasGroqKey: false, fullAccess: true).plan, .apple)
        XCTAssertEqual(C.select(pref: .whisper, hasGroqKey: true, fullAccess: false).plan, .apple)
        XCTAssertEqual(C.select(pref: .apple, hasGroqKey: true, fullAccess: true).plan, .apple)
        XCTAssertEqual(C.select(pref: .auto, hasGroqKey: false, fullAccess: true).reason, "No Groq key")
    }
}

final class AudioChunkTests: XCTestCase {
    let rate = AudioChunker.rate

    func testShortAndTenMinuteRecordingsAreOneChunk() {
        XCTAssertEqual(AudioChunker.plan(totalSamples: 0, envelope: []), [])
        XCTAssertEqual(AudioChunker.plan(totalSamples: 5 * rate, envelope: []), [0..<(5 * rate)])
        XCTAssertEqual(AudioChunker.plan(totalSamples: 600 * rate, envelope: []).count, 1)
        // 10 minutes of 16 kHz mono WAV is under the 20 MB the free tier comfortably takes
        XCTAssertLessThan(600 * rate * 2 + 44, 20_000_000)
    }

    func testLongRecordingIsCutIntoContiguousChunksUnderTenMinutes() {
        let total = 25 * 60 * rate
        let plan = AudioChunker.plan(totalSamples: total, envelope: [])
        XCTAssertGreaterThan(plan.count, 2)
        XCTAssertEqual(plan.first?.lowerBound, 0); XCTAssertEqual(plan.last?.upperBound, total)
        for (a, b) in zip(plan, plan.dropFirst()) { XCTAssertEqual(a.upperBound, b.lowerBound) }
        for r in plan { XCTAssertLessThanOrEqual(r.count, 600 * rate); XCTAssertGreaterThan(r.count, rate) }
    }

    func testCutLandsInTheQuietestWindowNearTheLimit() {
        let total = 12 * 60 * rate
        var env = [UInt8](repeating: 120, count: total / AudioChunker.window + 1)
        let quiet = (AudioChunker.chunkSeconds - 10) * rate / AudioChunker.window    // a pause 10 s before the 9-minute mark
        env[quiet] = 2
        let plan = AudioChunker.plan(totalSamples: total, envelope: env)
        XCTAssertEqual(plan.count, 2)
        XCTAssertEqual(plan[0].upperBound / AudioChunker.window, quiet)
    }

    func testRecordingStreamsToFileAndWritesValidWAVChunks() throws {
        let rec = PCMRecording()
        defer { rec.remove() }
        var samples = [Int16]()
        for i in 0..<(rate * 3) { samples.append(Int16(truncatingIfNeeded: (i % 100) * 100)) }
        samples.withUnsafeBytes { rec.append(Data($0)) }
        XCTAssertEqual(rec.sampleCount, rate * 3)
        XCTAssertEqual(rec.envelope.count, rate * 3 / AudioChunker.window)
        let files = try rec.chunkFiles()
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertEqual(files.count, 1)
        let wav = try Data(contentsOf: files[0])
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(wav.count, 44 + rate * 3 * 2)
        XCTAssertEqual(wav.subdata(in: 8..<12), Data("WAVE".utf8))
        // a sub-range is cut exactly
        let part = FileManager.default.temporaryDirectory.appendingPathComponent("hh-part-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: part) }
        try rec.writeWAV(1000..<2000, to: part)
        XCTAssertEqual(try Data(contentsOf: part).count, 44 + 2000)
    }

    func testQuietAudioHasLowerEnvelopeThanLoud() {
        let rec = PCMRecording(); defer { rec.remove() }
        let quiet = [Int16](repeating: 50, count: AudioChunker.window), loud = [Int16](repeating: 8000, count: AudioChunker.window)
        quiet.withUnsafeBytes { rec.append(Data($0)) }; loud.withUnsafeBytes { rec.append(Data($0)) }
        XCTAssertEqual(rec.envelope.count, 2)
        XCTAssertLessThan(rec.envelope[0], rec.envelope[1])
    }
}

final class GrokPolishTests: XCTestCase {
    func testPromptCoversEveryRequirement() {
        let s = GrokPolish.system(style: .polished)
        for needle in ["meaning", "grammar", "fillers", "false starts", "self-corrections", "no wait", "new line", "new paragraph", "Pidgin", "standard English", "paragraphs"] {
            XCTAssertTrue(s.contains(needle), needle)
        }
    }

    func testStylesChangeTheInstruction() {
        XCTAssertTrue(GrokPolish.system(style: .notes).contains("bullet"))
        XCTAssertTrue(GrokPolish.system(style: .casual).contains("contractions"))
        XCTAssertTrue(GrokPolish.system(style: .polished, translate: "French").contains("French"))
        XCTAssertTrue(GrokPolish.user("hi", part: 2, of: 3).contains("Part 2 of 3"))
    }

    func testLongTranscriptsSplitAtSentenceEnds() {
        let sentence = "I went to the market and bought some rice. "
        let long = String(repeating: sentence, count: 400)            // 3,600 words
        let parts = GrokPolish.split(long, maxWords: 1000)
        XCTAssertGreaterThan(parts.count, 2)
        for p in parts { XCTAssertTrue(p.hasSuffix(".")); XCTAssertLessThanOrEqual(p.split(separator: " ").count, 1010) }
        XCTAssertEqual(parts.joined(separator: " ").split(separator: " ").count, 3600)
        XCTAssertEqual(GrokPolish.split("short note", maxWords: 1000), ["short note"])
        XCTAssertEqual(GrokPolish.split("   "), [])
        XCTAssertEqual(GrokPolish.join(["a", " b "], style: .polished), "a\n\nb")
    }

    func testPolishGuardAllowsBigCutsButNotNonsense() {
        let input = String(repeating: "um so basically I was saying that I want to go to the shop you know ", count: 3)
        XCTAssertTrue(OutputGuard.acceptable("I want to go to the shop.", input: input, kind: .polish))
        XCTAssertFalse(OutputGuard.acceptable("Completely unrelated sentence about astronomy and cheese.", input: input, kind: .polish))
        XCTAssertFalse(OutputGuard.acceptable("ok", input: input, kind: .polish))
    }
}
