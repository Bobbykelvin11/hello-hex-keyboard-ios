import Foundation
import AVFoundation
import Speech
#if canImport(WhisperKit)
import WhisperKit
import CoreML
#endif

/// On-device Whisper (WhisperKit, MIT, argmaxinc). App only: never linked into the keyboard (memory cap).
/// The model downloads on first use; "Keep warm" keeps it loaded between dictations.
@MainActor
final class WhisperEngine: ObservableObject {
    static let shared = WhisperEngine()

    @Published var status = "Not loaded yet — downloads on first use."
    @Published var loading = false
    @Published var ready = false

    #if canImport(WhisperKit)
    private var kit: WhisperKit?
    #endif
    private var loadedModel = ""
    /// The warm keyboard session keeps the model loaded between dictations.
    var holdLoaded = false

    static let models = ["tiny", "base"]
    nonisolated static var storedModel: String { UserDefaults.standard.string(forKey: "whisperModel") ?? "tiny" }
    static func sizeNote(_ m: String) -> String { m == "base" ? "about 145 MB" : "about 75 MB" }

    var model: String {
        get { UserDefaults.standard.string(forKey: "whisperModel") ?? "tiny" }
        set { UserDefaults.standard.set(newValue, forKey: "whisperModel"); if newValue != loadedModel { unload() } }
    }
    var keepWarm: Bool {
        get { UserDefaults.standard.bool(forKey: "whisperKeepWarm") }
        set { UserDefaults.standard.set(newValue, forKey: "whisperKeepWarm"); if !newValue { unload() } }
    }

    static var available: Bool {
        #if canImport(WhisperKit)
        return true
        #else
        return false
        #endif
    }

    func prepare() async -> Bool {
        #if canImport(WhisperKit)
        if kit != nil && loadedModel == model { return true }
        loading = true
        status = "Loading Whisper \(model) (first time downloads \(Self.sizeNote(model)))…"
        defer { loading = false }
        do {
            let name = "openai_whisper-\(model).en"
            // Neural Engine / CPU only: no GPU work, so it can also run while the app is in the background.
            let compute = ModelComputeOptions(melCompute: .cpuAndNeuralEngine, audioEncoderCompute: .cpuAndNeuralEngine,
                                              textDecoderCompute: .cpuAndNeuralEngine, prefillCompute: .cpuOnly)
            let k = try await WhisperKit(WhisperKitConfig(model: name, computeOptions: compute, verbose: false, prewarm: true, load: true, download: true))
            kit = k
            loadedModel = model
            ready = true
            status = "Whisper \(model) ready (on-device)."
            return true
        } catch {
            ready = false
            status = "Whisper unavailable (\(error.localizedDescription)). Using Apple speech."
            return false
        }
        #else
        status = "Whisper isn't in this build. Using Apple speech."
        return false
        #endif
    }

    func transcribe(_ url: URL) async throws -> String {
        #if canImport(WhisperKit)
        guard await prepare(), let k = kit else { throw NSError(domain: "HelloHex", code: 1, userInfo: [NSLocalizedDescriptionKey: status]) }
        status = "Transcribing on-device…"
        let opts = DecodingOptions(language: "en", temperature: 0, skipSpecialTokens: true)
        let results = try await k.transcribe(audioPath: url.path, decodeOptions: opts)
        let text = VoiceText.cleanWhisper(results.map(\.text).joined(separator: " "))
        status = "Whisper \(loadedModel) ready (on-device)."
        if !keepWarm && !holdLoaded { unload() }
        return text
        #else
        throw NSError(domain: "HelloHex", code: 2, userInfo: [NSLocalizedDescriptionKey: "Whisper isn't in this build."])
        #endif
    }

    func unload() {
        #if canImport(WhisperKit)
        kit = nil
        #endif
        loadedModel = ""
        ready = false
        status = "Not loaded (loads when you dictate)."
    }
}

/// Apple on-device speech on a recorded file: the fallback when Whisper can't load.
enum AppleFileSpeech {
    private final class Box { var done = false; var task: SFSpeechRecognitionTask? }

    static func recognizer() -> SFSpeechRecognizer? {
        for id in SharedStore.shared.dictationLanguage.speechIDs {
            if let r = SFSpeechRecognizer(locale: Locale(identifier: id)), r.isAvailable { return r }
        }
        return SFSpeechRecognizer()
    }

    static func transcribe(_ url: URL, hints: [String]) async throws -> String {
        guard let rec = recognizer(), rec.isAvailable else {
            throw NSError(domain: "HelloHex", code: 3, userInfo: [NSLocalizedDescriptionKey: "Speech recognition isn't available right now."])
        }
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = false
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.addsPunctuation = true
        req.taskHint = .dictation
        req.contextualStrings = hints
        let box = Box()
        return try await withCheckedThrowingContinuation { cont in
            box.task = rec.recognitionTask(with: req) { result, error in
                if box.done { return }
                if let r = result, r.isFinal {
                    box.done = true
                    cont.resume(returning: r.bestTranscription.formattedString)
                } else if let e = error {
                    box.done = true
                    cont.resume(throwing: e)
                }
                _ = rec
            }
        }
    }
}

/// Records 16 kHz mono WAV for Whisper / Apple file recognition.
final class VoiceRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var levels: [CGFloat] = Array(repeating: 0.04, count: 40)
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var url: URL?

    func start() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try s.setActive(true, options: .notifyOthersOnDeactivation)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("hellohex-voice-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let r = try AVAudioRecorder(url: u, settings: settings)
        r.isMeteringEnabled = true
        guard r.record() else {
            throw NSError(domain: "HelloHex", code: 4, userInfo: [NSLocalizedDescriptionKey: "Couldn't start the microphone."])
        }
        recorder = r
        url = u
        isRecording = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        guard let r = recorder else { return }
        r.updateMeters()
        let lin = pow(10, Double(r.averagePower(forChannel: 0)) / 20)
        levels.removeFirst()
        levels.append(CGFloat(max(0.04, min(1, lin * 5))))
    }

    func stop() -> URL? {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return url
    }
}
