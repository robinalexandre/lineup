import Foundation
import HubCore

// Animal translation (docs/hub-api.md §40): a fictional cat, trained on two contexts. The guess is
// always the context with the most recordings: the mock listens to nothing.

struct MockAnimalTranslation: Sendable {
    static let minPerContext = 3
    static let minContexts = 2

    var animal: String?
    var recordings: [AnimalRecording] = []
    var audio: [String: Data] = [:]

    static func demo(now: Date) -> MockAnimalTranslation {
        let sounds: [(String, String, Double)] = [
            ("at the door", "door-4.m4a", 1.4), ("before food", "bowl-3.m4a", 1.1), ("at the door", "door-3.m4a", 1.8),
            ("wants a cuddle", "sofa.m4a", 2.2), ("before food", "bowl-2.m4a", 0.9), ("at the door", "door-2.m4a", 1.3),
            ("before food", "bowl-1.m4a", 1.2), ("at the door", "door-1.m4a", 1.6),
        ]
        return MockAnimalTranslation(
            animal: "Miso",
            recordings: sounds.enumerated().map { index, sound in
                AnimalRecording(
                    id: String(format: "a%012x", sounds.count - index), context: sound.0, name: sound.1, seconds: sound.2,
                    addedAt: now.addingTimeInterval(-Double(index + 1) * 7 * 3600))
            })
    }

    var training: AnimalTraining {
        var contexts: [AnimalContext] = []
        for recording in recordings {
            if let index = contexts.firstIndex(where: { $0.context.lowercased() == recording.context.lowercased() }) {
                contexts[index].count += 1
            } else {
                contexts.append(AnimalContext(context: recording.context, count: 1, missing: 0))
            }
        }
        for index in contexts.indices { contexts[index].missing = max(0, Self.minPerContext - contexts[index].count) }
        contexts.sort { ($0.count, $1.context) > ($1.count, $0.context) }
        let unseen = max(0, Self.minContexts - contexts.count)
        let missing = (contexts.map(\.missing) + Array(repeating: Self.minPerContext, count: unseen)).sorted().prefix(Self.minContexts)
        return AnimalTraining(
            trained: contexts.filter(\.isReady).count >= Self.minContexts, recordings: recordings.count, contexts: contexts,
            minPerContext: Self.minPerContext, minContexts: Self.minContexts, missingRecordings: missing.reduce(0, +))
    }

    var page: AnimalTranslationPage { AnimalTranslationPage(animal: animal, training: training, recordings: recordings) }
}

extension MockServer {
    func animalTranslationRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, Self.shape(parts, words: ["animal-translation", "recordings", "audio", "interpret"])) {
        case ("GET", "animal-translation"):
            return .json(db.animalTranslation.page)

        case ("PUT", "animal-translation"):
            let name = try request.decode(Routes.AnimalTranslation.NameBody.self).animal?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (name?.count ?? 0) <= 40 else { throw .invalid(field: "animal", detail: "animal is at most 40 characters.") }
            db.animalTranslation.animal = name?.isEmpty == false ? name : nil
            return .json(db.animalTranslation.page)

        case ("POST", "animal-translation/recordings"):
            let body = try request.decode(Routes.AnimalTranslation.SoundBody.self)
            let context = try Self.animalContext(body.context)
            let audio = try Self.animalAudio(body.audio)
            let recording = AnimalRecording(
                id: "a\(db.nextHex(12))", context: context, name: body.name, seconds: 1.2, addedAt: db.clock.now)
            db.animalTranslation.recordings.insert(recording, at: 0)
            db.animalTranslation.audio[recording.id] = audio
            return .json(AnimalRecordingResponse(recording: recording, training: db.animalTranslation.training), status: 201)

        case ("PUT", "animal-translation/recordings/*"):
            guard let index = db.animalTranslation.recordings.firstIndex(where: { $0.id == parts[2] }) else { throw .notFound }
            db.animalTranslation.recordings[index].context = try Self.animalContext(
                request.decode(Routes.AnimalTranslation.ContextBody.self).context)
            return .json(
                AnimalRecordingResponse(recording: db.animalTranslation.recordings[index], training: db.animalTranslation.training))

        case ("DELETE", "animal-translation/recordings/*"):
            guard db.animalTranslation.recordings.contains(where: { $0.id == parts[2] }) else { throw .notFound }
            db.animalTranslation.recordings.removeAll { $0.id == parts[2] }
            return .noContent

        case ("GET", "animal-translation/recordings/*/audio"):
            guard let audio = db.animalTranslation.audio[parts[2]] else { throw .notFound }
            return MockResponse(status: 200, body: audio, contentType: "audio/wav")

        case ("POST", "animal-translation/interpret"):
            _ = try Self.animalAudio(request.decode(Routes.AnimalTranslation.SoundBody.self).audio)
            let training = db.animalTranslation.training
            guard training.trained else {
                throw .server(status: 409, code: "not_trained", detail: "Not trained yet: add recordings first.")
            }
            let known = training.contexts.filter(\.isReady)
            let total = Double(known.reduce(0) { $0 + $1.count })
            let ranking = known.map { AnimalRanking(context: $0.context, probability: Double($0.count) / total) }
            return .json(
                AnimalInterpretation(
                    guess: AnimalGuess(
                        context: ranking[0].context, confidence: ranking[0].probability,
                        level: ranking[0].probability >= 0.75 ? .high : ranking[0].probability >= 0.5 ? .medium : .low, ranking: ranking)))

        default:
            throw .notFound
        }
    }

    private static func animalContext(_ text: String?) throws(APIError) -> String {
        let context = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !context.isEmpty, context.count <= Routes.AnimalTranslation.contextLimit else {
            throw .invalid(field: "context", detail: "context is 1 to 40 characters.")
        }
        return context
    }

    private static func animalAudio(_ url: String) throws(APIError) -> Data {
        guard let comma = url.firstIndex(of: ","), let data = Data(base64Encoded: String(url[url.index(after: comma)...])), !data.isEmpty
        else { throw .invalid(field: "audio", detail: "audio is a base64 data URL.") }
        return data
    }
}
