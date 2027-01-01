import Foundation
import HubCore

// Payments (docs/hub-api.md §45) as the mock hub answers them: the saved card, and a purchase
// waiting on its own card that takes the mock's proof code (`MockServer.proofCode`, with the
// lockout of every proof) and any security code of 3 or 4 digits. Only with
// `MockOptions.proof == .payment`: the demo, like a hub with payments off, has none of it. The
// mock keeps the last four digits alone, and no request that carries a number or a code.

struct MockPayments: Sendable {
    var card: SavedCard?

    static func demoCard(at now: Date) -> SavedCard {
        SavedCard(id: "c4f1a09b72de", label: "Virtual", last4: "4242", expires: "08/30", addedAt: now.addingTimeInterval(-3 * 86_400))
    }
}

extension MockDatabase {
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
    /// A purchase takes the security code with the user's code, checked like any card's, and
    /// only while the card it named is still saved.
    func checkPurchase(_ proof: ChatProofAnswer) throws(APIError) {
        guard case .purchase(let cvc, let code) = proof, ChatProofAnswer.isSecurityCode(cvc) else {
            throw .invalid(field: "proof", detail: "A purchase takes the card's security code with your code; nothing else does.")
        }
        guard db.payments.card != nil else {
            throw .server(status: 409, code: "proposal_changed", detail: "The saved card changed: nothing was paid.")
        }
        try checkProofCode(code)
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
