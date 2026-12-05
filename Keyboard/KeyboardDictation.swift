import UIKit
import Speech
import AVFoundation
import QuartzCore

enum DictationError: Equatable {
    case needsFullAccess
    case micDenied(String)
    case speechDenied(String)
    case failed(summary: String, detail: String)
    /// The keyboard process can't record on this phone: the app's warm session does it instead.
    case needsWarm(String)

    var message: String {
        switch self {
        case .needsWarm:
            return "Open HelloHex once to enable voice. Then swipe back and tap the mic — it records here, without leaving the keyboard."
        case .needsFullAccess:
            return "Voice typing needs Full Access. Go to Settings > General > Keyboard > Keyboards > HelloHex and turn on Allow Full Access."
        case .micDenied:
            return "The microphone isn't allowed for HelloHex. Open the HelloHex app > Setup > Mic diagnostics and tap “Allow microphone & speech” (or Settings > HelloHex > Microphone)."
        case .speechDenied:
            return "Speech recognition isn't allowed for HelloHex. Open the HelloHex app > Setup > Mic diagnostics and tap “Allow microphone & speech”."
        case .failed(let summary, _):
            return summary
        }
    }

    var detail: String {
        switch self {
        case .needsFullAccess: return "Step: Full Access check\nhasFullAccess = false"
        case .micDenied(let d), .speechDenied(let d): return d
        case .failed(_, let d): return d
        case .needsWarm(let r): return r.isEmpty ? "Warm voice session is not running." : "Keyboard mic problem:\n" + r
        }
    }

    /// Worth switching to the app's warm session (mic refused or capture / recognition could not start).
    var shouldTryWarm: Bool {
        switch self {
        case .needsFullAccess, .needsWarm: return false
        case .micDenied, .speechDenied: return true
        case .failed(let s, _): return !s.hasPrefix("No speech was detected")
        }
    }

    var isFullAccess: Bool { self == .needsFullAccess }
}

/// Voice typing inside the keyboard.
///
/// iOS doesn't let a keyboard extension record in its own process (AVAudioEngine fails with
/// com.apple.coreaudio.avfaudio 561145187), so the audio comes from `WebAudioCapture`
/// (getUserMedia inside a 1×1 WKWebView, recorded by WebKit's own process) as 16 kHz Int16 PCM.
/// The PCM goes into SFSpeechAudioBufferRecognitionRequest (on-device when supported). If live
/// recognition errors, the PCM kept in memory is transcribed from a WAV file when you tap Done.
/// AVAudioEngine is only tried as a last resort if WebKit capture can't start.
final class KeyboardDictation {
    var onText: ((String) -> Void)?
    var onLevel: ((CGFloat) -> Void)?
    var onError: ((DictationError) -> Void)?
    var onStarted: ((Bool) -> Void)?   // Bool = on-device

    private let capture: WebAudioCapture
    private weak var host: UIView?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var urlTask: SFSpeechRecognitionTask?
    private var engine: AVAudioEngine?
    private let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: WebAudioCapture.sampleRate, channels: 1, interleaved: true)!

    /// Everything said this session; survives pauses, task restarts and errors until Done/Cancel.
    private var acc = DictationAccumulator()
    private var consecutiveErrors = 0
    private var captureRestarts = 0
    private var samples: [Int16] = []
    private let maxSamples = Int(WebAudioCapture.sampleRate) * 180   // keep up to 3 min for the file fallback
    private var receivedAudio = false
    private var usingEngine = false
    private var speechErrors: [String] = []
    private var speechRestarts = 0
    private var rolloverTimer: Timer?
    private var readyTimeout: DispatchWorkItem?
    private var stopped = false
    private var finished = false
    private var completion: ((String) -> Void)?
    /// Whisper mode (1.3.0): the audio is also saved to a file (16 kHz mono) so Groq Whisper can transcribe it.
    /// Apple speech still runs for live words and as the fallback, but it is optional.
    var whisperMode = false
    private(set) var recording: PCMRecording?
    static let whisperSilenceAfterSpeech: CFTimeInterval = 120
    static let whisperSilenceNoSpeech: CFTimeInterval = 20
    static let maxRecordSeconds: CFTimeInterval = 20 * 60
    private var startedClock: CFTimeInterval = 0
    private var lastLevel: CFTimeInterval = 0
    private(set) var log: [String] = []
    /// Pidgin phrases, My words, My Voice and the personal dictionary help the recognizer.
    /// Built once per dictation, on first use (never at keyboard launch, never per recognition restart).
    private lazy var contextual: [String] = Self.recognizerHints(SharedStore.shared)

    /// Nigerian English first (en-NG), then US English, then the system locale.
    static func preferredRecognizer() -> SFSpeechRecognizer? {
        for id in SharedStore.shared.dictationLanguage.speechIDs {
            if let r = SFSpeechRecognizer(locale: Locale(identifier: id)), r.isAvailable { return r }
        }
        if let r = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), r.isAvailable { return r }
        if let r = SFSpeechRecognizer(locale: Locale.current), r.isAvailable { return r }
        return SFSpeechRecognizer()
    }

    static func recognizerHints(_ store: SharedStore) -> [String] {
        let mem = store.voiceMemory
        // words you type most often (learned on this phone)
        let typed = Personalizer.shared.read { m in
            m.typed.filter { $0.value >= PersonalModel.learnAfter }.sorted { $0.value > $1.value }.prefix(20).map(\.key)
        }
        return PidginEnglish.recognizerHints(
            custom: store.voiceCorrections + mem.corrections,
            personal: store.voiceVocab + store.personalWords + mem.words + typed + mem.frequentPhrases(minCount: 1, limit: 20)
        )
    }

    // Long dictation: Apple stops a recognition task after about a minute. From 45 s the task is
    // rolled over at the next pause (so no word is cut), and forced at 57 s.
    private var rolloverDue = false
    private var quietSamples = 0
    private var forceRollover: DispatchWorkItem?
    // Silence end-pointing: stop by itself after a long silence (saves battery; the text is kept).
    private var lastVoiceAt: CFTimeInterval = 0
    private var heardSpeech = false
    private var silenceTimer: Timer?
    static let silenceAfterSpeech: CFTimeInterval = 25
    static let silenceNoSpeech: CFTimeInterval = 15

    private func scheduleRollover() {
        guard !usingEngine else { return }
        rolloverTimer?.invalidate()
        forceRollover?.cancel()
        rolloverDue = false
        quietSamples = 0
        rolloverTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { [weak self] _ in
            guard let self = self, !self.stopped, !self.finished else { return }
            self.rolloverDue = true
            let w = DispatchWorkItem { [weak self] in self?.rollover() }
            self.forceRollover = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: w)
        }
    }

    private func startSilenceWatch() {
        silenceTimer?.invalidate()
        lastVoiceAt = CACurrentMediaTime()
        startedClock = lastVoiceAt
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, !self.stopped, !self.finished else { return }
            let quiet = CACurrentMediaTime() - self.lastVoiceAt
            let after = self.whisperMode ? Self.whisperSilenceAfterSpeech : Self.silenceAfterSpeech
            let none = self.whisperMode ? Self.whisperSilenceNoSpeech : Self.silenceNoSpeech
            let tooLong = self.whisperMode && CACurrentMediaTime() - self.startedClock > Self.maxRecordSeconds
            if tooLong || quiet > (self.heardSpeech ? after : none) {
                self.note("Auto-stop after \(Int(quiet)) s of silence")
                self.silenceTimer?.invalidate()
                self.stop { [weak self] text in self?.completionPassthrough(text) }
            }
        }
    }

    var fullText: String { acc.text }

    init(capture: WebAudioCapture, host: UIView) {
        self.capture = capture
        self.host = host
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var s = "\(ns.domain) code \(ns.code): \(ns.localizedDescription)"
        if let u = ns.userInfo[NSUnderlyingErrorKey] as? NSError { s += " (underlying \(u.domain) \(u.code))" }
        return s
    }

    private func note(_ s: String) {
        log.append(s)
        SharedStore.shared.keyboardMicLog = log.suffix(30).joined(separator: "\n")
    }

    private var details: String {
        var d = log
        if !speechErrors.isEmpty { d.append("Speech errors: " + speechErrors.suffix(3).joined(separator: " | ")) }
        return d.joined(separator: "\n")
    }

    // MARK: Start

    func start() {
        note("HelloHex \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") · iOS \(UIDevice.current.systemVersion)")
        note("Step 1 Full Access: yes")
        let status = SFSpeechRecognizer.authorizationStatus()
        note("Step 2 Speech permission: \(Self.name(status))")
        if whisperMode {
            note("Whisper mode: recording to a 16 kHz mono file; Apple speech is optional (live words + fallback)")
            recording = PCMRecording()
            checkMic()
            return
        }
        switch status {
        case .authorized:
            checkMic()
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { s in
                DispatchQueue.main.async {
                    self.note("Step 2b Speech request from keyboard -> \(Self.name(s))")
                    s == .authorized ? self.checkMic() : self.fail(.speechDenied(self.details))
                }
            }
        default:
            fail(.speechDenied(details))
        }
    }

    static func name(_ s: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not determined"
        @unknown default: return "unknown"
        }
    }

    /// "granted" / "denied" / "undetermined"
    static func micPermission() -> String {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return "granted"
            case .denied: return "denied"
            default: return "undetermined"
            }
        }
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return "granted"
        case .denied: return "denied"
        default: return "undetermined"
        }
    }

    static func requestMic(_ done: @escaping (Bool) -> Void) {
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
        }
    }

    private func checkMic() {
        let mic = Self.micPermission()
        note("Step 3 Microphone permission: \(mic)")
        switch mic {
        case "granted":
            begin()
        case "undetermined":
            Self.requestMic { ok in
                self.note("Step 3b Mic request from keyboard -> \(ok ? "granted" : "not granted")")
                // Even if the keyboard can't show the prompt, try WebKit: it uses the app's grant.
                self.begin()
            }
        default:
            fail(.micDenied(details))
        }
    }

    private func begin() {
        guard !stopped else { return }
        if whisperMode && SFSpeechRecognizer.authorizationStatus() != .authorized {
            note("Step 4 Apple speech not allowed: recording only (Whisper)")
            startWebCapture()
            return
        }
        var rec = Self.preferredRecognizer()
        if whisperMode && (rec == nil || rec?.isAvailable == false) {
            note("Step 4 No Apple recognizer: recording only (Whisper)")
            startWebCapture()
            return
        }
        if rec == nil || rec?.isAvailable == false, let alt = SFSpeechRecognizer(locale: Locale.current), alt.isAvailable { rec = alt }
        guard let r = rec else {
            note("Step 4 Recognizer: none for en-NG, en-US or \(Locale.current.identifier)")
            fail(.failed(summary: "Speech recognition isn't available for English on this phone. Turn on Settings > General > Keyboard > Enable Dictation.", detail: details))
            return
        }
        note("Step 4 Recognizer \(r.locale.identifier): available=\(r.isAvailable) onDevice=\(r.supportsOnDeviceRecognition)")
        guard r.isAvailable else {
            fail(.failed(summary: "Speech recognition is unavailable right now. Turn on Settings > General > Keyboard > Enable Dictation, or connect to the internet, then try again.", detail: details))
            return
        }
        recognizer = r
        startRecognition()
        startWebCapture()
    }

    private func startRecognition() {
        guard let rec = recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        // on-device only when it's supported for this (English) locale; otherwise Apple's server, which is more accurate
        if rec.supportsOnDeviceRecognition && rec.locale.identifier.hasPrefix("en") { req.requiresOnDeviceRecognition = true }
        req.addsPunctuation = true
        req.taskHint = .dictation
        req.contextualStrings = contextual
        request = req
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async { self?.handleResult(result, error, req) }
        }
        scheduleRollover()                 // each task gets its own ~1 minute window
    }

    // MARK: WebKit capture

    private func startWebCapture() {
        guard let host = host else {
            note("Step 5 WebKit: no host view")
            startEngineFallback(reason: "no host view")
            return
        }
        capture.onAudio = { [weak self] data, rms in self?.append(data, rms: rms) }
        capture.onStarted = { [weak self] rate in
            guard let self = self, !self.stopped else { return }
            self.note("Step 6 WebKit mic started (device \(Int(rate)) Hz -> 16 kHz)")
            self.started()
        }
        capture.onEnded = { [weak self] reason in self?.captureEnded(reason) }
        capture.attach(to: host)
        if capture.isReady {
            note("Step 5 WebKit page ready")
            capture.start()
        } else {
            note("Step 5 WebKit page loading…")
            capture.onReady = { [weak self] in
                guard let self = self, !self.stopped else { return }
                self.readyTimeout?.cancel()
                self.note("Step 5 WebKit page ready")
                self.capture.start()
            }
            let w = DispatchWorkItem { [weak self] in
                guard let self = self, !self.stopped, !self.capture.isReady else { return }
                self.note("Step 5 WebKit page didn't load in 5 s")
                self.startEngineFallback(reason: "WebKit page timeout")
            }
            readyTimeout = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
        }
    }

    private func started() {
        scheduleRollover()
        startSilenceWatch()
        onStarted?(recognizer?.supportsOnDeviceRecognition ?? false)
    }

    private func captureEnded(_ reason: String) {
        guard !finished, !usingEngine else { return }
        if reason == "stopped" { return }
        note("WebKit capture ended: \(reason)")
        if stopped { return }
        if !receivedAudio {
            if reason.contains("NotAllowedError") {
                // Permission problem: the engine path would fail too.
                fail(.micDenied(details))
            } else {
                startEngineFallback(reason: reason)
            }
        } else if captureRestarts < 5 {
            // Mic was interrupted mid-way: keep the text and pick the mic back up. Only Done ends it.
            captureRestarts += 1
            acc.endSegment()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self, !self.stopped, !self.finished else { return }
                self.note("WebKit capture restart #\(self.captureRestarts)")
                self.capture.start()
                self.startRecognition()
            }
        }
        // else: leave the transcript on screen; Done still inserts it
    }

    private var passthrough: ((String) -> Void)?
    private func completionPassthrough(_ t: String) { passthrough?(t) }
    /// Used by the model so an interrupted capture still inserts the text.
    func onAutoFinish(_ f: @escaping (String) -> Void) { passthrough = f }

    private func append(_ data: Data, rms: Float) {
        guard !finished else { return }
        let frames = data.count / 2
        guard frames > 0 else { return }
        if !receivedAudio { receivedAudio = true; note("Step 7 Audio is arriving") }
        if rms >= 0.02 { lastVoiceAt = CACurrentMediaTime(); heardSpeech = true }
        if rolloverDue {
            if rms < 0.012 {
                quietSamples += frames
                if quietSamples >= Int(WebAudioCapture.sampleRate / 4) { rollover() }   // 250 ms pause
            } else {
                quietSamples = 0
            }
        }
        recording?.append(data)
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            if samples.count + frames <= maxSamples { samples.append(contentsOf: p) }
            if let req = request, let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(frames)),
               let dst = buffer.int16ChannelData?[0], let src = p.baseAddress {
                buffer.frameLength = AVAudioFrameCount(frames)
                dst.update(from: src, count: frames)
                req.append(buffer)
            }
        }
        let now = CACurrentMediaTime()
        if now - lastLevel > 0.05 {
            lastLevel = now
            onLevel?(CGFloat(min(1, rms * 12)))
        }
    }

    // MARK: AVAudioEngine fallback (usually blocked in keyboards, kept as a last resort)

    private func startEngineFallback(reason: String) {
        guard !stopped, !finished else { return }
        capture.stop()
        usingEngine = true
        note("Step 8 Fallback: AVAudioEngine (because: \(reason))")
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let e = AVAudioEngine()
            engine = e
            let input = e.inputNode
            let fmt = input.outputFormat(forBus: 0)
            note("Step 8b Input format: \(Int(fmt.sampleRate)) Hz, \(fmt.channelCount) ch")
            guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
                throw NSError(domain: "HelloHex.Mic", code: 1, userInfo: [NSLocalizedDescriptionKey: "Input has 0 Hz / 0 channels (iOS blocked the keyboard from recording)"])
            }
            // fresh request: this path sends float buffers
            task?.cancel()
            startRecognition()
            input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buffer, _ in
                guard let self = self else { return }
                self.request?.append(buffer)
                guard let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
                var sum: Float = 0
                let n = Int(buffer.frameLength)
                for i in stride(from: 0, to: n, by: 2) { sum += ch[i] * ch[i] }
                let level = CGFloat(min(1, sqrt(sum / Float(max(1, n / 2))) * 14))
                DispatchQueue.main.async {
                    if !self.receivedAudio { self.receivedAudio = true }
                    if level > 0.28 { self.lastVoiceAt = CACurrentMediaTime(); self.heardSpeech = true }
                    self.onLevel?(level)
                }
            }
            e.prepare()
            try e.start()
            note("Step 8c AVAudioEngine started")
            started()
        } catch {
            note("Step 8 AVAudioEngine failed: \(Self.describe(error))")
            fail(.failed(summary: "The microphone couldn't start inside the keyboard. Open HelloHex > Setup > Mic diagnostics, run the test, and check the details below.", detail: details))
        }
    }

    // MARK: Recognition

    private func handleResult(_ result: SFSpeechRecognitionResult?, _ error: Error?, _ req: SFSpeechAudioBufferRecognitionRequest) {
        guard req === request, !finished else { return }
        if let r = result {
            consecutiveErrors = 0
            acc.partial(r.bestTranscription.formattedString)   // longest/latest per segment, never wiped by silence
            onText?(acc.text)
            if r.isFinal {
                acc.endSegment()
                if stopped { complete(); return }
                startRecognition()                                // silence never ends the session
                return
            }
        }
        if let error = error {
            acc.endSegment()
            let ns = error as NSError
            let silent = ns.domain == "kAFAssistantErrorDomain" && (ns.code == 1110 || ns.code == 216 || ns.code == 203 || ns.code == 1101)
            if !silent { speechErrors.append(Self.describe(error)) }
            if stopped { complete(); return }
            consecutiveErrors += 1
            guard consecutiveErrors <= 30 else { request = nil; task = nil; return }   // keep the mic; file fallback on Done
            let delay = consecutiveErrors > 3 ? 0.5 : 0.0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, !self.stopped, !self.finished else { return }
                self.startRecognition()
            }
        }
    }

    private func rollover() {
        rolloverDue = false
        forceRollover?.cancel()
        guard !stopped, !finished, !usingEngine else { return }
        let oldTask = task, oldReq = request
        acc.endSegment()
        startRecognition()
        oldReq?.endAudio()
        oldTask?.finish()
    }

    // MARK: Stop

    /// Stop listening and return the final text (waits briefly for the last words).
    func stop(_ done: @escaping (String) -> Void) {
        guard !finished, completion == nil else { return }
        stopped = true
        completion = done
        rolloverTimer?.invalidate()
        rolloverTimer = nil
        forceRollover?.cancel()
        silenceTimer?.invalidate()
        silenceTimer = nil
        readyTimeout?.cancel()
        capture.stop()
        stopEngine()
        request?.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + (whisperMode ? 0.6 : 1.2)) { [weak self] in self?.complete() }
    }

    /// The saved recording (Whisper mode). The caller owns it and must call `remove()` when done.
    func takeRecording() -> PCMRecording? {
        let r = recording
        recording = nil
        return r
    }

    func cancel() {
        stopped = true
        finished = true
        completion = nil
        recording?.remove()
        recording = nil
        cleanup()
    }

    private func complete() {
        guard !finished, urlTask == nil else { return }
        let text = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
        if whisperMode {
            // Whisper transcribes the saved file; the Apple text (maybe empty) is only the fallback.
            if !receivedAudio || (recording?.sampleCount ?? 0) < Int(WebAudioCapture.sampleRate / 2) {
                note("No audio reached the keyboard")
                fail(.failed(summary: "No sound reached the keyboard. Check the details below, then open HelloHex > Setup > Mic diagnostics.", detail: details))
                return
            }
            finished = true
            cleanup()
            completion?(text)
            completion = nil
            return
        }
        if text.isEmpty {
            if samples.count > Int(WebAudioCapture.sampleRate / 2) {
                transcribeFile()
                return
            }
            if !receivedAudio {
                note("No audio reached the keyboard")
                fail(.failed(summary: "No sound reached the keyboard. Check the details below, then open HelloHex > Setup > Mic diagnostics.", detail: details))
                return
            }
            if !speechErrors.isEmpty {
                fail(.failed(summary: "The microphone worked, but speech recognition failed.", detail: details))
                return
            }
        }
        finished = true
        cleanup()
        completion?(text)
        completion = nil
    }

    /// Fallback: write the captured PCM to a WAV file and run SFSpeechURLRecognitionRequest.
    private func transcribeFile() {
        guard let rec = recognizer ?? Self.preferredRecognizer() else {
            fail(.failed(summary: "Speech recognition isn't available.", detail: details)); return
        }
        let seconds = Double(samples.count) / WebAudioCapture.sampleRate
        note(String(format: "Step 9 File fallback: %.1f s of audio", seconds))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hellohex-dictation.wav")
        do {
            try Self.wav(samples, rate: Int(WebAudioCapture.sampleRate)).write(to: url, options: .atomic)
        } catch {
            note("Step 9 WAV write failed: \(Self.describe(error))")
            fail(.failed(summary: "Couldn't save the recording for transcription.", detail: details)); return
        }
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = false
        req.addsPunctuation = true
        if rec.supportsOnDeviceRecognition && rec.locale.identifier.hasPrefix("en") { req.requiresOnDeviceRecognition = true }
        req.taskHint = .dictation
        req.contextualStrings = contextual
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, !self.finished else { return }
            self.note("Step 9 File recognition timed out")
            self.fail(.failed(summary: "Speech recognition took too long.", detail: self.details))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)
        urlTask = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self, !self.finished else { return }
                if let r = result, r.isFinal {
                    timeout.cancel()
                    try? FileManager.default.removeItem(at: url)
                    let t = r.bestTranscription.formattedString
                    self.finished = true
                    self.cleanup()
                    self.completion?(t)
                    self.completion = nil
                } else if let error = error {
                    timeout.cancel()
                    try? FileManager.default.removeItem(at: url)
                    self.note("Step 9 File recognition error: \(Self.describe(error))")
                    let ns = error as NSError
                    if ns.code == 1110 {
                        self.fail(.failed(summary: "No speech was detected. Speak a little louder and try again.", detail: self.details))
                    } else {
                        self.fail(.failed(summary: "The microphone worked, but speech recognition failed.", detail: self.details))
                    }
                }
            }
        }
    }

    static func wav(_ samples: [Int16], rate: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    private func fail(_ e: DictationError) {
        guard !finished else { return }
        finished = true
        stopped = true
        recording?.remove()
        recording = nil
        cleanup()
        onError?(e)
    }

    private func stopEngine() {
        if let e = engine {
            if e.isRunning { e.stop() }
            e.inputNode.removeTap(onBus: 0)
        }
    }

    /// Release everything so the keyboard's memory stays low.
    private func cleanup() {
        rolloverTimer?.invalidate()
        rolloverTimer = nil
        forceRollover?.cancel()
        silenceTimer?.invalidate()
        silenceTimer = nil
        readyTimeout?.cancel()
        capture.onAudio = nil
        capture.onStarted = nil
        capture.onEnded = nil
        capture.onReady = nil
        capture.stop()
        stopEngine()
        if engine != nil {
            engine = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        task?.cancel()
        task = nil
        urlTask = nil
        request = nil
        recognizer = nil
        samples = []
    }
}
