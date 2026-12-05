import SwiftUI
import UIKit
import Speech
import AVFoundation

/// Setup > Mic diagnostics: shows every permission/setting voice typing depends on and runs
/// a live test with the same WebKit capture + speech pipeline the keyboard uses.
final class MicDiagnostics: ObservableObject {
    @Published var mic = ""
    @Published var speech = ""
    @Published var recognizer = ""
    @Published var onDevice = ""
    @Published var log: [String] = []
    @Published var transcript = ""
    @Published var running = false
    @Published var level: CGFloat = 0

    private var capture: WebAudioCapture?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var engine: AVAudioEngine?
    private var samples = 0
    private var rate: Double = WebAudioCapture.sampleRate
    private let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: WebAudioCapture.sampleRate, channels: 1, interleaved: true)!

    func refresh() {
        mic = KeyboardMic.permission()
        speech = KeyboardMic.name(SFSpeechRecognizer.authorizationStatus())
        let r = KeyboardMic.recognizer()
        recognizer = r.map { "\($0.locale.identifier) · \($0.isAvailable ? "available" : "unavailable")" } ?? "none"
        onDevice = (r?.supportsOnDeviceRecognition ?? false) ? "Yes" : "No (uses Apple's server)"
    }

    func requestAll() {
        SFSpeechRecognizer.requestAuthorization { _ in
            KeyboardMic.request { _ in
                DispatchQueue.main.async {
                    self.refresh()
                    if self.mic == "denied" || self.speech == "denied", let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
    }

    private func add(_ s: String) { log.append(s) }

    private func startRecognition() -> Bool {
        guard let r = KeyboardMic.recognizer(), r.isAvailable else { add("✗ Speech recognizer unavailable — turn on Settings > General > Keyboard > Enable Dictation"); return false }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        task = r.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let result = result { self.transcript = result.bestTranscription.formattedString }
                if let error = error {
                    let ns = error as NSError
                    if !(ns.domain == "kAFAssistantErrorDomain" && ns.code == 1110) {
                        self.add("✗ Speech: \(ns.domain) code \(ns.code): \(ns.localizedDescription)")
                    } else if self.transcript.isEmpty { self.add("• Speech: no speech detected (1110)") }
                }
            }
        }
        add("✓ Recognizer \(r.locale.identifier), on-device: \(r.supportsOnDeviceRecognition)")
        return true
    }

    /// Same path as the keyboard: getUserMedia in a hidden web view -> 16 kHz PCM -> Speech.
    func runWebKitTest(host: UIView) {
        reset("Keyboard method (WebKit capture), 5 s — say something")
        guard startRecognition() else { running = false; return }
        let cap = WebAudioCapture()
        capture = cap
        cap.onReady = { [weak self, weak cap] in self?.add("✓ WebKit page ready"); cap?.start() }
        cap.onStarted = { [weak self] rate in self?.add("✓ WebKit mic started (\(Int(rate)) Hz)") }
        cap.onAudio = { [weak self] data, rms in
            guard let self = self else { return }
            let frames = data.count / 2
            if self.samples == 0 { self.add("✓ Audio arriving") }
            self.samples += frames
            self.level = CGFloat(min(1, rms * 12))
            guard let buf = AVAudioPCMBuffer(pcmFormat: self.pcm, frameCapacity: AVAudioFrameCount(frames)), let dst = buf.int16ChannelData?[0] else { return }
            buf.frameLength = AVAudioFrameCount(frames)
            data.withUnsafeBytes { raw in if let src = raw.bindMemory(to: Int16.self).baseAddress { dst.update(from: src, count: frames) } }
            self.request?.append(buf)
        }
        cap.onEnded = { [weak self] reason in if reason != "stopped" { self?.add("✗ WebKit capture ended: \(reason)") } }
        cap.attach(to: host)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) { [weak self] in self?.finish() }
    }

    /// Plain AVAudioEngine test (proves the mic + speech work in the app itself).
    func runEngineTest() {
        reset("App microphone (AVAudioEngine), 4 s — say something")
        guard startRecognition() else { running = false; return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let e = AVAudioEngine()
            engine = e
            let fmt = e.inputNode.outputFormat(forBus: 0)
            rate = fmt.sampleRate > 0 ? fmt.sampleRate : 44_100
            add("• Input: \(Int(fmt.sampleRate)) Hz, \(fmt.channelCount) ch")
            e.inputNode.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] b, _ in
                self?.request?.append(b)
                if let ch = b.floatChannelData?[0], b.frameLength > 0 {
                    let l = CGFloat(min(1, abs(ch[0]) * 14))
                    DispatchQueue.main.async { self?.level = l; self?.samples += Int(b.frameLength) }
                }
            }
            e.prepare()
            try e.start()
            add("✓ AVAudioEngine started")
        } catch {
            let ns = error as NSError
            add("✗ AVAudioEngine: \(ns.domain) code \(ns.code): \(ns.localizedDescription)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.finish() }
    }

    private func reset(_ title: String) {
        stopAll()
        refresh()
        log = ["▶︎ " + title, "• Mic: \(mic) · Speech: \(speech)"]
        transcript = ""
        samples = 0
        rate = WebAudioCapture.sampleRate
        running = true
    }

    private func finish() {
        guard running else { return }
        request?.endAudio()
        capture?.stop()
        if let e = engine { e.stop(); e.inputNode.removeTap(onBus: 0) }
        add(String(format: "• Captured %.1f s of audio", Double(samples) / rate))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.add(self.transcript.isEmpty ? "✗ No words recognized" : "✓ Heard: “\(self.transcript)”")
            self.stopAll()
        }
    }

    func stopAll() {
        running = false
        task?.cancel(); task = nil
        request = nil
        capture?.tearDown(); capture = nil
        if let e = engine { if e.isRunning { e.stop() }; e.inputNode.removeTap(onBus: 0); engine = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        level = 0
    }
}

/// Permission helpers shared by the app screens.
enum KeyboardMic {
    static func permission() -> String {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return "granted"
            case .denied: return "denied"
            default: return "not asked"
            }
        }
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return "granted"
        case .denied: return "denied"
        default: return "not asked"
        }
    }
    static func request(_ done: @escaping (Bool) -> Void) {
        if #available(iOS 17.0, *) { AVAudioApplication.requestRecordPermission(completionHandler: done) }
        else { AVAudioSession.sharedInstance().requestRecordPermission(done) }
    }
    static func name(_ s: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "granted"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not asked"
        @unknown default: return "unknown"
        }
    }
    static func recognizer() -> SFSpeechRecognizer? {
        if let r = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), r.isAvailable { return r }
        return SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }
}

/// Invisible view that gives the WebKit test a place in the view hierarchy.
struct HostViewReader: UIViewRepresentable {
    let onView: (UIView) -> Void
    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        DispatchQueue.main.async { onView(v) }
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct MicDiagnosticsView: View {
    @StateObject private var d = MicDiagnostics()
    @State private var host: UIView?
    private let store = SharedStore.shared

    func row(_ title: String, _ value: String, ok: Bool?) -> some View {
        HStack {
            Image(systemName: ok == nil ? "questionmark.circle" : (ok! ? "checkmark.circle.fill" : "xmark.circle.fill"))
                .foregroundColor(ok == nil ? .secondary : (ok! ? .green : .red))
            Text(title)
            Spacer()
            Text(value).foregroundColor(.secondary).multilineTextAlignment(.trailing)
        }
    }

    var fullAccessText: (String, Bool?) {
        guard store.isShared else { return ("Check Settings (App Group off)", nil) }
        guard let fa = store.keyboardFullAccess else { return ("Open the keyboard once", nil) }
        return (fa ? "On" : "Off", fa)
    }

    var body: some View {
        List {
            Section {
                row("Microphone", d.mic, ok: d.mic == "granted")
                row("Speech recognition", d.speech, ok: d.speech == "granted")
                row("Recognizer", d.recognizer, ok: d.recognizer.contains("available") && !d.recognizer.contains("unavailable"))
                row("On-device speech", d.onDevice, ok: d.onDevice == "Yes" ? true : nil)
                row("App Group shared", store.isShared ? "Yes" : "No (free Apple ID)", ok: store.isShared ? true : nil)
                row("Keyboard Full Access", fullAccessText.0, ok: fullAccessText.1)
                Button { d.requestAll() } label: { Label("Allow microphone & speech", systemImage: "mic.badge.plus") }
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } label: { Label("Open Settings (Full Access, Microphone)", systemImage: "gear") }
            } header: { Text("Status") } footer: {
                Text("Voice typing in the keyboard needs: Allow Full Access ON (Settings > General > Keyboard > Keyboards > HelloHex), Microphone and Speech Recognition allowed for HelloHex, and Dictation enabled (Settings > General > Keyboard > Enable Dictation).")
            }

            Section {
                Button { if let h = host { d.runWebKitTest(host: h) } } label: {
                    Label("Test keyboard mic method (5 s)", systemImage: "waveform")
                }.disabled(d.running || host == nil)
                Button { d.runEngineTest() } label: {
                    Label("Test app microphone (4 s)", systemImage: "mic")
                }.disabled(d.running)
                if d.running {
                    ProgressView(value: Double(d.level)).tint(Brand.accent)
                }
                ForEach(Array(d.log.enumerated()), id: \.offset) { _, l in
                    Text(l).font(.system(size: 12, design: .monospaced))
                }
                if !d.log.isEmpty {
                    Button("Copy test log") { UIPasteboard.general.string = d.log.joined(separator: "\n") }
                }
            } header: { Text("Live test") }

            Section {
                if !store.keyboardMicLog.isEmpty {
                    Text(store.keyboardMicLog).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    Button("Copy keyboard log") { UIPasteboard.general.string = store.keyboardMicLog }
                } else {
                    Text(store.isShared
                         ? "No keyboard mic attempt yet. Tap the mic in the keyboard, then come back."
                         : "Without the App Group (free Apple ID) the keyboard can't share its log here. If the mic fails in the keyboard, its panel shows the same step-by-step details and a Copy details button.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            } header: { Text("Last keyboard attempt") }
        }
        .background(HostViewReader { host = $0 }.frame(width: 1, height: 1))
        .navigationTitle("Mic diagnostics")
        .onAppear { d.refresh() }
        .onDisappear { d.stopAll() }
    }
}
