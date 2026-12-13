import Foundation
import HubAPI
import HubCore
import Testing
@testable import HubStore

// The local usage record (docs/hub-api.md §35): names and durations only, batched, never retried.

@Suite("Usage tracker")
@MainActor
struct UsageTrackerTests {
    /// What the hub's allow-list takes of an event (usage_analytics.py).
    static let allowedKeys: Set<String> = ["kind", "name", "at", "id", "ms", "target"]

    func tracker(offered: Bool = true, delay: Duration = .seconds(60)) -> (UsageTracker, MockHubClient, Offer) {
        var options = MockOptions.fixed
        options.latency = .zero
        let client = MockHubClient(options: options)
        let offer = Offer(offered)
        let tracker = UsageTracker(client: client, isOffered: { offer.value }, delay: delay)
        return (tracker, client, offer)
    }

    final class Offer {
        var value: Bool
        init(_ value: Bool) { self.value = value }
    }

    func posts(_ client: MockHubClient) async -> [MockServer.RecordedRequest] {
        await client.recordedRequests().filter { $0.method == "POST" && $0.path == "/usage/events" }
    }

    /// Up to two seconds for the batch the tracker sends by itself.
    func waitForPost(_ client: MockHubClient) async throws {
        var tries = 0
        while await posts(client).isEmpty, tries < 100 {
            try await Task.sleep(for: .milliseconds(20))
            tries += 1
        }
    }

    func sentEvents(_ client: MockHubClient) async throws -> [[String: Any]] {
        var events: [[String: Any]] = []
        for post in await posts(client) {
            let body = try #require(post.body)
            let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            events += try #require(object["events"] as? [[String: Any]])
        }
        return events
    }

    @Test("A name is a slug: camel case becomes snake case, a phrase or an id is dropped")
    func slugs() {
        #expect(UsageName.slug("sessions") == "sessions")
        #expect(UsageName.slug("dev.pullRequestFiles") == "dev.pull_request_files")
        #expect(UsageName.slug("needs-you") == "needs_you")
        #expect(UsageName.slug("api.sessions") == "api.sessions")
        #expect(UsageName.slug("Rappel « Pain »") == nil)
        #expect(UsageName.slug("hello world") == nil)
        #expect(UsageName.slug("sam@example.com") == nil)
        #expect(UsageName.slug("https://example.com/pr/12") == nil)
        #expect(UsageName.slug("1password") == nil)
        #expect(UsageName.slug("é") == nil)
        #expect(UsageName.slug("") == nil)
        #expect(UsageName.slug(String(repeating: "a", count: 41)) == nil)
        #expect(UsageName.slug(String(repeating: "a", count: 40)) != nil)
    }

    @Test("Nothing is kept or sent while the hub does not list the feature")
    func unlisted() async {
        let (tracker, client, _) = tracker(offered: false)
        tracker.screenOpened("sessions")
        tracker.actionUsed("reminder.done")
        await tracker.flush()
        #expect(tracker.pending.isEmpty)
        #expect(await posts(client).isEmpty)
    }

    @Test("One flush sends one batch of names, durations and targets, and nothing else")
    func batch() async throws {
        let (tracker, client, _) = tracker()
        tracker.screenOpened("sessions.list")
        tracker.actionUsed("reminder.done")
        tracker.slowLoad(name: "api.sessions", ms: 2300)
        tracker.notificationOpened(kind: "pr.attention", target: "dev.pull_request")
        await tracker.flush()

        #expect(await posts(client).count == 1)
        let events = try await sentEvents(client)
        #expect(events.map { $0["kind"] as? String } == ["screen_opened", "action_used", "slow_load", "notification_opened"])
        #expect(events.map { $0["name"] as? String } == ["sessions.list", "reminder.done", "api.sessions", "pr.attention"])
        #expect(events[2]["ms"] as? Int == 2300)
        #expect(events[3]["target"] as? String == "dev.pull_request")
        for event in events {
            #expect(Set(event.keys).isSubset(of: Self.allowedKeys), "only the hub's allow-listed fields go out")
            #expect(event["id"] is String)
        }
        #expect(tracker.pending.isEmpty)
    }

    @Test("A load quicker than the slow threshold is not an event")
    func quickLoads() {
        let (tracker, _, _) = tracker()
        tracker.slowLoad(name: "api.sessions", ms: UsageTracker.slowMs - 1)
        #expect(tracker.pending.isEmpty)
        tracker.slowLoad(name: "api.sessions", ms: UsageTracker.slowMs)
        #expect(tracker.pending.count == 1)
    }

    @Test("A duration is kept within the hub's bound")
    func longLoads() {
        let (tracker, _, _) = tracker()
        tracker.slowLoad(name: "api.sessions", ms: 10_000_000)
        #expect(tracker.pending.first?.ms == UsageTracker.maxMs)
    }

    @Test("Text that is not a name never joins the queue")
    func noFreeText() {
        let (tracker, _, _) = tracker()
        tracker.screenOpened("Rappel « Pain »")
        tracker.actionUsed("Merge feat/analytics into main")
        tracker.notificationOpened(kind: "pr.attention", target: "A message from Sam")
        tracker.notificationOpened(kind: "Re: your invoice", target: "dev")
        #expect(tracker.pending.isEmpty)
    }

    @Test("The twentieth event sends the batch without waiting")
    func countFlush() async throws {
        let (tracker, client, _) = tracker()
        for index in 0..<UsageTracker.flushCount { tracker.screenOpened("screen\(index)") }
        try await waitForPost(client)
        #expect(await posts(client).count == 1)
        #expect(try await sentEvents(client).count == UsageTracker.flushCount)
    }

    @Test("The first event arms a short delay, after which the batch goes by itself")
    func debounced() async throws {
        let (tracker, client, _) = tracker(delay: .milliseconds(30))
        tracker.screenOpened("today")
        tracker.screenOpened("sessions")
        #expect(await posts(client).isEmpty)
        try await waitForPost(client)
        #expect(await posts(client).count == 1)
        #expect(try await sentEvents(client).count == 2)
    }

    @Test("A failed post is dropped and never tried again")
    func noRetry() async {
        let (tracker, client, _) = tracker()
        await client.fail("POST /usage/events", with: .offline)
        tracker.screenOpened("today")
        await tracker.flush()
        await tracker.flush()
        #expect(await posts(client).count == 1)
        #expect(tracker.pending.isEmpty)
        #expect(!tracker.isOff, "an offline hub is not a hub that switched it off")
    }

    @Test("A 404 means switched off: everything stops until the hub lists the feature again")
    func switchedOff() async {
        let (tracker, client, offer) = tracker()
        await client.fail("POST /usage/events", with: .notFound)
        tracker.screenOpened("today")
        await tracker.flush()
        #expect(tracker.isOff)
        tracker.screenOpened("sessions")
        await tracker.flush()
        #expect(tracker.pending.isEmpty)
        #expect(await posts(client).count == 1)

        // The hub stops listing it, then lists it again: the tracker starts afresh.
        offer.value = false
        tracker.screenOpened("today")
        offer.value = true
        tracker.screenOpened("today")
        #expect(!tracker.isOff)
        #expect(tracker.pending.count == 1)
    }

    @Test("A write named by the optimistic helper counts as an action; one without a name does not")
    func optimisticActions() async throws {
        var options = MockOptions.fixed
        options.latency = .zero
        let client = MockHubClient(options: options)
        let offer = Offer(true)
        let tracker = UsageTracker(client: client, isOffered: { offer.value })
        let stores = HubStores(location: .temporary(), keychain: KeychainStore(storage: MemorySecretStorage()))
        let repository = Repository(client: client, stores: stores, usage: tracker)
        let reminder = try #require(try await repository.client.send(Routes.Reminders.list()).reminders.first)

        _ = await repository.mutate("Rappel", Routes.Reminders.done(reminder.id), apply: {}, rollback: {})
        #expect(tracker.pending.isEmpty)
        _ = await repository.mutate("Rappel", Routes.Reminders.done(reminder.id), action: "reminder.done", apply: {}, rollback: {})
        #expect(tracker.pending.map(\.name) == ["reminder.done"])
        #expect(tracker.pending.first?.kind == .actionUsed)
    }

    @Test("The timing client names a load after its resource, never an id, and skips the usage routes")
    func timingNames() {
        #expect(UsageTimingClient.name(ofPath: "/sessions") == "api.sessions")
        #expect(UsageTimingClient.name(ofPath: "/sessions/abc123/messages") == "api.sessions")
        #expect(UsageTimingClient.name(ofPath: "/needs-you") == "api.needs_you")
        #expect(UsageTimingClient.name(ofPath: "/usage/summary") == nil)
        #expect(UsageTimingClient.name(ofPath: "/usage/events") == nil)
        #expect(UsageTimingClient.name(ofPath: "/") == nil)
    }
}
