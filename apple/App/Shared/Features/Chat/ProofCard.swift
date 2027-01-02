import HubCore
import HubDesign
import HubStore
import SwiftUI

/// An action that runs only on the user's proof (hub-api.md §20.5): opening the door, unlocking the
/// car, requesting a transfer. A card of its own, never part of a selection, its button named by
/// the hub; Face ID or Touch ID when it is turned on, a code otherwise.
struct ProofCard: View {
    let message: ChatMessage
    let item: ChatItem
    let store: ChatStore
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @State private var prompt: ProofPrompt

    init(message: ChatMessage, item: ChatItem, store: ChatStore) {
        self.message = message
        self.item = item
        self.store = store
        _prompt = State(initialValue: ProofPrompt(item: item, proof: store.proof) { answer in
            await store.prove(item, with: answer, on: message)
        })
    }

    var body: some View {
        ProofCardView(
            item: item, prompt: prompt, isBusy: store.answering.contains(message.id),
            decline: { Task { await decline() } },
            turnOnAgain: { router.open(.settings(.section(.security))) })
            // Face ID may have been turned on in the settings, over this card.
            .onChange(of: router.sheet == nil) { prompt.refresh() }
    }

    private func decline() async {
        prompt.leave()
        switch await store.decline([item], on: message) {
        case .sent: break
        case .changed: toasts.show(ToastItem(ChatCopy.string("chat.card.changed"), symbol: "arrow.triangle.2.circlepath", duration: 4))
        case .failed(let error):
            toasts.show(ToastItem(ChatCopy.failure(error), symbol: "exclamationmark.circle.fill", symbolColor: .hub.statusAttention, duration: 4))
        }
    }
}

struct ProofCardView: View {
    let item: ChatItem
    @Bindable var prompt: ProofPrompt
    var isBusy = false
    let decline: () -> Void
    let turnOnAgain: () -> Void
    /// The card's minutes are over, whatever the hub had time to say.
    @State private var isOver = false
    @State private var pressed: Pressed?
    private enum Pressed { case act, useCode, decline }
    @Environment(\.scenePhase) private var scenePhase

    private var status: ChatItemStatus { item.status == .pending && isOver ? .expired : item.status }
    private var action: String { item.proof?.action ?? item.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            header
            if status == .pending, item.read != .none { ReadWarning(read: item.read) }
            Text(item.proof?.text ?? item.summary)
                .font(.hub.body)
                .foregroundStyle(status.isFinal && status != .done ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("ProofText")
            content
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubSecondaryGroupedBackground, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(border, lineWidth: status == .pending ? 1.5 : 1)
        }
        .accessibilityElement(children: .contain)
        .task(id: item.proof?.expiresAt) { await waitForTheEnd() }
        .task(id: prompt.question) { await waitForTheQuestion() }
        .onAppear { prompt.refresh() }
        .onDisappear { prompt.leave() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { prompt.leave() }
            if phase == .active { prompt.refresh() }
        }
        .onChange(of: item.status) { _, status in
            if status.isFinal { prompt.leave() }
        }
        .onChange(of: prompt.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(ProofCopy.notice(notice, biometry: prompt.biometry)).post() }
        }
    }

    private var border: Color {
        if status == .pending { return item.read == .hostile ? Color.hub.statusAttention.opacity(0.7) : Color.hub.statusPending.opacity(0.6) }
        return Color.primary.opacity(0.08)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(status == .pending ? Color.hub.statusPending : Color.secondary)
                .accessibilityHidden(true)
            Text(ProofCopy.string(status.isFinal ? "proof.title.over" : "proof.title"))
                .font(.hub.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.s)
            if status == .pending, let expires = item.proof?.expiresAt { TimeLeft(until: expires) }
        }
    }

    private var symbol: String {
        switch item.proof?.kind {
        case .door: "door.left.hand.closed"
        case .car: "car.fill"
        case .transfer: "building.columns.fill"
        case .payment: "creditcard.fill"
        case .unknown, nil: "lock.shield.fill"
        }
    }

    @ViewBuilder private var content: some View {
        if status == .running || prompt.phase == .checking {
            HStack(spacing: Spacing.s) {
                ProgressView().controlSize(.small)
                Text(ProofCopy.string("proof.checking"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ProofChecking")
        } else if status == .pending {
            pending
        } else {
            ProofOutcome(status: status, note: item.note)
        }
    }

    @ViewBuilder private var pending: some View {
        if item.proof == nil {
            Label(ProofCopy.string("proof.unreadable"), systemImage: "arrow.down.app")
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let question = prompt.question {
            ProofCodeField(question: question, code: $prompt.code, action: action) { act() }
        }
        if let notice = prompt.notice {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Label(ProofCopy.notice(notice, biometry: prompt.biometry), systemImage: "exclamationmark.circle.fill")
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.statusAttentionText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ProofNotice")
                if notice == .keyLost {
                    Button(ProofCopy.string("proof.turn_on_again"), action: turnOnAgain)
                        .buttonStyle(.borderless)
                        .font(.hub.footnote.weight(.semibold))
                }
            }
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) { buttons }
            VStack(alignment: .leading, spacing: Spacing.s) { buttons }
        }
        .controlSize(.large)
        .disabled(isBusy || prompt.isBusy)
        if prompt.biometry != nil, prompt.question == nil, item.proof != nil {
            Button(ProofCopy.string("proof.use_code")) {
                pressed = .useCode
                Task { await prompt.useCode() }
            }
                .buttonStyle(.borderless)
                .font(.hub.footnote.weight(.semibold))
                .disabled(isBusy || prompt.isBusy)
                .showsProgress(prompt.isBusy && pressed == .useCode)
                .accessibilityLabel(ProofCopy.string("proof.use_code.label \(action)"))
                .accessibilityIdentifier("ProofUseCode")
        }
    }

    @ViewBuilder private var buttons: some View {
        if item.proof != nil {
            Button(action: act) {
                if let biometry = prompt.biometry, prompt.question == nil {
                    Label(action, systemImage: biometry.symbol)
                } else {
                    Text(action)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(prompt.question != nil && !prompt.canSubmit && !prompt.isBusy)
            .showsProgress((isBusy || prompt.isBusy) && pressed == .act)
            .accessibilityLabel(action)
            .accessibilityHint(item.summary)
            .accessibilityIdentifier("ProofAct")
        }
        Button(ProofCopy.string("proof.decline"), role: .destructive) {
            pressed = .decline
            decline()
        }
            .buttonStyle(.bordered)
            .showsProgress(isBusy && pressed == .decline)
            .accessibilityLabel(ProofCopy.string("proof.decline.label \(action)"))
            .accessibilityIdentifier("ProofDecline")
    }

    private func act() {
        pressed = .act
        Task { await prompt.act(reason: ProofCopy.string("proof.reason \(action)")) }
    }

    private func waitForTheEnd() async {
        isOver = false
        guard item.status == .pending, let end = item.proof?.expiresAt, await HubClock.wait(until: end) else { return }
        isOver = true
        prompt.leave()
    }

    private func waitForTheQuestion() async {
        guard let question = prompt.question, let end = question.expiresAt, await HubClock.wait(until: end) else { return }
        prompt.questionExpired(question)
    }
}

extension HubClock {
    /// True once the clock is past `end`; false when the wait is over for another reason.
    static func wait(until end: Date) async -> Bool {
        while !Task.isCancelled {
            let left = end.timeIntervalSince(now)
            if left <= 0 { return true }
            // Short steps: the device may have slept, and the clock may be corrected.
            try? await Task.sleep(for: .seconds(min(left, 5)))
        }
        return false
    }
}

/// "Encore 14 min", then the seconds of the last minute.
struct TimeLeft: View {
    let until: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(until.timeIntervalSince(HubClock.now(after: context.date)).rounded(.up)))
            Text(seconds > 60 ? ProofCopy.string("proof.left.minutes \((seconds + 59) / 60)") : ProofCopy.string("proof.left.seconds \(seconds)"))
                .font(.hub.meta)
                .monospacedDigit()
                .foregroundStyle(seconds > 60 ? Color.secondary : Color.hub.statusAttentionText)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

/// The code asked for one action: the authenticator's digits, or letters of the secret phrase.
struct ProofCodeField: View {
    let question: ProofQuestion
    @Binding var code: String
    /// What the code is for, named to VoiceOver.
    let action: String
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(ProofCopy.question(question))
                .font(.hub.rowContext.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ProofQuestion")
            if !question.letters.isEmpty {
                Text(ProofCopy.string("proof.letters.hint"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField(ProofCopy.string("proof.code"), text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.title3.monospaced())
                .textContentType(.oneTimeCode)
                .autocorrectionDisabled()
                .privacySensitive()
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(submit)
                #if os(iOS)
                    .keyboardType(question.letters.isEmpty ? .numberPad : .default)
                    .textInputAutocapitalization(.never)
                #endif
                .frame(maxWidth: 280)
                .accessibilityLabel(ProofCopy.string("proof.code.label \(action)"))
                .accessibilityHint(ProofCopy.question(question))
                .accessibilityIdentifier("ProofCode")
        }
        .onAppear { focused = true }
        .onChange(of: question) { focused = true }
    }
}

/// What became of the action: done with its next step, failed with the reason, declined, expired
/// or replaced.
struct ProofOutcome: View {
    let status: ChatItemStatus
    let note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(ChatCopy.status(status))
                    .font(.hub.rowTitle.weight(.semibold))
                if let detail {
                    Text(MarkdownDocument.autolinked(detail))
                        .font(.hub.rowContext)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ProofOutcome")
    }

    private var detail: String? {
        if let note, !note.isEmpty { return note }
        switch status {
        case .expired: return ProofCopy.string("proof.expired.detail")
        case .replaced: return ProofCopy.string("proof.replaced.detail")
        default: return nil
        }
    }

    private var symbol: String {
        switch status {
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .declined: "xmark.circle"
        case .expired: "clock.badge.xmark"
        case .replaced: "arrow.triangle.2.circlepath"
        case .pending, .running, .unknown: "circle"
        }
    }

    private var color: Color {
        switch status {
        case .done: .hub.statusOk
        case .failed: .hub.statusAttention
        default: .secondary
        }
    }
}

extension ProofBiometry {
    var symbol: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        }
    }

    var name: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        }
    }
}

/// The words of a proof, on its card and in Sécurité (`Proof.xcstrings`).
enum ProofCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Proof", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    /// "Les 6 chiffres de ton app d’authentification, ou les lettres 2, 5 et 11 de ta phrase secrète".
    static func question(_ question: ProofQuestion) -> String {
        guard !question.letters.isEmpty else { return string("proof.ask.digits") }
        let letters = question.letters.map(String.init).formatted(.list(type: .and).locale(.hub))
        return question.authenticator ? string("proof.ask.both \(letters)") : string("proof.ask.letters \(letters)")
    }

    static func notice(_ notice: ProofNotice, biometry: ProofBiometry?) -> String {
        switch notice {
        case .refused: return string("proof.refused")
        case .blocked(let wait):
            guard let seconds = wait?.components.seconds, seconds > 0 else { return string("proof.blocked") }
            return string("proof.blocked.minutes \(Int((seconds + 59) / 60))")
        case .biometrics: return string("proof.biometrics \(biometry?.name ?? "Face ID")")
        case .keyLost: return string("proof.key_lost")
        case .tooLate: return string("proof.too_late")
        case .changed: return ChatCopy.string("chat.card.changed")
        case .failed(let error): return ChatCopy.failure(error)
        }
    }
}
