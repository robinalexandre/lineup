import Foundation
import HubAPI
import HubCore

/// A message to a session that waits in the outbox (DESIGN §6.7): read back from the queued
/// write itself, so it is still there, with its text, after the app was closed and opened again.
public struct QueuedSessionMessage: Identifiable, Hashable, Sendable {
    /// The outbox entry's id.
    public var id: String
    /// The idempotency key the write carries: the hub creates the message once whatever number of
    /// times it is sent (a reply lost on the way, a retry after a restart).
    public var key: String
    public var send: RemoteSend
    public var createdAt: Date
    /// The hub refused it: it waits for the person to edit it or drop it.
    public var isFailed: Bool

    public init(id: String, key: String, send: RemoteSend, createdAt: Date, isFailed: Bool) {
        self.id = id
        self.key = key
        self.send = send
        self.createdAt = createdAt
        self.isFailed = isFailed
    }

    /// The id of the message shown for it before the hub answered (`RemoteCommand.shown`).
    public var shownID: String { RemoteCommand.localID(key: key) }
}

extension Outbox {
    /// The path a message to a session is sent to.
    public static let sessionMessagePath = "/sessions/remote/send"

    /// The messages to sessions waiting in the queue, oldest first. An entry another build wrote,
    /// or one whose body cannot be read, is left out: it stays in the queue and in Réglages.
    public func sessionMessages() -> [QueuedSessionMessage] {
        all.compactMap { entry in
            guard entry.method == .post, entry.path == Self.sessionMessagePath, let key = entry.idempotencyKey,
                let body = try? request(for: entry).body,
                let send = try? JSONDecoder().decode(RemoteSend.self, from: body)
            else { return nil }
            return QueuedSessionMessage(
                id: entry.id, key: key, send: send, createdAt: entry.createdAt, isFailed: entry.isFailed)
        }
    }
}
