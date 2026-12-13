import Foundation
import HubAPI
import HubCore

/// The app's one record of its own use (hub-api.md §35): which screens open, which actions are
/// used, which loads are slow, which notification led where. It tells the user's own hub and
/// nobody else, names and durations only: a name is a slug (`UsageName`), never a title, an id or
/// a word the person wrote.
///
/// Events wait in memory and go in one small batch, a few seconds after the first, or at 20, or
/// when the app goes to the background. A post that fails is dropped, never tried again; a `404`
/// (the feature was switched off on the hub) stops everything until the hub lists the feature
/// again. Nothing is sent unless the hub lists `usage_analytics`.
@MainActor
public final class UsageTracker {
    public static let flushCount = 20
    public static let flushDelay: Duration = .seconds(3)
    /// A load slower than this is worth an event; the hub says the same in `slow_ms`.
    public static let slowMs = 1500
    public static let maxMs = 600_000

    private let client: any HubClientProtocol
    private let isOffered: @MainActor () -> Bool
    private let now: @Sendable () -> Date
    private let delay: Duration
    private let batchSize: Int

    /// What waits to be sent.
    public private(set) var pending: [UsageEvent] = []
    /// The hub answered `404`: switched off there.
    public private(set) var isOff = false
    private var timer: Task<Void, Never>?

    public init(
        client: any HubClientProtocol, isOffered: @escaping @MainActor () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() }, delay: Duration = UsageTracker.flushDelay,
        batchSize: Int = UsageSettings.defaultBatch
    ) {
        self.client = client
        self.isOffered = isOffered
        self.now = now
        self.delay = delay
        self.batchSize = max(1, min(batchSize, UsageSettings.defaultBatch))
    }

    public func screenOpened(_ name: String) {
        record(.screenOpened, name)
    }

    public func actionUsed(_ name: String) {
        record(.actionUsed, name)
    }

    /// A load that took `ms`; quicker than `slowMs` is not an event.
    public func slowLoad(name: String, ms: Int) {
        guard ms >= Self.slowMs else { return }
        record(.slowLoad, name, ms: min(ms, Self.maxMs))
    }

    /// A notification of `kind` was opened, and led to the screen `target`.
    public func notificationOpened(kind: String, target: String) {
        guard let target = UsageName.slug(target) else { return }
        record(.notificationOpened, kind, target: target)
    }

    private func record(_ kind: UsageEvent.Kind, _ name: String, ms: Int? = nil, target: String? = nil) {
        guard isOffered() else {
            // Not listed (an older hub, or switched off): nothing is kept, and a later listing starts afresh.
            isOff = false
            pending.removeAll()
            return
        }
        guard !isOff, let slug = UsageName.slug(name) else { return }
        pending.append(UsageEvent(kind: kind, name: slug, at: now(), ms: ms, target: target))
        if pending.count >= Self.flushCount {
            Task { await flush() }
        } else if timer == nil {
            timer = Task { [delay] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                // This task is the timer: let go of it first, so the send is not cancelled with it.
                self.timer = nil
                await self.flush()
            }
        }
    }

    /// Sends what waits, in batches. Called on its own after the delay and by the app going to the
    /// background. A failure drops that batch: usage is never worth a retry loop.
    public func flush() async {
        timer?.cancel()
        timer = nil
        guard isOffered(), !isOff else {
            pending.removeAll()
            return
        }
        while !pending.isEmpty {
            let batch = Array(pending.prefix(batchSize))
            pending.removeFirst(batch.count)
            do {
                _ = try await client.send(Routes.Usage.events(UsageEventBatch(events: batch)))
            } catch {
                if error == .notFound {
                    isOff = true
                    pending.removeAll()
                }
                return
            }
        }
    }
}

/// A client that times every `GET` and tells the tracker the slow ones, by the resource's name
/// (`api.sessions`): the first segment of the path, never an id, never the usage routes.
public struct UsageTimingClient: HubClientProtocol {
    public let base: any HubClientProtocol
    private let tracker: UsageTracker

    public init(_ base: any HubClientProtocol, tracker: UsageTracker) {
        self.base = base
        self.tracker = tracker
    }

    /// `/sessions/abc` → `api.sessions`; `nil` for the usage routes themselves.
    public static func name(ofPath path: String) -> String? {
        guard !path.hasPrefix(Routes.Usage.prefix),
            let first = path.split(separator: "/").first.map(String.init)
        else { return nil }
        return UsageName.slug("api." + first)
    }

    public func fetch<Response: Sendable>(
        _ endpoint: Endpoint<Response>, ifNoneMatch etag: String?
    ) async throws(APIError) -> Fetched<Response> {
        guard endpoint.method == .get, let name = Self.name(ofPath: endpoint.path) else {
            return try await base.fetch(endpoint, ifNoneMatch: etag)
        }
        let started = ContinuousClock.now
        defer {
            let elapsed = started.duration(to: .now)
            let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            Task { @MainActor [tracker] in tracker.slowLoad(name: name, ms: ms) }
        }
        return try await base.fetch(endpoint, ifNoneMatch: etag)
    }

    public func perform(_ request: RequestDescriptor) async throws(APIError) -> RawResponse {
        try await base.perform(request)
    }

    public func lines(_ request: RequestDescriptor, lastEventID: String?) async throws(APIError) -> AsyncThrowingStream<String, any Error> {
        try await base.lines(request, lastEventID: lastEventID)
    }
}
