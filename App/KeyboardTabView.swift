import SwiftUI
import UIKit

struct KeyboardTabView: View {
    @EnvironmentObject var router: AppRouter
    @State private var tryText = ""
    @State private var copied = false
    private let s = SharedStore.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Brand.orb).frame(width: 52, height: 52)
                                Image(systemName: "keyboard.fill").font(.system(size: 22, weight: .semibold)).foregroundColor(.white)
                            }
                            VStack(alignment: .leading) {
                                Text("HelloHex Keyboard").font(.system(size: 19, weight: .bold))
                                Text(statusLine).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Turn it on (once)") {
                    step(1, "Open Settings › General › Keyboard › Keyboards")
                    step(2, "Add New Keyboard… › HelloHex")
                    step(3, "Tap HelloHex › turn on Allow Full Access (needed for AI and voice)")
                    step(4, "In any app, hold 🌐 and pick HelloHex")
                    Button {
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    } label: { Label("Open Settings", systemImage: "gear") }
                    Button { Permissions.request() } label: { Label("Allow microphone & speech", systemImage: "mic.badge.plus") }
                }

                Section {
                    Button {
                        UIPasteboard.general.string = SettingsBridge.export(s)
                        copied = true
                    } label: { Label(copied ? "Copied — now paste in the keyboard" : "Copy settings for keyboard", systemImage: "doc.on.clipboard.fill") }
                } header: { Text("Send your key and words to the keyboard") } footer: {
                    Text("Free Apple ID installs can't share settings between the app and the keyboard. Tap this, then in the keyboard long-press ✨ (or ✨ › Settings) and tap “Paste Groq key or settings”.")
                }

                Section("How to use") {
                    tip("sparkles", "Tap ✨ for AI tools", "Magic, Reply, Rewrite, Fix grammar, Tone, Translate, Expand, Shorten, Summarize, Paraphrase, Emojify, Continue, Ask AI and Write for me. The result replaces your text; tap “New version” for another one, or Undo.")
                    tip("arrowshape.turn.up.left.fill", "Reply", "Paste the message you got into the box, tap ✨ › Reply: it answers exactly that message.")
                    tip("hexagon.fill", "Hex key = voice", "Tap the hexagon, talk, tap ✓. Or hold it, talk, and let go. Recording stays on the keyboard; the clean text replaces the box.")
                    tip("waveform", "Voice styles", "Polished, Casual, Notes or As said: ✨ › Voice style. Say “comma”, “period”, “new line”; say “first … second …” for a list; “3pm, actually 4pm” keeps 4pm.")
                    tip("clock.arrow.circlepath", "History", "✨ › History shows your last dictations; tap one to put it back.")
                    tip("hand.tap.fill", "Long-press ✨", "Opens keyboard settings: style, translate what I say, hold to talk, autocorrect, paste key.")
                }

                Section("Try it here") {
                    TextEditor(text: $tryText).frame(minHeight: 120)
                }

                Section {
                    NavigationLink("Mic diagnostics") { MicDiagnosticsView() }
                }
            }
            .navigationTitle("Keyboard")
            .navigationDestination(isPresented: $router.showDiagnostics) { MicDiagnosticsView() }
        }
    }

    private var statusLine: String {
        guard let seen = s.keyboardSeenAt else { return "Not used yet — turn it on below." }
        let fa = s.keyboardFullAccess == true ? "Full Access on" : "Full Access off"
        return "Last used \(seen.formatted(date: .omitted, time: .shortened)) · \(fa)"
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                .frame(width: 24, height: 24).background(Circle().fill(Brand.accent))
            Text(text).font(.system(size: 15))
        }
    }

    private func tip(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundColor(Brand.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(text).font(.system(size: 13)).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct SettingsView: View {
    @State private var key = SharedStore.shared.apiKey
    @State private var model = SharedStore.shared.model
    @State private var provider = SharedStore.shared.provider
    @State private var replaceField = SharedStore.shared.voiceReplacesField
    @State private var holdToTalk = SharedStore.shared.holdToTalk
    @State private var autocorrect = SharedStore.shared.autocorrect
    @State private var autoCap = SharedStore.shared.autoCapitalize
    @State private var haptics = SharedStore.shared.haptics
    @State private var testResult = ""
    @State private var testing = false
    private let s = SharedStore.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Engine", selection: $provider) {
                        ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: provider) { s.provider = $0 }
                    SecureField("Groq key (gsk_…)", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: key) { s.apiKey = $0 }
                    Link(destination: URL(string: "https://console.groq.com/keys")!) { Label("Get a free Groq key", systemImage: "key.fill") }
                    TextField("Model (blank = llama-3.3-70b)", text: $model)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: model) { s.model = $0 }
                    Button {
                        test()
                    } label: { HStack { Text("Test AI"); if testing { Spacer(); ProgressView() } } }
                    if !testResult.isEmpty { Text(testResult).font(.footnote).foregroundColor(.secondary) }
                } header: { Text("AI (free)") } footer: {
                    Text("Order: Apple on-device AI (iOS 26 iPhones) → your free Groq key (llama-3.3-70b, falls back to 8b) → free no-key AI (slow) → offline rules. Engine now: \(AIService.engineSummary(allowNetwork: true))")
                }

                Section("Voice") {
                    Toggle("Voice replaces the whole field", isOn: $replaceField).onChange(of: replaceField) { s.voiceReplacesField = $0 }
                    Toggle("Hold Hex key to talk", isOn: $holdToTalk).onChange(of: holdToTalk) { s.holdToTalk = $0 }
                }

                Section {
                    NavigationLink {
                        LanguagesView()
                    } label: {
                        LabeledContent("Languages") {
                            Text("\(SharedStore.shared.typingLanguage.native) · \(SharedStore.shared.typingLayout.title)")
                        }
                    }
                } footer: { Text("Typing language and keyboard layout: QWERTY, AZERTY, QWERTZ, Dvorak, Colemak and more.") }

                Section("Typing") {
                    Toggle("Autocorrect on space", isOn: $autocorrect).onChange(of: autocorrect) { s.autocorrect = $0 }
                    Toggle("Auto-capitalize", isOn: $autoCap).onChange(of: autoCap) { s.autoCapitalize = $0 }
                    Toggle("Haptics", isOn: $haptics).onChange(of: haptics) { s.haptics = $0 }
                }

                Section {
                    Button { UIPasteboard.general.string = SettingsBridge.export(s) } label: { Label("Copy settings for keyboard", systemImage: "doc.on.clipboard") }
                } footer: { Text("Then paste them in the keyboard (long-press ✨ › Paste).") }

                Section("About") {
                    LabeledContent("Version", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "")
                    Text("HelloHex by Bobby Media Co. Free: no account, no subscription. Voice features inspired by Hex (Kit Langton, MIT). Assistant ideas inspired by Hello AI. Whisper via WhisperKit (MIT). Word list data: FrequencyWords (CC BY-SA), WordNet.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func test() {
        testing = true
        testResult = ""
        Task {
            let r: String
            do {
                let out = try await AIService.chatReply([(role: "user", text: "Say hello in five words.")], allowNetwork: true)
                r = "✅ \(out.engine): \(out.text)"
            } catch {
                r = "❌ \(error.localizedDescription)"
            }
            await MainActor.run { testResult = r; testing = false }
        }
    }
}
