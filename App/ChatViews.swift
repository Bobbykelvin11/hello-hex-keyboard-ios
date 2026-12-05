import SwiftUI
import UIKit

struct ChatMessage: Identifiable, Codable, Equatable {
    var id = UUID()
    var role: String          // "user" or "assistant"
    var text: String
    var imageURL: String? = nil
    var engine: String? = nil
}

struct ChatThread: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = "New chat"
    var persona = "assistant"
    var messages: [ChatMessage] = []
    var updated = Date()
}

/// Hello AI-style assistants (free: they're prompts on the same free engines).
struct Persona: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let prompt: String
    static let all: [Persona] = [
        Persona(id: "assistant", name: "HelloHex AI", icon: "sparkles", prompt: ""),
        Persona(id: "homework", name: "Homework Helper", icon: "graduationcap.fill", prompt: "You are a patient homework helper. Solve step by step, label the steps, and check the answer."),
        Persona(id: "math", name: "Math Tutor", icon: "function", prompt: "You are a math tutor. Explain each step simply and give the final answer clearly."),
        Persona(id: "history", name: "History Tutor", icon: "building.columns.fill", prompt: "You are a history tutor. Give accurate dates, causes and effects, in simple language."),
        Persona(id: "writer", name: "Writing Assistant", icon: "pencil.and.outline", prompt: "You are an expert writer. Write emails, essays, posts and messages that are clear and polished."),
        Persona(id: "business", name: "Business Coach", icon: "briefcase.fill", prompt: "You are a practical business coach for small businesses and creators. Give concrete, low-cost steps."),
        Persona(id: "coach", name: "Personal Coach", icon: "heart.fill", prompt: "You are a warm, motivating personal coach. Be encouraging and practical."),
        Persona(id: "trainer", name: "Personal Trainer", icon: "figure.run", prompt: "You are a personal trainer and nutrition guide. Give safe, simple workout and meal plans with no equipment unless asked."),
        Persona(id: "coder", name: "Coding Assistant", icon: "chevron.left.forwardslash.chevron.right", prompt: "You are a senior programmer. Give working code with short explanations."),
    ]
    static func find(_ id: String) -> Persona { all.first { $0.id == id } ?? all[0] }
}

final class ChatStore: ObservableObject {
    @Published var threads: [ChatThread] = []
    @Published var currentID: UUID?
    @Published var busy = false
    @Published var error: String?

    init() {
        if let d = UserDefaults.standard.data(forKey: "hh.threads"),
           let a = try? JSONDecoder().decode([ChatThread].self, from: d) { threads = a }
        if threads.isEmpty { threads = [ChatThread()] }
        currentID = threads.first?.id
    }

    var current: ChatThread {
        get { threads.first { $0.id == currentID } ?? threads[0] }
        set {
            if let i = threads.firstIndex(where: { $0.id == newValue.id }) { threads[i] = newValue } else { threads.insert(newValue, at: 0) }
            save()
        }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(threads.prefix(40))), forKey: "hh.threads")
    }

    func newChat(persona: String = "assistant") {
        if current.messages.isEmpty {
            var t = current
            t.persona = persona
            current = t
            return
        }
        let t = ChatThread(persona: persona)
        threads.insert(t, at: 0)
        currentID = t.id
        save()
    }

    func open(_ t: ChatThread) { currentID = t.id }

    func delete(at offsets: IndexSet) {
        threads.remove(atOffsets: offsets)
        if threads.isEmpty { threads = [ChatThread()] }
        if !threads.contains(where: { $0.id == currentID }) { currentID = threads.first?.id }
        save()
    }

    func setPersona(_ id: String) {
        var t = current
        t.persona = id
        current = t
    }

    static func looksLikeImageRequest(_ s: String) -> Bool {
        let l = s.lowercased()
        return ["create an image", "create image", "generate an image", "generate image", "draw ", "make an image", "make a picture", "picture of", "image of", "/image"].contains { l.contains($0) }
    }

    /// Free image generation (Pollinations, no key).
    static func imageURL(for prompt: String) -> String {
        var p = prompt
        for w in ["/image", "create an image of", "create an image", "generate an image of", "generate an image", "make an image of", "draw"] {
            p = p.replacingOccurrences(of: w, with: "", options: .caseInsensitive)
        }
        p = p.trimmingCharacters(in: .whitespacesAndNewlines)
        let enc = p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?&#"))) ?? p
        return "https://image.pollinations.ai/prompt/\(enc)?width=1024&height=1024&nologo=true&safe=true&seed=\(Int.random(in: 1...999_999))"
    }

    func send(_ raw: String, forceImage: Bool = false) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        var th = current
        th.messages.append(ChatMessage(role: "user", text: t))
        if th.title == "New chat" { th.title = String(t.prefix(40)) }
        th.updated = Date()
        current = th
        error = nil
        if forceImage || Self.looksLikeImageRequest(t) {
            var th2 = current
            th2.messages.append(ChatMessage(role: "assistant", text: "Here's your image.", imageURL: Self.imageURL(for: t), engine: "Free image AI"))
            current = th2
            return
        }
        reply()
    }

    func regenerate() {
        var th = current
        if th.messages.last?.role == "assistant" { th.messages.removeLast() }
        current = th
        reply()
    }

    private func reply() {
        busy = true
        let th = current
        let persona = Persona.find(th.persona).prompt
        let turns = th.messages.map { (role: $0.role, text: $0.text) }
        let id = th.id
        Task {
            do {
                let out = try await AIService.chatReply(turns, allowNetwork: true, persona: persona)
                await MainActor.run {
                    if let i = self.threads.firstIndex(where: { $0.id == id }) {
                        self.threads[i].messages.append(ChatMessage(role: "assistant", text: out.text, engine: out.engine))
                        self.threads[i].updated = Date()
                    }
                    self.busy = false
                    self.save()
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run { self.error = msg; self.busy = false }
            }
        }
    }
}

struct ChatHomeView: View {
    @StateObject private var store = ChatStore()
    @StateObject private var voice = Transcriber()
    @State private var input = ""
    @State private var imageMode = false
    @State private var showHistory = false
    @FocusState private var focused: Bool

    private let starters: [(String, String, String)] = [
        ("Write an email", "envelope.fill", "Write a polite email asking my landlord to fix the water heater."),
        ("Homework help", "graduationcap.fill", "Solve 2x + 5 = 17 step by step."),
        ("Create an image", "photo.fill", "Create an image of a golden sunset over Lagos lagoon"),
        ("Plan my day", "calendar", "Plan a productive day for a content creator, from 7am to 10pm."),
        ("Explain simply", "lightbulb.fill", "Explain how the internet works like I'm 10."),
        ("Workout plan", "figure.run", "Give me a 20-minute home workout with no equipment."),
        ("Business ideas", "briefcase.fill", "Give me 5 low-cost business ideas I can start from my phone."),
        ("Tell me a joke", "face.smiling.inverse", "Tell me a clean, funny joke."),
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.wash.ignoresSafeArea()
                VStack(spacing: 0) {
                    if store.current.messages.isEmpty { emptyState } else { messages }
                    inputBar
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showHistory = true } label: {
                        HStack(spacing: 6) {
                            Text("HelloHex").font(.system(size: 18, weight: .bold)).foregroundColor(Brand.ink)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        ForEach(Persona.all) { p in
                            Button { store.newChat(persona: p.id) } label: { Label(p.name, systemImage: p.icon) }
                        }
                    } label: {
                        Label("New chat", systemImage: "square.and.pencil")
                            .font(.system(size: 14, weight: .semibold)).labelStyle(.titleAndIcon)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(Color.white).shadow(color: .black.opacity(0.06), radius: 6, y: 2))
                    } primaryAction: {
                        store.newChat()
                    }
                }
            }
            .sheet(isPresented: $showHistory) { historySheet }
        }
    }

    private var persona: Persona { Persona.find(store.current.persona) }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 40)
                Label(persona.name, systemImage: persona.icon)
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(Brand.accent)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Brand.accentSoft))
                Text("What's on your mind?").font(.system(size: 30, weight: .bold)).foregroundColor(Brand.ink)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(starters, id: \.0) { s in
                        Button {
                            if s.0 == "Create an image" { store.send(s.2, forceImage: true) } else { store.send(s.2) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: s.1).foregroundColor(Brand.accent)
                                Text(s.0).font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.ink)
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white).shadow(color: .black.opacity(0.05), radius: 8, y: 3))
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(store.current.messages) { m in
                        MessageRow(message: m, isLast: m.id == store.current.messages.last?.id, regenerate: { store.regenerate() })
                            .id(m.id)
                    }
                    if store.busy {
                        HStack(spacing: 8) { ProgressView(); Text("Thinking…").foregroundColor(.secondary) }.id("busy")
                    }
                    if let e = store.error {
                        Text(e).font(.footnote).foregroundColor(.red).padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .onChange(of: store.current.messages.count) { _ in
                if let last = store.current.messages.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var inputBar: some View {
        VStack(spacing: 6) {
            if voice.recording {
                HStack {
                    LevelBars(recorder: voice.recorder).frame(maxWidth: .infinity)
                    Button("Cancel") { voice.cancel() }.font(.footnote)
                }
                .padding(.horizontal, 16)
            } else if !voice.status.isEmpty {
                Text(voice.status).font(.footnote).foregroundColor(.secondary)
            }
            HStack(spacing: 8) {
                Menu {
                    Button { imageMode.toggle() } label: { Label(imageMode ? "Back to chat" : "Create image", systemImage: "photo") }
                    ForEach(Persona.all) { p in
                        Button { store.setPersona(p.id) } label: { Label(p.name, systemImage: p.icon) }
                    }
                } label: {
                    Image(systemName: imageMode ? "photo.fill" : "plus").font(.system(size: 17, weight: .semibold)).foregroundColor(Brand.ink)
                        .frame(width: 36, height: 36)
                }
                TextField(imageMode ? "Describe an image…" : "Ask anything…", text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .submitLabel(.send)
                if input.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { toggleVoice() } label: {
                        Image(systemName: voice.recording ? "stop.circle.fill" : (voice.working ? "hourglass" : "mic.fill"))
                            .font(.system(size: 18, weight: .semibold)).foregroundColor(voice.recording ? .red : Brand.ink)
                            .frame(width: 36, height: 36)
                    }
                } else {
                    Button {
                        store.send(input, forceImage: imageMode)
                        input = ""
                    } label: {
                        Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                            .frame(width: 34, height: 34).background(Circle().fill(Brand.ink))
                    }
                    .disabled(store.busy)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.white).shadow(color: .black.opacity(0.08), radius: 12, y: 4))
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func toggleVoice() {
        if voice.recording {
            Task {
                let r = await voice.stop(style: .polished, translate: "")
                if !r.text.isEmpty { input = r.text }
            }
        } else {
            voice.start()
        }
    }

    private var historySheet: some View {
        NavigationStack {
            List {
                ForEach(store.threads) { t in
                    Button {
                        store.open(t)
                        showHistory = false
                    } label: {
                        HStack {
                            Image(systemName: Persona.find(t.persona).icon).foregroundColor(Brand.accent)
                            VStack(alignment: .leading) {
                                Text(t.title).foregroundColor(.primary).lineLimit(1)
                                Text(t.updated.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .onDelete { store.delete(at: $0) }
            }
            .navigationTitle("Chats")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showHistory = false } }
            }
        }
    }
}

struct MessageRow: View {
    let message: ChatMessage
    let isLast: Bool
    let regenerate: () -> Void

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 50)
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(red: 0.92, green: 0.93, blue: 0.96)))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let u = message.imageURL, let url = URL(string: u) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let img): img.resizable().scaledToFit()
                        case .failure: Text("The free image AI didn't answer. Try again.").foregroundColor(.secondary)
                        default: ZStack { RoundedRectangle(cornerRadius: 18).fill(Color.white); ProgressView() }.frame(height: 260)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Link(destination: url) { Label("Open full size", systemImage: "arrow.up.right.square").font(.footnote) }
                } else {
                    Text(message.text).textSelection(.enabled).foregroundColor(Brand.ink)
                }
                HStack(spacing: 16) {
                    Button { UIPasteboard.general.string = message.imageURL ?? message.text } label: { Image(systemName: "doc.on.doc") }
                    ShareLink(item: message.imageURL ?? message.text) { Image(systemName: "square.and.arrow.up") }
                    if isLast && message.imageURL == nil { Button(action: regenerate) { Image(systemName: "arrow.clockwise") } }
                    if let e = message.engine { Text(e).font(.caption2).foregroundColor(.secondary) }
                }
                .font(.system(size: 14)).foregroundColor(.secondary)
            }
        }
    }
}
