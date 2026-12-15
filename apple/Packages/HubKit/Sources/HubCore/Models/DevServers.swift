import Foundation

/// A session's dev servers (hub-api.md §8.15, feature `sessions_dev_servers`): the local ports the
/// programs started from its folder listen on, as its computer's runner reports them. Nothing goes
/// through the hub: `url` is the address the user set on that computer.
public struct SessionDevServers: Codable, Hashable, Sendable {
    public var machine: String?
    /// The address the user set on the computer for opening a preview from another device.
    public var host: String?
    public var servers: [DevServer]

    public init(machine: String? = nil, host: String? = nil, servers: [DevServer] = []) {
        self.machine = machine
        self.host = host
        self.servers = servers
    }

    enum CodingKeys: String, CodingKey { case machine, host, servers }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = try? c.decodeIfPresent(String.self, forKey: .machine)
        host = try? c.decodeIfPresent(String.self, forKey: .host)
        servers = ((try? c.decodeIfPresent([Throwing<DevServer>].self, forKey: .servers)) ?? []).compactMap(\.value)
    }

    private struct Throwing<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
    }
}

public struct DevServer: Codable, Hashable, Sendable, Identifiable {
    public var port: Int
    /// The name of the program that listens (never its arguments or path).
    public var process: String?
    /// `local` (this computer alone) or `all`.
    public var bind: String
    /// Where to open it; `nil` when it cannot be opened from here (see `openBlocked`).
    public var url: URL?
    /// `no_address` (none set on the computer) or `local_only`; a value this app does not know is
    /// shown as "no address".
    public var openBlocked: String?
    public var stop: DevServerStop?

    public var id: Int { port }

    public init(
        port: Int, process: String? = nil, bind: String = "local", url: URL? = nil, openBlocked: String? = nil,
        stop: DevServerStop? = nil
    ) {
        self.port = port
        self.process = process
        self.bind = bind
        self.url = url
        self.openBlocked = openBlocked
        self.stop = stop
    }

    enum CodingKeys: String, CodingKey {
        case port, process, bind, url, stop
        case openBlocked = "open_blocked"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = try c.decode(Int.self, forKey: .port)
        process = try? c.decodeIfPresent(String.self, forKey: .process)
        bind = (try? c.decodeIfPresent(String.self, forKey: .bind)) ?? "local"
        let address = try? c.decodeIfPresent(String.self, forKey: .url)
        url = address.flatMap(URL.init(string:)).flatMap { Self.isWeb($0) ? $0 : nil }
        openBlocked = try? c.decodeIfPresent(String.self, forKey: .openBlocked)
        stop = try? c.decodeIfPresent(DevServerStop.self, forKey: .stop)
    }

    /// Only a plain web address is ever opened.
    static func isWeb(_ url: URL) -> Bool { url.scheme == "http" || url.scheme == "https" }

    /// A stop asked and not answered yet.
    public var isStopping: Bool { stop?.state == "queued" || stop?.state == "sent" }
}

public struct DevServerStop: Codable, Hashable, Sendable {
    /// `queued`, `sent`, `done`, `refused`, `failed` or `expired`.
    public var state: String
    public var code: String?

    public init(state: String, code: String? = nil) {
        self.state = state
        self.code = code
    }
}

/// What the app sends to stop a server: the confirmation the hub asks for.
public struct DevServerStopRequest: Codable, Hashable, Sendable {
    public var confirmed = true

    public init() {}
}

/// The answer to a stop: `202 {"stop": …}`.
public struct DevServerStopAnswer: Codable, Hashable, Sendable {
    public var stop: DevServerStop?
}
