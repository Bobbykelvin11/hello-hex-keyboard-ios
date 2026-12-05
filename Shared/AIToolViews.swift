import SwiftUI

/// Green "Write | Reply" pill switch.
struct WriteReplyPill: View {
    @Binding var isReply: Bool
    var track: Color = Color(.secondarySystemBackground)
    var text: Color = .primary

    var body: some View {
        HStack(spacing: 2) {
            seg("Write", selected: !isReply) { isReply = false }
            seg("Reply", selected: isReply) { isReply = true }
        }
        .padding(2)
        .background(Capsule().fill(track))
    }

    private func seg(_ title: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(selected ? .white : text.opacity(0.75))
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(Capsule().fill(selected ? Brand.accent : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

/// "Text Preferences": Text Type, Text Length, Writing Tone (2-column emoji grid).
struct TextPrefsForm: View {
    @Binding var prefs: TextPrefs
    var showType = true
    var text: Color = .primary
    var card: Color = Color(.secondarySystemBackground)
    var replyStyles: Binding<[String]>? = nil

    private let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showType {
                label("Text Type")
                segmented(TextType.allCases, selected: prefs.type, title: { $0.title }) { prefs.type = $0 }
            }
            label("Text Length")
            segmented(TextLength.allCases, selected: prefs.length, title: { $0.title }) { prefs.length = $0 }
            label("Writing Tone")
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(WritingTone.allCases) { t in
                    let sel = prefs.tone == t
                    Button { prefs.tone = t } label: {
                        HStack(spacing: 6) {
                            Text(t.emoji).font(.system(size: 16))
                            Text(t.title).font(.system(size: 14, weight: sel ? .semibold : .regular)).foregroundColor(text)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(sel ? Brand.accentSoft : card))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(sel ? Brand.accent : Color.gray.opacity(0.25), lineWidth: sel ? 1.5 : 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            if let replyStyles {
                label("AI Reply styles")
                VStack(spacing: 0) {
                    ForEach(ReplyCore.styles, id: \.id) { st in
                        Toggle(isOn: Binding(
                            get: { replyStyles.wrappedValue.contains(st.id) },
                            set: { replyStyles.wrappedValue = ReplyCore.set(st.id, on: $0, in: replyStyles.wrappedValue) }
                        )) {
                            Label(st.title, systemImage: st.icon).foregroundColor(text)
                        }
                        .tint(Brand.accent)
                        .padding(.vertical, 4)
                    }
                }
                Text("Styles that are on appear as chips in the keyboard's AI Reply panel. Turn one off to hide it from the keyboard; it stays listed here. If this doesn't reach the keyboard (free Apple ID sideloads can't share settings), hold the W badge and use the AI Reply style toggles there.")
                    .font(.system(size: 11)).foregroundColor(text.opacity(0.7))
            }
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).foregroundColor(text.opacity(0.7))
    }

    private func segmented<T: Hashable>(_ items: [T], selected: T, title: @escaping (T) -> String, _ pick: @escaping (T) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { i in
                let sel = i == selected
                Button { pick(i) } label: {
                    Text(title(i))
                        .font(.system(size: 13, weight: sel ? .semibold : .regular))
                        .foregroundColor(sel ? .white : text.opacity(0.8))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(sel ? Brand.accent : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 10).fill(card))
    }
}

/// Drag-to-reorder list of the AI tools (header "Feature"), always in edit mode so the handles show.
struct FeatureOrderList: View {
    @Binding var order: [AITool]

    var body: some View {
        List {
            Section(header: Text("Feature"), footer: Text("Drag ☰ to change the order of the AI tools in the keyboard's AI panel.")) {
                ForEach(order) { t in
                    HStack(spacing: 12) {
                        Image(systemName: t.icon).foregroundColor(Brand.accent).frame(width: 22)
                        Text(t.title)
                    }
                }
                .onMove { from, to in order = AITool.move(order, from: from, to: to) }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, .constant(.active))
    }
}
