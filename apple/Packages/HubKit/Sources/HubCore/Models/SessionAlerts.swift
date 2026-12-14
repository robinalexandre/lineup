import Foundation

/// A device's delivery rules for the pushes of sessions (`docs/hub-api.md` §11.3, feature
/// `sessions_alerts`): a switch for what needs the user, a run that finished and one that failed
/// or was stopped, "only when I'm away from the computer" and "not for the session I'm looking
/// at". Kept by the hub per device, so any paired app sets any device's.
public struct SessionAlertRules: Codable, Hashable, Sendable {
    public var needsYou: Bool
    public var done: Bool
    public var failed: Bool
    public var onlyAway: Bool
    public var skipViewed: Bool

    /// What the hub applies to a device that never chose.
    public static let standard = SessionAlertRules(needsYou: true, done: true, failed: true, onlyAway: false, skipViewed: true)

    public init(needsYou: Bool, done: Bool, failed: Bool, onlyAway: Bool, skipViewed: Bool) {
        self.needsYou = needsYou
        self.done = done
        self.failed = failed
        self.onlyAway = onlyAway
        self.skipViewed = skipViewed
    }

    enum CodingKeys: String, CodingKey {
        case done, failed
        case needsYou = "needs_you"
        case onlyAway = "only_away"
        case skipViewed = "skip_viewed"
    }

    /// A missing or misshapen switch keeps the hub's default, so one odd field never hides the rest.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let standard = Self.standard
        needsYou = (try? c.decodeIfPresent(Bool.self, forKey: .needsYou)) ?? standard.needsYou
        done = (try? c.decodeIfPresent(Bool.self, forKey: .done)) ?? standard.done
        failed = (try? c.decodeIfPresent(Bool.self, forKey: .failed)) ?? standard.failed
        onlyAway = (try? c.decodeIfPresent(Bool.self, forKey: .onlyAway)) ?? standard.onlyAway
        skipViewed = (try? c.decodeIfPresent(Bool.self, forKey: .skipViewed)) ?? standard.skipViewed
    }
}

/// A device of `GET /sessions/alerts`: one that registered for pushes, with its rules.
public struct SessionAlertDevice: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var platform: String
    public var machine: String?
    public var isMe: Bool
    public var rules: SessionAlertRules

    public init(id: String, name: String, platform: String = "ios", machine: String? = nil, isMe: Bool = false, rules: SessionAlertRules = .standard) {
        self.id = id
        self.name = name
        self.platform = platform
        self.machine = machine
        self.isMe = isMe
        self.rules = rules
    }

    enum CodingKeys: String, CodingKey {
        case id, name, platform, machine, done, failed
        case isMe = "is_me"
        case needsYou = "needs_you"
        case onlyAway = "only_away"
        case skipViewed = "skip_viewed"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        platform = (try? c.decodeIfPresent(String.self, forKey: .platform)) ?? ""
        machine = try? c.decodeIfPresent(String.self, forKey: .machine)
        isMe = (try? c.decodeIfPresent(Bool.self, forKey: .isMe)) ?? false
        rules = try SessionAlertRules(from: decoder)
    }

    /// Flat, as the hub's rows are: the device's own fields and its five switches.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(platform, forKey: .platform)
        try c.encodeIfPresent(machine, forKey: .machine)
        try c.encode(isMe, forKey: .isMe)
        try c.encode(rules.needsYou, forKey: .needsYou)
        try c.encode(rules.done, forKey: .done)
        try c.encode(rules.failed, forKey: .failed)
        try c.encode(rules.onlyAway, forKey: .onlyAway)
        try c.encode(rules.skipViewed, forKey: .skipViewed)
    }
}

/// `GET /sessions/alerts`.
public struct SessionAlertsList: Codable, Hashable, Sendable {
    public var devices: [SessionAlertDevice]

    public init(devices: [SessionAlertDevice]) {
        self.devices = devices
    }

    enum CodingKeys: String, CodingKey { case devices }

    /// A device that does not parse is left out, not the whole list.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var rows = try c.nestedUnkeyedContainer(forKey: .devices)
        var found: [SessionAlertDevice] = []
        while !rows.isAtEnd {
            if let device = try? rows.decode(SessionAlertDevice.self) { found.append(device) } else { _ = try? rows.decode(Skipped.self) }
        }
        devices = found
    }

    private struct Skipped: Decodable {}
}

/// `PUT /sessions/alerts/{device_id}`: the switches sent change, the others stay.
public struct SessionAlertsUpdate: Codable, Hashable, Sendable {
    public var needsYou: Bool?
    public var done: Bool?
    public var failed: Bool?
    public var onlyAway: Bool?
    public var skipViewed: Bool?

    public init(needsYou: Bool? = nil, done: Bool? = nil, failed: Bool? = nil, onlyAway: Bool? = nil, skipViewed: Bool? = nil) {
        self.needsYou = needsYou
        self.done = done
        self.failed = failed
        self.onlyAway = onlyAway
        self.skipViewed = skipViewed
    }

    enum CodingKeys: String, CodingKey {
        case done, failed
        case needsYou = "needs_you"
        case onlyAway = "only_away"
        case skipViewed = "skip_viewed"
    }
}

/// `PUT /sessions/alerts/{device_id}`'s answer.
public struct SessionAlertAnswer: Codable, Hashable, Sendable {
    public var device: SessionAlertDevice

    public init(device: SessionAlertDevice) {
        self.device = device
    }
}
