import SwiftUI
import UIKit
import AVFoundation

/// Records 16 kHz mono Int16 from the mic while the app is warm. Audio-thread safe.
final class WarmCapture {
    let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Int16] = []
    private var recording = false
    private var lastPost: CFTimeInterval = 0
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private let maxSamples = 16000 * 300   // 5 minutes

    func startEngine() throws {
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
            throw NSError(domain: "HelloHex", code: 10, userInfo: [NSLocalizedDescriptionKey: "No microphone input is available."])
        }
        converter = AVAudioConverter(from: fmt, to: target)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in self?.handle(buf) }
        engine.prepare()
        try engine.start()
    }

    func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
    }

    func begin() { lock.lock(); samples = []; recording = true; lock.unlock() }
    func cancel() { lock.lock(); samples = []; recording = false; lock.unlock() }
    func end() -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        recording = false
        let s = samples
        samples = []
        return s
    }

    private func handle(_ buf: AVAudioPCMBuffer) {
        lock.lock(); let rec = recording; lock.unlock()
        guard rec else { return }
        // level for the keyboard waveform (about 11 per second)
        if let ch = buf.floatChannelData?[0], buf.frameLength > 0 {
            var sum: Float = 0
            let n = Int(buf.frameLength)
            for i in 0..<n { sum += ch[i] * ch[i] }
            let rms = Double((sum / Float(n)).squareRoot())
            let now = CACurrentMediaTime()
            if now - lastPost > 0.09 {
                lastPost = now
                WarmBridge.postLevel(min(1, rms * 7))
            }
        }
        guard let conv = converter else { return }
        let ratio = target.sampleRate / buf.format.sampleRate
        let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buf
        }
        guard err == nil, out.frameLength > 0, let p = out.int16ChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: p, count: Int(out.frameLength))
        lock.lock()
        if samples.count < maxSamples { samples.append(contentsOf: chunk) }
        lock.unlock()
    }

    static func wav(_ samples: [Int16]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}

/// The warm voice session. Started once from the app (hellohex://warm). It holds a background audio
/// session (UIBackgroundModes: audio, no entitlement needed) so the keyboard's mic button can start and
/// stop recording without leaving the keyboard. Whisper transcribes in the background, the text goes
/// back through the hand-off (App Group or pasteboard) and a Darwin "result" signal.
@MainActor
final class WarmSession: ObservableObject {
    static let shared = WarmSession()

    @Published var isWarm = false
    @Published var recording = false
    @Published var working = false
    @Published var warmUntil: Date?
    @Published var status = "Voice session is off."
    @Published var lastText = ""

    static let minuteChoices = [5, 10, 30]
    var idleMinutes: Int {
        get { let v = UserDefaults.standard.integer(forKey: "warmMinutes"); return v == 0 ? 10 : v }
        set { UserDefaults.standard.set(newValue, forKey: "warmMinutes"); if isWarm { extend() } }
    }

    private let capture = WarmCapture()
    private var listener: WarmListener?
    private var tick: Timer?
    private var observers: [NSObjectProtocol] = []

    // MARK: on / off

    func enable() async {
        guard !isWarm else { extend(); WarmBridge.post("ready"); return }
        status = "Asking for the microphone…"
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
        }
        guard ok else { status = "Allow the Microphone for HelloHex in Settings > HelloHex, then try again."; return }
        do {
            let s = AVAudioSession.sharedInstance()
            // playAndRecord + mixWithOthers: keeps recording alive in the background without stopping your music.
            try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker])
            try s.setActive(true)
            try capture.startEngine()
        } catch {
            status = "Couldn't start the voice session: \(error.localizedDescription)"
            return
        }
        isWarm = true
        listenForKeyboard()
        watchAudioSystem()
        extend()
        tick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIdle() }
        }
        if (UserDefaults.standard.string(forKey: "voiceEngine") ?? "whisper") == "whisper" {
            WhisperEngine.shared.holdLoaded = true
            Task { _ = await WhisperEngine.shared.prepare() }     // load / download Whisper now, not on your first dictation
        }
        status = "Voice session is on. Swipe back to your keyboard."
        WarmBridge.post("ready")
    }

    func disable(announce: Bool = true) {
        guard isWarm || recording else { isWarm = false; return }
        capture.cancel()
        capture.stopEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        tick?.invalidate(); tick = nil
        listener?.stop(); listener = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        isWarm = false
        recording = false
        warmUntil = nil
        WhisperEngine.shared.holdLoaded = false
        status = "Voice session is off."
        if announce { WarmBridge.post("cold") }
    }

    private func extend() {
        warmUntil = Date().addingTimeInterval(Double(idleMinutes) * 60)
    }

    private func checkIdle() {
        guard isWarm, !recording, !working, let u = warmUntil else { return }
        if Date() > u { disable() }
    }

    // MARK: keyboard commands

    private func listenForKeyboard() {
        listener = WarmListener([
            "ping": { [weak self] in if self?.isWarm == true { WarmBridge.post("pong") } },
            "start": { [weak self] in self?.startRecording() },
            "stop": { [weak self] in self?.stopRecording() },
            "cancel": { [weak self] in self?.cancelRecording() },
        ])
    }

    private func startRecording() {
        guard isWarm, !recording else { return }
        if !capture.engine.isRunning { try? capture.startEngine() }
        capture.begin()
        recording = true
        extend()
        status = "Recording from the keyboard…"
        WarmBridge.post("started")
    }

    private func cancelRecording() {
        guard recording else { return }
        capture.cancel()
        recording = false
        extend()
        status = "Voice session is on."
    }

    private func stopRecording() {
        guard recording else { WarmBridge.post("empty"); return }
        recording = false
        let samples = capture.end()
        extend()
        guard samples.count > 16000 / 4 else { status = "Voice session is on."; WarmBridge.post("empty"); return }
        working = true
        status = "Transcribing…"
        Task { await transcribeAndDeliver(samples) }
    }

    private func transcribeAndDeliver(_ samples: [Int16]) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hellohex-warm-\(UUID().uuidString).wav")
        try? WarmCapture.wav(samples).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let custom = SharedStore.shared.voiceCorrections + SharedStore.shared.voiceMemory.corrections
        let useWhisper = (UserDefaults.standard.string(forKey: "voiceEngine") ?? "whisper") == "whisper" && SharedStore.shared.dictationLanguage.isEnglish
        var raw = ""
        var used = "Apple speech"
        var viaGroq = false
        let st = SharedStore.shared
        if st.speechPlan(fullAccess: true).plan == .whisper,
           let g = try? await GroqVoice.transcribe(file: url, store: st), !g.text.isEmpty {
            raw = g.text
            used = "Whisper (Groq)"
            viaGroq = true
        } else if useWhisper, let t = try? await WhisperEngine.shared.transcribe(url), !t.isEmpty {
            raw = t
            used = "Whisper \(WhisperEngine.shared.model)"
        } else {
            raw = (try? await AppleFileSpeech.transcribe(url, hints: VoiceText.hints(custom: custom, vocab: SharedStore.shared.voiceVocab))) ?? ""
        }
        guard !raw.isEmpty else {
            working = false
            status = "Voice session is on. Didn't catch that."
            WarmBridge.post("empty")
            return
        }
        let style = SharedStore.shared.voiceStyle
        let final = viaGroq
            ? await HexVoiceAI.finishWhisper(raw, style: style, translate: SharedStore.shared.voiceTranslate, allowNetwork: true).text
            : await HexVoiceAI.process(raw, style: style, translate: SharedStore.shared.voiceTranslate, allowNetwork: true)
        guard !final.isEmpty else { working = false; WarmBridge.post("empty"); return }

        SharedStore.shared.addVoiceHistory(raw: raw, text: final, style: style)
        SharedStore.shared.updateVoiceMemory { $0.noteUsed(final) }
        SharedStore.shared.setPendingDictation(final)
        UIPasteboard.general.string = final
        lastText = final
        working = false
        extend()
        status = "Voice session is on. Last: \(used)."
        WarmBridge.post("result")
    }

    // MARK: audio system events (calls, route changes)

    private func watchAudioSystem() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor in
                if type == .began {
                    self.status = "Paused by another app or call…"
                    self.capture.cancel()
                    self.recording = false
                } else {
                    self.restartAudio()
                }
            }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: capture.engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.restartAudio() }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.restartAudio() }
        })
    }

    private func restartAudio() {
        guard isWarm else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            capture.stopEngine()
            try capture.startEngine()
            status = "Voice session is on."
        } catch {
            disable()
            status = "Voice session stopped (\(error.localizedDescription)). Start it again."
        }
    }
}

/// Card in the Voice tab: start the warm session once, then dictate from the keyboard button.
struct WarmCard: View {
    @ObservedObject private var warm = WarmSession.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: warm.isWarm ? "waveform.circle.fill" : "waveform.circle")
                    .font(.system(size: 26)).foregroundColor(warm.isWarm ? .green : Brand.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keyboard voice session").font(.headline)
                    Text(warm.status).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
            }
            if warm.isWarm {
                if let u = warm.warmUntil {
                    Text("Stays on until \(u.formatted(date: .omitted, time: .shortened)) of no use. The orange mic dot is expected.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Text("Now swipe back to your keyboard. Tap its mic to record, ✓ to stop. The text appears in your message.")
                    .font(.callout)
            } else {
                Text("Only needed if the keyboard's own mic can't record on your phone. Start it once, then swipe back — recording starts and stops from the keyboard button.")
                    .font(.callout).foregroundColor(.secondary)
            }
            Picker("Keep warm for", selection: Binding(get: { warm.idleMinutes }, set: { warm.idleMinutes = $0 })) {
                ForEach(WarmSession.minuteChoices, id: \.self) { Text("\($0) min").tag($0) }
            }.pickerStyle(.segmented)
            Button {
                if warm.isWarm { warm.disable() } else { Task { await warm.enable() } }
            } label: {
                Text(warm.isWarm ? "Turn voice session off" : "Start voice session")
                    .font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(warm.isWarm ? Color.red : Brand.accent))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }
}
