import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// A purchase on a shop's site (hub-api.md §20.5, §45): the amount, the shop and the saved card the
/// hub would type there, approved alone with two things: the card's security code, always typed,
/// and the user's proof, as for the door and the car (Face ID or Touch ID when it is turned on, a
/// code otherwise). Both go once with the approval and are kept nowhere.
struct PaymentCard: View {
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
        PaymentCardView(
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

struct PaymentCardView: View {
    let item: ChatItem
    @Bindable var prompt: ProofPrompt
    var isBusy = false
    let decline: () -> Void
    let turnOnAgain: () -> Void
    /// The card's minutes are over, whatever the hub had time to say.
    @State private var isOver = false
    @State private var pressed: Pressed?
    private enum Pressed { case pay, useCode, decline }
    @Environment(\.scenePhase) private var scenePhase

    private var status: ChatItemStatus { item.status == .pending && isOver ? .expired : item.status }
    private var payment: ChatPayment? { item.proof?.payment }
    private var action: String { item.proof?.action ?? item.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            header
            if status == .pending, item.read != .none { ReadWarning(read: item.read) }
            if let payment {
                details(payment)
            } else {
                Text(item.proof?.text ?? item.summary)
                    .font(.hub.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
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
            if phase == .background { prompt.hide() }
            if phase == .active { prompt.refresh() }
        }
        .onChange(of: item.status) { _, status in
            if status.isFinal { prompt.leave() }
        }
        .onChange(of: problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
    }

    private var border: Color {
        if status == .pending { return item.read == .hostile ? Color.hub.statusAttention.opacity(0.7) : Color.hub.statusPending.opacity(0.6) }
        return Color.primary.opacity(0.08)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: "creditcard.fill")
                .foregroundStyle(status == .pending ? Color.hub.statusPending : Color.secondary)
                .accessibilityHidden(true)
            Text(PaymentsCopy.string(status.isFinal ? "payments.pay.title.over" : "payments.pay.title"))
                .font(.hub.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.s)
            if status == .pending, let expires = item.proof?.expiresAt { TimeLeft(until: expires) }
        }
    }

    // MARK: The purchase

    @ViewBuilder private func details(_ payment: ChatPayment) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            line(PaymentsCopy.string("payments.pay.amount"), payment.total, font: .hub.cardTitle, id: "PaymentAmount")
            line(PaymentsCopy.string("payments.pay.shop"), payment.shop, id: "PaymentShop")
            line(PaymentsCopy.string("payments.pay.card"), payment.card, id: "PaymentSavedCard")
            if !payment.button.isEmpty {
                line(PaymentsCopy.string("payments.pay.button"), payment.button, id: "PaymentButton")
            }
            if !payment.destinations.isEmpty {
                line(PaymentsCopy.string("payments.pay.destinations"), payment.destinations.joined(separator: ", "), id: "PaymentDestinations")
            }
        }
        .foregroundStyle(status.isFinal && status != .done ? .secondary : .primary)
        if status == .pending, let higher = payment.alsoShows {
            Label(PaymentsCopy.string("payments.pay.also_shows \("\(higher) \(payment.currency)")"), systemImage: "exclamationmark.triangle.fill")
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.statusAttentionText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("PaymentAlsoShows")
        }
        if status == .pending, !payment.notice.isEmpty {
            Text(payment.notice)
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("PaymentLimit")
        }
    }

    /// The shop's and the hub's words, as plain text.
    private func line(_ title: String, _ value: String, font: Font = .hub.body, id: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(title)
                .font(.hub.meta)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(font)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: The approval

    @ViewBuilder private var content: some View {
        if status == .running || prompt.phase == .checking {
            HStack(spacing: Spacing.s) {
                ProgressView().controlSize(.small)
                Text(PaymentsCopy.string("payments.pay.sending"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("PaymentSending")
        } else if status == .pending {
            pending
        } else {
            ProofOutcome(status: status, note: item.note)
        }
    }

    @ViewBuilder private var pending: some View {
        if payment == nil {
            Label(PaymentsCopy.string("payments.pay.unreadable"), systemImage: "arrow.down.app")
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            if let question = prompt.question {
                ProofCodeField(question: question, code: $prompt.code, action: action) { pay() }
            }
            if signs || prompt.question != nil { codeField }
        }
        if let problem {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.statusAttentionText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("PaymentNotice")
                if prompt.notice == .keyLost {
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
        if signs, payment != nil {
            Button(ProofCopy.string("proof.use_code")) {
                pressed = .useCode
                Task { await prompt.useCode() }
            }
            .buttonStyle(.borderless)
            .font(.hub.footnote.weight(.semibold))
            .disabled(isBusy || prompt.isBusy)
            .showsProgress(prompt.isBusy && pressed == .useCode)
            .accessibilityLabel(ProofCopy.string("proof.use_code.label \(action)"))
            .accessibilityIdentifier("PaymentUseCode")
        }
    }

    /// Face ID or Touch ID stands for the user's code, until they ask for one.
    private var signs: Bool { prompt.biometry != nil && prompt.question == nil }

    private var problem: String? {
        switch prompt.notice {
        case nil: nil
        case .failed(let error): Self.words(error)
        case .some(let notice): ProofCopy.notice(notice, biometry: prompt.biometry)
        }
    }

    private var codeField: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(PaymentsCopy.string("payments.pay.field"))
                .font(.hub.rowContext.weight(.semibold))
            SecureField(PaymentsCopy.string("payments.pay.field"), text: $prompt.securityCode)
                .textFieldStyle(.roundedBorder)
                .font(.title3.monospaced())
                .autocorrectionDisabled()
                .privacySensitive()
                .submitLabel(.go)
                .onSubmit(pay)
                .disabled(prompt.isBusy)
                #if os(iOS)
                    .keyboardType(.numberPad)
                    .textContentType(.creditCardSecurityCode)
                    .textInputAutocapitalization(.never)
                #endif
                .frame(maxWidth: 160)
                .accessibilityLabel(PaymentsCopy.string("payments.pay.field"))
                .accessibilityHint(PaymentsCopy.string("payments.pay.hint"))
                .accessibilityIdentifier("PaymentCode")
                .onChange(of: prompt.securityCode) { _, typed in
                    let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(4))
                    if digits != typed { prompt.securityCode = digits }
                }
            Text(PaymentsCopy.string("payments.pay.hint"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var buttons: some View {
        if payment != nil {
            Button(action: pay) {
                if signs, let biometry = prompt.biometry {
                    Label(action, systemImage: biometry.symbol)
                } else {
                    Text(action)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(signs ? !prompt.hasSecurityCode : prompt.question != nil && !prompt.canSubmit)
            .showsProgress((isBusy || prompt.isBusy) && pressed == .pay)
            .accessibilityLabel(action)
            .accessibilityHint(item.summary)
            .accessibilityIdentifier("PaymentPay")
        }
        Button(ProofCopy.string("proof.decline"), role: .destructive) {
            pressed = .decline
            decline()
        }
        .buttonStyle(.bordered)
        .showsProgress(isBusy && pressed == .decline)
        .accessibilityLabel(ProofCopy.string("proof.decline.label \(action)"))
        .accessibilityIdentifier("PaymentDecline")
    }

    /// One step towards the approval of this card as it is drawn: the code to type is asked, or
    /// Face ID, or what was typed is sent. A refusal pays nothing and asks a new question.
    private func pay() {
        guard status == .pending, payment != nil, !isBusy else { return }
        pressed = .pay
        Task { await prompt.act(reason: ProofCopy.string("proof.reason \(action)")) }
    }

    static func words(_ error: APIError) -> String {
        switch error {
        case .server(409, "proof_not_set_up"?, _), .notFound: PaymentsCopy.string("payments.pay.no_proof")
        case .server(409, "proposal_changed"?, _): ChatCopy.string("chat.card.changed")
        case .invalid: PaymentsCopy.string("payments.pay.wrong")
        default: ChatCopy.failure(error)
        }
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

#Preview {
    let payment = ChatPayment(
        amount: "49.90", currency: "EUR", shop: "shop.example", card: "Virtual •••• 4242", button: "Pay €49.90",
        destinations: ["pay.example"], alsoShows: "59.90", notice: "Only the price shown on the page is checked.")
    let proof = ChatProof(
        kind: .payment, action: "Pay", text: "Pay 49.90 EUR on shop.example", expiresAt: Date().addingTimeInterval(300), payment: payment)
    let item = ChatItem(number: 9, rev: "7d3e9a1c5b20", summary: "Pay 49.90 EUR on shop.example", read: .none, status: .pending, proof: proof)
    let prompt = ProofPrompt(item: item, proof: AppModel.preview().proof) { _ in .ran }
    return PaymentCardView(item: item, prompt: prompt, decline: {}, turnOnAgain: {})
        .padding()
        .previewEnvironment()
}
