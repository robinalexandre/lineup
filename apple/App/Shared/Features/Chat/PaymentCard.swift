import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// A purchase on a shop's site (hub-api.md §20.5, §45): the amount, the shop and the saved card the
/// hub would type there, approved alone by typing two things: the user's own code (the one the
/// door and the car ask for, checked by the hub for this purchase) and the card's security code.
/// Never Face ID. Both go once with the approval and are kept nowhere.
struct PaymentCard: View {
    let message: ChatMessage
    let item: ChatItem
    let store: ChatStore
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        PaymentCardView(
            item: item, isBusy: store.answering.contains(message.id),
            ask: { await store.purchaseQuestion(for: item) },
            pay: { answer in await store.prove(item, with: answer, on: message) },
            decline: { Task { await decline() } })
    }

    private func decline() async {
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
    var isBusy = false
    let ask: @MainActor () async -> Result<ProofQuestion, APIError>
    let pay: @MainActor (ChatProofAnswer) async -> ProofPrompt.Answer
    let decline: () -> Void
    /// What the hub asks for this purchase, once the user chose to pay; `nil` before.
    @State private var question: ProofQuestion?
    /// The user's code and the card's security code as typed: held here alone, emptied once
    /// sent, when the card leaves the screen, when the app goes to the background and when the
    /// card is over.
    @State private var proof = ""
    @State private var code = ""
    @State private var isAsking = false
    @State private var isSending = false
    @State private var problem: String?
    /// The card's minutes are over, whatever the hub had time to say.
    @State private var isOver = false
    @State private var pressed: Pressed?
    private enum Pressed { case pay, decline }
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
        .onDisappear { forget() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { forget() }
        }
        .onChange(of: item.status) { _, status in
            if status.isFinal { forget() }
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
        if status == .running || isSending {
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
        } else if let question {
            ProofCodeField(question: question, code: $proof, action: action) { send() }
            codeField
        }
        if let problem {
            Label(problem, systemImage: "exclamationmark.circle.fill")
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.statusAttentionText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("PaymentNotice")
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) { buttons }
            VStack(alignment: .leading, spacing: Spacing.s) { buttons }
        }
        .controlSize(.large)
        .disabled(isBusy || isAsking)
    }

    private var codeField: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(PaymentsCopy.string("payments.pay.field"))
                .font(.hub.rowContext.weight(.semibold))
            SecureField(PaymentsCopy.string("payments.pay.field"), text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.title3.monospaced())
                .autocorrectionDisabled()
                .privacySensitive()
                .submitLabel(.go)
                .onSubmit(send)
                #if os(iOS)
                    .keyboardType(.numberPad)
                    .textContentType(.creditCardSecurityCode)
                    .textInputAutocapitalization(.never)
                #endif
                .frame(maxWidth: 160)
                .accessibilityLabel(PaymentsCopy.string("payments.pay.field"))
                .accessibilityHint(PaymentsCopy.string("payments.pay.hint"))
                .accessibilityIdentifier("PaymentCode")
                .onChange(of: code) { _, typed in
                    let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(4))
                    if digits != typed { code = digits }
                    if !digits.isEmpty, problem == PaymentsCopy.string("payments.pay.wrong") { problem = nil }
                }
            Text(PaymentsCopy.string("payments.pay.hint"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var buttons: some View {
        if payment != nil {
            Button(action) {
                if question == nil { start() } else { send() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(question != nil && ChatProofAnswer(cvc: code, code: proof) == nil)
            .showsProgress((isBusy || isAsking) && pressed == .pay)
            .accessibilityHint(item.summary)
            .accessibilityIdentifier("PaymentPay")
        }
        Button(ProofCopy.string("proof.decline"), role: .destructive) {
            pressed = .decline
            forget()
            decline()
        }
        .buttonStyle(.bordered)
        .showsProgress(isBusy && pressed == .decline)
        .accessibilityLabel(ProofCopy.string("proof.decline.label \(action)"))
        .accessibilityIdentifier("PaymentDecline")
    }

    /// The user chose to pay: the hub says which code to type, for this card only.
    private func start() {
        guard status == .pending, payment != nil, !isAsking, !isBusy else { return }
        pressed = .pay
        isAsking = true
        Task {
            let asked = await ask()
            isAsking = false
            switch asked {
            case .success(let asked):
                question = asked
            case .failure(let error):
                question = nil
                problem = Self.words(error)
            }
        }
    }

    /// One approval, for this card as it is drawn: both codes leave their fields before they
    /// are sent. A refusal pays nothing and asks a new question.
    private func send() {
        guard status == .pending, payment != nil, question != nil, !isSending, !isBusy else { return }
        guard ChatProofAnswer.isSecurityCode(code) else {
            problem = PaymentsCopy.string("payments.pay.wrong")
            return
        }
        guard let answer = ChatProofAnswer(cvc: code, code: proof) else { return }
        forget()
        problem = nil
        pressed = .pay
        isSending = true
        Task {
            let result = await pay(answer)
            isSending = false
            switch result {
            case .ran: question = nil
            case .changed:
                question = nil
                problem = ChatCopy.string("chat.card.changed")
            case .refused(let error):
                question = nil
                problem = Self.words(error)
                if case .server(403, "proof_refused"?, _) = error { start() }
            }
        }
    }

    static func words(_ error: APIError) -> String {
        switch error {
        case .server(403, "proof_refused"?, _): ProofCopy.notice(.refused, biometry: nil)
        case .proofBlocked(let wait): ProofCopy.notice(.blocked(wait), biometry: nil)
        case .server(409, "proof_not_set_up"?, _), .notFound: PaymentsCopy.string("payments.pay.no_proof")
        case .invalid: PaymentsCopy.string("payments.pay.wrong")
        default: ChatCopy.failure(error)
        }
    }

    private func forget() {
        proof = ""
        code = ""
    }

    private func waitForTheEnd() async {
        isOver = false
        guard item.status == .pending, let end = item.proof?.expiresAt else { return }
        while !Task.isCancelled {
            let left = end.timeIntervalSince(HubClock.now)
            if left <= 0 {
                isOver = true
                forget()
                question = nil
                return
            }
            // Short steps: the device may have slept, and the clock may be corrected.
            try? await Task.sleep(for: .seconds(min(left, 5)))
        }
    }
}

#Preview {
    let payment = ChatPayment(
        amount: "49.90", currency: "EUR", shop: "shop.example", card: "Virtual •••• 4242", button: "Pay €49.90",
        destinations: ["pay.example"], alsoShows: "59.90", notice: "Only the price shown on the page is checked.")
    let proof = ChatProof(
        kind: .payment, action: "Pay", text: "Pay 49.90 EUR on shop.example", expiresAt: Date().addingTimeInterval(300), payment: payment)
    let item = ChatItem(number: 9, rev: "7d3e9a1c5b20", summary: "Pay 49.90 EUR on shop.example", read: .none, status: .pending, proof: proof)
    return PaymentCardView(item: item, ask: { .success(ProofQuestion(authenticator: true)) }, pay: { _ in .ran }, decline: {})
        .padding()
        .previewEnvironment()
}
