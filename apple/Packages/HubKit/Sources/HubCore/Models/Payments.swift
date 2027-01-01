import Foundation

// Paying on a shop's site with a card saved on the hub (hub-api.md §45). The card's number goes
// to the hub once, in one body, and is kept nowhere on this device; no answer carries it. The
// security code is never part of a saved card: it is typed for each purchase, on its own card,
// with the user's own code (`ChatProofAnswer.purchase`).

/// The saved card as the hub shows it: a name, the last four digits and the expiry.
public struct SavedCard: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// Goes up each time the card is saved again.
    public var version: Int?
    public var label: String
    public var last4: String
    /// "MM/YY".
    public var expires: String
    public var addedAt: Date?

    public init(id: String, version: Int? = nil, label: String = "", last4: String, expires: String, addedAt: Date? = nil) {
        self.id = id
        self.version = version
        self.label = label
        self.last4 = last4
        self.expires = expires
        self.addedAt = addedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, version, label, last4, expires
        case addedAt = "added_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        version = try? c.decodeIfPresent(Int.self, forKey: .version)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        last4 = try c.decode(String.self, forKey: .last4)
        expires = (try? c.decodeIfPresent(String.self, forKey: .expires)) ?? ""
        addedAt = try? c.decodeIfPresent(Date.self, forKey: .addedAt)
    }
}

/// `GET /payments`, and the answer of `PUT /payments/card`.
public struct PaymentsState: Codable, Hashable, Sendable {
    public var card: SavedCard?
    /// How long one approval card waits.
    public var approvalSeconds: Int
    /// The hub deleted a card an earlier version had sealed with a key kept beside it, and none
    /// was saved since: the screen asks to type it again. False from a hub that does not say.
    public var reenter: Bool

    public init(card: SavedCard? = nil, approvalSeconds: Int = 300, reenter: Bool = false) {
        self.card = card
        self.approvalSeconds = approvalSeconds
        self.reenter = reenter
    }

    enum CodingKeys: String, CodingKey {
        case card, reenter
        case approvalSeconds = "approval_seconds"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        card = try? c.decodeIfPresent(SavedCard.self, forKey: .card)
        approvalSeconds = (try? c.decodeIfPresent(Int.self, forKey: .approvalSeconds)) ?? 300
        reenter = (try? c.decodeIfPresent(Bool.self, forKey: .reenter)) ?? false
    }
}

/// An expiry as typed: "08/30", "8/2030", "0830".
public struct CardExpiry: Hashable, Sendable {
    public var month: Int
    public var year: Int

    public init?(typed: String) {
        let digits = typed.filter { $0.isASCII && $0.isNumber }
        let parts = typed.split(whereSeparator: { !($0.isASCII && $0.isNumber) })
        let month: Int?
        let year: Int?
        if parts.count == 2 {
            (month, year) = (Int(parts[0]), Int(parts[1]))
        } else if parts.count == 1, digits.count == 4 || digits.count == 6 {
            (month, year) = (Int(digits.prefix(2)), Int(digits.dropFirst(2)))
        } else {
            return nil
        }
        guard let month, let year, (1...12).contains(month), (0...99).contains(year) || (2000...2099).contains(year) else { return nil }
        self.month = month
        self.year = year < 100 ? 2000 + year : year
    }
}

/// The body of `PUT /payments/card`: the only place the number travels. Printing it, or anything
/// that holds it, shows no digit.
public struct NewCard: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public static let labelLimit = 40
    public static let holderLimit = 80

    public var number: String
    public var expMonth: Int
    public var expYear: Int
    public var holder: String
    public var label: String

    /// `nil` when the number has no digit; the hub judges the rest and names the wrong field.
    public init?(number: String, expiry: CardExpiry, holder: String = "", label: String = "") {
        let digits = number.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return nil }
        self.number = digits
        expMonth = expiry.month
        expYear = expiry.year
        self.holder = String(holder.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.holderLimit))
        self.label = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.labelLimit))
    }

    public var description: String { "NewCard(•••)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }

    enum CodingKeys: String, CodingKey {
        case number, holder, label
        case expMonth = "exp_month"
        case expYear = "exp_year"
    }
}
