import SwiftUI
import UIKit

// MARK: Look

struct HHColors {
    let dark: Bool
    var tray: Color { dark ? Color(red: 0.106, green: 0.110, blue: 0.118) : Color(red: 0.945, green: 0.953, blue: 0.969) }
    var chip: Color { dark ? Color(red: 0.20, green: 0.205, blue: 0.22) : .white }
    var text: Color { dark ? .white : Color(red: 0.07, green: 0.08, blue: 0.10) }
    var sub: Color { dark ? Color.white.opacity(0.55) : Color.black.opacity(0.45) }
    var line: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    static let accent = Color(red: 0.200, green: 0.400, blue: 1.000)
    static let violet = Color(red: 0.545, green: 0.361, blue: 0.965)
    static let orb = LinearGradient(colors: [Color(red: 0.25, green: 0.55, blue: 1.0), Color(red: 0.55, green: 0.36, blue: 0.97)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct Hexagon: Shape {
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

// MARK: Top area (strip + bar)

struct TopArea: View {
    let model: HHModel
    @ObservedObject var ui: HHState

    var body: some View {
        let c = HHColors(dark: ui.isDark)
        VStack(spacing: 0) {
            if ui.promptActive {
                PromptStrip(model: model, ui: ui)
            } else if let e = ui.voiceError {
                VoiceErrorStrip(model: model, ui: ui, error: e)
            }
            BarView(model: model, ui: ui)
                .frame(height: KeyboardViewController.barHeight)
        }
        .background(c.tray)
    }
}

struct BarView: View {
    let model: HHModel
    @ObservedObject var ui: HHState

    var body: some View {
        let c = HHColors(dark: ui.isDark)
        ZStack {
            if ui.recording {
                RecordingBar(model: model, ui: ui)
            } else if ui.busy {
                BusyBar(model: model, ui: ui)
            } else {
                switch ui.bar {
                case .tools: ToolsRow(model: model, ui: ui)
                case .tones: TonesRow(model: model, ui: ui)
                case .languages: LanguagesRow(model: model, ui: ui)
                case .voiceStyles: VoiceStylesRow(model: model, ui: ui)
                case .layouts: LayoutsRow(model: model, ui: ui)
                case .normal: NormalBar(model: model, ui: ui)
                }
            }
            if let t = ui.toast {
                Text(t)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .padding(.horizontal, 50)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .foregroundColor(c.text)
    }
}

struct LogoButton: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HHColors.orb)
            Image(systemName: ui.bar == .normal ? "sparkles" : "xmark")
                .font(.system(size: 15, weight: .bold)).foregroundColor(.white)
        }
        .frame(width: 36, height: 36)
        .contentShape(Rectangle())
        .onTapGesture { model.toggleTools() }
        .onLongPressGesture(minimumDuration: 0.45) { model.toggleSettings() }
        .accessibilityLabel("HelloHex AI tools")
    }
}

/// The Hex key: tap = start/stop, hold = push-to-talk (let go to finish).
struct HexKey: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    @State private var down = false
    var body: some View {
        ZStack {
            Hexagon().fill(HHColors.orb)
            Image(systemName: ui.recording ? "checkmark" : "mic.fill")
                .font(.system(size: 15, weight: .bold)).foregroundColor(.white)
        }
        .frame(width: 38, height: 38)
        .scaleEffect(down ? 0.88 : 1)
        .animation(.easeOut(duration: 0.12), value: down)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !down { down = true; model.micDown() } }
            .onEnded { _ in down = false; model.micUp() })
        .accessibilityLabel("Dictate")
    }
}

struct NormalBar: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        HStack(spacing: 6) {
            LogoButton(model: model, ui: ui).padding(.leading, 6)
            if ui.undoVisible {
                HStack(spacing: 8) {
                    Button { model.undoLastChange() } label: {
                        Label("Undo \(ui.undoLabel.lowercased())", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(c.chip))
                    }
                    if ui.canAgain {
                        Button { model.again() } label: {
                            Label("New version", systemImage: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                .foregroundColor(.white)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Capsule().fill(HHColors.accent))
                        }
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                if !ui.engineBadge.isEmpty { EngineBadge(text: ui.engineBadge, dark: ui.isDark).padding(.trailing, 6) }
            } else {
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { i in
                        let p = i < ui.predictions.count ? ui.predictions[i] : ""
                        Button { model.choosePrediction(p) } label: {
                            Text(p)
                                .font(.system(size: 16, weight: ui.correctionIndex == i ? .semibold : .regular))
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(RoundedRectangle(cornerRadius: 8).fill(ui.correctionIndex == i ? c.chip : Color.clear).padding(.vertical, 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if i < 2 { Rectangle().fill(c.line).frame(width: 1, height: 22) }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            HexKey(model: model, ui: ui).padding(.trailing, 6)
        }
    }
}

struct Waveform: View {
    let levels: [CGFloat]
    let color: Color
    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule().fill(color).frame(width: 3, height: max(3, levels[i] * 26))
            }
        }
        .animation(.linear(duration: 0.08), value: levels)
    }
}

struct RecordingBar: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        HStack(spacing: 8) {
            Button { model.cancelVoice() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34).background(Circle().fill(c.chip))
            }
            .buttonStyle(.plain)
            .padding(.leading, 6)
            if ui.phase == .finishing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(!ui.finishNote.isEmpty ? ui.finishNote : (ui.style == .verbatim ? "Adding punctuation…" : "Writing it \(ui.style.title.lowercased())…"))
                        .font(.system(size: 14, weight: .semibold)).foregroundColor(c.sub).lineLimit(1).minimumScaleFactor(0.8)
                    if !ui.engineBadge.isEmpty { EngineBadge(text: ui.engineBadge, dark: ui.isDark) }
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 8) {
                    Waveform(levels: ui.levels, color: HHColors.accent)
                    if let s = ui.startedAt {
                        TimelineView(.periodic(from: s, by: 1)) { ctx in
                            let secs = max(0, Int(ctx.date.timeIntervalSince(s)))
                            Text(String(format: "%d:%02d", secs / 60, secs % 60))
                                .font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundColor(c.sub)
                        }
                    } else {
                        Text(ui.viaWarm ? "Connecting…" : "Starting…").font(.system(size: 13)).foregroundColor(c.sub)
                    }
                    if !ui.engineBadge.isEmpty { EngineBadge(text: ui.engineBadge, dark: ui.isDark) }
                    if ui.holding { Text("Release to finish").font(.system(size: 11, weight: .semibold)).foregroundColor(c.sub) }
                }
                .frame(maxWidth: .infinity)
            }
            Button { model.finishVoice() } label: {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    .frame(width: 34, height: 34).background(Circle().fill(HHColors.accent))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
        }
    }
}

/// Small "Whisper" / "Apple" tag: which engine wrote the dictation.
struct EngineBadge: View {
    let text: String
    let dark: Bool
    var body: some View {
        let c = HHColors(dark: dark)
        Text(text)
            .font(.system(size: 10, weight: .bold)).foregroundColor(c.sub)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(c.chip))
            .accessibilityLabel("Voice engine: \(text)")
    }
}

struct BusyBar: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HHColors.orb)
                ProgressView().tint(.white)
            }
            .frame(width: 36, height: 36).padding(.leading, 6)
            Text(ui.busyLabel).font(.system(size: 14, weight: .semibold)).foregroundColor(c.sub)
            Spacer()
            Button("Stop") { model.stopAI() }
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(c.chip))
                .buttonStyle(.plain)
                .padding(.trailing, 8)
        }
    }
}

struct Chip: View {
    let title: String
    var icon: String? = nil
    var emoji: String? = nil
    var selected = false
    let dark: Bool
    let action: () -> Void
    var body: some View {
        let c = HHColors(dark: dark)
        Button(action: action) {
            HStack(spacing: 5) {
                if let e = emoji { Text(e).font(.system(size: 14)) }
                if let i = icon { Image(systemName: i).font(.system(size: 12, weight: .semibold)).foregroundColor(selected ? .white : HHColors.accent) }
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            .foregroundColor(selected ? .white : c.text)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(selected ? AnyShapeStyle(HHColors.orb) : AnyShapeStyle(c.chip)))
            .overlay(Capsule().stroke(c.line, lineWidth: selected ? 0 : 0.5))
        }
        .buttonStyle(.plain)
    }
}

struct RowShell<Content: View>: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    let back: Bool
    @ViewBuilder let content: () -> Content
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        HStack(spacing: 4) {
            Button { back ? model.backToTools() : model.closeBar() } label: {
                Image(systemName: back ? "chevron.left" : "xmark").font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34).background(Circle().fill(c.chip))
            }
            .buttonStyle(.plain)
            .padding(.leading, 6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { content() }.padding(.horizontal, 4)
            }
        }
    }
}

struct ToolsRow: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        RowShell(model: model, ui: ui, back: false) {
            ForEach(HelloTool.allCases) { t in
                Chip(title: t.title, icon: t.icon, selected: t == .magic, dark: ui.isDark) { model.useTool(t) }
            }
            Chip(title: "\(ui.typingName) · \(ui.layoutID.title)", icon: "keyboard", dark: ui.isDark) { model.openLayouts() }
            Chip(title: "Voice style", icon: "waveform", dark: ui.isDark) { model.gridFeedback(); ui.bar = .voiceStyles }
            Chip(title: "History", icon: "clock.arrow.circlepath", dark: ui.isDark) { model.toggleHistory() }
            Chip(title: "Settings", icon: "gearshape.fill", dark: ui.isDark) { model.toggleSettings() }
        }
    }
}

struct TonesRow: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        RowShell(model: model, ui: ui, back: true) {
            ForEach(WritingTone.allCases) { t in
                Chip(title: t.title, emoji: t.emoji, dark: ui.isDark) { model.chooseTone(t) }
            }
        }
    }
}

struct LanguagesRow: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        RowShell(model: model, ui: ui, back: true) {
            ForEach(["English"] + Languages.all, id: \.self) { l in
                Chip(title: l, selected: l == ui.translateLanguage, dark: ui.isDark) { model.chooseLanguage(l) }
            }
        }
    }
}

/// Quick language + layout switch (long-press the globe, or the keyboard chip in the tools row).
struct LayoutsRow: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        RowShell(model: model, ui: ui, back: false) {
            Chip(title: "Automatic", icon: "checkmark.circle.fill", selected: ui.languageAuto, dark: ui.isDark) { model.selectLanguage(nil) }
            ForEach(KeyLanguages.all) { l in
                Chip(title: l.native, selected: !ui.languageAuto && l.code == ui.typingCode, dark: ui.isDark) { model.selectLanguage(l.code) }
            }
            Rectangle().fill(HHColors(dark: ui.isDark).line).frame(width: 1, height: 22)
            ForEach(KeyLayoutID.allCases) { id in
                Chip(title: id.title, icon: "keyboard", selected: id == ui.layoutID, dark: ui.isDark) { model.selectLayout(id) }
            }
        }
    }
}

struct VoiceStylesRow: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        RowShell(model: model, ui: ui, back: true) {
            ForEach(VoiceStyle.allCases) { s in
                Chip(title: s.title, icon: s.icon, selected: s == ui.style, dark: ui.isDark) { model.setStyle(s) }
            }
        }
    }
}

struct PromptStrip: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        HStack(spacing: 8) {
            Button { model.cancelPrompt() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            HStack {
                Text(ui.prompt.isEmpty ? (ui.promptKind == .write ? "What should I write?" : "Ask anything…") : ui.prompt)
                    .font(.system(size: 15))
                    .foregroundColor(ui.prompt.isEmpty ? c.sub : c.text)
                    .lineLimit(1).truncationMode(.head)
                Rectangle().fill(HHColors.accent).frame(width: 2, height: 18)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Capsule().fill(c.chip))
            Button { model.submitPrompt() } label: {
                Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                    .frame(width: 32, height: 32).background(Circle().fill(HHColors.orb))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .frame(height: KeyboardViewController.promptHeight)
        .foregroundColor(c.text)
    }
}

struct VoiceErrorStrip: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    let error: DictationError
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "mic.slash.fill").foregroundColor(.orange)
            Text(error.message).font(.system(size: 12)).foregroundColor(c.text).lineLimit(3).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                if case .needsWarm = error {
                    Button("Turn on voice") { model.enableWarmVoice() }
                        .font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(HHColors.accent))
                    Button("Try keyboard mic") { model.retryKeyboardMic() }.font(.system(size: 11, weight: .semibold))
                } else {
                    Button("Retry") { model.closeVoiceError(); model.startVoice() }
                        .font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(HHColors.accent))
                    Button("Details") { model.copyVoiceDetails() }.font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            Button { model.closeVoiceError() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)) }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: KeyboardViewController.errorHeight)
        .foregroundColor(c.text)
    }
}

// MARK: Panels over the keys

struct OverlayView: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        ZStack {
            c.tray
            switch ui.overlay {
            case .history: HistoryPanel(model: model, ui: ui)
            case .settings: SettingsPanel(model: model, ui: ui)
            case .fixAll: FixAllPanel(model: model, st: model.checker.state)
            case .none: EmptyView()
            }
        }
        .foregroundColor(c.text)
    }
}

struct PanelHeader: View {
    let title: String
    let model: HHModel
    let dark: Bool
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(title).font(.system(size: 17, weight: .bold))
            Spacer()
            if let t = trailing { t }
            Button { model.closeOverlay() } label: {
                Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 30).background(Capsule().fill(HHColors(dark: dark).chip))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.top, 8)
    }
}

struct HistoryPanel: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        VStack(spacing: 6) {
            PanelHeader(title: "Voice history", model: model, dark: ui.isDark,
                        trailing: ui.history.isEmpty ? nil : AnyView(Button("Clear") { model.clearHistory() }.font(.system(size: 13, weight: .semibold)).buttonStyle(.plain).padding(.trailing, 6)))
            if ui.history.isEmpty {
                Spacer()
                Text("Your dictations show up here.\nTap one to put it back in.").font(.system(size: 14)).foregroundColor(c.sub).multilineTextAlignment(.center)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(ui.history) { e in
                            Button { model.insertHistory(e) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(e.text).font(.system(size: 14)).lineLimit(3).multilineTextAlignment(.leading)
                                    Text("\((VoiceStyle(rawValue: e.style) ?? .polished).title) · \(e.date.formatted(date: .omitted, time: .shortened))")
                                        .font(.system(size: 11)).foregroundColor(c.sub)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12).fill(c.chip))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 8)
                }
            }
        }
    }
}

struct SettingsPanel: View {
    let model: HHModel
    @ObservedObject var ui: HHState
    var body: some View {
        let c = HHColors(dark: ui.isDark)
        VStack(spacing: 4) {
            PanelHeader(title: "HelloHex", model: model, dark: ui.isDark)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("VOICE STYLE").font(.system(size: 11, weight: .bold)).foregroundColor(c.sub)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(VoiceStyle.allCases) { s in
                            Button { model.setStyle(s) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label(s.title, systemImage: s.icon).font(.system(size: 14, weight: .semibold))
                                    Text(s.caption).font(.system(size: 10)).foregroundColor(s == ui.style ? .white.opacity(0.85) : c.sub).lineLimit(2)
                                }
                                .foregroundColor(s == ui.style ? .white : c.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 10).fill(s == ui.style ? AnyShapeStyle(HHColors.orb) : AnyShapeStyle(c.chip)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    VStack(spacing: 0) {
                        toggle("Hold Hex key to talk", ui.holdToTalk) { model.setHoldToTalk($0) }
                        toggle("Voice replaces the whole field", ui.replaceField) { model.setReplaceField($0) }
                        toggle("Autocorrect on space", ui.autocorrect) { model.setAutocorrect($0) }
                        toggle("Live writing check", ui.liveCheck) { model.setLiveCheck($0) }
                        toggle("AI check of each sentence", ui.aiCheck) { model.setAICheck($0) }
                        HStack {
                            Text("Translate what I say").font(.system(size: 14))
                            Spacer()
                            Menu {
                                Button("Off") { model.setVoiceTranslate("") }
                                ForEach(Languages.all, id: \.self) { l in Button(l) { model.setVoiceTranslate(l) } }
                            } label: {
                                Text(ui.voiceTranslate.isEmpty ? "Off" : ui.voiceTranslate).font(.system(size: 14, weight: .semibold)).foregroundColor(HHColors.accent)
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(c.chip))
                    Button { model.pasteSettings() } label: {
                        Label(ui.hasKey ? "Paste new key or settings" : "Paste Groq key or settings", systemImage: "doc.on.clipboard")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12).fill(HHColors.orb))
                    }
                    .buttonStyle(.plain)
                    Text(ui.hasKey ? "AI: your free Groq key is set." : "AI works with no key (slow free AI). For fast AI, copy your free Groq key (gsk_…) and tap Paste.")
                        .font(.system(size: 11)).foregroundColor(c.sub)
                }
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
    }

    private func toggle(_ title: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: set)) { Text(title).font(.system(size: 14)) }
            .tint(HHColors.accent)
            .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

// MARK: Live writing check (strip above the keys)

struct CheckColors {
    static let spelling = Color(red: 0.89, green: 0.22, blue: 0.27)
    static let grammar = HHColors.accent
    static let good = Color(red: 0.13, green: 0.68, blue: 0.42)
    static func color(_ i: LiveIssue) -> Color { i.fromAI ? HHColors.violet : (i.isSpelling ? spelling : grammar) }
}

struct CheckStrip: View {
    let model: HHModel
    @ObservedObject var st: CheckState
    var body: some View {
        let c = HHColors(dark: st.dark)
        let all = st.all
        HStack(spacing: 6) {
            Button { model.checker.openFixAll() } label: {
                ZStack {
                    Circle().fill(all.isEmpty ? CheckColors.good : (all.contains { $0.isSpelling } ? CheckColors.spelling : CheckColors.grammar))
                    if all.isEmpty {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundColor(.white)
                    } else {
                        Text("\(all.count)").font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                    }
                }
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(all.isEmpty ? "No issues. Fix all" : "\(all.count) issues. Fix all")
            if all.isEmpty {
                Text(st.aiBusy ? "Checking your sentence…" : "Looks good. Keep typing.")
                    .font(.system(size: 12, weight: .medium)).foregroundColor(c.sub).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(all.enumerated()), id: \.element.id) { idx, iss in
                            IssueChip(issue: iss, best: idx == 0, dark: st.dark) { model.checker.apply(iss) }
                        }
                    }
                }
            }
            if st.aiBusy {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundColor(HHColors.violet)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(c.tray)
    }
}

struct IssueChip: View {
    let issue: LiveIssue
    let best: Bool
    let dark: Bool
    let tap: () -> Void
    var body: some View {
        let c = HHColors(dark: dark)
        let col = CheckColors.color(issue)
        Button(action: tap) {
            HStack(spacing: 4) {
                if issue.fromAI {
                    Image(systemName: "sparkles").font(.system(size: 10, weight: .bold)).foregroundColor(col)
                    Text(issue.replacement).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.head)
                        .frame(maxWidth: 230, alignment: .leading)
                } else {
                    Text(issue.original.trimmingCharacters(in: .whitespaces).isEmpty ? "space" : issue.original)
                        .font(.system(size: 13)).strikethrough(true, color: col).foregroundColor(c.sub).lineLimit(1)
                        .frame(maxWidth: 110)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundColor(col)
                    Text(issue.replacement.trimmingCharacters(in: .whitespaces).isEmpty ? "one space" : issue.replacement)
                        .font(.system(size: 13, weight: .bold)).foregroundColor(best ? col : c.text).lineLimit(1)
                        .frame(maxWidth: 150)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(best ? col.opacity(dark ? 0.28 : 0.13) : c.chip))
            .overlay(Capsule().stroke(best ? col.opacity(0.75) : c.line, lineWidth: best ? 1.2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(issue.message): \(issue.original) to \(issue.replacement)")
    }
}

struct FixAllPanel: View {
    let model: HHModel
    @ObservedObject var st: CheckState
    var body: some View {
        let c = HHColors(dark: st.dark)
        VStack(spacing: 8) {
            PanelHeader(title: "Fix all", model: model, dark: st.dark)
            if st.fixBusy {
                Spacer()
                ProgressView()
                Text("Checking the whole text…").font(.system(size: 13)).foregroundColor(c.sub)
                Spacer()
            } else {
                ScrollView {
                    Text(st.fixResult.isEmpty ? st.fixOriginal : st.fixResult)
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(c.chip))
                .padding(.horizontal, 10)
                HStack(spacing: 8) {
                    Button { model.closeOverlay() } label: {
                        Text("Cancel").font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12).fill(c.chip))
                    }
                    Button { model.checker.confirmFixAll() } label: {
                        Label(st.fixResult == st.fixOriginal ? "Looks good" : "Fix all", systemImage: "checkmark.seal.fill")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12).fill(HHColors.orb))
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
        }
    }
}
