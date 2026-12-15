import Foundation

/// A session's queue under the user's hand (hub-api.md §8.15, feature `sessions_queue`): the bodies of
/// the routes that edit, reorder, merge and stop. The answers are `RemoteCommandAnswer`.

/// `POST /sessions/remote/commands/{id}/edit`
public struct RemoteEdit: Codable, Hashable, Sendable {
    public var text: String

    public init(text: String) {
        self.text = text
    }
}

/// `POST /sessions/remote/reorder`: every message of the session that can still change, first first.
public struct RemoteReorder: Codable, Hashable, Sendable {
    public var sessionID: String
    public var ids: [String]

    public init(sessionID: String, ids: [String]) {
        self.sessionID = sessionID
        self.ids = ids
    }

    enum CodingKeys: String, CodingKey {
        case ids
        case sessionID = "session_id"
    }
}

/// `POST /sessions/remote/merge`: two or more waiting messages of one session.
public struct RemoteMerge: Codable, Hashable, Sendable {
    public var ids: [String]

    public init(ids: [String]) {
        self.ids = ids
    }
}

public struct RemoteReordered: Codable, Hashable, Sendable {
    public var commands: [RemoteCommand]

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        commands = c.lossy(RemoteCommand.self, .commands)
    }
}

/// `POST /sessions/remote/stop-task`: one sub-agent or background task of a running session.
public struct RemoteTaskStop: Codable, Hashable, Sendable {
    public var sessionID: String
    public var taskID: String

    public init(sessionID: String, taskID: String) {
        self.sessionID = sessionID
        self.taskID = taskID
    }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case taskID = "task_id"
    }
}

/// What the runner answered: `stopped`, or why not; `sent` and `queued` while it has not.
public struct RemoteTaskStopState: Codable, Hashable, Sendable {
    public var state: String
    public var code: String?

    public var stopped: Bool { state == "stopped" }
    public var pending: Bool { state == "queued" || state == "sent" }

    public init(state: String, code: String? = nil) {
        self.state = state
        self.code = code
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? "failed"
        code = try? c.decodeIfPresent(String.self, forKey: .code)
    }
}

public struct RemoteTaskStopAnswer: Codable, Hashable, Sendable {
    public var stop: RemoteTaskStopState

    public init(stop: RemoteTaskStopState) {
        self.stop = stop
    }
}

extension RemoteCommand {
    /// A reply cut short (its output or turn limit, or a turn the user stopped) offers "Continue".
    public var isCutOff: Bool { cutOff != nil }

    /// The messages of a session that can still change, in the order its computer takes them.
    public static func waiting(in commands: [RemoteCommand]) -> [RemoteCommand] {
        commands.filter(\.editable).sorted { ($0.position ?? .max) < ($1.position ?? .max) }
    }
}
