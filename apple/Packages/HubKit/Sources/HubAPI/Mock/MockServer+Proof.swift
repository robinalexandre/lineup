import CryptoKit
import Foundation
import HubCore

// The user's proof (docs/hub-api.md §2.12, §20.5) as the mock hub checks it: the same questions,
// challenges, refusals and lockout, with one known code. Only with `MockOptions.proof`: the demo
// shows none of it.

struct MockProof: Sendable {
    static let letters = [2, 5, 11]
    static let lockout: Duration = .seconds(15 * 60)
    static let maxWrong = 5

    /// The device's key, an uncompressed P-256 point.
    var publicKey: Data?
    var enrolledAt: Date?
    var usedAt: Date?
    /// The challenge waiting per purpose: a card's rev, or `enroll`.
    var challenges: [String: String] = [:]
    var wrong = 0
    var isBlocked = false
}

extension MockServer {
    /// The authenticator's digits, and the letters asked, that the mock takes for right.
    public static let proofCode = "123456"
    public static let proofLetters = "abc"

    /// A body that holds a code or a signature: never kept in `recorded`.
    static func holdsProof(_ request: MockRequest) -> Bool {
        if request.path == "/proof/device" || request.path == "/payments/card" || request.path == "/features/payments/setup/code" {
            return true
        }
        guard request.path == "/chat/proposals/approve", let body = request.body else { return false }
        return body.range(of: Data(#""proof""#.utf8)) != nil
    }

    func proofRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        guard options.proof != nil else { throw .notFound }
        switch (request.method, parts.joined(separator: "/")) {
        case ("GET", "proof"):
            return .json(proofStatus)

        case ("POST", "proof/device/options"):
            return .json(ProofOptions(question: try proofQuestion(), device: proofChallenge("enroll")))

        case ("PUT", "proof/device"):
            let body = try request.decode(ProofEnrollment.self)
            guard let key = Data(base64URL: body.publicKey), key.count == 65 else {
                throw .invalid(field: "public_key", detail: "public_key is an uncompressed P-256 point.")
            }
            guard let challenge = db.proof.challenges.removeValue(forKey: "enroll"),
                Self.verify(body.signature, over: ProofMessage.enroll(challenge: challenge, device: try me().id), by: key)
            else { throw Self.proofRefused }
            try checkProofCode(body.code)
            db.proof.publicKey = key
            db.proof.enrolledAt = db.clock.now
            db.proof.usedAt = nil
            return .json(proofStatus)

        case ("DELETE", "proof/device"):
            db.proof.publicKey = nil
            db.proof.enrolledAt = nil
            return .noContent

        default:
            throw .notFound
        }
    }

    func proofOptions(_ request: MockRequest) throws(APIError) -> MockResponse {
        let body = try request.decode(ProofRequest.self)
        guard db.chat.proposals.contains(where: { $0.thread == body.thread && $0.number == body.number && $0.rev == body.rev })
        else { throw .server(status: 409, code: "proposal_changed", detail: "These actions changed: choose again.") }
        if body.way != .code, db.chat.proposals.contains(where: { $0.number == body.number && $0.proof?.kind == .payment }) {
            throw .invalid(field: "way", detail: "A purchase is approved with a code, never with Face ID or Touch ID.")
        }
        if body.way == .code { return .json(ProofOptions(question: try proofQuestion())) }
        guard db.proof.publicKey != nil else {
            throw .server(status: 409, code: "no_proof_key", detail: "Face ID or Touch ID is not turned on for this device.")
        }
        return .json(ProofOptions(device: proofChallenge(body.rev)))
    }

    /// Returns when the proof was given for this very card.
    func checkProof(_ item: ChatProposalSelection.Item, for proposal: ChatProposal, thread: String) throws(APIError) {
        guard let proof = item.proof else {
            throw .server(status: 409, code: "proof_required", detail: "This action needs your proof, on its own card.")
        }
        if proposal.proof?.kind == .payment {
            try checkPurchase(proof)
            return
        }
        switch proof {
        case .purchase:
            throw .invalid(field: "proof", detail: "This action is not a purchase.")
        case .code(let code):
            try checkProofCode(code)
        case .signature(let signature):
            guard let key = db.proof.publicKey, let challenge = db.proof.challenges.removeValue(forKey: item.rev),
                Self.verify(
                    signature,
                    over: ProofMessage.card(
                        challenge: challenge, device: try me().id, thread: thread, number: item.number, rev: item.rev), by: key)
            else { throw Self.proofRefused }
            db.proof.usedAt = db.clock.now
        }
    }

    /// Tests only: what another device's newer card, or the clock, does to the one waiting.
    public func endProofCard(as status: ChatItemStatus) {
        db.chat.proposals.removeAll(where: \.needsProof)
        for message in db.chat.messages.indices {
            for item in db.chat.messages[message].items.indices
            where db.chat.messages[message].items[item].needsProof && db.chat.messages[message].items[item].status == .pending {
                db.chat.messages[message].items[item].status = status
                db.chat.messages[message].mark = .done
            }
        }
    }

    /// Tests only: the key is gone from the server, as after a restore.
    public func dropProofKey() { db.proof.publicKey = nil }

    private var proofStatus: ProofStatusResponse {
        ProofStatusResponse(
            device: ProofDeviceStatus(
                available: true, enrolled: db.proof.publicKey != nil, createdAt: db.proof.enrolledAt, lastUsedAt: db.proof.usedAt))
    }

    private static let proofRefused = APIError.server(
        status: 403, code: "proof_refused", detail: "This proof is wrong, expired or already used.")

    private func proofQuestion() throws(APIError) -> ProofQuestion {
        if db.proof.isBlocked { throw .proofBlocked(retryAfter: MockProof.lockout) }
        return ProofQuestion(
            authenticator: true, letters: MockProof.letters, expiresAt: db.clock.now.addingTimeInterval(5 * 60))
    }

    private func proofChallenge(_ purpose: String) -> ProofChallenge {
        let challenge = Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64URL
        db.proof.challenges[purpose] = challenge
        return ProofChallenge(challenge: challenge, expiresAt: db.clock.now.addingTimeInterval(2 * 60))
    }

    func checkProofCode(_ code: String) throws(APIError) {
        if db.proof.isBlocked { throw .proofBlocked(retryAfter: MockProof.lockout) }
        let typed = code.lowercased().filter { !$0.isWhitespace }
        if typed == Self.proofCode || typed == Self.proofLetters {
            db.proof.wrong = 0
            return
        }
        db.proof.wrong += 1
        guard db.proof.wrong >= MockProof.maxWrong else { throw Self.proofRefused }
        db.proof.isBlocked = true
        throw .proofBlocked(retryAfter: MockProof.lockout)
    }

    private static func verify(_ signature: String, over message: Data, by key: Data) -> Bool {
        guard let der = Data(base64URL: signature), let parsed = try? P256.Signing.ECDSASignature(derRepresentation: der),
            let publicKey = try? P256.Signing.PublicKey(x963Representation: key)
        else { return false }
        return publicKey.isValidSignature(parsed, for: message)
    }
}

extension MockDatabase {
    /// A card that needs the user's proof, at the end of the thread. French as the fixtures, or
    /// English for the demo in any other language.
    private static func proofTool(_ card: MockOptions.ProofCard) -> String {
        switch card {
        case .transfer: "bank_request_transfer"
        case .door: "unlock_door"
        case .payment: "browser_pay"
        }
    }

    mutating func seedProofCard(_ card: MockOptions.ProofCard) {
        let french = words.isAsWritten
        let asked = clock.now.addingTimeInterval(-60)
        let expires = asked.addingTimeInterval(card == .transfer ? 15 * 60 : 5 * 60)
        let proof: ChatProof
        let summary: String
        let request: String
        switch card {
        case .transfer:
            summary = french ? "Demander un virement de 120,50 EUR à Example Hosting" : "Request a transfer of 120.50 EUR to Example Hosting"
            request = french ? "Paie la facture INV-42 d’Example Hosting" : "Pay Example Hosting’s invoice INV-42"
            proof = ChatProof(
                kind: .transfer, action: french ? "Demander ce virement" : "Request this transfer",
                text: french
                    ? """
                    Demander un virement de 120,50 EUR à Example Hosting
                    IBAN : FR76 3000 6000 0112 3456 7890 189
                    Depuis : Compte principal
                    Motif : INV-42
                    ⚠️ Premier virement vers cet IBAN : vérifie-le sur la facture.
                    """
                    : """
                    Request a transfer of 120.50 EUR to Example Hosting
                    IBAN: FR76 3000 6000 0112 3456 7890 189
                    From: Main account
                    Reference: INV-42
                    ⚠️ First transfer to this IBAN: check it on the invoice.
                    """,
                expiresAt: expires)
        case .payment:
            (summary, request, proof) = purchase(french: french, expires: expires)
            seedPaymentsSetup(french: french)
        case .door:
            summary = french ? "Déverrouiller la porte d’entrée" : "Unlock the front door"
            request = french ? "Ouvre la porte d’entrée" : "Unlock the front door"
            proof = ChatProof(kind: .door, action: french ? "Déverrouiller" : "Unlock", text: summary, expiresAt: expires)
        }
        let turn = "t_2b7d9e4c1f60"
        chat.messages.append(
            ChatMessage(
                id: "m_1f8c3a5e7b90", seq: chat.nextSeq, role: .user, text: request, createdAt: asked, turn: turn,
                device: "d_3f2a9c81", read: .none))
        let item = ChatItem(number: 9, rev: "7d3e9a1c5b20", summary: summary, read: .none, status: .pending, proof: proof)
        let message = ChatMessage(
            id: "m_4c6e8a0b2d13", seq: chat.nextSeq, role: .assistant, kind: .proposals, text: summary, createdAt: asked,
            turn: turn, mark: .waiting, items: [item], read: .none)
        chat.messages.append(message)
        chat.proposals.append(
            ChatProposal(
                number: 9, rev: item.rev, summary: summary, tool: Self.proofTool(card),
                message: message.id, createdAt: asked, expiresAt: expires, proof: proof))
    }
}
