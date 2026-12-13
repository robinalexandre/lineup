import Foundation

/// What the app may tell the hub of its own use (hub-api.md §35): names, counts and durations,
/// kept on the user's own server. A name is a short slug, never a phrase and never an id.
public enum UsageName {
    public static let maxLength = 40

    /// `name` as the hub's allow-list takes it (`[a-z][a-z0-9_.]{0,39}`): camel case turned to
    /// snake case, anything else outside the slug dropped. `nil` when nothing fits, so a value
    /// that is not a name (a sentence, an id) is never sent.
    public static func slug(_ name: String) -> String? {
        var out = ""
        for character in name {
            if character.isASCII, character.isUppercase {
                if !out.isEmpty, out.last != "_", out.last != "." { out.append("_") }
                out.append(contentsOf: character.lowercased())
            } else if character.isASCII, character.isLowercase || character.isNumber || character == "_" || character == "." {
                out.append(character)
            } else if character == "-" {
                out.append("_")
            } else {
                return nil
            }
        }
        guard let first = out.first, first.isASCII, first.isLowercase, out.count <= maxLength else { return nil }
        return out
    }
}

/// One event of `POST /usage/events`.
public struct UsageEvent: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case screenOpened = "screen_opened"
        case actionUsed = "action_used"
        case slowLoad = "slow_load"
        case notificationOpened = "notification_opened"
    }

    public var kind: Kind
    public var name: String
    public var at: Date
    public var id: String
    /// `slow_load` only.
    public var ms: Int?
    /// `notification_opened` only: the screen it led to.
    public var target: String?

    public init(kind: Kind, name: String, at: Date, id: String = UUID().uuidString.lowercased(), ms: Int? = nil, target: String? = nil) {
        self.kind = kind
        self.name = name
        self.at = at
        self.id = id
        self.ms = ms
        self.target = target
    }
}

public struct UsageEventBatch: Codable, Sendable {
    public var events: [UsageEvent]

    public init(events: [UsageEvent]) { self.events = events }
}

public struct UsageStored: Codable, Sendable {
    public var stored: Int

    public init(stored: Int = 0) { self.stored = stored }
}

/// `GET` and `PUT /usage/settings`.
public struct UsageSettings: Codable, Sendable, Equatable {
    public static let defaultBatch = 100
    public static let defaultSlowMs = 1500
    public static let defaultOptions = [7, 30, 90, 180, 365]

    public var retentionDays: Int
    public var retentionOptions: [Int]
    public var maxBatch: Int
    public var slowMs: Int
    public var events: Int
    public var since: Date?

    public init(
        retentionDays: Int = 90, retentionOptions: [Int] = UsageSettings.defaultOptions, maxBatch: Int = UsageSettings.defaultBatch,
        slowMs: Int = UsageSettings.defaultSlowMs, events: Int = 0, since: Date? = nil
    ) {
        self.retentionDays = retentionDays
        self.retentionOptions = retentionOptions
        self.maxBatch = maxBatch
        self.slowMs = slowMs
        self.events = events
        self.since = since
    }

    enum CodingKeys: String, CodingKey {
        case events, since
        case retentionDays = "retention_days"
        case retentionOptions = "retention_options"
        case maxBatch = "max_batch"
        case slowMs = "slow_ms"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        retentionDays = (try? c.decodeIfPresent(Int.self, forKey: .retentionDays)) ?? 90
        let options = (try? c.decodeIfPresent([Int].self, forKey: .retentionOptions)) ?? []
        retentionOptions = options.isEmpty ? Self.defaultOptions : options
        maxBatch = min(max((try? c.decodeIfPresent(Int.self, forKey: .maxBatch)) ?? Self.defaultBatch, 1), Self.defaultBatch)
        slowMs = max((try? c.decodeIfPresent(Int.self, forKey: .slowMs)) ?? Self.defaultSlowMs, 0)
        events = (try? c.decodeIfPresent(Int.self, forKey: .events)) ?? 0
        since = try? c.decodeIfPresent(Date.self, forKey: .since)
    }
}

public struct UsageSettingsChange: Codable, Sendable {
    public var retentionDays: Int

    public init(retentionDays: Int) { self.retentionDays = retentionDays }

    enum CodingKeys: String, CodingKey { case retentionDays = "retention_days" }
}

/// A name and how many times: a row of "most" or "least used".
public struct UsageCount: Codable, Sendable, Hashable, Identifiable {
    public var name: String
    public var count: Int
    public var id: String { name }

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

public struct UsageRanking: Codable, Sendable, Hashable {
    public var most: [UsageCount]
    public var least: [UsageCount]

    public init(most: [UsageCount] = [], least: [UsageCount] = []) {
        self.most = most
        self.least = least
    }

    enum CodingKeys: String, CodingKey { case most, least }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        most = (try? c.decodeIfPresent([UsageCount].self, forKey: .most)) ?? []
        least = (try? c.decodeIfPresent([UsageCount].self, forKey: .least)) ?? []
    }
}

public struct UsageSlow: Codable, Sendable, Hashable, Identifiable {
    public var name: String
    public var count: Int
    public var medianMs: Int
    public var p90Ms: Int
    public var maxMs: Int
    public var id: String { name }

    public init(name: String, count: Int, medianMs: Int, p90Ms: Int, maxMs: Int) {
        self.name = name
        self.count = count
        self.medianMs = medianMs
        self.p90Ms = p90Ms
        self.maxMs = maxMs
    }

    enum CodingKeys: String, CodingKey {
        case name, count
        case medianMs = "median_ms"
        case p90Ms = "p90_ms"
        case maxMs = "max_ms"
    }
}

public struct UsageNotification: Codable, Sendable, Hashable, Identifiable {
    public var name: String
    public var opened: Int
    public var followed: Int
    public var id: String { name }

    public init(name: String, opened: Int, followed: Int) {
        self.name = name
        self.opened = opened
        self.followed = followed
    }

    /// The share of openings that reached the screen the notification pointed at, 0 to 1.
    public var followThrough: Double { opened > 0 ? min(Double(followed) / Double(opened), 1) : 0 }
}

/// `GET /usage/summary`.
public struct UsageSummary: Codable, Sendable, Equatable {
    public static let windows = [7, 30, 90]

    public var days: Int
    public var events: Int
    public var firstEventAt: Date?
    public var screens: UsageRanking
    public var actions: UsageRanking
    public var slow: [UsageSlow]
    public var notifications: [UsageNotification]

    public init(
        days: Int = 30, events: Int = 0, firstEventAt: Date? = nil, screens: UsageRanking = UsageRanking(),
        actions: UsageRanking = UsageRanking(), slow: [UsageSlow] = [], notifications: [UsageNotification] = []
    ) {
        self.days = days
        self.events = events
        self.firstEventAt = firstEventAt
        self.screens = screens
        self.actions = actions
        self.slow = slow
        self.notifications = notifications
    }

    enum CodingKeys: String, CodingKey {
        case days, events, screens, actions, slow, notifications
        case firstEventAt = "first_event_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = (try? c.decodeIfPresent(Int.self, forKey: .days)) ?? 30
        events = (try? c.decodeIfPresent(Int.self, forKey: .events)) ?? 0
        firstEventAt = try? c.decodeIfPresent(Date.self, forKey: .firstEventAt)
        screens = (try? c.decodeIfPresent(UsageRanking.self, forKey: .screens)) ?? UsageRanking()
        actions = (try? c.decodeIfPresent(UsageRanking.self, forKey: .actions)) ?? UsageRanking()
        slow = (try? c.decodeIfPresent([UsageSlow].self, forKey: .slow)) ?? []
        notifications = (try? c.decodeIfPresent([UsageNotification].self, forKey: .notifications)) ?? []
    }
}
