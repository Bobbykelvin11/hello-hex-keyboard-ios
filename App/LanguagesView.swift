import SwiftUI
import UIKit

/// Settings > Languages: the typing language (Automatic follows dictation), and a layout per language.
struct LanguagesView: View {
    @State private var prefs = SharedStore.shared.languagePrefs
    @State private var copied = false
    private let store = SharedStore.shared

    private let bg = Color(red: 0.055, green: 0.059, blue: 0.067)
    private let card = Color(red: 0.11, green: 0.114, blue: 0.125)
    private let line = Color.white.opacity(0.08)
    private let green = Color(red: 0.2, green: 0.78, blue: 0.4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // Automatic: typing follows dictation
                Button { set { $0.typing = "auto" } } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(auto ? green : Color.white.opacity(0.14))
                            if auto { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundColor(.white) }
                        }
                        .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatic").font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                            Text("\(dictation.native), same as dictation").font(.system(size: 14)).foregroundColor(.white.opacity(0.55))
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(card))
                }
                .buttonStyle(.plain)

                header("Dictation language")
                VStack(spacing: 0) {
                    HStack {
                        Text("Speak in").foregroundColor(.white)
                        Spacer()
                        Picker("Speak in", selection: Binding(get: { prefs.dictation }, set: { v in set { $0.dictation = v } })) {
                            ForEach(KeyLanguages.all) { Text($0.native).tag($0.code) }
                        }
                        .pickerStyle(.menu).tint(.white.opacity(0.7))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(card))
                note("Whisper voice typing (free Groq key) uses this language, or detects it by itself if you turn on Auto-detect in the Voice tab. Apple speech uses it too.")
                if !dictation.isEnglish {
                    note("Dictation in \(dictation.name) keeps your words as spoken. The Pidgin and style clean-up are English only.")
                }

                header("Typing language")
                VStack(spacing: 0) {
                    ForEach(Array(KeyLanguages.all.enumerated()), id: \.element.id) { i, l in
                        Button { set { $0.typing = l.code } } label: {
                            HStack {
                                Text(l.native).foregroundColor(.white)
                                Spacer()
                                if !auto && prefs.typing == l.code { Image(systemName: "checkmark").foregroundColor(green).font(.system(size: 15, weight: .bold)) }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if i < KeyLanguages.all.count - 1 { Divider().background(line).padding(.leading, 14) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(card))

                header("Layout")
                VStack(spacing: 0) {
                    ForEach(Array(KeyLanguages.all.enumerated()), id: \.element.id) { i, l in
                        HStack {
                            Text(l.native).foregroundColor(.white)
                            Spacer()
                            Picker(l.native, selection: Binding(get: { KeyLanguages.layout(for: l, prefs: prefs) }, set: { v in set { $0.layouts[l.code] = v.rawValue } })) {
                                ForEach(KeyLayoutID.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.menu).tint(.white.opacity(0.7))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        if i < KeyLanguages.all.count - 1 { Divider().background(line).padding(.leading, 14) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(card))
                note("Accents and autocorrect still follow the language.")

                Button {
                    UIPasteboard.general.string = SettingsBridge.export(store)
                    copied = true
                } label: {
                    Label(copied ? "Copied. Now paste in the keyboard" : "Copy for keyboard", systemImage: copied ? "checkmark" : "doc.on.clipboard")
                        .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.2, green: 0.4, blue: 1.0)))
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                note("iPhones can't share settings between the app and a keyboard installed this way. Tap Copy, then in the keyboard long-press ✨ › Paste. You can also switch language and layout right in the keyboard: long-press the globe key.")
            }
            .padding(16)
        }
        .background(bg.ignoresSafeArea())
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
    }

    private var auto: Bool { prefs.typing.isEmpty || prefs.typing == "auto" }
    private var dictation: KeyLanguage { KeyLanguages.language(prefs.dictation) }

    private func set(_ change: (inout LanguagePrefs) -> Void) {
        var p = prefs
        change(&p)
        prefs = p
        store.languagePrefs = p
        copied = false
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.system(size: 20, weight: .bold)).foregroundColor(.white).padding(.top, 10).padding(.leading, 2)
    }

    private func note(_ t: String) -> some View {
        Text(t).font(.system(size: 13)).foregroundColor(.white.opacity(0.5)).padding(.horizontal, 4)
    }
}
