import CoreText
import Foundation
import HubCore

/// The Bank accounts screen (§41) as the mock hub plays it: a few French banks to search, a
/// consent the bank gives by the flow's second read (its page is never opened), a refresh that
/// answers the connection as it is, a disconnect and an alert removed.
extension MockServer {
    func bankingRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        let words: Set<String> = ["banking", "banks", "connections", "flows", "refresh", "alerts", "accounts", "transactions"]
        switch (request.method, Self.shape(parts, words: words)) {
        case ("GET", "banking"):
            return .json(db.banking)

        case ("GET", "banking/accounts/*/transactions"):
            let days = Int(request.value("days") ?? "30") ?? 0
            guard (1...90).contains(days) else { throw .invalid(field: "days", detail: "days is 1 to 90.") }
            guard let connection = db.banking.connections.first(where: { $0.accounts.contains { $0.id == parts[2] } }) else {
                throw .notFound
            }
            guard connection.isAuthorized else {
                throw .server(status: 409, code: "consent_ended", detail: "This bank's consent has ended: renew it.")
            }
            let currency = connection.accounts.first { $0.id == parts[2] }?.currency ?? "EUR"
            let transactions = db.bankTransactions.map { transaction in
                var copy = transaction
                copy.currency = currency
                return copy
            }
            return .json(BankTransactionsPage(accountID: parts[2], transactions: transactions, readAt: db.clock.now))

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
            db.bankFlows[id] = (flow, start.renews, 0, start.psuType)
            return .json(BankFlowResponse(flow: flow), status: 201)

        case ("GET", "banking/flows/*"):
            guard var entry = db.bankFlows[parts[2]] else { throw .notFound }
            entry.reads += 1
            if entry.flow.status == .waiting, entry.reads >= 2 {
                let connection = demoConnection(bank: entry.flow.bank, country: entry.flow.country, renews: entry.renews, psuType: entry.psuType)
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
            let now = db.clock.now
            for account in db.banking.connections[index].accounts.indices {
                db.banking.connections[index].accounts[account].balance?.at = now
            }
            db.banking.lastSync = now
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

    /// `GET /qonto`: the demo's organisations as the fixture has them; an account opens the
    /// demo's movements, an invoice one line of its amount, a finalized one its PDF.
    func qontoRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        guard request.method == "GET" else { throw .notFound }
        if parts == ["qonto"] { return .json(db.qonto) }
        guard parts.count >= 4, let organisation = db.qonto.organisations.first(where: { $0.name == parts[1] }) else { throw .notFound }
        if parts.count == 5, parts[2] == "accounts", parts[4] == "transactions", organisation.accounts.contains(where: { $0.id == parts[3] }) {
            return .json(BankTransactionsPage(accountID: parts[3], transactions: db.bankTransactions, readAt: db.clock.now))
        }
        if parts.count == 5, parts[2] == "invoices", parts[4] == "pdf",
            let invoice = organisation.unpaidInvoices.first(where: { $0.id == parts[3] })
        {
            return MockResponse(status: 200, body: Self.demoPDF(of: invoice, from: organisation), contentType: "application/pdf")
        }
        if parts.count == 4, parts[2] == "invoices",
            let invoice = (organisation.unpaidInvoices + organisation.draftInvoices).first(where: { $0.id == parts[3] })
        {
            let net = invoice.amount.map { $0 / 1.2 }
            let vat = invoice.amount.flatMap { amount in net.map { amount - $0 } }
            let item = QontoInvoiceItem(title: "Prestation", quantity: 1, unitPrice: net, vatRate: 0.2, subtotal: net)
            return .json(QontoInvoiceResponse(invoice: QontoInvoiceDetail(invoice: invoice, hasPDF: invoice.status != "draft", vatAmount: vat, items: [item])))
        }
        throw .notFound
    }

    /// A one-page invoice: who, for whom, its number and its amount.
    private static func demoPDF(of invoice: QontoInvoice, from organisation: QontoOrganisation) -> Data {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return Data() }
        context.beginPDFPage(nil)
        let lines = [organisation.title, invoice.number ?? "", invoice.client ?? "", "\(invoice.amount ?? 0) \(invoice.currency)"]
        for (index, line) in lines.enumerated() {
            let font = CTFontCreateWithName("Helvetica" as CFString, index == 0 ? 28 : 18, nil)
            let words = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: 60, y: 740 - CGFloat(index) * 48)
            CTLineDraw(CTLineCreateWithAttributedString(words), context)
        }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// The step-by-step setup (§41.1): keys made once, an application ID checked. The demo's
    /// aggregator refuses `00000000-0000-0000-0000-000000000000`, and an ID starting with
    /// `11111111` names a production application not activated yet.
    func bankingSetupRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, parts.count) {
        case ("GET", 3):
            return .json(BankingSetupAnswer(setup: db.bankingSetup))

        case ("POST", 4) where parts[3] == "keys":
            try bankingSetupAvailable()
            db.bankingSetup.keySet = true
            db.bankingSetup.storeKeySet = true
            db.bankingSetup.certificate = db.bankingSetup.certificate ?? Self.demoCertificate
            return .json(BankingSetupAnswer(setup: db.bankingSetup))

        case ("PUT", 3):
            try bankingSetupAvailable()
            let appID = try request.decode(BankingAppID.self).appID.trimmingCharacters(in: .whitespaces).lowercased()
            guard appID.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/) != nil else {
                throw .invalid(field: "app_id", detail: Self.setupWords("uuid"))
            }
            guard db.bankingSetup.keySet else {
                throw .server(status: 409, code: "no_key", detail: "Make this server's keys first (POST /features/banking/setup/keys).")
            }
            if appID == "00000000-0000-0000-0000-000000000000" {
                throw .server(status: 422, code: "app_rejected", detail: Self.setupWords("rejected"))
            }
            db.bankingSetup.appID = appID
            if db.featureStates["banking"] == nil {
                db.featureStates["banking"] = FeatureState(
                    name: "banking", label: "Bank accounts", setting: "FEATURE_BANKING", on: false, isDefaultOn: false, served: false,
                    switchable: true, restartNeeded: true, group: "money")
            }
            let application = BankingApplication(
                name: "Lineup", environment: "production", active: !appID.hasPrefix("11111111"),
                redirectOK: db.bankingSetup.redirectURL != nil)
            return .json(BankingSetupChecked(setup: db.bankingSetup, application: application))

        default:
            throw .notFound
        }
    }

    /// `POST /restart`: the connector runs once its application is kept and the feature is on.
    func restartBanking() {
        guard var feature = db.featureStates["banking"], feature.on, db.bankingSetup.appID != nil else { return }
        feature.restartNeeded = false
        feature.served = true
        db.featureStates["banking"] = feature
        db.bankingSetup.running = true
    }

    private func bankingSetupAvailable() throws(APIError) {
        guard db.bankingSetup.available else {
            throw .server(status: 409, code: "not_available", detail: Self.setupWords("not_available"))
        }
    }

    /// The hub's sentences for the setup, in its four languages (hub_banking.py).
    static func setupWords(_ key: String) -> String {
        let words: [String: [String: String]] = [
            "uuid": [
                "en": "An application ID is a UUID, as Enable Banking shows it.",
                "fr": "Un identifiant d'application est un UUID, tel qu'Enable Banking l'affiche.",
                "es": "Un ID de aplicación es un UUID, tal como lo muestra Enable Banking.",
                "zh": "应用 ID 是一个 UUID，与 Enable Banking 显示的一致。",
            ],
            "rejected": [
                "en": "Enable Banking does not know this application with this server's certificate: "
                    + "check the ID, and that the certificate uploaded is the one shown here.",
                "fr": "Enable Banking ne connaît pas cette application avec le certificat de ce serveur : "
                    + "vérifie l'identifiant, et que le certificat envoyé est bien celui affiché ici.",
                "es": "Enable Banking no conoce esta aplicación con el certificado de este servidor: "
                    + "revisa el ID y que el certificado subido sea el que se muestra aquí.",
                "zh": "Enable Banking 不认识使用此服务器证书的该应用：请检查 ID，并确认上传的证书就是这里显示的证书。",
            ],
            "not_available": [
                "en": "This server's image lacks the banking part.",
                "fr": "L'image de ce serveur n'a pas la partie bancaire.",
                "es": "La imagen de este servidor no tiene la parte bancaria.",
                "zh": "此服务器镜像缺少银行组件。",
            ],
        ]
        return words[key]?[HubLanguage.code] ?? words[key]?["en"] ?? key
    }

    /// A self-signed certificate's shape; the demo never signs anything with it.
    static let demoCertificate = """
        -----BEGIN CERTIFICATE-----
        MIIBszCCAVmgAwIBAgIUDemoLineupBankingCertificate0wCgYIKoZIzj0EAwIw
        GjEYMBYGA1UEAwwPTGluZXVwIGJhbmtpbmcwHhcNMjYxMjIxMDAwMDAwWhcNMzYx
        MjE4MDAwMDAwWjAaMRgwFgYDVQQDDA9MaW5ldXAgYmFua2luZzBZMBMGByqGSM49
        AgEGCCqGSM49AwEHA0IABGRlbW8gb25seSwgbmV2ZXIgdXNlZCB0byBzaWduIGFu
        eXRoaW5nLCBqdXN0IHRoZSBzaGFwZSBvZiBhIGNlcnRpZmljYXRlLqNTMFEwHQYD
        -----END CERTIFICATE-----

        """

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
    private func demoConnection(bank: String, country: String, renews: String?, psuType: String?) -> BankConnection {
        let validUntil = db.clock.now.addingTimeInterval(TimeInterval(db.banking.consentDays) * 86_400)
        if let renews, var connection = db.banking.connections.first(where: { $0.id == renews }) {
            connection.status = .authorized
            connection.validUntil = validUntil
            connection.daysLeft = db.banking.consentDays
            connection.expiringSoon = false
            return connection
        }
        return BankConnection(
            id: "bank_\(db.nextHex(8))", provider: db.banking.provider, bank: bank, country: country, psuType: psuType ?? "personal",
            status: .authorized, validUntil: validUntil, daysLeft: db.banking.consentDays, expiringSoon: false, createdAt: db.clock.now,
            accounts: [
                BankAccount(
                    id: "acct_\(db.nextHex(8))", name: "Compte courant", ibanTail: "4567", currency: "EUR", product: "Compte courant", kind: "CACC",
                    balance: BankBalance(amount: 1_240.5, currency: "EUR", kind: "booked", at: db.clock.now))
            ])
    }
}
