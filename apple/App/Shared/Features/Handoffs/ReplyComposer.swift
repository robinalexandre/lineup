import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Répondre…", pinned above the bottom edge of the content on a run that waits for an answer
/// or failed (DESIGN §6.6, §19.4). Sending appends the reply to the note; the hub cannot sign it,
/// so the run starts again only once a trusted computer signs and answers it (docs §6.2). The
/// text lives in the store, so folding the phone or leaving the note keeps it.
struct ReplyComposer: View {
    static let limit = 6000

    let handoff: Handoff
    /// The reader's side margin, so field and button line up with the text above.
    var margin: CGFloat = Spacing.screenMargin
    @Environment(HandoffsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @State private var isSending = false
    @State private var error: String?
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var text: Binding<String> {
        Binding(
            get: { store.replyDrafts[handoff.id] ?? "" },
            set: { store.replyDrafts[handoff.id] = String($0.prefix(Self.limit)) })
    }

    private var trimmed: String { text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasLineBreak: Bool { trimmed.contains(where: \.isNewline) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let error {
                FieldError(error)
            }
            HStack(alignment: .bottom, spacing: Spacing.s) {
                TextField(HandoffsCopy.string("handoffs.reply.placeholder"), text: text, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .font(.hub.body)
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.s + 2)
                    .background(.fill.tertiary, in: .rect(cornerRadius: Radius.card, style: .continuous))
                    .disabled(isSending || store.isReadOnly)
                    #if os(macOS)
                    // Return sends on the Mac, where ⌥Return adds a line; on the iPhone Return
                    // is a new line and only the arrow sends.
                    .onSubmit(send)
                    #endif
                    .accessibilityLabel(HandoffsCopy.string("handoffs.reply.label \(HandoffsCopy.machine(handoff.machine ?? "?"))"))
                Button(action: send) {
                    ZStack {
                        if isSending {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(.title, weight: .semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.hub.onTint, trimmed.isEmpty ? Color.secondary.opacity(0.4) : Color.hub.tint)
                        }
                    }
                    .hubTouchTarget()
                }
                .buttonStyle(.plain)
                .disabled(trimmed.isEmpty || isSending || store.isReadOnly)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(HandoffsCopy.string("handoffs.reply.send"))
            }
            HStack(alignment: .firstTextBaseline) {
                // The note keeps a reply on one line, as handoff.sh writes it: say so as soon as
                // a line break is typed. At accessibility sizes the plain hint would push the
                // note off screen; the field's label says the same to VoiceOver.
                if hasLineBreak {
                    Label(HandoffsCopy.string("handoffs.reply.one_line"), systemImage: "arrow.right.to.line")
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !typeSize.isAccessibilitySize {
                    Text(HandoffsCopy.string("handoffs.reply.footnote"))
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                CharacterCounter(count: text.wrappedValue.count, limit: Self.limit)
            }
            .padding(.horizontal, Spacing.xs)
        }
        .padding(.horizontal, margin)
        .padding(.top, Spacing.s)
        .padding(.bottom, Spacing.s)
        .frame(maxWidth: HubSize.readingWidth)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .sensoryFeedback(.success, trigger: isSending) { old, new in old && !new && error == nil }
    }

    private func send() {
        let reply = trimmed
        guard !reply.isEmpty, !isSending, !store.isReadOnly else { return }
        isSending = true
        error = nil
        Task {
            defer { isSending = false }
            do throws(APIError) {
                let outcome = try await store.reply(to: handoff.id, text: reply)
                isFocused = false
                switch outcome {
                case .queued:
                    toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", duration: 3))
                default:
                    toasts.show(ToastItem(HandoffsCopy.string("handoffs.toast.replied"), symbol: "paperplane.fill", symbolColor: .hub.statusOk, duration: 3))
                }
            } catch {
                self.error = NoteErrors.toastMessage(error, dataFrom: store.state.fetchedAt)
            }
        }
    }
}
