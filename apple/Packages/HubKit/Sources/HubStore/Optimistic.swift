import Foundation
import HubAPI
import Observation

/// What became of an optimistic write (DESIGN §4.5).
public enum OptimisticOutcome<Response: Sendable>: Sendable {
    /// The server took it; its answer was folded in by `settle`.
    case sent(Response)
    /// It could not reach the server and waits in the outbox; the screen keeps the new value.
    case queued(Outbox.Entry)
    /// The server refused it, or it could not go and may not wait: the screen is back as it was.
    case rolledBack(APIError)

    public var isRolledBack: Bool {
        if case .rolledBack = self { return true }
        return false
    }

    public var response: Response? {
        if case .sent(let response) = self { return response }
        return nil
    }
}

/// A write taken back: what it was ("Rappel « Pain »") and why, for the one-line toast.
public struct Rollback: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let label: String
    public let error: APIError
    /// The screen's own wording of the reason, when it has one; the app's default otherwise.
    public let reason: String?

    public init(label: String, error: APIError, reason: String? = nil, id: UUID = UUID()) {
        self.id = id
        self.label = label
        self.error = error
        self.reason = reason
    }
}

/// Where every store reports its rolled-back writes; the app turns each into a toast.
@MainActor @Observable
public final class RollbackCenter {
    public private(set) var latest: Rollback?
    @ObservationIgnored public var onRollback: (@MainActor (Rollback) -> Void)?

    public nonisolated init() {}

    public func report(_ rollback: Rollback) {
        latest = rollback
        onRollback?(rollback)
    }
}

extension Repository {
    /// The one optimistic write every store goes through: `apply` shows the result at once,
    /// `send` goes to the server, `settle` folds its answer in. When the server refuses, or the
    /// write cannot go and `send` did not queue it, `rollback` puts the screen back and the
    /// failure is reported to `rollbacks` (a cancelled task rolls back without a word).
    ///
    /// `rollback` should undo this write only (the item's previous value), not restore a whole
    /// snapshot, so writes on other items made meanwhile survive. `reason` words the failure for
    /// a screen that says it its own way. `reports: false` leaves the toast out, for a screen
    /// that shows the failure where the text was typed (a composer, a form kept open).
    @MainActor
    public func mutate<Response: Sendable>(
        _ label: String,
        action: String? = nil,
        reports: Bool = true,
        apply: () -> Void,
        rollback: () -> Void,
        settle: (Response) -> Void = { _ in },
        queued: (Outbox.Entry) -> Void = { _ in },
        reason: (APIError) -> String? = { _ in nil },
        send: () async throws(APIError) -> WriteResult<Response>
    ) async -> OptimisticOutcome<Response> {
        // `action` names the user's action for the local usage summary (hub-api.md §35): a short
        // slug such as `reminder.done`, never a title or an id. Left out, nothing is counted.
        if let action { usage?.actionUsed(action) }
        apply()
        do {
            switch try await send() {
            case .sent(let response):
                settle(response)
                return .sent(response)
            case .queued(let entry):
                queued(entry)
                return .queued(entry)
            }
        } catch {
            rollback()
            if reports, error != .cancelled { rollbacks.report(Rollback(label: label, error: error, reason: reason(error))) }
            return .rolledBack(error)
        }
    }

    /// `mutate` for one endpoint. With `queues` (the default) a write that cannot reach the
    /// server waits in the outbox and stays shown; without it, it is rolled back with "Hors
    /// ligne", for writes that make no sense later (a toggle the server must check now).
    @MainActor
    public func mutate<Response: Sendable>(
        _ label: String,
        _ endpoint: Endpoint<Response>,
        queues: Bool = true,
        action: String? = nil,
        reports: Bool = true,
        apply: () -> Void,
        rollback: () -> Void,
        settle: (Response) -> Void = { _ in },
        queued: (Outbox.Entry) -> Void = { _ in },
        reason: (APIError) -> String? = { _ in nil }
    ) async -> OptimisticOutcome<Response> {
        await mutate(label, action: action, reports: reports, apply: apply, rollback: rollback, settle: settle, queued: queued, reason: reason) {
            () async throws(APIError) in
            if queues { return try await self.send(endpoint, label: label) }
            return .sent(try await self.client.send(endpoint))
        }
    }
}

extension Loadable {
    /// The same state with its value changed; `.empty` stays empty, as there is nothing to show.
    public func updating(_ change: (inout Value) -> Void) -> Loadable {
        switch self {
        case .empty:
            return .empty
        case .cached(var value, let at):
            change(&value)
            return .cached(value, at: at)
        case .fresh(var value, let at):
            change(&value)
            return .fresh(value, at: at)
        case .failed(let error, let last):
            guard var value = last else { return self }
            change(&value)
            return .failed(error, lastValue: value)
        }
    }
}
