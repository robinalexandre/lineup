import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of "Envoyer à l’assistant…" (`Assistant.xcstrings`).
enum AssistantCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Assistant", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }
}

/// What "Envoyer à l’assistant…" is about: a reminder, or a handoff that names no GitHub repo.
enum AssistantItem: Hashable, Sendable {
    case reminder(id: String)
    case handoff(id: String)
}

extension AssistantDraft {
    /// "Occupe-toi de ce rappel : « … »", when it is due, then its details quoted.
    static func reminder(_ reminder: Reminder, text: ReminderText = ReminderText()) -> AssistantDraft {
        let when = Self.when(reminder, text: text).map { AssistantCopy.string("assistant.prompt.when \($0)") } ?? ""
        let details = reminder.details == reminder.title ? "" : reminder.details
        return AssistantDraft(
            head: [AssistantCopy.string("assistant.prompt.reminder \(singleLine(reminder.title))"), when],
            label: AssistantCopy.string("assistant.prompt.reminder.quoted"), quoting: details, cutMark: AssistantCopy.string("assistant.prompt.cut"))
    }

    static func handoff(_ handoff: Handoff) -> AssistantDraft {
        AssistantDraft(
            head: [AssistantCopy.string("assistant.prompt.handoff \(singleLine(handoff.title))")],
            label: AssistantCopy.string("assistant.prompt.handoff.quoted"), quoting: handoff.body, cutMark: AssistantCopy.string("assistant.prompt.cut"))
    }

    /// "chaque lundi et jeudi, prochaine fois le lundi 30 novembre à 9 h 00", or the one day.
    static func when(_ reminder: Reminder, text: ReminderText) -> String? {
        var when: String?
        if let rule = text.repetition(ReminderRepeat(every: reminder.every)) {
            when = reminder.nextMoment.map { AssistantCopy.string("assistant.prompt.next \(rule) \(at($0, text: text))") } ?? rule
        } else if let on = reminder.onMoment {
            when = at(on, text: text)
        }
        guard let when, let until = reminder.untilDay else { return when }
        return AssistantCopy.string("assistant.prompt.until \(when) \(text.untilText(until))")
    }

    private static func at(_ moment: LocalMoment, text: ReminderText) -> String {
        let day = text.longDay(moment.day)
        guard let time = moment.time else { return day }
        return AssistantCopy.string("assistant.prompt.at \(day) \(text.time(time))")
    }

    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// "Envoyer à l’assistant…" (sheet): the message it starts from, which the person reviews and may
/// change, sent as their own words (`POST /assistant/requests`, API §9.5). The assistant answers in WhatsApp.
struct SendToAssistantSheet: View {
    let item: AssistantItem
    @Environment(AppModel.self) private var model
    @Environment(RemindersStore.self) private var reminders
    @Environment(HandoffsStore.self) private var handoffs
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var original = ""
    @State private var shortened = false
    @State private var prepared = false
    @State private var isSending = false
    /// One key for the sheet: a send whose answer was lost and is tapped again asks once.
    @State private var idempotencyKey = UUID().uuidString

    private var draft: AssistantDraft? {
        switch item {
        case .reminder(let id): reminders.reminder(id: id).map { AssistantDraft.reminder($0) }
        case .handoff(let id): handoffs.handoff(id).map(AssistantDraft.handoff)
        }
    }

    private var message: Binding<String> {
        Binding(get: { text }, set: { text = AssistantDraft.prefix($0, scalars: AssistantRequestIn.limit) })
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if prepared {
                form
            } else {
                EmptyState(ErrorCopy.message(for: .notFound), symbol: "questionmark.folder", placement: .center)
            }
        }
        .navigationTitle(AssistantCopy.string("assistant.title"))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Label(CommonCopy.cancel, systemImage: "xmark") }
            }
            if prepared {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: send) { Label(AssistantCopy.string("assistant.send"), systemImage: "paperplane.fill") }
                        .disabled(trimmed.isEmpty && !isSending)
                        .showsProgress(isSending)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .onAppear(perform: prepare)
        .interactiveDismissDisabled(text != original)
        .presentationDetents([.large])
        #if os(macOS)
            .frame(minWidth: 480, idealWidth: 560, minHeight: 420, idealHeight: 540)
        #endif
    }

    private var form: some View {
        Form {
            Section {
                TextField(AssistantCopy.string("assistant.message"), text: message, axis: .vertical)
                    .lineLimit(6...18)
                    .accessibilityLabel(AssistantCopy.string("assistant.message"))
            } header: {
                Text(AssistantCopy.string("assistant.message"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(AssistantCopy.string("assistant.footnote"))
                    if shortened {
                        Text(shortenedNote)
                    }
                    HStack {
                        Spacer()
                        CharacterCounter(count: AssistantDraft.size(text), limit: AssistantRequestIn.limit)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
    }

    private var shortenedNote: String {
        let limit = AssistantRequestIn.limit.formatted(.number.locale(.hub))
        switch item {
        case .reminder: return AssistantCopy.string("assistant.shortened.reminder \(limit)")
        case .handoff: return AssistantCopy.string("assistant.shortened.handoff \(limit)")
        }
    }

    private func prepare() {
        guard !prepared, let draft else { return }
        prepared = true
        text = draft.text
        original = draft.text
        shortened = draft.shortened
    }

    private func send() {
        let words = trimmed
        guard !words.isEmpty, !isSending else { return }
        isSending = true
        let repository = model.repository
        let toasts = toasts
        let key = idempotencyKey
        Task {
            defer { isSending = false }
            do throws(APIError) {
                let endpoint = Routes.Assistant.send(words, idempotencyKey: key)
                switch try await repository.send(endpoint, label: AssistantCopy.string("assistant.outbox")) {
                case .sent:
                    toasts.show(ToastItem(AssistantCopy.string("assistant.sent"), symbol: "paperplane.fill", symbolColor: .hub.statusOk, duration: 4))
                case .queued:
                    toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", actionTitle: nil, duration: 3))
                }
                dismiss()
            } catch {
                toasts.show(Self.failure(error) { send() })
            }
        }
    }

    /// "Échec de l'envoi · …" with "Réessayer", except when the server has no WhatsApp at all.
    static func failure(_ error: APIError, retry: @escaping @MainActor () -> Void) -> ToastItem {
        let disabled = if case .disabled = error { true } else { false }
        let sentence = disabled ? AssistantCopy.string("assistant.disabled") : ErrorCopy.message(for: error.errorCase)
        return ToastItem(
            "\(CommonCopy.sendFailed) · \(sentence)", symbol: "exclamationmark.triangle.fill",
            symbolColor: .hub.statusAttention, actionTitle: disabled ? nil : CommonCopy.retry, duration: 6,
            action: disabled ? nil : retry)
    }
}
