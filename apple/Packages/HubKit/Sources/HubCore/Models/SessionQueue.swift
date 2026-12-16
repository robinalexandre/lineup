import Foundation

/// A session's queue under the user's hand (hub-api.md §8.17, feature `sessions_queue`): the bodies of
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

/// `POST /sessions/remote/commands/{id}/send-now`: the session closes in its terminal, which the
/// user just confirmed.
public struct RemoteSendNow: Codable, Hashable, Sendable {
    public var confirmed = true

    public init() {}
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

    /// The session is open in a terminal, as far as the app can tell: open on its computer, and not
    /// by a message sent from the app, whose process stays a few minutes after its turn.
    public static func openInTerminal(_ open: Bool, commands: [RemoteCommand], now: Date) -> Bool {
        open
            && !commands.contains { command in
                guard command.kind != "shell", command.state != .queued else { return false }
                if command.state == .running { return true }
                guard command.startedAt != nil, let ended = command.finishedAt else { return false }
                return now.timeIntervalSince(ended) < 10 * 60
            }
    }
}
