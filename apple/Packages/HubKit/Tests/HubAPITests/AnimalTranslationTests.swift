import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Animal translation (hub-api.md §40)")
struct AnimalTranslationTests {
    private static let sound = AnimalSound(
        data: AnimalSound.wav(pcm: Data(repeating: 1, count: 64_000), rate: 16_000), mimetype: "audio/wav", name: "door.m4a")

    @Test("The page reads the training and the recordings; one bad item costs only itself")
    func page() throws {
        let json = #"""
            {"beta": true, "animal": null, "decoders": [], "later": 1,
             "training": {"trained": false, "recordings": 4, "ready_contexts": 1, "min_per_context": 3, "min_contexts": 2,
                          "missing_recordings": 2,
                          "contexts": [{"context": "before food", "count": 3, "missing": 0}, {"context": 7},
                                       {"context": "at the door", "count": 1, "missing": 2}]},
             "recordings": [{"id": "a1", "context": "before food", "name": null, "kind": "wav", "media_type": "audio/wav",
                             "seconds": 1.2, "added_at": "2026-12-20T10:00:00Z"}, {"context": "no id"}]}
            """#
        let page = try HubJSON.decode(AnimalTranslationPage.self, from: Data(json.utf8))
        #expect(page.animal == nil && page.recordings.map(\.id) == ["a1"] && page.recordings.first?.addedAt != nil)
        #expect(page.training.contexts.map(\.context) == ["before food", "at the door"])
        #expect(page.training.contexts.map(\.isReady) == [true, false] && page.training.missingRecordings == 2)
    }

    @Test("A level this app does not know is the least sure one")
    func unknownLevel() throws {
        let json = #"{"guess": {"context": "at the door", "confidence": 0.9, "level": "certain"}, "seconds": 1.0}"#
        let guess = try HubJSON.decode(AnimalInterpretation.self, from: Data(json.utf8)).guess
        #expect(guess.level == .low && guess.familiar && guess.ranking.isEmpty)
    }

    @Test("Sounds go as a data URL; only one that is kept has an idempotency key")
    func requests() throws {
        let add = Routes.AnimalTranslation.add(Self.sound, context: "at the door")
        #expect(add.method == .post && add.path == "/animal-translation/recordings" && add.idempotencyKey != nil)
        let sent = try #require(add.body)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: String])
        #expect(body["context"] == "at the door" && body["name"] == "door.m4a")
        #expect(body["audio"]?.hasPrefix("data:audio/wav;base64,UklGR") == true)
        #expect(Routes.AnimalTranslation.interpret(Self.sound).idempotencyKey == nil)
        #expect(Routes.AnimalTranslation.audio("a/b").path == "/animal-translation/recordings/a%2Fb/audio")
        #expect(String(decoding: try #require(Routes.AnimalTranslation.name(nil).body), as: UTF8.self) == #"{"animal":null}"#)
    }

    @Test("The WAV header says what follows it")
    func wav() {
        let file = AnimalSound.wav(pcm: Data([1, 0, 2, 0]), rate: 16_000)
        #expect(file.count == 48 && file.prefix(4) == Data("RIFF".utf8) && file[8..<16] == Data("WAVEfmt ".utf8))
        #expect(file[4..<8] == Data([40, 0, 0, 0]) && file[24..<28] == Data([0x80, 0x3E, 0, 0]))
        #expect(file[40..<44] == Data([4, 0, 0, 0]) && file.suffix(4) == Data([1, 0, 2, 0]))
    }

    @Test("The mock teaches, interprets, re-tags and forgets, and wants its training first")
    func mock() async throws {
        let mock = MockHubClient()
        let page = try await mock.send(Routes.AnimalTranslation.page())
        #expect(page.training.trained && page.recordings.count == 8)

        let added = try await mock.send(Routes.AnimalTranslation.add(Self.sound, context: "litter box"))
        #expect(added.training.recordings == 9)
        #expect(try await mock.send(Routes.AnimalTranslation.audio(added.recording.id)) == Self.sound.data)
        let changed = try await mock.send(Routes.AnimalTranslation.relabel(added.recording.id, context: "before food"))
        #expect(changed.recording.context == "before food")
        #expect(try await mock.send(Routes.AnimalTranslation.interpret(Self.sound)).guess.context == "at the door")

        for recording in try await mock.send(Routes.AnimalTranslation.page()).recordings where recording.context != "at the door" {
            _ = try await mock.send(Routes.AnimalTranslation.delete(recording.id))
        }
        let left = try await mock.send(Routes.AnimalTranslation.page()).training
        #expect(!left.trained && left.missingRecordings == 3)
        await #expect(throws: APIError.self) { _ = try await mock.send(Routes.AnimalTranslation.interpret(Self.sound)) }
    }
}
