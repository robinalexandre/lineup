import HubCore
import HubDesign
import QuickLook
import SwiftUI

/// One message of the thread, drawn by its kind (API §20.2).
struct ChatMessageRow: View {
    let message: ChatMessage
    @Environment(ChatStore.self) private var store

    var body: some View {
        if message.kind == .notice || message.kind == .progress {
            content.guardsLinks(of: message)
        } else {
            VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: Spacing.xs) {
                if let quoted = store.quoted(by: message) {
                    QuoteBlock(message: quoted)
                }
                content.guardsLinks(of: message)
                if let reaction = message.reaction {
                    ReactionPill(message: message, emoji: reaction)
                }
            }
            .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
            .modifier(SwipeToReply(message: message))
            .contextMenu {
                if store.takesReactions, message.canReact {
                    ReactionChoices(message: message, store: store)
                    Divider()
                }
                Button(ChatCopy.string("chat.reply"), systemImage: "arrowshape.turn.up.left") {
                    store.reply(to: message)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .proposals:
            ProposalCard(message: message)
        case .choice:
            ChoiceCard(message: message)
        case .progress:
            ProgressLine(text: message.text)
        case .notice:
            Text(message.text)
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .result:
            ResultLine(message: message)
        case .report:
            ReportBlock(message: message)
        case .voice:
            VoiceMessage(message: message)
        case .text, .unknown:
            if message.isFromUser { UserMessage(message: message) } else { AssistantMessage(message: message) }
        }
    }
}

extension ChatMessage {
    /// What a quote of this message shows: its words, else what it said aloud, else what its card holds.
    var quoteText: String {
        let words = [text, transcript ?? "", items.map(\.summary).joined(separator: " ")]
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .first { !$0.isEmpty }
        return words ?? ChatCopy.string("chat.reply.file")
    }
}

/// The emojis to put on a message of the assistant's; the one there is ticked, and picking it
/// again takes it back.
private struct ReactionChoices: View {
    let message: ChatMessage
    let store: ChatStore

    var body: some View {
        ForEach(ChatReactionIn.offered, id: \.self) { emoji in
            Toggle(
                isOn: Binding(
                    get: { message.reaction == emoji },
                    set: { isOn in Task { await store.react(isOn ? emoji : nil, to: message) } })
            ) {
                Text(verbatim: "\(emoji)  \(ChatCopy.reaction(emoji))")
            }
            .accessibilityLabel(ChatCopy.reaction(emoji))
        }
    }
}

/// The emoji under a message: the user's own opens the choices, the assistant's only shows.
private struct ReactionPill: View {
    let message: ChatMessage
    let emoji: String
    @Environment(ChatStore.self) private var store
    @Environment(HubCapabilities.self) private var capabilities

    var body: some View {
        if store.takesReactions, message.canReact {
            Menu {
                ReactionChoices(message: message, store: store)
            } label: {
                pill.hubTouchTarget()
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(ChatCopy.text("chat.reaction.yours \(ChatCopy.reaction(emoji))"))
        } else {
            pill.accessibilityLabel(
                ChatCopy.text("chat.reaction.theirs \(capabilities.assistantName) \(ChatCopy.reaction(emoji))"))
        }
    }

    private var pill: some View {
        Text(verbatim: emoji)
            .font(.hub.footnote)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xxs)
            .background(.fill.quaternary, in: .capsule)
    }
}

/// Who a quote or the quote bar names: "Toi" for the user's words, the assistant's name for the rest.
private struct QuoteAuthor {
    static func name(of message: ChatMessage, assistant: String) -> String {
        message.isFromUser ? ChatCopy.string("chat.message.you") : assistant
    }
}

/// The message a reply answers, small and tinted above the reply.
private struct QuoteBlock: View {
    let message: ChatMessage
    @Environment(HubCapabilities.self) private var capabilities

    var body: some View {
        HStack(spacing: Spacing.s) {
            RoundedRectangle(cornerRadius: 1.5).fill(Color.hub.tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(QuoteAuthor.name(of: message, assistant: capabilities.assistantName))
                    .font(.hub.footnote.weight(.semibold))
                    .foregroundStyle(Color.hub.tint)
                Text(message.quoteText)
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, Spacing.xs)
        .padding(.horizontal, Spacing.s)
        .fixedSize(horizontal: false, vertical: true)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The quote bar above the composer: who said it, what it said, and a way to drop the reply.
struct ReplyBar: View {
    let message: ChatMessage
    let cancel: () -> Void
    @Environment(HubCapabilities.self) private var capabilities

    var body: some View {
        HStack(spacing: Spacing.s) {
            RoundedRectangle(cornerRadius: 1.5).fill(Color.hub.tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(ChatCopy.text("chat.reply.to \(QuoteAuthor.name(of: message, assistant: capabilities.assistantName))"))
                    .font(.hub.footnote.weight(.semibold))
                    .foregroundStyle(Color.hub.tint)
                Text(message.quoteText)
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Spacing.s)
            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: HubSize.touchTarget, height: HubSize.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ChatCopy.string("chat.reply.cancel"))
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

/// Drag a message to the right to reply to it, as in a messaging app. Where there is no touch
/// (the Mac) the context menu does it.
private struct SwipeToReply: ViewModifier {
    let message: ChatMessage
    @Environment(ChatStore.self) private var store
    @State private var offset: CGFloat = 0
    @State private var triggered = 0
    private let threshold: CGFloat = 56

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .offset(x: offset)
                .background(alignment: .leading) {
                    Image(systemName: "arrowshape.turn.up.left.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.hub.tint)
                        .opacity(min(1, Double(offset / threshold)))
                        .scaleEffect(min(1, 0.5 + offset / threshold / 2))
                        .accessibilityHidden(true)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                            let next = min(max(0, value.translation.width) * 0.7, threshold + 16)
                            if offset < threshold, next >= threshold { triggered += 1 }
                            offset = next
                        }
                        .onEnded { _ in
                            if offset >= threshold { store.reply(to: message) }
                            withAnimation(HubMotion.spring) { offset = 0 }
                        }
                )
                .sensoryFeedback(.impact(weight: .light), trigger: triggered)
                .accessibilityAction(named: ChatCopy.string("chat.reply")) { store.reply(to: message) }
        #else
            content
        #endif
    }
}

/// The user's words: a compact bubble on the trailing side, plain text as typed.
private struct UserMessage: View {
    let message: ChatMessage

    var body: some View {
        UserBubble {
            VStack(alignment: .trailing, spacing: Spacing.s) {
                if !message.files.isEmpty { FileGrid(files: message.files) }
                if !message.text.isEmpty {
                    // An address the user sent opens, through the same link check.
                    Text(MarkdownDocument.autolinked(message.text))
                        .tint(Color.hub.tint)
                        .textSelection(.enabled)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ChatCopy.string("chat.message.you")), \(message.text)")
    }
}

struct UserBubble<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack {
            Spacer(minLength: Spacing.jumbo)
            content
                .font(.hub.body)
                .padding(.horizontal, Spacing.m + 2)
                .padding(.vertical, Spacing.s + 2)
                .background(Color.hub.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: Radius.hero, style: .continuous))
        }
    }
}

/// The assistant's reply: markdown across the reading column, no bubble.
private struct AssistantMessage: View {
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            MarkdownText(message.text)
                .font(.hub.body)
            if !message.files.isEmpty { FileGrid(files: message.files) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something the assistant says by itself (a task's report, the briefing): set apart.
private struct ReportBlock: View {
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label {
                Text(ChatCopy.string("chat.report"))
            } icon: {
                Image(systemName: "sparkles")
            }
            .font(.hub.footnote.weight(.semibold))
            .foregroundStyle(Color.hub.assistantText)
            if let job = message.job {
                JobReport(job: job)
            } else {
                MarkdownText(message.text)
            }
            if !message.files.isEmpty { FileGrid(files: message.files) }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hub.assistantFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// A coding job's report: its title and state, what it asks of the user and its pull request; the
/// rest folded.
private struct JobReport: View {
    let job: ChatJobReport

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(job.head)
                .font(.hub.cardTitle)
                .fixedSize(horizontal: false, vertical: true)
            if let needs = job.needs, !needs.isEmpty {
                HStack(spacing: Spacing.s) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.hub.statusPending).frame(width: 3)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(ChatCopy.string("chat.job.needs"))
                            .font(.hub.footnote.weight(.semibold))
                            .foregroundStyle(Color.hub.statusPendingText)
                        MarkdownText(needs)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let link = job.pullRequestLink { MarkdownText(link) }
            if job.saysMore {
                ChatUnfold(about: job.head) { MarkdownText(job.detail) }
            }
        }
    }
}

private struct ProgressLine: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "gearshape.2")
        }
        .font(.hub.footnote)
        .foregroundStyle(.secondary)
    }
}

/// What ran on the user's go, under its card.
private struct ResultLine: View {
    let message: ChatMessage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            MarkdownText(message.text)
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
        }
    }

    /// Done in green, failed in red; a result with no mark (a decline) stays quiet.
    private var symbol: String {
        switch message.mark {
        case .done?: "checkmark.circle.fill"
        case .failed?: "exclamationmark.circle.fill"
        default: "minus.circle"
        }
    }

    private var color: Color {
        switch message.mark {
        case .done?: .hub.statusOk
        case .failed?: .hub.statusAttention
        default: .secondary
        }
    }
}

/// A voice message: the note to play, then what it says.
private struct VoiceMessage: View {
    let message: ChatMessage

    var body: some View {
        VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: Spacing.xs) {
            if let audio = message.audio {
                if message.isFromUser {
                    UserBubble { VoiceNoteView(file: audio, isUser: true) }
                } else {
                    VoiceNoteView(file: audio, isUser: false)
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, Spacing.s)
                        .background(Color.hub.assistantFill, in: RoundedRectangle(cornerRadius: Radius.hero, style: .continuous))
                }
            }
            Group {
                if let transcript = message.transcript, !transcript.isEmpty {
                    Text(transcript)
                        .textSelection(.enabled)
                } else if message.isFromUser {
                    Label(ChatCopy.string("chat.voice.transcribing"), systemImage: "waveform")
                }
            }
            .font(.hub.rowContext)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(message.isFromUser ? .trailing : .leading)
            .padding(.horizontal, Spacing.s)
            if !message.text.isEmpty, !message.isFromUser {
                MarkdownText(message.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
    }
}

/// The files of a message: pictures as thumbnails, voice notes playable, anything else a chip.
struct FileGrid: View {
    let files: [ChatFile]

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.s) {
            let pictures = files.filter { $0.imageCacheName != nil }
            if !pictures.isEmpty {
                HStack(spacing: Spacing.s) {
                    ForEach(pictures, id: \.sha256) { file in
                        ChatPicture(file: file)
                    }
                }
            }
            ForEach(files.filter { $0.imageCacheName == nil }, id: \.sha256) { file in
                if file.isAudio {
                    VoiceNoteView(file: file, isUser: false)
                } else {
                    ChatDocument(file: file)
                }
            }
        }
    }

    static func symbol(for mimetype: String) -> String {
        switch mimetype.lowercased() {
        case "application/pdf": "doc.richtext"
        case let type where type.hasPrefix("text/"): "doc.text"
        case let type where type.contains("sheet") || type.contains("excel"): "tablecells"
        case let type where type.contains("presentation"): "rectangle.on.rectangle"
        default: "doc"
        }
    }
}

/// A document of the chat, opened in Quick Look on tap: its Share button saves it to Files or
/// sends it on.
private struct ChatDocument: View {
    let file: ChatFile
    @Environment(ChatStore.self) private var store
    @State private var preview: URL?
    @State private var isLoading = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.xxs) {
            Button {
                Task { await open() }
            } label: {
                HStack(spacing: Spacing.xs) {
                    Chip(file.name, symbol: FileGrid.symbol(for: file.mimetype))
                    if isLoading { ProgressView().controlSize(.small) }
                }
                .frame(minHeight: HubSize.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
            .accessibilityLabel("\(file.name), \(ChatCopy.fileSize(file.size))")
            .accessibilityHint(ChatCopy.string("chat.file.open.hint"))
            if failed {
                Text(ChatCopy.string("chat.file.failed"))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.statusAttentionText)
            }
        }
        .quickLookPreview($preview)
    }

    private func open() async {
        isLoading = true
        defer { isLoading = false }
        do {
            preview = try await store.savedCopy(of: file)
            failed = false
        } catch {
            failed = true
        }
    }
}

/// A picture of the chat, opened full size on tap, with a Share button to save it.
private struct ChatPicture: View {
    let file: ChatFile
    @Environment(ChatStore.self) private var store
    @State private var isOpen = false
    @State private var saved: URL?

    var body: some View {
        Button {
            isOpen = true
        } label: {
            HubImage(file.imageCacheName, cornerRadius: Radius.card, maxPixelSize: 800, accessibilityLabel: file.name)
                .frame(width: 168, height: 168)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) {
            NavigationStack {
                HubImage(file.imageCacheName, contentMode: .fit, cornerRadius: 0, maxPixelSize: 2800, accessibilityLabel: file.name)
                    .navigationTitle(file.name)
                    #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(CommonCopy.done) { isOpen = false }
                        }
                        if let saved {
                            ToolbarItem(placement: .primaryAction) {
                                ShareLink(item: saved) {
                                    Label(ChatCopy.string("chat.file.share"), systemImage: "square.and.arrow.up")
                                }
                            }
                        }
                    }
                    .task(id: file.sha256) { saved = try? await store.savedCopy(of: file) }
            }
            #if os(macOS)
                .frame(minWidth: 520, minHeight: 520)
            #endif
        }
    }
}
