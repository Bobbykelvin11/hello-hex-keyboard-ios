import SwiftUI
import UIKit

final class VoiceSettings: ObservableObject {
    private let s = SharedStore.shared
    @Published var style: VoiceStyle { didSet { s.voiceStyle = style } }
    @Published var translate: String { didSet { s.voiceTranslate = translate } }
    @Published var history: [VoiceEntry] = []
    @Published var words: [VoiceCorrection] = []
    @Published var vocab: [String] = []
    @Published var engine: String { didSet { UserDefaults.standard.set(engine, forKey: "voiceEngine") } }
    /// 1.3.0: Whisper through the free Groq key, Apple speech, or Automatic (Whisper when a key exists).
    @Published var speech: SpeechEngine { didSet { s.speechEngine = speech } }
    @Published var whisperAuto: Bool { didSet { s.whisperAutoLanguage = whisperAuto } }

    init() {
        style = SharedStore.shared.voiceStyle
        translate = SharedStore.shared.voiceTranslate
        engine = UserDefaults.standard.string(forKey: "voiceEngine") ?? "whisper"
        speech = SharedStore.shared.speechEngine
        whisperAuto = SharedStore.shared.whisperAutoLanguage
        reload()
    }

    func reload() {
        history = s.voiceHistory
        words = s.voiceCorrections
        vocab = s.voiceVocab
    }

    func addWord(from: String, to: String) {
        let f = from.trimmingCharacters(in: .whitespacesAndNewlines), t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if f.isEmpty {
            var v = s.voiceVocab
            if !v.contains(t) { v.append(t) }
            s.voiceVocab = v
        } else {
            s.addVoiceCorrection(VoiceCorrection(from: f, to: t))
        }
        reload()
    }
    func removeWords(at o: IndexSet) { for i in o { s.removeVoiceCorrection(words[i]) }; reload() }
    func removeVocab(at o: IndexSet) { var v = vocab; v.remove(atOffsets: o); s.voiceVocab = v; reload() }
    func removeHistory(at o: IndexSet) { var h = history; h.remove(atOffsets: o); s.voiceHistory = h; reload() }
    func clearHistory() { s.clearVoiceHistory(); reload() }
}

struct VoiceView: View {
    @EnvironmentObject var router: AppRouter
    @StateObject private var t = Transcriber()
    @StateObject private var vs = VoiceSettings()
    @ObservedObject private var whisper = WhisperEngine.shared
    @State private var result = ""
    @State private var engineUsed = ""
    @State private var heard = ""
    @State private var meant = ""
    @State private var whisperModel = WhisperEngine.storedModel
    @State private var testing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 16) {
                        Text(t.recording ? "Listening…" : "Talk instead of type").font(.system(size: 24, weight: .bold))
                        Button { toggle() } label: { HexRecordButton(recording: t.recording, working: t.working) }
                            .buttonStyle(.plain)
                            .disabled(t.working)
                        if t.recording {
                            LevelBars(recorder: t.recorder)
                        } else if !t.status.isEmpty {
                            Text(t.status).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                        } else {
                            Text("Tap, talk, tap again. Nigerian English and Pidgin are understood; it writes clean English.")
                                .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                        }
                        Picker("Style", selection: $vs.style) {
                            ForEach(VoiceStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(vs.style.caption).font(.caption).foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                if !result.isEmpty {
                    Section("Result (copied)") {
                        Text(result).textSelection(.enabled)
                        HStack {
                            Button { UIPasteboard.general.string = result } label: { Label("Copy", systemImage: "doc.on.doc") }
                            Spacer()
                            ShareLink(item: result) { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                        .buttonStyle(.borderless)
                        if !engineUsed.isEmpty { Text(engineUsed).font(.caption).foregroundColor(.secondary) }
                    }
                }

                Section {
                    WarmCard()
                } header: { Text("Keyboard voice backup") } footer: {
                    Text("The keyboard records by itself. Only if your iPhone blocks the keyboard mic, start this once and the Hex key keeps working without leaving your chat.")
                }

                Section {
                    Picker("Voice engine", selection: $vs.speech) {
                        Text("Automatic").tag(SpeechEngine.auto)
                        Text("Whisper (free, Groq key)").tag(SpeechEngine.whisper)
                        Text("Apple speech").tag(SpeechEngine.apple)
                    }
                    let plan = SharedStore.shared.speechPlan(fullAccess: true)
                    Label(plan.plan == .whisper ? "Using Whisper (\(plan.reason))" : "Using Apple speech (\(plan.reason))",
                          systemImage: plan.plan == .whisper ? "waveform.badge.mic" : "applelogo")
                        .font(.footnote).foregroundColor(.secondary)
                    Toggle("Auto-detect the language", isOn: $vs.whisperAuto)
                    Button { testVoice() } label: {
                        Label(testing ? "Listening for 5 seconds… say something" : "Test voice", systemImage: "mic")
                    }
                    .disabled(t.recording || t.working || testing)
                    Link(destination: URL(string: "https://console.groq.com/keys")!) {
                        Label("Get a free Groq key", systemImage: "key")
                    }
                } header: { Text("Whisper voice typing") } footer: {
                    Text("Whisper through your own free Groq key (paste it in Settings › AI, then copy the settings for the keyboard) turns long, rambling Nigerian English or Pidgin into clean English. With no key, or offline, Apple speech is used. The free key allows about 2 hours of audio per hour.")
                }

                Section("Options") {
                    Picker("Translate what I say", selection: $vs.translate) {
                        Text("Off").tag("")
                        ForEach(Languages.all, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Offline backup engine", selection: $vs.engine) {
                        Text("Whisper (on-device, free)").tag("whisper")
                        Text("Apple speech").tag("apple")
                    }
                    if vs.engine == "whisper" {
                        Picker("Whisper model", selection: $whisperModel) {
                            ForEach(WhisperEngine.models, id: \.self) { m in Text("\(m.capitalized) (\(WhisperEngine.sizeNote(m)))").tag(m) }
                        }
                        Text(whisper.status).font(.caption).foregroundColor(.secondary)
                            .onChange(of: whisperModel) { m in whisper.model = m }
                    }
                }

                Section {
                    HStack {
                        TextField("Heard (optional)", text: $heard).textInputAutocapitalization(.never)
                        Image(systemName: "arrow.right").foregroundColor(.secondary)
                        TextField("Write as", text: $meant)
                        Button { vs.addWord(from: heard, to: meant); heard = ""; meant = "" } label: { Image(systemName: "plus.circle.fill") }
                            .disabled(meant.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ForEach(vs.words) { w in Text("\(w.from) → \(w.to)") }.onDelete { vs.removeWords(at: $0) }
                    ForEach(vs.vocab, id: \.self) { w in Label(w, systemImage: "text.word.spacing") }.onDelete { vs.removeVocab(at: $0) }
                } header: { Text("My words") } footer: {
                    Text("Names and slang spelled your way. Leave “Heard” empty to just teach a word. Then use Keyboard › Copy settings for keyboard.")
                }

                Section {
                    if vs.history.isEmpty { Text("No dictations yet.").foregroundColor(.secondary) }
                    ForEach(vs.history) { e in
                        Button { UIPasteboard.general.string = e.text; result = e.text } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(e.text).foregroundColor(.primary).lineLimit(3)
                                Text("\((VoiceStyle(rawValue: e.style) ?? .polished).title) · \(e.date.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    .onDelete { vs.removeHistory(at: $0) }
                } header: {
                    HStack { Text("History"); Spacer(); if !vs.history.isEmpty { Button("Clear") { vs.clearHistory() }.font(.caption) } }
                }

                Section("Credits") {
                    Text("Voice ideas from Hex by Kit Langton (MIT license, github.com/kitlangton/Hex). On-device Whisper by WhisperKit (MIT, Argmax).")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Voice")
            .onAppear {
                vs.reload()
                if router.autoDictate { router.autoDictate = false; if !t.recording { t.start() } }
            }
        }
    }

    private func finishRecording() async {
        let r = await t.stop(style: vs.style, translate: vs.translate)
        guard !r.text.isEmpty else { return }
        result = r.text
        engineUsed = r.engine
        UIPasteboard.general.string = r.text
        SharedStore.shared.setPendingDictation(r.text)
        SharedStore.shared.addVoiceHistory(raw: r.raw, text: r.text, style: vs.style)
        vs.reload()
    }

    private func toggle() {
        if t.recording {
            Task { await finishRecording() }
        } else {
            result = ""
            t.start()
        }
    }

    /// Records 5 seconds, then runs the real pipeline and shows which engine answered.
    private func testVoice() {
        guard !t.recording, !t.working else { return }
        result = ""
        engineUsed = ""
        testing = true
        t.start()
        Task {
            try? await Task.sleep(nanoseconds: 5_500_000_000)
            if t.recording { await finishRecording() }
            testing = false
        }
    }
}
