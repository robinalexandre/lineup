import Foundation
import HubCore

/// The Bank accounts screen (§41) as the mock hub plays it: a few French banks to search, a
/// consent the bank gives by the flow's second read (its page is never opened), a refresh that
/// answers the connection as it is, a disconnect and an alert removed.
extension MockServer {
    func bankingRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        let words: Set<String> = ["banking", "banks", "connections", "flows", "refresh", "alerts"]
        switch (request.method, Self.shape(parts, words: words)) {
        case ("GET", "banking"):
            return .json(db.banking)

        case ("GET", "banking/banks"):
            let country = (request.value("country") ?? "").uppercased()
            guard country.wholeMatch(of: /[A-Z]{2}/) != nil else {
                throw .invalid(field: "country", detail: "country must be a two-letter code.")
            }
            let needles = Self.fold(request.value("q") ?? "").split(separator: " ").map(String.init)
            let banks = Self.demoBanks
                .filter { $0.country == country }
                .filter { bank in needles.allSatisfy { Self.fold(bank.name).contains($0) } }
                .sorted { Self.fold($0.name) < Self.fold($1.name) }
            return .json(BankList(banks: banks))

        case ("POST", "banking/connections"):
            let start = try request.decode(BankConnectStart.self)
            let country = start.country.trimmingCharacters(in: .whitespaces).uppercased()
            guard country.wholeMatch(of: /[A-Z]{2}/) != nil else {
                throw .invalid(field: "country", detail: "country must be a two-letter code.")
            }
            let bank = start.bank.trimmingCharacters(in: .whitespaces)
            guard !bank.isEmpty else { throw .invalid(field: "bank", detail: "bank is required.") }
            if let psu = start.psuType, psu != "personal", psu != "business" {
                throw .invalid(field: "psu_type", detail: "psu_type is personal or business.")
            }
            if let renews = start.renews, !db.banking.connections.contains(where: { $0.id == renews }) { throw .notFound }
            let id = "bf_\(db.nextHex(12))"
            let flow = BankFlow(
                id: id, bank: bank, country: country, status: .waiting, expiresAt: db.clock.now.addingTimeInterval(10 * 60),
                authorizeURL: URL(string: "https://consent.example.com/authorize?state=\(id)"))
            db.bankFlows[id] = (flow, start.renews, 0)
            return .json(BankFlowResponse(flow: flow), status: 201)

        case ("GET", "banking/flows/*"):
            guard var entry = db.bankFlows[parts[2]] else { throw .notFound }
            entry.reads += 1
            if entry.flow.status == .waiting, entry.reads >= 2 {
                let connection = demoConnection(bank: entry.flow.bank, country: entry.flow.country, renews: entry.renews)
                if let index = db.banking.connections.firstIndex(where: { $0.id == connection.id }) {
                    db.banking.connections[index] = connection
                } else {
                    db.banking.connections.append(connection)
                }
                db.banking.lastSync = db.clock.now
                entry.flow.status = .done
                entry.flow.authorizeURL = nil
                entry.flow.connection = connection
            }
            db.bankFlows[parts[2]] = entry
            return .json(BankFlowResponse(flow: entry.flow))

        case ("DELETE", "banking/flows/*"):
            db.bankFlows[parts[2]] = nil
            return .noContent

        case ("POST", "banking/connections/*/refresh"):
            guard let index = db.banking.connections.firstIndex(where: { $0.id == parts[2] }) else { throw .notFound }
            for account in db.banking.connections[index].accounts.indices {
                db.banking.connections[index].accounts[account].balance?.at = db.clock.now
            }
            db.banking.lastSync = db.clock.now
            return .json(BankConnectionResponse(connection: db.banking.connections[index]))

        case ("DELETE", "banking/connections/*"):
            db.banking.connections.removeAll { $0.id == parts[2] }
            return .noContent

        case ("DELETE", "banking/alerts/*"):
            db.banking.alerts.removeAll { $0.id == parts[2] }
            return .noContent

        default:
            throw .notFound
        }
    }

    /// The banks the demo's aggregator reaches, all fictional names of real-sounding banks.
    static let demoBanks: [Bank] = [
        Bank(name: "Crédit Agricole Normandie", country: "FR", psuTypes: ["personal", "business"], maxConsentDays: 180),
        Bank(name: "Banque Populaire Grand Ouest", country: "FR", psuTypes: ["personal", "business"], maxConsentDays: 180),
        Bank(name: "Boursorama", country: "FR", psuTypes: ["personal"], maxConsentDays: 180),
        Bank(name: "La Banque Postale", country: "FR", psuTypes: ["personal", "business"], maxConsentDays: 90),
        Bank(name: "Qonto", country: "FR", psuTypes: ["business"], maxConsentDays: 180, beta: true),
        Bank(name: "Société Générale", country: "FR", psuTypes: ["personal", "business"], maxConsentDays: 180),
        Bank(name: "N26", country: "DE", psuTypes: ["personal"], maxConsentDays: 180),
        Bank(name: "Deutsche Bank", country: "DE", psuTypes: ["personal", "business"], maxConsentDays: 90),
        Bank(name: "CaixaBank", country: "ES", psuTypes: ["personal", "business"], maxConsentDays: 90),
    ]

    /// The connection a consent gives: a renewal keeps the connection's id and accounts, with a
    /// new consent; a new bank gets one current account.
    private func demoConnection(bank: String, country: String, renews: String?) -> BankConnection {
        let validUntil = db.clock.now.addingTimeInterval(TimeInterval(db.banking.consentDays) * 86_400)
        if let renews, var connection = db.banking.connections.first(where: { $0.id == renews }) {
            connection.status = .authorized
            connection.validUntil = validUntil
            connection.daysLeft = db.banking.consentDays
            connection.expiringSoon = false
            return connection
        }
        return BankConnection(
            id: "bank_\(db.nextHex(8))", provider: db.banking.provider.nonEmpty ?? "enable_banking", bank: bank, country: country,
            status: .authorized, validUntil: validUntil, daysLeft: db.banking.consentDays, expiringSoon: false, createdAt: db.clock.now,
            accounts: [
                BankAccount(
                    id: "acct_\(db.nextHex(8))", name: "Compte courant", ibanTail: "4567", currency: "EUR", product: "Compte courant", kind: "CACC",
                    balance: BankBalance(amount: 1_240.5, currency: "EUR", kind: "booked", at: db.clock.now))
            ])
    }

    /// Lower case without accents, as the hub folds a bank's name to search it.
    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }
}
