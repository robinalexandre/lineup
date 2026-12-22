import Foundation

// One account's recent movements (docs/hub-api.md §41) and the Qonto business view (`GET /qonto`).
// Labels, counterparties and clients are other people's words: shown as plain text only.

public enum BankDirection: String, LenientEnum, CaseIterable {
    case `in`, out

    public static let unknownValue = BankDirection.out
}

public enum BankTransactionStatus: String, LenientEnum, CaseIterable {
    case booked, pending

    public static let unknownValue = BankTransactionStatus.booked
}

public struct BankTransaction: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// `YYYY-MM-DD`, the bank's own day; `nil` for a pending one without a date.
    public var date: String?
    /// Positive: `direction` says which way it went.
    public var amount: Double
    public var currency: String
    public var direction: BankDirection
    public var status: BankTransactionStatus
    public var label: String
    public var counterparty: String?

    public init(
        id: String, date: String? = nil, amount: Double, currency: String = "EUR", direction: BankDirection = .out,
        status: BankTransactionStatus = .booked, label: String = "", counterparty: String? = nil
    ) {
        self.id = id
        self.date = date
        self.amount = amount
        self.currency = currency
        self.direction = direction
        self.status = status
        self.label = label
        self.counterparty = counterparty
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        date = try? c.decodeIfPresent(String.self, forKey: .date)
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? 0
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? ""
        direction = (try? c.decodeIfPresent(BankDirection.self, forKey: .direction)) ?? .out
        status = (try? c.decodeIfPresent(BankTransactionStatus.self, forKey: .status)) ?? .booked
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        counterparty = try? c.decodeIfPresent(String.self, forKey: .counterparty)
    }

    /// The amount with its sign: a debit is negative.
    public var signedAmount: Double { direction == .in ? amount : -amount }

    enum CodingKeys: String, CodingKey {
        case id, date, amount, currency, direction, status, label, counterparty
    }
}

/// `GET /banking/accounts/{id}/transactions`: read at the bank now, newest first.
public struct BankTransactionsPage: Codable, Hashable, Sendable {
    public var accountID: String
    public var transactions: [BankTransaction]
    public var readAt: Date?

    public init(accountID: String, transactions: [BankTransaction] = [], readAt: Date? = nil) {
        self.accountID = accountID
        self.transactions = transactions
        self.readAt = readAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountID = (try? c.decodeIfPresent(String.self, forKey: .accountID)) ?? ""
        transactions = (try? c.decodeIfPresent([Lenient<BankTransaction>].self, forKey: .transactions))?.compactMap(\.value) ?? []
        readAt = try? c.decodeIfPresent(Date.self, forKey: .readAt)
    }

    enum CodingKeys: String, CodingKey {
        case transactions
        case accountID = "account_id"
        case readAt = "read_at"
    }
}

public struct QontoAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var ibanTail: String?
    public var balance: Double?
    public var currency: String

    public init(id: String, name: String, ibanTail: String? = nil, balance: Double? = nil, currency: String = "EUR") {
        self.id = id
        self.name = name
        self.ibanTail = ibanTail
        self.balance = balance
        self.currency = currency
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        ibanTail = try? c.decodeIfPresent(String.self, forKey: .ibanTail)
        balance = try? c.decodeIfPresent(Double.self, forKey: .balance)
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case id, name, balance, currency
        case ibanTail = "iban_tail"
    }
}

public struct QontoInvoice: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var number: String?
    public var client: String?
    public var amount: Double?
    public var currency: String
    public var status: String
    /// `YYYY-MM-DD`.
    public var issuedOn: String?
    /// `YYYY-MM-DD`.
    public var dueOn: String?
    public var overdue: Bool

    public init(
        id: String, number: String? = nil, client: String? = nil, amount: Double? = nil, currency: String = "EUR", status: String = "unpaid",
        issuedOn: String? = nil, dueOn: String? = nil, overdue: Bool = false
    ) {
        self.id = id
        self.number = number
        self.client = client
        self.amount = amount
        self.currency = currency
        self.status = status
        self.issuedOn = issuedOn
        self.dueOn = dueOn
        self.overdue = overdue
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        number = try? c.decodeIfPresent(String.self, forKey: .number)
        client = try? c.decodeIfPresent(String.self, forKey: .client)
        amount = try? c.decodeIfPresent(Double.self, forKey: .amount)
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? ""
        issuedOn = try? c.decodeIfPresent(String.self, forKey: .issuedOn)
        dueOn = try? c.decodeIfPresent(String.self, forKey: .dueOn)
        overdue = (try? c.decodeIfPresent(Bool.self, forKey: .overdue)) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, number, client, amount, currency, status, overdue
        case issuedOn = "issued_on"
        case dueOn = "due_on"
    }
}

public struct QontoInvoiceItem: Codable, Hashable, Sendable {
    public var title: String
    public var description: String?
    public var quantity: Double?
    public var unitPrice: Double?
    /// `0.2` for 20 %.
    public var vatRate: Double?
    /// Without VAT.
    public var subtotal: Double?

    public init(
        title: String, description: String? = nil, quantity: Double? = nil, unitPrice: Double? = nil, vatRate: Double? = nil, subtotal: Double? = nil
    ) {
        self.title = title
        self.description = description
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.vatRate = vatRate
        self.subtotal = subtotal
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        quantity = try? c.decodeIfPresent(Double.self, forKey: .quantity)
        unitPrice = try? c.decodeIfPresent(Double.self, forKey: .unitPrice)
        vatRate = try? c.decodeIfPresent(Double.self, forKey: .vatRate)
        subtotal = try? c.decodeIfPresent(Double.self, forKey: .subtotal)
    }

    enum CodingKeys: String, CodingKey {
        case title, description, quantity, subtotal
        case unitPrice = "unit_price"
        case vatRate = "vat_rate"
    }
}

/// One invoice in full (`GET /qonto/{name}/invoices/{id}`); a draft has no PDF at Qonto yet.
public struct QontoInvoiceDetail: Codable, Hashable, Sendable {
    public var invoice: QontoInvoice
    public var hasPDF: Bool
    public var vatAmount: Double?
    public var header: String?
    public var footer: String?
    public var terms: String?
    public var items: [QontoInvoiceItem]

    public init(
        invoice: QontoInvoice, hasPDF: Bool = false, vatAmount: Double? = nil, header: String? = nil, footer: String? = nil, terms: String? = nil,
        items: [QontoInvoiceItem] = []
    ) {
        self.invoice = invoice
        self.hasPDF = hasPDF
        self.vatAmount = vatAmount
        self.header = header
        self.footer = footer
        self.terms = terms
        self.items = items
    }

    public init(from decoder: any Decoder) throws {
        invoice = try QontoInvoice(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasPDF = (try? c.decodeIfPresent(Bool.self, forKey: .hasPDF)) ?? false
        vatAmount = try? c.decodeIfPresent(Double.self, forKey: .vatAmount)
        header = try? c.decodeIfPresent(String.self, forKey: .header)
        footer = try? c.decodeIfPresent(String.self, forKey: .footer)
        terms = try? c.decodeIfPresent(String.self, forKey: .terms)
        items = (try? c.decodeIfPresent([Lenient<QontoInvoiceItem>].self, forKey: .items))?.compactMap(\.value) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        try invoice.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(hasPDF, forKey: .hasPDF)
        try c.encodeIfPresent(vatAmount, forKey: .vatAmount)
        try c.encodeIfPresent(header, forKey: .header)
        try c.encodeIfPresent(footer, forKey: .footer)
        try c.encodeIfPresent(terms, forKey: .terms)
        try c.encode(items, forKey: .items)
    }

    /// The total without VAT.
    public var net: Double? {
        guard let amount = invoice.amount, let vatAmount else { return nil }
        return amount - vatAmount
    }

    enum CodingKeys: String, CodingKey {
        case header, footer, terms, items
        case hasPDF = "pdf"
        case vatAmount = "vat_amount"
    }
}

public struct QontoInvoiceResponse: Codable, Hashable, Sendable {
    public var invoice: QontoInvoiceDetail

    public init(invoice: QontoInvoiceDetail) { self.invoice = invoice }
}

public struct QontoOrganisation: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var label: String
    /// Why this organisation could not be read; the rest of the page still is.
    public var error: String?
    public var accounts: [QontoAccount]
    public var unpaidInvoices: [QontoInvoice]
    public var draftInvoices: [QontoInvoice]

    public var id: String { name }

    public init(
        name: String, label: String = "", error: String? = nil, accounts: [QontoAccount] = [], unpaidInvoices: [QontoInvoice] = [],
        draftInvoices: [QontoInvoice] = []
    ) {
        self.name = name
        self.label = label
        self.error = error
        self.accounts = accounts
        self.unpaidInvoices = unpaidInvoices
        self.draftInvoices = draftInvoices
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        accounts = (try? c.decodeIfPresent([Lenient<QontoAccount>].self, forKey: .accounts))?.compactMap(\.value) ?? []
        unpaidInvoices = (try? c.decodeIfPresent([Lenient<QontoInvoice>].self, forKey: .unpaidInvoices))?.compactMap(\.value) ?? []
        draftInvoices = (try? c.decodeIfPresent([Lenient<QontoInvoice>].self, forKey: .draftInvoices))?.compactMap(\.value) ?? []
    }

    /// The name shown: the label set on the hub, else the connector's name.
    public var title: String { label.isEmpty ? name : label }

    enum CodingKeys: String, CodingKey {
        case name, label, error, accounts
        case unpaidInvoices = "unpaid_invoices"
        case draftInvoices = "draft_invoices"
    }
}

/// `GET /qonto`: each Qonto organisation's accounts, unpaid invoices and drafts.
public struct QontoPage: Codable, Hashable, Sendable {
    public var organisations: [QontoOrganisation]
    public var readAt: Date?

    public init(organisations: [QontoOrganisation] = [], readAt: Date? = nil) {
        self.organisations = organisations
        self.readAt = readAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        organisations = (try? c.decodeIfPresent([Lenient<QontoOrganisation>].self, forKey: .organisations))?.compactMap(\.value) ?? []
        readAt = try? c.decodeIfPresent(Date.self, forKey: .readAt)
    }

    enum CodingKeys: String, CodingKey {
        case organisations
        case readAt = "read_at"
    }
}
