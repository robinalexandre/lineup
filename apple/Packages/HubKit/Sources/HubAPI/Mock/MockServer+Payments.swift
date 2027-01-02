import Foundation
import HubCore

// Payments (docs/hub-api.md §45) as the mock hub answers them: the saved card, and a purchase
// waiting on its own card that takes the mock's proof code (`MockServer.proofCode`, with the
// lockout of every proof) and any security code of 3 or 4 digits. Only with
// `MockOptions.proof == .payment`: the demo, like a hub with payments off, has none of it. The
// mock keeps the last four digits alone, and no request that carries a number or a code.

struct MockPayments: Sendable {
    var card: SavedCard?
    var setup = PaymentsSetup(browserSet: true)
    /// A secret was shown and waits for its first code.
    var enrolling = false

    static func demoCard(at now: Date) -> SavedCard {
        SavedCard(id: "c4f1a09b72de", label: "Virtual", last4: "4242", expires: "08/30", addedAt: now.addingTimeInterval(-3 * 86_400))
    }
}

extension MockDatabase {
    /// Paiements in Fonctionnalités, off and not set up, with its Configure sheet: the guide.
    mutating func seedPaymentsSetup(french: Bool) {
        let what = french ? "Le navigateur distant, une clé pour ta carte et ton code de validation." : "The remote browser, a key for your card and your validation code."
        featureStates["payments"] = FeatureState(
            name: "payments", label: french ? "Paiements" : "Payments", setting: "PAYMENTS_ENABLED", on: false, isDefaultOn: false,
            served: false, switchable: false, missing: what, restartNeeded: false, group: "money",
            configure: FeatureConfigure(what: what, configured: false))
        featureSheets["payments"] = FeatureSheet(
            name: "payments", what: what,
            fields: [
                SheetField(
                    key: "PAYMENTS_SETUP", kind: .guide, label: french ? "Configurer pas à pas" : "Set it up step by step",
                    target: "payments_setup")
            ])
    }

    /// The purchase waiting in the chat: its summary, the user's request and its card.
    func purchase(french: Bool, expires: Date) -> (summary: String, request: String, proof: ChatProof) {
        let summary = french ? "Payer 49,90 EUR sur shop.example" : "Pay 49.90 EUR on shop.example"
        let request = french ? "Commande ce livre sur shop.example" : "Order this book on shop.example"
        let payment = ChatPayment(
            amount: "49.90", currency: "EUR", shop: "shop.example", card: "Virtual •••• 4242",
            button: french ? "Payer 49,90 €" : "Pay €49.90", destinations: ["pay.example"],
            notice: french
                ? "Seul le prix affiché sur la page est contrôlé : un site peut quand même débiter un autre montant."
                : "Only the price shown on the page is checked: a site can still charge another amount.")
        let text = french ? "Payer 49,90 EUR sur shop.example\nCarte : Virtual •••• 4242" : "Pay 49.90 EUR on shop.example\nCard: Virtual •••• 4242"
        return (summary, request, ChatProof(kind: .payment, action: french ? "Payer" : "Pay", text: text, expiresAt: expires, payment: payment))
    }

    var purchaseNote: String {
        words.isAsWritten
            ? "Carte saisie chez le marchand. Si ta banque demande une validation, fais-la toi-même."
            : "Card entered at the shop. If your bank asks for a confirmation, do it yourself."
    }
}

extension MockServer {
    /// A purchase takes the security code with the user's proof, returned to be checked like any
    /// card's, and only while the card it named is still saved.
    func purchaseProof(_ proof: ChatProofAnswer) throws(APIError) -> ChatProofAnswer {
        let (cvc, own): (String, ChatProofAnswer)
        switch proof {
        case .purchase(let typed, let code): (cvc, own) = (typed, .code(code))
        case .signedPurchase(let typed, let signature): (cvc, own) = (typed, .signature(signature))
        case .code, .signature: (cvc, own) = ("", proof)
        }
        guard ChatProofAnswer.isSecurityCode(cvc) else {
            throw .invalid(field: "proof", detail: "A purchase takes the card's security code with your proof; nothing else does.")
        }
        guard db.payments.card != nil else {
            throw .server(status: 409, code: "proposal_changed", detail: "The saved card changed: nothing was paid.")
        }
        return own
    }

    func paymentsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        guard options.proof == .payment else { throw .notFound }
        switch (request.method, parts.joined(separator: "/")) {
        case ("GET", "payments"):
            return .json(PaymentsState(card: db.payments.card))

        case ("PUT", "payments/card"):
            let body = try request.decode([String: JSONValue].self)
            let known: Set<String> = ["number", "exp_month", "exp_year", "holder", "label"]
            if let odd = body.keys.sorted().first(where: { !known.contains($0) }) {
                throw .invalid(field: odd, detail: "The body holds the card's fields only.")
            }
            guard case .string(let number) = body["number"], Self.isCardNumber(number) else {
                throw .invalid(field: "number", detail: "number is not a card number.")
            }
            guard case .number(let month) = body["exp_month"], (1...12).contains(Int(month)) else {
                throw .invalid(field: "exp_month", detail: "exp_month is a month, 1 to 12.")
            }
            guard case .number(let typedYear) = body["exp_year"] else {
                throw .invalid(field: "exp_year", detail: "exp_year is a year.")
            }
            let year = Int(typedYear) < 100 ? 2000 + Int(typedYear) : Int(typedYear)
            let today = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: db.clock.now)
            guard (year, Int(month)) >= (today.year ?? 0, today.month ?? 0) else {
                throw .invalid(field: "exp_year", detail: "This card has expired.")
            }
            var label = ""
            if case .string(let typed)? = body["label"] { label = typed }
            db.payments.card = SavedCard(
                id: db.nextHex(12), label: label, last4: String(number.suffix(4)),
                expires: String(format: "%02d/%02d", Int(month), year % 100), addedAt: db.clock.now)
            return .json(PaymentsState(card: db.payments.card))

        case ("DELETE", "payments/card"):
            guard db.payments.card != nil else { throw .notFound }
            db.payments.card = nil
            return .noContent

        default:
            throw .notFound
        }
    }

    /// The step-by-step setup (§45.1): the card's key made once, and a first code
    /// (`MockServer.proofCode`) that keeps the secret shown; a code already set is never replaced.
    func paymentsSetupRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, parts.dropFirst(3).joined(separator: "/")) {
        case ("GET", ""):
            return .json(PaymentsSetupAnswer(setup: db.payments.setup))

        case ("POST", "key"):
            db.payments.setup.keySet = true
            return .json(PaymentsSetupAnswer(setup: db.payments.setup))

        case ("POST", "code"):
            try noCodeYet()
            let secret = "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"
            db.payments.enrolling = true
            return .json(
                CodeEnrollmentAnswer(
                    enrollment: CodeEnrollment(uri: "otpauth://totp/Lineup:Lineup?secret=\(secret)&issuer=Lineup&digits=6", secret: secret)))

        case ("PUT", "code"):
            let code = try request.decode(FirstCode.self).code
            try noCodeYet()
            guard db.payments.enrolling else {
                throw .server(status: 409, code: "expired", detail: "This code to scan expired: ask for a new one.")
            }
            try checkProofCode(code)
            db.payments.enrolling = false
            db.payments.setup.codeSet = true
            if db.featureStates["payments"] == nil { db.seedPaymentsSetup(french: db.words.isAsWritten) }
            db.featureStates["payments"]?.switchable = true
            db.featureStates["payments"]?.missing = nil
            db.featureStates["payments"]?.restartNeeded = true
            return .json(PaymentsSetupAnswer(setup: db.payments.setup))

        default:
            throw .notFound
        }
    }

    /// `POST /restart`: payments run once set up and turned on.
    func restartPayments() {
        guard var feature = db.featureStates["payments"], feature.on, db.payments.setup.isComplete else { return }
        feature.restartNeeded = false
        feature.served = true
        db.featureStates["payments"] = feature
        db.payments.setup.running = true
    }

    /// Tests only: this app was paired with a code from a browser.
    public func distrust() { db.sessionsRemote.trusted = false }

    private func noCodeYet() throws(APIError) {
        guard !db.payments.setup.codeSet else {
            throw .server(status: 409, code: "already_set", detail: "A validation code is set up already: it is changed on the server.")
        }
        guard db.sessionsRemote.trusted else {
            throw .server(
                status: 403, code: "untrusted_pairing",
                detail: "This device was paired with a code from a browser: it never sets up a validation code.")
        }
    }

    /// 12 to 19 digits that pass the Luhn check.
    static func isCardNumber(_ number: String) -> Bool {
        let digits = number.compactMap(\.wholeNumberValue)
        guard digits.count == number.count, (12...19).contains(digits.count) else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, pair in
            let doubled = pair.offset % 2 == 1 ? pair.element * 2 : pair.element
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }
}
