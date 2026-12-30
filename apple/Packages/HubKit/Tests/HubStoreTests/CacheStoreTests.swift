import Foundation
import HubAPI
import HubCore
import HubFixtures
import Testing
@testable import HubStore

@Suite("CacheStore")
struct CacheStoreTests {
    let location = StorageLocation.temporary()

    @Test("A snapshot keeps the server's bytes, its ETag and when it was fetched")
    func roundTrip() async throws {
        let cache = CacheStore(location: location)
        let body = try Fixtures.data("reminders")
        try await cache.write(.reminders, body: body, etag: "W/\"abc\"", at: Fixtures.now)
        let snapshot = try #require(await cache.read(.reminders, as: RemindersResponse.self))
        #expect(snapshot.value == (try Fixtures.decode(RemindersResponse.self, from: "reminders")))
        #expect(snapshot.etag == "W/\"abc\"")
        #expect(snapshot.fetchedAt == Fixtures.now && snapshot.checkedAt == Fixtures.now)
        #expect(await cache.etag(.reminders) == "W/\"abc\"")

        let file = try Data(contentsOf: location.snapshots.appending(path: "reminders.json"))
        #expect(CacheStore.rawBody(of: file) == body, "the body is stored byte for byte")
    }

    @Test("A field this build does not know survives in the cache")
    func unknownFieldsKept() async throws {
        let cache = CacheStore(location: location)
        let body = Data(#"{"pro_groups": ["work"], "timezone": "Europe/Paris", "added_later": {"x": 1}}"#.utf8)
        try await cache.write(.guides, body: body, etag: nil)
        try await cache.markChecked(.guides)
        let file = try Data(contentsOf: location.snapshots.appending(path: "guides.json"))
        #expect(String(decoding: CacheStore.rawBody(of: file) ?? Data(), as: UTF8.self).contains("added_later"))
    }

    @Test("A 304 moves checked_at and keeps the body")
    func notModified() async throws {
        let cache = CacheStore(location: location)
        try await cache.write(.dev, body: try Fixtures.data("dev"), etag: "1", at: Fixtures.now)
        let later = Fixtures.now.addingTimeInterval(120)
        try await cache.markChecked(.dev, at: later)
        let snapshot = try #require(await cache.read(.dev, as: DevActivity.self))
        #expect(snapshot.fetchedAt == Fixtures.now)
        #expect(snapshot.checkedAt == later)
        #expect(snapshot.value.prs.count == 12)
    }

    @Test("A snapshot that no longer decodes is dropped")
    func undecodableDropped() async throws {
        let cache = CacheStore(location: location)
        try await cache.write(.tasks, body: Data(#"{"something": "else"}"#.utf8), etag: "1")
        #expect(await cache.read(.tasks, as: TasksResponse.self) == nil)
        #expect(await cache.contains(.tasks) == false)
        await #expect(throws: CacheError.notJSON) { try await cache.write(.tasks, body: Data("<html>".utf8), etag: nil) }
    }

    @Test("Keys never leave the snapshots folder")
    func safeKeys() {
        #expect(CacheKey.guide(id: "../../State/outbox").file == "guide-_._.._State_outbox")
        #expect(CacheKey.session(id: "3f2a9c1e-7b4d").file == "session-3f2a9c1e-7b4d")
        #expect(CacheKey.sessionMessages(id: "abc", page: 2).file == "session-abc-messages-2")
        #expect(CacheKey.logs(weekStart: LocalDay(year: 2026, month: 11, day: 23)).file == "logs-2026-11-23")
        #expect(CacheKey.overview(.all).file == "overview-all")
        #expect(CacheKey.knowledgeNote(id: ".hidden").file == "kb-note-_hidden")
    }

    @Test("Retention: logs 8 weeks, meals 30 days, unopened transcripts 30 days, lists kept")
    func retention() async throws {
        let cache = CacheStore(location: location)
        let now = Fixtures.now
        let body = Data("{}".utf8)
        let old = LocalDay(year: 2026, month: 9, day: 28)
        let recent = LocalDay(year: 2026, month: 10, day: 5)
        try await cache.write(.logs(weekStart: old), body: body, etag: nil)
        try await cache.write(.logs(weekStart: recent), body: body, etag: nil)
        try await cache.write(.meals(day: LocalDay(year: 2026, month: 10, day: 27)), body: body, etag: nil)
        try await cache.write(.meals(day: LocalDay(year: 2026, month: 10, day: 28)), body: body, etag: nil)
        try await cache.write(.session(id: "stale"), body: body, etag: nil)
        try await cache.write(.knowledgeNote(id: "fresh"), body: body, etag: nil)
        try await cache.write(.reminders, body: body, etag: nil)
        StoredFile.touch(location.snapshots.appending(path: "session-stale.json"), at: now.addingTimeInterval(-31 * 86_400))
        StoredFile.touch(location.snapshots.appending(path: "kb-note-fresh.json"), at: now.addingTimeInterval(-29 * 86_400))
        StoredFile.touch(location.snapshots.appending(path: "reminders.json"), at: now.addingTimeInterval(-90 * 86_400))

        let removed = await cache.applyRetention(now: now)
        #expect(Set(removed) == ["logs-2026-09-28", "meals-2026-10-27", "session-stale"])
        #expect(await cache.contains(.logs(weekStart: recent)))
        #expect(await cache.contains(.meals(day: LocalDay(year: 2026, month: 10, day: 28))))
        #expect(await cache.contains(.knowledgeNote(id: "fresh")))
        #expect(await cache.contains(.reminders))
    }

    @Test("Images, transcripts and fiches share the size cap, least recently used first")
    func sizeCap() async throws {
        var limits = CacheStore.Limits()
        limits.openedBytes = 2500
        let cache = CacheStore(location: location, limits: limits)
        let names = (0..<3).map { String(repeating: String($0), count: 64) + ".jpg" }
        for (offset, name) in names.enumerated() {
            try await cache.writeImage(name, data: Data(count: 1000))
            StoredFile.touch(location.images.appending(path: name), at: Fixtures.now.addingTimeInterval(Double(offset) * 60))
        }
        _ = await cache.image(names[0], at: Fixtures.now.addingTimeInterval(600))
        let removed = await cache.applyRetention(now: Fixtures.now.addingTimeInterval(700))
        #expect(removed == [names[1]])
        #expect(await cache.image(names[0]) != nil)
        #expect(await cache.image(names[2]) != nil)
    }

    @Test("A fiche's picture is kept under a name of its own, which moves with its revision")
    func notePictures() async throws {
        let cache = CacheStore(location: location)
        let client = MockHubClient(options: .demo)
        let images = ImageStore(cache: cache, client: client)
        let media = try #require(try await client.send(Routes.Knowledge.note("lentil-curry")).note.media?.first)
        let name = ImageStore.cacheName(for: media, note: "lentil-curry")
        #expect(CacheStore.isImageName(name))
        #expect(await cache.image(name) == nil)
        let data = try await images.data(for: media, note: "lentil-curry")
        #expect(await cache.image(name) == data)
        var changed = media
        changed.rev = "another"
        #expect(ImageStore.cacheName(for: changed, note: "lentil-curry") != name)
        #expect(ImageStore.cacheName(for: media, note: "rest-days") != name)
    }

    @Test("The assistant's face is read once, then served from the cache")
    func assistantFace() async throws {
        let cache = CacheStore(location: location)
        let client = MockHubClient(options: .preview)
        let images = ImageStore(cache: cache, client: client)
        let made = try #require(try await client.send(Routes.Identity.generateFace("a calm fox")).version)
        let data = try await images.data(for: made.image, kind: .assistantFace)
        #expect(await cache.image(made.image) == data)
        await client.setOffline(true)
        #expect(try await images.data(for: made.image, kind: .assistantFace) == data)
    }

    @Test("Image names are content hashes only")
    func imageNames() async {
        let cache = CacheStore(location: location)
        #expect(CacheStore.isImageName(String(repeating: "a", count: 64) + ".png"))
        #expect(!CacheStore.isImageName("../secret.png"))
        #expect(!CacheStore.isImageName("abc.jpg"))
        await #expect(throws: CacheError.badImageName) { try await cache.writeImage("x/../y.png", data: Data()) }
    }

    @Test("Removing everything empties the cache folder")
    func removeAll() async throws {
        let cache = CacheStore(location: location)
        try await cache.write(.dev, body: Data("{}".utf8), etag: nil)
        try await cache.writeImage(String(repeating: "b", count: 64) + ".jpg", data: Data([1]))
        await cache.removeAll()
        #expect(!FileManager.default.fileExists(atPath: location.cache.path))
    }
}
