import Foundation

// The Bank accounts screen (docs/hub-api.md §41): the banks connected with the user's consent,
// read-only, each account's last balance, and the standing alerts the assistant set. No answer
// carries the aggregator's session or a full IBAN: nothing here decodes one.

/// A connection's consent: live, run out, or taken back at the bank.
public enum BankConsentStatus: String, LenientEnum, CaseIterable {
    case authorized, expired, revoked, unknown

    public static let unknownValue = BankConsentStatus.unknown
}

/// Where a consent started from the app stands.
public enum BankFlowStatus: String, LenientEnum, CaseIterable {
    case waiting, done, declined, failed, expired, unknown

    public static let unknownValue = BankFlowStatus.unknown

    /// Nothing more will come of it: stop reading it.
    public var isOver: Bool { self != .waiting }
}

/// What a standing alert watches. A kind added later reads as `unknown`, shown by its words.
public enum BankAlertKind: String, LenientEnum, CaseIterable {
    case unknown
    case balanceBelow = "balance_below"
    case balanceAbove = "balance_above"
    case incomingTransfer = "incoming_transfer"
    case expenseAbove = "expense_above"

    public static let unknownValue = BankAlertKind.unknown
}

/// The last balance a sync or a refresh read.
public struct BankBalance: Codable, Hashable, Sendable {
    public var amount: Double
    public var currency: String
    /// `booked`, `available`, or the bank's own code.
    public var kind: String
    public var at: Date?
    /// When the hub read it; `nil` from an older hub.
    public var readAt: Date?

    public init(amount: Double, currency: String, kind: String = "booked", at: Date? = nil, readAt: Date? = nil) {
        self.amount = amount
        self.currency = currency
        self.kind = kind
        self.at = at
        self.readAt = readAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        amount = try c.decode(Double.self, forKey: .amount)
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "booked"
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
        readAt = try? c.decodeIfPresent(Date.self, forKey: .readAt)
    }

    enum CodingKeys: String, CodingKey {
        case amount, currency, kind, at
        case readAt = "read_at"
    }
}

/// One account of a connected bank; `ibanTail` is the last four digits, never more.
public struct BankAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var ibanTail: String?
    public var currency: String?
    public var product: String?
    /// The bank's account type code (`CACC` for a current account).
    public var kind: String?
    /// `nil` before the first sync.
    public var balance: BankBalance?

    public init(
        id: String, name: String, ibanTail: String? = nil, currency: String? = nil, product: String? = nil, kind: String? = nil,
        balance: BankBalance? = nil
    ) {
        self.id = id
        self.name = name
        self.ibanTail = ibanTail
        self.currency = currency
        self.product = product
        self.kind = kind
        self.balance = balance
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        ibanTail = try? c.decodeIfPresent(String.self, forKey: .ibanTail)
        currency = try? c.decodeIfPresent(String.self, forKey: .currency)
        product = try? c.decodeIfPresent(String.self, forKey: .product)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        balance = try? c.decodeIfPresent(BankBalance.self, forKey: .balance)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, currency, product, kind, balance
        case ibanTail = "iban_tail"
    }
}

/// A bank connected with the user's consent, its accounts and when the consent ends.
public struct BankConnection: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var provider: String?
    public var bank: String
    public var country: String
    /// `personal`, `business`, or `nil` for a connection made before the hub kept it.
    public var psuType: String?
    public var status: BankConsentStatus
    public var validUntil: Date?
    /// Days before the consent ends; `0` once it is not authorized any more.
    public var daysLeft: Int
    public var expiringSoon: Bool
    public var createdAt: Date?
    public var accounts: [BankAccount]

    public init(
        id: String, provider: String? = nil, bank: String, country: String, psuType: String? = nil, status: BankConsentStatus = .authorized,
        validUntil: Date? = nil, daysLeft: Int = 0, expiringSoon: Bool = false, createdAt: Date? = nil, accounts: [BankAccount] = []
    ) {
        self.id = id
        self.provider = provider
        self.bank = bank
        self.country = country
        self.psuType = psuType
        self.status = status
        self.validUntil = validUntil
        self.daysLeft = daysLeft
        self.expiringSoon = expiringSoon
        self.createdAt = createdAt
        self.accounts = accounts
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        bank = (try? c.decodeIfPresent(String.self, forKey: .bank)) ?? ""
        country = (try? c.decodeIfPresent(String.self, forKey: .country)) ?? ""
        psuType = try? c.decodeIfPresent(String.self, forKey: .psuType)
        status = (try? c.decodeIfPresent(BankConsentStatus.self, forKey: .status)) ?? .unknown
        validUntil = try? c.decodeIfPresent(Date.self, forKey: .validUntil)
        daysLeft = (try? c.decodeIfPresent(Int.self, forKey: .daysLeft)) ?? 0
        expiringSoon = (try? c.decodeIfPresent(Bool.self, forKey: .expiringSoon)) ?? false
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        accounts = (try? c.decodeIfPresent([Lenient<BankAccount>].self, forKey: .accounts))?.compactMap(\.value) ?? []
    }

    /// The consent still lets the hub read.
    public var isAuthorized: Bool { status == .authorized }

    /// The hub that lists it: Pro for a business consent, Perso for the rest.
    public var space: Space { psuType == "business" ? .pro : .perso }

    enum CodingKeys: String, CodingKey {
        case id, provider, bank, country, status, accounts
        case psuType = "psu_type"
        case validUntil = "valid_until"
        case daysLeft = "days_left"
        case expiringSoon = "expiring_soon"
        case createdAt = "created_at"
    }
}

/// A standing alert the assistant set, checked at each sync.
public struct BankAlert: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: BankAlertKind
    public var amount: Double?
    /// The one the accounts it watches share, when they do.
    public var currency: String?
    public var accountID: String?
    /// The account's name, when the alert watches one.
    public var account: String?
    /// Words a transfer's label or counterparty must hold.
    public var match: String?
    public var createdAt: Date?
    public var muted: Bool
    public var fired: Int
    public var lastFired: Date?

    public init(
        id: String, kind: BankAlertKind, amount: Double? = nil, currency: String? = nil, accountID: String? = nil, account: String? = nil,
        match: String? = nil, createdAt: Date? = nil, muted: Bool = false, fired: Int = 0, lastFired: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.amount = amount
        self.currency = currency
        self.accountID = accountID
        self.account = account
        self.match = match
        self.createdAt = createdAt
        self.muted = muted
        self.fired = fired
        self.lastFired = lastFired
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(BankAlertKind.self, forKey: .kind)) ?? .unknown
        amount = try? c.decodeIfPresent(Double.self, forKey: .amount)
        currency = try? c.decodeIfPresent(String.self, forKey: .currency)
        accountID = try? c.decodeIfPresent(String.self, forKey: .accountID)
        account = try? c.decodeIfPresent(String.self, forKey: .account)
        match = try? c.decodeIfPresent(String.self, forKey: .match)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        muted = (try? c.decodeIfPresent(Bool.self, forKey: .muted)) ?? false
        fired = (try? c.decodeIfPresent(Int.self, forKey: .fired)) ?? 0
        lastFired = try? c.decodeIfPresent(Date.self, forKey: .lastFired)
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, amount, currency, account, match, muted, fired
        case accountID = "account_id"
        case createdAt = "created_at"
        case lastFired = "last_fired"
    }
}

/// `GET /banking`: the connector, the consent it asks for, the connections and the alerts.
public struct BankingPage: Codable, Hashable, Sendable {
    public var provider: String
    /// How many days a consent lasts on this hub.
    public var consentDays: Int
    public var callbackURL: String?
    public var connections: [BankConnection]
    public var alerts: [BankAlert]
    public var lastSync: Date?

    public init(
        provider: String = "", consentDays: Int = 90, callbackURL: String? = nil, connections: [BankConnection] = [],
        alerts: [BankAlert] = [], lastSync: Date? = nil
    ) {
        self.provider = provider
        self.consentDays = consentDays
        self.callbackURL = callbackURL
        self.connections = connections
        self.alerts = alerts
        self.lastSync = lastSync
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = (try? c.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        consentDays = (try? c.decodeIfPresent(Int.self, forKey: .consentDays)) ?? 90
        callbackURL = try? c.decodeIfPresent(String.self, forKey: .callbackURL)
        connections = (try? c.decodeIfPresent([Lenient<BankConnection>].self, forKey: .connections))?.compactMap(\.value) ?? []
        alerts = (try? c.decodeIfPresent([Lenient<BankAlert>].self, forKey: .alerts))?.compactMap(\.value) ?? []
        lastSync = try? c.decodeIfPresent(Date.self, forKey: .lastSync)
    }

    enum CodingKeys: String, CodingKey {
        case provider, connections, alerts
        case consentDays = "consent_days"
        case callbackURL = "callback_url"
        case lastSync = "last_sync"
    }
}

/// A bank the aggregator reaches in a country.
public struct Bank: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var country: String
    public var logo: String?
    /// `personal`, `business`: the kinds of customer it signs in.
    public var psuTypes: [String]
    public var maxConsentDays: Int?
    public var beta: Bool

    public var id: String { "\(country)/\(name)" }

    /// Both kinds of customer: the user picks one before the consent starts.
    public var asksCustomerKind: Bool { psuTypes.contains("personal") && psuTypes.contains("business") }

    public init(name: String, country: String, logo: String? = nil, psuTypes: [String] = ["personal"], maxConsentDays: Int? = nil, beta: Bool = false) {
        self.name = name
        self.country = country
        self.logo = logo
        self.psuTypes = psuTypes
        self.maxConsentDays = maxConsentDays
        self.beta = beta
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        country = (try? c.decodeIfPresent(String.self, forKey: .country)) ?? ""
        logo = try? c.decodeIfPresent(String.self, forKey: .logo)
        psuTypes = (try? c.decodeIfPresent([String].self, forKey: .psuTypes)) ?? []
        maxConsentDays = try? c.decodeIfPresent(Int.self, forKey: .maxConsentDays)
        beta = (try? c.decodeIfPresent(Bool.self, forKey: .beta)) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case name, country, logo, beta
        case psuTypes = "psu_types"
        case maxConsentDays = "max_consent_days"
    }
}

public struct BankList: Codable, Hashable, Sendable {
    public var banks: [Bank]

    public init(banks: [Bank] = []) {
        self.banks = banks
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        banks = (try? c.decodeIfPresent([Lenient<Bank>].self, forKey: .banks))?.compactMap(\.value) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case banks
    }
}

/// A consent under way: the bank's page to open, then how it ended.
public struct BankFlow: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var bank: String
    public var country: String
    public var status: BankFlowStatus
    public var expiresAt: Date?
    /// The bank's consent page, while the flow waits.
    public var authorizeURL: URL?
    /// The connection, once `done`.
    public var connection: BankConnection?
    public var error: String?

    public init(
        id: String, bank: String, country: String, status: BankFlowStatus = .waiting, expiresAt: Date? = nil, authorizeURL: URL? = nil,
        connection: BankConnection? = nil, error: String? = nil
    ) {
        self.id = id
        self.bank = bank
        self.country = country
        self.status = status
        self.expiresAt = expiresAt
        self.authorizeURL = authorizeURL
        self.connection = connection
        self.error = error
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bank = (try? c.decodeIfPresent(String.self, forKey: .bank)) ?? ""
        country = (try? c.decodeIfPresent(String.self, forKey: .country)) ?? ""
        status = (try? c.decodeIfPresent(BankFlowStatus.self, forKey: .status)) ?? .unknown
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
        authorizeURL = url(try? c.decodeIfPresent(String.self, forKey: .authorizeURL))
        connection = try? c.decodeIfPresent(BankConnection.self, forKey: .connection)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(bank, forKey: .bank)
        try c.encode(country, forKey: .country)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encodeIfPresent(authorizeURL?.absoluteString, forKey: .authorizeURL)
        try c.encodeIfPresent(connection, forKey: .connection)
        try c.encodeIfPresent(error, forKey: .error)
    }

    enum CodingKeys: String, CodingKey {
        case id, bank, country, status, connection, error
        case expiresAt = "expires_at"
        case authorizeURL = "authorize_url"
    }
}

public struct BankFlowResponse: Codable, Hashable, Sendable {
    public var flow: BankFlow

    public init(flow: BankFlow) {
        self.flow = flow
    }
}

public struct BankConnectionResponse: Codable, Hashable, Sendable {
    public var connection: BankConnection

    public init(connection: BankConnection) {
        self.connection = connection
    }
}

// MARK: Requests

/// `POST /banking/connections`: the bank, the kind of customer when it signs in both, and the
/// connection a renewal replaces. `returnTo` `app` has the hub send the browser back to
/// `hub://banking/consent` (an older hub ignores it and sends it to its web path).
public struct BankConnectStart: Codable, Hashable, Identifiable, Sendable {
    public var bank: String
    public var country: String
    public var psuType: String?
    public var renews: String?
    public var returnTo: String?

    public var id: String { renews ?? "\(country)/\(bank)" }

    public init(bank: String, country: String, psuType: String? = nil, renews: String? = nil, returnTo: String? = "app") {
        self.bank = bank
        self.country = country
        self.psuType = psuType
        self.renews = renews
        self.returnTo = returnTo
    }

    enum CodingKeys: String, CodingKey {
        case bank, country, renews
        case psuType = "psu_type"
        case returnTo = "return_to"
    }
}

// MARK: The step-by-step setup (§41.1)

/// Where the bank connector's setup stands on the server: its keys (made there, the private one
/// never served), the certificate to upload at the aggregator, the application kept.
public struct BankingSetup: Codable, Hashable, Sendable {
    public var provider: String
    /// False without the server's `banking` extra: keys and the check answer `409 not_available`.
    public var available: Bool
    /// The aggregator's console, where the account and the application are made.
    public var consoleURL: URL?
    /// What to add to the application's redirect URLs; `nil` without `PUBLIC_URL` on the server.
    public var redirectURL: String?
    public var keySet: Bool
    /// The PEM self-signed certificate of the server's key, `nil` before the keys are made.
    public var certificate: String?
    public var storeKeySet: Bool
    public var appID: String?
    /// The connector runs now.
    public var running: Bool

    public init(
        provider: String = "enable_banking", available: Bool = true, consoleURL: URL? = nil, redirectURL: String? = nil,
        keySet: Bool = false, certificate: String? = nil, storeKeySet: Bool = false, appID: String? = nil, running: Bool = false
    ) {
        self.provider = provider
        self.available = available
        self.consoleURL = consoleURL
        self.redirectURL = redirectURL
        self.keySet = keySet
        self.certificate = certificate
        self.storeKeySet = storeKeySet
        self.appID = appID
        self.running = running
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = (try? c.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        available = (try? c.decodeIfPresent(Bool.self, forKey: .available)) ?? true
        consoleURL = url(try? c.decodeIfPresent(String.self, forKey: .consoleURL))
        redirectURL = (try? c.decodeIfPresent(String.self, forKey: .redirectURL)).flatMap { $0?.isEmpty == false ? $0 : nil }
        keySet = (try? c.decodeIfPresent(Bool.self, forKey: .keySet)) ?? false
        certificate = (try? c.decodeIfPresent(String.self, forKey: .certificate)).flatMap { $0?.isEmpty == false ? $0 : nil }
        storeKeySet = (try? c.decodeIfPresent(Bool.self, forKey: .storeKeySet)) ?? false
        appID = (try? c.decodeIfPresent(String.self, forKey: .appID)).flatMap { $0?.isEmpty == false ? $0 : nil }
        running = (try? c.decodeIfPresent(Bool.self, forKey: .running)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(provider, forKey: .provider)
        try c.encode(available, forKey: .available)
        try c.encode(consoleURL?.absoluteString, forKey: .consoleURL)
        try c.encode(redirectURL, forKey: .redirectURL)
        try c.encode(keySet, forKey: .keySet)
        try c.encode(certificate, forKey: .certificate)
        try c.encode(storeKeySet, forKey: .storeKeySet)
        try c.encode(appID, forKey: .appID)
        try c.encode(running, forKey: .running)
    }

    /// Both keys are there: the certificate can be uploaded.
    public var hasKeys: Bool { keySet && storeKeySet && certificate != nil }

    enum CodingKeys: String, CodingKey {
        case provider, available, certificate, running
        case consoleURL = "console_url"
        case redirectURL = "redirect_url"
        case keySet = "key_set"
        case storeKeySet = "store_key_set"
        case appID = "app_id"
    }
}

/// The application the aggregator knows for the ID pasted, signed with the server's key.
public struct BankingApplication: Codable, Hashable, Sendable {
    public var name: String
    /// `production` or `sandbox`.
    public var environment: String
    /// False: a production application still waits for "Activate by linking accounts".
    public var active: Bool
    /// The application lists the server's redirect URL.
    public var redirectOK: Bool

    public init(name: String, environment: String = "production", active: Bool = true, redirectOK: Bool = true) {
        self.name = name
        self.environment = environment
        self.active = active
        self.redirectOK = redirectOK
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        environment = (try? c.decodeIfPresent(String.self, forKey: .environment)) ?? ""
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? false
        redirectOK = (try? c.decodeIfPresent(Bool.self, forKey: .redirectOK)) ?? false
    }

    public var isSandbox: Bool { environment == "sandbox" }

    enum CodingKeys: String, CodingKey {
        case name, environment, active
        case redirectOK = "redirect_ok"
    }
}

/// `GET /features/banking/setup`, `POST /features/banking/setup/keys`.
public struct BankingSetupAnswer: Codable, Hashable, Sendable {
    public var setup: BankingSetup

    public init(setup: BankingSetup) {
        self.setup = setup
    }
}

/// `PUT /features/banking/setup`: the setup with the ID kept, and the application it names.
public struct BankingSetupChecked: Codable, Hashable, Sendable {
    public var setup: BankingSetup
    public var application: BankingApplication

    public init(setup: BankingSetup, application: BankingApplication) {
        self.setup = setup
        self.application = application
    }
}

/// The body of `PUT /features/banking/setup`.
public struct BankingAppID: Codable, Hashable, Sendable {
    public var appID: String

    public init(appID: String) {
        self.appID = appID
    }

    enum CodingKeys: String, CodingKey {
        case appID = "app_id"
    }
}

private func url(_ text: String??) -> URL? {
    guard let text, let text, !text.isEmpty else { return nil }
    return URL(string: text)
}
