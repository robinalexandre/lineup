import Foundation
import HubFixtures
import Testing

@testable import HubAPI
@testable import HubCore

@Suite("Paying on a shop's site: the saved card, and a purchase approved on its own card")
struct PaymentsTests {
    private static let number = "4242424242424242"
    private static let item = #"""
        {"number": 9, "rev": "7d3e9a1c5b20", "summary": "Pay 49.90 EUR on shop.example", "read": "none", "status": "pending", "note": null,
         "proof": {"kind": "payment", "action": "Pay", "text": "Pay 49.90 EUR on shop.example\nCard: Virtual •••• 4242",
                   "expires_at": "2026-12-23T10:15:00Z", "amount": "49.90", "currency": "EUR", "shop": "shop.example",
                   "card": "Virtual •••• 4242", "button": "Pay €49.90", "destinations": "pay.example, cdn.example", "also_shows": "",
                   "notice": "Only the price shown on the page is checked.", "later": {"x": 1}}}
        """#

    private func payingMock() -> MockHubClient {
        MockHubClient(options: MockOptions(clock: .fixed(Fixtures.now), proof: .payment))
    }

    private func waiting(_ mock: MockHubClient) async throws -> ChatItem {
        let found = try await mock.send(Routes.Chat.messages()).messages.flatMap(\.items).first(where: \.needsProof)
        return try #require(found)
    }

    private func code<T: Decodable & Sendable>(of mock: MockHubClient, _ endpoint: Endpoint<T>) async -> String? {
        do {
            _ = try await mock.send(endpoint)
            return nil
        } catch {
            return error.code
        }
    }

    private func newCard(_ number: String = PaymentsTests.number, expiry: String = "08/30") throws -> NewCard {
        let expiry = try #require(CardExpiry(typed: expiry))
        return try #require(NewCard(number: number, expiry: expiry, holder: "Sam Lee", label: "Virtual"))
    }

    // MARK: Reading

    @Test("A payment card reads its purchase, and round-trips")
    func item() throws {
        let item = try HubJSON.decode(ChatItem.self, from: Data(Self.item.utf8))
        let payment = try #require(item.proof?.payment)
        #expect(item.needsProof && item.proof?.kind == .payment)
        #expect(payment.total == "49.90 EUR" && payment.shop == "shop.example" && payment.card == "Virtual •••• 4242")
        #expect(payment.destinations == ["pay.example", "cdn.example"] && payment.alsoShows == nil && payment.button == "Pay €49.90")
        #expect(try HubJSON.decode(ChatItem.self, from: HubJSON.encode(item)) == item)
    }

    @Test("A higher amount on the page is kept; a purchase that cannot be shown whole is not drawn")
    func tolerance() throws {
        let higher = Self.item.replacingOccurrences(of: #""also_shows": """#, with: #""also_shows": "59.90""#)
        #expect(try HubJSON.decode(ChatItem.self, from: Data(higher.utf8)).proof?.payment?.alsoShows == "59.90")
        for missing in [#""amount": "49.90""#, #""currency": "EUR""#, #""shop": "shop.example""#, #""card": "Virtual •••• 4242""#] {
            let key = missing.split(separator: ":")[0]
            let bare = Self.item.replacingOccurrences(of: missing, with: "\(key): \" \"")
            let read = try HubJSON.decode(ChatItem.self, from: Data(bare.utf8))
            #expect(read.needsProof && read.proof?.kind == .payment && read.proof?.payment == nil, "\(key)")
        }
        let door = Self.item.replacingOccurrences(of: #""kind": "payment""#, with: #""kind": "door""#)
        #expect(try HubJSON.decode(ChatItem.self, from: Data(door.utf8)).proof?.payment == nil)
    }

    @Test("The saved card decodes, unknown fields skipped; no card is no card")
    func state() throws {
        let state = try Fixtures.decode(PaymentsState.self, from: "payments")
        #expect(state.card?.last4 == "4242" && state.card?.expires == "08/30" && state.card?.label == "Virtual")
        #expect(state.approvalSeconds == 300)
        let none = try HubJSON.decode(PaymentsState.self, from: Data(#"{"card": null}"#.utf8))
        #expect(none.card == nil && none.approvalSeconds == 300 && !none.reenter && !state.reenter)
        let dropped = try HubJSON.decode(PaymentsState.self, from: Data(#"{"card": null, "reenter": true}"#.utf8))
        #expect(dropped.card == nil && dropped.reenter)
    }

    // MARK: Which hubs know it

    @Test("payments must be listed: an older hub, or one with payments off, has no payment card")
    func detection() {
        #expect(HubAbout(features: ["chat", "payments"]).takesPaymentCards)
        #expect(!HubAbout(features: ["chat", "proof_cards"]).takesPaymentCards)
        #expect(!HubAbout().takesPaymentCards)
        #expect(HubFeature(rawValue: "payments") == .payments)
    }

    @Test("The cards named to the hub follow what it lists")
    func cards() {
        #expect(ChatCards.drawn(proof: true, payment: true) == ["proof", "payment"])
        #expect(ChatCards.drawn(proof: false, payment: true) == ["payment"])
        #expect(ChatCards.drawn(proof: true, payment: false) == ["proof"])
        #expect(ChatCards.drawn(proof: false, payment: false) == nil)
    }

    // MARK: What is typed

    @Test("A purchase takes the security code, 3 or 4 digits, and the user's code; neither is ever printed")
    func securityCode() throws {
        #expect(ChatProofAnswer(cvc: " 123 ", code: " 204117 ") == .purchase(cvc: "123", code: "204117"))
        #expect(ChatProofAnswer(cvc: "8317", code: "abc") == .purchase(cvc: "8317", code: "abc"))
        for wrong in ["", "12", "12345", "12a", "１２３", "12 3"] {
            #expect(ChatProofAnswer(cvc: wrong, code: "204117") == nil && !ChatProofAnswer.isSecurityCode(wrong), "\(wrong)")
        }
        #expect(ChatProofAnswer(cvc: "8317", code: "  ") == nil && ChatProofAnswer.isSecurityCode("8317"))
        let answer = ChatProofAnswer.purchase(cvc: "8317", code: "204117")
        #expect(bodyObject(try HubJSON.encode(answer)) as? [String: String] == ["cvc": "8317", "code": "204117"])
        #expect(try HubJSON.decode(ChatProofAnswer.self, from: Data(#"{"cvc":"8317","code":"204117"}"#.utf8)) == answer)
        #expect(throws: (any Error).self) { try HubJSON.decode(ChatProofAnswer.self, from: Data(#"{"cvc":"8317"}"#.utf8)) }
        var dumped = ""
        dump(answer, to: &dumped)
        for printed in ["\(answer)", String(reflecting: answer), String(describing: [answer]), dumped] {
            #expect(!printed.contains("8317") && !printed.contains("204117"))
        }
    }

    @Test("An expiry is read as typed; a card's body carries the digits alone and is never printed")
    func typedCard() throws {
        #expect(CardExpiry(typed: "08/30")?.year == 2030 && CardExpiry(typed: "8/2030")?.month == 8 && CardExpiry(typed: "0830")?.month == 8)
        for wrong in ["", "13/30", "0/30", "08", "08/3000", "ab"] { #expect(CardExpiry(typed: wrong) == nil, "\(wrong)") }
        let card = try newCard("4242 4242 4242 4242")
        let body = bodyObject(Routes.Payments.save(card).body)
        #expect(Set(body.keys) == ["number", "exp_month", "exp_year", "holder", "label"])
        #expect(body["number"] as? String == Self.number && body["exp_month"] as? Int == 8 && body["exp_year"] as? Int == 2030)
        var dumped = ""
        dump(card, to: &dumped)
        for printed in ["\(card)", String(reflecting: card), dumped] { #expect(!printed.contains("4242")) }
        #expect(NewCard(number: "abcd", expiry: try #require(CardExpiry(typed: "08/30"))) == nil)
    }

    // MARK: Requests

    @Test("Routes are the contract's; the card's number never travels with an idempotency key")
    func routes() throws {
        #expect(Routes.Payments.state().routeDescription == "GET /payments")
        let save = Routes.Payments.save(try newCard())
        #expect(save.routeDescription == "PUT /payments/card" && save.idempotencyKey == nil)
        #expect(Routes.Payments.deleteCard().routeDescription == "DELETE /payments/card")
        let item = try HubJSON.decode(ChatItem.self, from: Data(Self.item.utf8))
        let approve = Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: MockServer.proofCode))
        #expect(approve.routeDescription == "POST /chat/proposals/approve")
        let sent = try #require((bodyObject(approve.body)["items"] as? [[String: Any]])?.first)
        #expect(sent["proof"] as? [String: String] == ["cvc": "8317", "code": MockServer.proofCode] && sent["rev"] as? String == item.rev)
    }

    // MARK: The mock hub

    @Test("Payments are off unless the hub has them: 404, and no card in the chat")
    func off() async throws {
        let mock = MockHubClient(options: MockOptions(clock: .fixed(Fixtures.now)))
        await #expect(throws: APIError.notFound) { _ = try await mock.send(Routes.Payments.state()) }
        await #expect(throws: APIError.notFound) { _ = try await mock.send(Routes.Payments.save(try newCard())) }
        #expect(try await mock.send(Routes.Chat.messages()).messages.flatMap(\.items).allSatisfy { $0.proof?.kind != .payment })
    }

    @Test("The card is saved, replaced and deleted; the hub names the wrong field; no answer or record carries the number")
    func card() async throws {
        let mock = payingMock()
        #expect(try await mock.send(Routes.Payments.state()).card?.last4 == "4242")
        _ = try await mock.send(Routes.Payments.deleteCard())
        #expect(try await mock.send(Routes.Payments.state()).card == nil)
        await #expect(throws: APIError.notFound) { _ = try await mock.send(Routes.Payments.deleteCard()) }

        await #expect(throws: APIError.invalid(field: "number", detail: "number is not a card number.")) {
            _ = try await mock.send(Routes.Payments.save(try newCard("4242424242424241")))
        }
        await #expect(throws: APIError.invalid(field: "exp_year", detail: "This card has expired.")) {
            _ = try await mock.send(Routes.Payments.save(try newCard(expiry: "01/20")))
        }
        let saved = try await mock.send(Routes.Payments.save(try newCard("5555 5555 5555 4444")))
        #expect(saved.card?.last4 == "4444" && saved.card?.expires == "08/30" && saved.card?.label == "Virtual")
        #expect(!String(decoding: try HubJSON.encode(saved), as: UTF8.self).contains("5555"))
        let puts = await mock.recordedRequests().filter { $0.path == "/payments/card" && $0.method == "PUT" }
        #expect(puts.count == 3 && puts.allSatisfy { $0.body == nil && $0.headers["Idempotency-Key"] == nil })
    }

    @Test("A purchase is approved alone, with the user's code and the security code, once; neither is recorded")
    func purchase() async throws {
        let mock = payingMock()
        let item = try await waiting(mock)
        #expect(item.proof?.kind == .payment && item.proof?.payment?.card.hasSuffix("4242") == true)

        #expect(await code(of: mock, Routes.Chat.approve(ChatProposalSelection(cardItems: [item]))) == "proof_required")
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .code(MockServer.proofCode))) == "invalid")
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .signature("AAAA"))) == "invalid")
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "12", code: MockServer.proofCode))) == "invalid")
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: "000000"))) == "proof_refused")

        let outcome = try await mock.send(Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: MockServer.proofCode))).outcome
        #expect(outcome.done.map(\.number) == [item.number] && outcome.done.first?.note?.isEmpty == false)
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: MockServer.proofCode))) == "proposal_changed")
        let approvals = await mock.recordedRequests().filter { $0.path == "/chat/proposals/approve" }
        #expect(approvals.filter { $0.body == nil }.count >= 6)
        #expect(approvals.allSatisfy { request in
            request.body.map { body in ["8317", MockServer.proofCode].allSatisfy { !String(decoding: body, as: UTF8.self).contains($0) } } ?? true
        })
    }

    @Test("The card asks for a code until this device has a key")
    func question() async throws {
        let mock = payingMock()
        let item = try await waiting(mock)
        let asked = try await mock.send(Routes.Chat.proof(ProofRequest(number: item.number, rev: item.rev, way: .code)))
        #expect(asked.question != nil && asked.device == nil)
        #expect(await code(of: mock, Routes.Chat.proof(ProofRequest(number: item.number, rev: item.rev, way: .device))) == "no_proof_key")
    }

    @Test("A signature takes the security code too, and neither is ever printed")
    func signedPurchase() throws {
        #expect(ChatProofAnswer.signature("AAAA").withSecurityCode("12") == nil)
        let answer = try #require(ChatProofAnswer.signature("AAAA").withSecurityCode(" 8317 "))
        #expect(answer == .signedPurchase(cvc: "8317", signature: "AAAA") && answer.withSecurityCode("8317") == nil)
        let encoded = try HubJSON.encode(answer)
        #expect(bodyObject(encoded) as? [String: String] == ["cvc": "8317", "signature": "AAAA"])
        #expect(try HubJSON.decode(ChatProofAnswer.self, from: encoded) == answer)
        var dumped = ""
        dump(answer, to: &dumped)
        for printed in ["\(answer)", String(reflecting: answer), dumped] { #expect(!printed.contains("8317") && !printed.contains("AAAA")) }
    }

    @Test("A device paired from a browser never sets the first code")
    func untrustedSetup() async throws {
        let mock = MockHubClient(options: MockOptions(clock: .fixed(Fixtures.now)))
        await mock.server.distrust()
        #expect(await code(of: mock, Routes.Payments.startCode()) == "untrusted_pairing")
        #expect(await code(of: mock, Routes.Payments.confirmCode(MockServer.proofCode)) == "untrusted_pairing")
        #expect(try await mock.send(Routes.Payments.makeKey()).setup.keySet)
    }

    @Test("Wrong codes in a row block every purchase for a while, the right code included")
    func blocked() async throws {
        let mock = payingMock()
        let item = try await waiting(mock)
        for _ in 1..<MockProof.maxWrong {
            #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: "000000"))) == "proof_refused")
        }
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: "000000"))) == "proof_blocked")
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: MockServer.proofCode))) == "proof_blocked")
        #expect(try await mock.send(Routes.Chat.messages()).messages.flatMap(\.items).contains { $0.number == item.number })
    }

    @Test("A purchase whose card was deleted is refused: nothing is paid")
    func cardGone() async throws {
        let mock = payingMock()
        let item = try await waiting(mock)
        _ = try await mock.send(Routes.Payments.deleteCard())
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: MockServer.proofCode))) == "proposal_changed")
    }

    @Test("The setup: a key, a first code that is right, then payments run once on and restarted")
    func setup() async throws {
        let mock = MockHubClient(options: MockOptions(clock: .fixed(Fixtures.now)))
        let first = try await mock.send(Routes.Payments.setup()).setup
        #expect(first.available && first.browserSet && !first.keySet && !first.codeSet && !first.running)
        #expect(try await mock.send(Routes.Payments.makeKey()).setup.keySet)
        #expect(await code(of: mock, Routes.Payments.confirmCode(MockServer.proofCode)) == "expired")

        let shown = try await mock.send(Routes.Payments.startCode()).enrollment
        #expect(shown.url?.scheme == "otpauth" && !"\(shown)".contains(shown.secret))
        #expect(await code(of: mock, Routes.Payments.confirmCode("000000")) == "proof_refused")
        #expect(try await mock.send(Routes.Payments.confirmCode(MockServer.proofCode)).setup.isComplete)
        #expect(await code(of: mock, Routes.Payments.startCode()) == "already_set")

        #expect(try await mock.send(Routes.Features.turn("payments", on: true)).feature.restartNeeded)
        _ = try await mock.send(Routes.Features.restart())
        #expect(try await mock.send(Routes.Payments.setup()).setup.running)
    }

    @Test("No request of the setup is replayed, and an address that is not an authenticator's never opens")
    func setupRequests() throws {
        #expect(Routes.Payments.startCode().routeDescription == "POST /features/payments/setup/code")
        #expect(Routes.Payments.confirmCode("1").routeDescription == "PUT /features/payments/setup/code")
        #expect(CodeEnrollment(uri: "https://evil.example/totp", secret: "A").url == nil)
        let bare = try JSONDecoder().decode(PaymentsSetupAnswer.self, from: Data(#"{"setup": {"later": 1}}"#.utf8)).setup
        #expect(bare == PaymentsSetup())
    }

    @Test("The security code on a card that is not a purchase is refused")
    func notAPurchase() async throws {
        let mock = MockHubClient(options: MockOptions(clock: .fixed(Fixtures.now), proof: .door))
        let item = try await waiting(mock)
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .purchase(cvc: "8317", code: MockServer.proofCode))) == "invalid")
    }
}
