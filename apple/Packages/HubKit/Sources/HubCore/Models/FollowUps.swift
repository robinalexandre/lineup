import Foundation

/// Where a follow-up stands: waiting for the email to be sent, then for an answer until its
/// day, then asked in WhatsApp; it ends answered, drafted (the assistant wrote the reminder) or dropped.
public enum FollowUpStatus: String, LenientEnum, CaseIterable {
    case waitingSend = "waiting_send"
    case waitingReply = "waiting_reply"
    case asked, answered, drafted, dropped, unknown

    public static let unknownValue = FollowUpStatus.unknown

    /// Answered, drafted or dropped: nothing more is waited for, only « Laisser tomber » is left.
    public var isClosed: Bool { [.answered, .drafted, .dropped].contains(self) }
}

/// An email the assistant follows up (`GET /followups`, the follow-ups of docs/hub-api.md): once it is
/// sent and `days` went by without any email from `to`, the assistant asks whether to write a reminder.
/// `subject` comes from the email: shown as text only.
public struct FollowUp: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var to: String
    public var name: String?
    public var subject: String
    public var status: FollowUpStatus
    public var days: Int
    public var createdAt: Date
    public var sentAt: Date?
    public var account: String?
    /// The local day the user is asked, once the email is sent.
    public var due: LocalDay?
    public var askedAt: Date?
    public var closedAt: Date?
    public var space: Space

    public init(
        id: String, to: String, name: String? = nil, subject: String, status: FollowUpStatus, days: Int,
        createdAt: Date, sentAt: Date? = nil, account: String? = nil, due: LocalDay? = nil, askedAt: Date? = nil,
        closedAt: Date? = nil, space: Space = .perso
    ) {
        self.id = id
        self.to = to
        self.name = name
        self.subject = subject
        self.status = status
        self.days = days
        self.createdAt = createdAt
        self.sentAt = sentAt
        self.account = account
        self.due = due
        self.askedAt = askedAt
        self.closedAt = closedAt
        self.space = space
    }

    /// Who is waited for: the name when the draft had one, else the address.
    public var who: String { name ?? to }

    /// The follow-up as the hub will answer it once `change` is taken, shown before that answer.
    public func applying(_ change: FollowUpChange, in timeZone: TimeZone = .current) -> FollowUp {
        var next = self
        switch change {
        case .days(let days):
            next.days = days
            if let sentAt { next.due = LocalDay(sentAt, in: timeZone).adding(days: days) }
        case .due(let day):
            next.due = day
        case .drop:
            next.status = .dropped
            next.closedAt = closedAt ?? Date()
        }
        return next
    }

    enum CodingKeys: String, CodingKey {
        case id, to, name, subject, status, days, account, due, space
        case createdAt = "created_at"
        case sentAt = "sent_at"
        case askedAt = "asked_at"
        case closedAt = "closed_at"
    }
}

public struct FollowUpsResponse: Codable, Hashable, Sendable {
    public var followups: [FollowUp]

    public init(followups: [FollowUp]) { self.followups = followups }
}

public struct FollowUpResponse: Codable, Hashable, Sendable {
    public var followup: FollowUp

    public init(followup: FollowUp) { self.followup = followup }
}

/// `GET`/`PUT /followups/settings`: off, nothing is read nor asked and the follow-ups wait;
/// `default_days` is the wait a new follow-up takes when the assistant gives none.
public struct FollowUpSettings: Codable, Hashable, Sendable {
    public static let days = 1...30

    public var enabled: Bool
    public var defaultDays: Int

    public init(enabled: Bool, defaultDays: Int) {
        self.enabled = enabled
        self.defaultDays = defaultDays
    }

    public func applying(_ update: FollowUpSettingsUpdate) -> FollowUpSettings {
        FollowUpSettings(enabled: update.enabled ?? enabled, defaultDays: update.defaultDays ?? defaultDays)
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case defaultDays = "default_days"
    }
}

/// `PUT /followups/settings`: the fields sent change, the others stay.
public struct FollowUpSettingsUpdate: Codable, Hashable, Sendable {
    public var enabled: Bool?
    public var defaultDays: Int?

    public init(enabled: Bool? = nil, defaultDays: Int? = nil) {
        self.enabled = enabled
        self.defaultDays = defaultDays
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case defaultDays = "default_days"
    }
}

/// `PATCH /followups/{id}`: exactly one change. `days` once the email is sent moves the day to
/// the day it was sent plus `days`; `due` needs it sent; `drop` stops it, on any follow-up.
public enum FollowUpChange: Codable, Hashable, Sendable {
    case days(Int)
    case due(LocalDay)
    case drop

    enum CodingKeys: String, CodingKey {
        case days, due, status
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keys = container.allKeys
        guard keys.count == 1, let key = keys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Send one of days, due or status."))
        }
        switch key {
        case .days: self = .days(try container.decode(Int.self, forKey: .days))
        case .due: self = .due(try container.decode(LocalDay.self, forKey: .due))
        case .status:
            guard try container.decode(String.self, forKey: .status) == "dropped" else {
                throw DecodingError.dataCorruptedError(forKey: .status, in: container, debugDescription: "status must be dropped.")
            }
            self = .drop
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .days(let days): try container.encode(days, forKey: .days)
        case .due(let day): try container.encode(day, forKey: .due)
        case .drop: try container.encode("dropped", forKey: .status)
        }
    }
}
