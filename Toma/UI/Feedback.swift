import SwiftUI

#if os(macOS)
extension OpenWindowAction {
    @MainActor
    func openFeedback(for id: UUID, in store: Store) {
        store.selectFeedback(id)
        self(id: "feedback")
    }
}

struct FeedbackWindow: View {
    @ObservedObject var store: Store

    var body: some View {
        if let id = store.feedbackEntryID {
            FeedbackEditor(entryID: id)
                .id(id) // Keep selection, undo and marked text local to this Session.
                .environmentObject(store)
        }
    }
}
#endif

/// Only the view that receives a local finish opens this editor. History can
/// also open it directly, without giving an unrated entry a default mood.
struct FeedbackEditor: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @Namespace private var moodSelection
    let entryID: UUID
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @FocusState private var noteFocused: Bool
    #if os(iOS)
    @State private var size = PresentationDetent.height(520)
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    #endif

    private var entry: Entry? { store.model.entries.first { $0.id == entryID } }
    private var feedback: SessionFeedback { store.model.feedback[entryID] ?? SessionFeedback() }
    private var notePrompt: String {
        tr("有什么收获，或是什么让你分心了？", "What did you learn, or what distracted you?")
    }
    private func focusSummary(_ entry: Entry) -> String {
        let time = duration(entry.seconds)
        return tr("有效专注 \(time)", "Focus time \(time)") + "  ·  " + completedPomodoros(entry.completed)
    }
    private var goal: Binding<String> {
        Binding(get: { feedback.goal }, set: { text in
            store.editFeedback(for: entryID, typing: true) { $0.goal = String(text.prefix(120)) }
        })
    }
    private var note: Binding<String> {
        Binding(get: { feedback.note }, set: { text in
            store.editFeedback(for: entryID, typing: true) { $0.note = text }
        })
    }

    private func close() {
        store.flushFeedback()
        dismiss()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let entry {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(tr("这次专注得怎么样？", "How focused were you?"))
                            .font(type.title2.bold())
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .accessibilityAddTraits(.isHeader)
                        HStack(spacing: 6) {
                            ForEach(FocusMood.allCases, id: \.self) { mood in
                                MoodOption(mood: mood, selected: feedback.mood == mood, selection: moodSelection) {
                                    store.editFeedback(for: entryID) { value in
                                        value.mood = value.mood == mood ? nil : mood
                                    }
                                }
                            }
                        }
                        .animation(motion.standard, value: feedback.mood)
                        Divider()
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: entry.name)
                                .font(type.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(focusSummary(entry))
                                .font(type.subheadline)
                                .foregroundStyle(type.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        TextField(tr("本次目标（选填）", "Your goal (optional)"), text: goal)
                            .accessibilityIdentifier("visitGoal")
                            .textFieldStyle(.plain)
                            .padding(11)
                            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                        editor
                        if let warning = store.model.storageWarning {
                            Text(warning).font(type.caption).foregroundStyle(type.secondary)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .tint(scheme == .dark ? Color.tomato : .tomatoInk)
        .onChange(of: entry != nil, initial: true) { _, exists in
            if !exists { dismiss() }
        }
        .onChange(of: phase) { if phase != .active { store.flushFeedback() } }
        .onDisappear { store.flushFeedback() }
        #if os(macOS)
        .frame(width: 442, height: 524)
        .background(.regularMaterial)
        #if TOMA_DIRECT
        .onAppear { DirectUpdates.shared.reflecting(entryID, visible: true) }
        .onDisappear { DirectUpdates.shared.reflecting(entryID, visible: false) }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            store.flushFeedback()
        }
        .onExitCommand(perform: close)
        #else
        .preferredColorScheme(store.model.appearance.colorScheme)
        .presentationBackground(.regularMaterial)
        .modifier(FeedbackPresentation(isPad: isPad, size: $size))
        .onChange(of: noteFocused) { if noteFocused && !isPad { size = .large } }
        #endif
    }

    private var header: some View {
        ZStack {
            HStack {
                #if os(iOS)
                Button(tr("关闭", "Close"), systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(.primary)
                    .accessibilityIdentifier("feedbackClose")
                #endif
                Spacer()
                Button(tr("完成", "Done"), action: close)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityIdentifier("feedbackDone")
            }
            if store.model.storageWarning == nil {
                Label {
                    Text(tr("专注记录已保存", "Focus entry saved"))
                } icon: {
                    Image(systemName: "checkmark.circle").foregroundStyle(.green)
                }
                .foregroundStyle(type.secondary)
                .font(type.subheadline)
                .lineLimit(1)
                #if os(iOS)
                .minimumScaleFactor(0.75)
                #endif
                .padding(.horizontal, 80)
                .allowsHitTesting(false)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 3)
    }

    private var editor: some View {
        TextEditor(text: note)
            .focused($noteFocused)
            .font(type.body)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(tr("专注回顾", "Reflection"))
            .accessibilityHint(notePrompt)
            .accessibilityIdentifier("feedbackNote")
            .overlay(alignment: .topLeading) {
                // An IME can display marked text before it updates the binding.
                if !noteFocused && feedback.note.isEmpty {
                    Text(notePrompt)
                        .font(type.body)
                        .foregroundStyle(type.secondary)
                        .padding(.horizontal, 5)
                        #if os(macOS)
                        .padding(.leading, 2)
                        #else
                        .padding(.top, 7)
                        #endif
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.identity)
                }
            }
            .padding(10)
            #if os(macOS)
            .frame(height: 120)
            #else
            .frame(height: isPad || size == .large ? 140 : 84)
            #endif
            .background(.quaternary.opacity(0.52), in: .rect(cornerRadius: 17))
    }
}

#if os(iOS)
// A centered iPad form can itself have compact width. Giving it the phone's
// shorter detent hides the note field even when the window has space for it.
private struct FeedbackPresentation: ViewModifier {
    let isPad: Bool
    @Binding var size: PresentationDetent

    func body(content: Content) -> some View {
        if isPad {
            content.presentationSizing(.form)
        } else {
            content
                .presentationDragIndicator(.visible)
                .presentationDetents([.height(520), .large], selection: $size)
        }
    }
}
#endif

private struct MoodOption: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    let mood: FocusMood
    let selected: Bool
    let selection: Namespace.ID
    let choose: () -> Void

    @State private var reactions = 0
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            if !selected { reactions += 1 }
            choose()
        } label: {
            VStack(spacing: 1) {
                MoodFace(mood: mood, play: selected ? reactions : 0)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 112)
                Text(mood.title)
                    .font(type.body.weight(.semibold))
                    .lineLimit(1)
                    #if os(iOS)
                    .minimumScaleFactor(0.75)
                    #endif
                    .foregroundStyle(selected ? (scheme == .dark ? Color.tomato : .tomatoInk) : Color.secondary)
            }
            .padding(.horizontal, 5)
            .padding(.top, 3)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 22)
                        .fill(Color.tomato.opacity(0.12))
                        .matchedGeometryEffect(id: "mood", in: selection)
                        .transition(.identity)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 22)
                        .fill(Color.tomato.opacity(0.055))
                }
            }
            .animation(motion.quick, value: hovering)
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.tomatoInk)
                        .font(.system(size: 16, weight: .semibold))
                        .padding(6)
                        .transition(motion.reduced ? .identity : .asymmetric(
                            insertion: .scale(scale: 0.65).combined(with: .opacity).animation(motion.quick?.delay(0.1)),
                            removal: .opacity.animation(motion.quick)))
                }
            }
            .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
        .accessibilityLabel(mood.title)
        .accessibilityIdentifier("feedback-\(mood.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: reactions)
    }
}
