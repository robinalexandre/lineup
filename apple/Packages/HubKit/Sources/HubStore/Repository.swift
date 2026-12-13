import Foundation
import HubAPI
import HubCore

/// The read and write paths every domain store goes through (ARCHITECTURE §4): the cached
/// snapshot first, then a conditional `GET`; a write that cannot reach the server goes to the
/// outbox.
public struct Repository: Sendable {
    public enum WriteResult<Response: Sendable>: Sendable {
        case sent(Response)
        /// The request is in the outbox and will be replayed; the store keeps its optimistic value.
        case queued(Outbox.Entry)
    }

    public let client: any HubClientProtocol
    public let stores: HubStores
    public let now: @Sendable () -> Date
    /// Where `mutate` reports the writes it takes back (DESIGN §4.5).
    public let rollbacks: RollbackCenter
    /// Told of the actions the user takes through `mutate(action:)`; `nil` outside the app.
    public let usage: UsageTracker?

    public init(
        client: any HubClientProtocol, stores: HubStores, now: @escaping @Sendable () -> Date = { Date() },
        rollbacks: RollbackCenter = RollbackCenter(), usage: UsageTracker? = nil
    ) {
        self.client = client
        self.stores = stores
        self.now = now
        self.rollbacks = rollbacks
        self.usage = usage
    }

    public func cached<Value: Decodable & Sendable>(_ key: CacheKey, as type: Value.Type) async -> Snapshot<Value>? {
        await stores.cache.read(key, as: type, at: now())
    }

    /// When the server last confirmed `key`: the date of "Hors ligne · données de 14:32" while a
    /// store shows `.failed(_, lastValue:)`.
    public func checkedAt(_ key: CacheKey) async -> Date? {
        await stores.cache.checkedAt(key)
    }

    /// The foreground rule of ARCHITECTURE §8: a snapshot older than `age` (60 s) is refreshed
    /// when the app becomes active. Nothing cached counts as stale.
    public func isStale(_ key: CacheKey, olderThan age: Duration = .seconds(60)) async -> Bool {
        guard let checked = await checkedAt(key) else { return true }
        return now().timeIntervalSince(checked) > Double(age.components.seconds)
    }

    /// A conditional `GET` with the cached ETag. A `304` gives the cached value back with its new
    /// "checked at" time; a `304` with nothing cached (wiped in between) fetches again in full.
    public func fetch<Value: Decodable & Sendable>(
        _ key: CacheKey, _ endpoint: Endpoint<Value>
    ) async throws(APIError) -> Snapshot<Value> {
        let cache = stores.cache
        let etag = await cache.etag(key)
        let date = now()
        var answer = try await client.fetch(endpoint, ifNoneMatch: etag)
        if case .notModified = answer {
            try? await cache.markChecked(key, at: date)
            if let snapshot = await cache.read(key, as: Value.self, at: date) {
                flushOutbox()
                return snapshot
            }
            answer = try await client.fetch(endpoint, ifNoneMatch: nil)
        }
        flushOutbox()
        guard case .modified(let value, let etag, let body) = answer else {
            throw .decoding(description: "304 to an unconditional GET \(endpoint.routeDescription)")
        }
        try? await cache.write(key, body: body, etag: etag, at: date)
        return Snapshot(value: value, etag: etag, fetchedAt: date, checkedAt: date)
    }

    /// Fetches what the user is likely to open next, so it opens at once and offline: the
    /// neighbours of a fiche (8 at most, API §14.5), the guides of a programme. Keys already
    /// cached are skipped; failures are silent, as nobody is waiting for them.
    public func prefetch<Value: Decodable & Sendable>(
        _ items: [(key: CacheKey, endpoint: Endpoint<Value>)], limit: Int = 8, concurrency: Int = 3
    ) async {
        var missing: [(key: CacheKey, endpoint: Endpoint<Value>)] = []
        for item in items where missing.count < limit {
            if await !stores.cache.contains(item.key), !missing.contains(where: { $0.key == item.key }) {
                missing.append(item)
            }
        }
        await withTaskGroup(of: Void.self) { group in
            var started = 0
            for item in missing {
                if started >= concurrency { await group.next() }
                group.addTask { _ = try? await self.fetch(item.key, item.endpoint) }
                started += 1
            }
        }
    }

    /// Publishes the cached snapshot (when nothing is shown yet), then the server's answer, or a
    /// failure that keeps the value already shown.
    public func load<Value: Decodable & Sendable>(
        _ key: CacheKey, _ endpoint: Endpoint<Value>, current: Loadable<Value>,
        publish: @MainActor @Sendable (Loadable<Value>) -> Void
    ) async {
        var shown = current.value
        if shown == nil, let snapshot = await cached(key, as: Value.self) {
            shown = snapshot.value
            await publish(.cached(snapshot.value, at: snapshot.checkedAt))
        }
        do {
            let snapshot = try await fetch(key, endpoint)
            await publish(.fresh(snapshot.value, at: snapshot.checkedAt))
        } catch {
            await publish(.failed(error, lastValue: shown))
        }
    }

    /// An uncached `GET`, for resources with no snapshot key (devices, settings).
    public func load<Value: Sendable>(
        _ endpoint: Endpoint<Value>, current: Loadable<Value>,
        publish: @MainActor @Sendable (Loadable<Value>) -> Void
    ) async {
        do {
            let value = try await client.send(endpoint)
            flushOutbox()
            await publish(.fresh(value, at: now()))
        } catch {
            await publish(.failed(error, lastValue: current.value))
        }
    }

    /// Sends a write. A connectivity failure (`APIError.queuesWrite`) queues it in the outbox
    /// under `label` ("Séance du 24 nov.") instead of throwing; any other failure throws, and the
    /// store reverts its optimistic value. The queued entry keeps the idempotency key the
    /// creating routes give their first try, so a replay after a lost answer creates nothing.
    ///
    /// Writes on one item keep their order behind the outbox: while an older write on the same
    /// item waits there, the app sends the queue first and queues the new write behind it when
    /// it cannot go; an extension, which never flushes, queues it at once. A write on another
    /// item goes out directly, whatever the queue holds.
    ///
    /// Only queued writes are ordered. A first try still in flight is not in the outbox, so a
    /// second write on the same item goes out at once, and if the first then times out it is
    /// replayed after the second (done then restore ends as done). A store that can send two
    /// writes on one item in a row waits for the first `send` to return before the second.
    public func send<Response: Sendable>(
        _ endpoint: Endpoint<Response>, label: String
    ) async throws(APIError) -> WriteResult<Response> {
        switch await queueAhead(of: endpoint.descriptor) {
        case .clear:
            break
        case .wait:
            return try await enqueue(endpoint, label: label)
        case .stopped(let error):
            throw error
        }
        do {
            let response = try await client.send(endpoint)
            flushOutbox()
            return .sent(response)
        } catch where error.queuesWrite {
            return try await enqueue(endpoint, label: label)
        }
    }

    private enum QueueAhead {
        case clear
        case wait
        case stopped(APIError)
    }

    private func queueAhead(of request: RequestDescriptor) async -> QueueAhead {
        let outbox = stores.outbox
        guard await outbox.hasPending(sameItemAs: request.path) else { return .clear }
        guard outbox.flushesHere else { return .wait }
        let result = await outbox.drain(using: client)
        if let error = result.stoppedBy, error.disposition == .stop { return .stopped(error) }
        return await outbox.hasPending(sameItemAs: request.path) ? .wait : .clear
    }

    private func enqueue<Response: Sendable>(
        _ endpoint: Endpoint<Response>, label: String
    ) async throws(APIError) -> WriteResult<Response> {
        do {
            return .queued(try await stores.outbox.enqueue(endpoint.descriptor, label: label, at: now()))
        } catch {
            throw .transport(description: "outbox: \(error)")
        }
    }

    /// "After any successful request" (ARCHITECTURE §5): the hub answers, so what waits in the
    /// outbox can go. Detached from the caller, which never waits for it. A no-op outside the
    /// app (`Outbox.flushesHere`).
    private func flushOutbox() {
        let outbox = stores.outbox
        guard outbox.flushesHere else { return }
        let client = client
        Task { await outbox.flushIfPending(using: client) }
    }
}
