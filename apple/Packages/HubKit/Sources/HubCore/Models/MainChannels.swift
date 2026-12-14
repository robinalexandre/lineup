import Foundation

/// One chat where the assistant may write by itself and ask its questions, as
/// `GET /main-channels` lists it (hub-api.md): the app, WhatsApp, Telegram, or one a later hub
/// adds, shown with the label the hub gives it.
public struct MainChannel: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    /// Set up on the server: only these can be chosen.
    public var configured: Bool
    /// One of the main chats now.
    public var main: Bool
    /// What to set up on the server while it is not configured, in the language asked.
    public var missing: String?
    /// While the chat needs the user (WhatsApp stuck after the server's restarts, or waiting
    /// for its QR code, hub-api.md §20.8); nil while it works and from an older hub.
    public var problem: ChannelProblem?

    public init(
        id: String, label: String, configured: Bool, main: Bool, missing: String? = nil, problem: ChannelProblem? = nil
    ) {
        self.id = id
        self.label = label
        self.configured = configured
        self.main = main
        self.missing = missing
        self.problem = problem
    }

    enum CodingKeys: String, CodingKey {
        case id, label, configured, main, missing, problem
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        configured = try container.decode(Bool.self, forKey: .configured)
        main = try container.decode(Bool.self, forKey: .main)
        missing = try container.decodeIfPresent(String.self, forKey: .missing)
        // A shape this app does not know never fails the whole list.
        problem = (try? container.decodeIfPresent(ChannelProblem.self, forKey: .problem)) ?? nil
    }
}

/// What went wrong with a chat, while it needs the user.
public struct ChannelProblem: Codable, Hashable, Sendable {
    public enum State: String, LenientEnum, CaseIterable, Sendable {
        /// Still down after the restarts the server allows itself.
        case stuck
        /// Asks for its QR code: link the phone again.
        case relink
        /// The session failed: link the phone again.
        case failed
        case unknown

        public static let unknownValue = State.unknown
    }

    public var state: State
    public var since: Date?
    /// WAHA's own status (`STARTING`, `SCAN_QR_CODE`...).
    public var status: String?
    /// The server's restarts in the 24 hours before it began.
    public var restarts: Int?

    public init(state: State, since: Date? = nil, status: String? = nil, restarts: Int? = nil) {
        self.state = state
        self.since = since
        self.status = status
        self.restarts = restarts
    }
}

/// The main chats: where the assistant writes by itself and asks its questions. Several may be
/// on at once, the first answer counts; at least one stays on, among the configured ones.
public struct MainChannels: Codable, Hashable, Sendable {
    /// Every chat the hub knows, in the order to show them.
    public var channels: [MainChannel]
    public var main: [String]
    /// What the server's settings say, before any choice made in the app.
    public var defaultMain: [String]
    public var chosenInApp: Bool
    public var updatedAt: Date?
    public var updatedBy: String?

    public init(
        channels: [MainChannel], main: [String]? = nil, defaultMain: [String] = [], chosenInApp: Bool = false,
        updatedAt: Date? = nil, updatedBy: String? = nil
    ) {
        self.channels = channels
        self.main = main ?? channels.filter(\.main).map(\.id)
        self.defaultMain = defaultMain
        self.chosenInApp = chosenInApp
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
    }

    enum CodingKeys: String, CodingKey {
        case channels, main
        case defaultMain = "default"
        case chosenInApp = "chosen_in_app"
        case updatedAt = "updated_at"
        case updatedBy = "updated_by"
    }

    public var configured: [MainChannel] { channels.filter(\.configured) }

    /// Two configured chats at least: with one, there is nothing to choose.
    public var hasChoice: Bool { configured.count >= 2 }

    /// The one main chat left, which cannot be turned off.
    public func isLastOn(_ channel: MainChannel) -> Bool {
        channel.configured && channel.main && configured.filter(\.main).count <= 1
    }

    /// The same with `id` turned on or off, in the hub's order.
    public func turning(_ id: String, on: Bool) -> MainChannels {
        var copy = self
        copy.channels = channels.map { channel in
            guard channel.id == id else { return channel }
            var changed = channel
            changed.main = on
            return changed
        }
        copy.main = copy.channels.filter(\.main).map(\.id)
        return copy
    }
}

/// `PUT /main-channels`.
public struct MainChannelsUpdate: Codable, Hashable, Sendable {
    public var main: [String]

    public init(main: [String]) {
        self.main = main
    }
}
