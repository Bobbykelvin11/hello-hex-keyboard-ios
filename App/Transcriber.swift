import SwiftUI
import AVFoundation

/// App-side dictation: record a WAV, transcribe with Whisper (on-device, free) or Apple speech, then write it
/// in the chosen style. Used by the Voice tab and the chat mic.
@MainActor
final class Transcriber: ObservableObject {
    let recorder = VoiceRecorder()
    @Published var working = false
    @Published var status = ""
    @Published var startedAt: Date?

    var recording: Bool { recorder.isRecording }

    func start() {
        status = ""
        Permissions.request { ok in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard ok else { self.status = "Allow the Microphone and Speech Recognition for HelloHex in Settings."; return }
                do {
                    try self.recorder.start()
                    self.startedAt = Date()
                    self.objectWillChange.send()
                } catch {
                    self.status = error.localizedDescription
                }
            }
        }
    }

    func cancel() {
        if let u = recorder.stop() { try? FileManager.default.removeItem(at: u) }
        startedAt = nil
        objectWillChange.send()
    }

    /// Stops and returns (raw, styled text). Empty strings when nothing was heard.
    func stop(style: VoiceStyle, translate: String) async -> (raw: String, text: String, engine: String) {
        guard let url = recorder.stop() else { return ("", "", "") }
        startedAt = nil
        working = true
        status = "Transcribing…"
        defer { working = false; try? FileManager.default.removeItem(at: url) }
        let s = SharedStore.shared
        let custom = s.voiceCorrections + s.voiceMemory.corrections
        var raw = ""
        var engine = "Apple speech"
        var viaGroq = false
        // Whisper through the user's free Groq key first (when chosen and a gsk_ key exists); anything else falls back below
        if s.speechPlan(fullAccess: true).plan == .whisper,
           let g = try? await GroqVoice.transcribe(file: url, store: s), !g.text.isEmpty {
            raw = g.text
            engine = "Whisper (Groq \(g.model))"
            viaGroq = true
        }
        // the Whisper models are English only: other dictation languages use Apple speech
        let useWhisper = (UserDefaults.standard.string(forKey: "voiceEngine") ?? "whisper") == "whisper" && s.dictationLanguage.isEnglish
        if raw.isEmpty, useWhisper, let t = try? await WhisperEngine.shared.transcribe(url), !t.isEmpty {
            raw = VoiceText.cleanWhisper(t)
            engine = "Whisper \(WhisperEngine.shared.model)"
        }
        if raw.isEmpty {
            raw = (try? await AppleFileSpeech.transcribe(url, hints: VoiceText.hints(custom: custom, vocab: s.voiceVocab))) ?? ""
            engine = "Apple speech"
        }
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "Didn't catch that — try again."
            return ("", "", engine)
        }
        status = "Writing it \(style.title.lowercased())…"
        let text: String
        if viaGroq {
            let r = await HexVoiceAI.finishWhisper(raw, style: style, translate: translate, allowNetwork: true)
            text = r.text
            if r.polished { engine += " + Grok-style polish" }
        } else {
            text = await HexVoiceAI.process(raw, style: style, translate: translate, allowNetwork: true)
        }
        status = ""
        return (raw, text.isEmpty ? raw : text, engine)
    }
}

/// Hex-style hexagon record button with a pulsing ring.
struct HexRecordButton: View {
    let recording: Bool
    let working: Bool
    var size: CGFloat = 110
    var body: some View {
        ZStack {
            if recording {
                HexShape().stroke(Brand.accent.opacity(0.25), lineWidth: 10).frame(width: size * 1.25, height: size * 1.25)
            }
            HexShape().fill(Brand.orb).frame(width: size, height: size)
                .shadow(color: Brand.accent.opacity(0.35), radius: 18, y: 8)
            if working {
                ProgressView().tint(.white).scaleEffect(1.4)
            } else {
                Image(systemName: recording ? "stop.fill" : "mic.fill").font(.system(size: size * 0.32, weight: .bold)).foregroundColor(.white)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: recording)
    }
}

struct HexShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        let rad = min(r.width, r.height) / 2
        for i in 0..<6 {
            let a = CGFloat(Double(i) * 60 - 90) * .pi / 180
            let pt = CGPoint(x: c.x + rad * cos(a), y: c.y + rad * sin(a))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

struct LevelBars: View {
    @ObservedObject var recorder: VoiceRecorder
    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(recorder.levels.indices, id: \.self) { i in
                Capsule().fill(Brand.orb).frame(width: 4, height: max(4, recorder.levels[i] * 60))
            }
        }
        .frame(height: 64)
        .animation(.linear(duration: 0.05), value: recorder.levels)
    }
}
