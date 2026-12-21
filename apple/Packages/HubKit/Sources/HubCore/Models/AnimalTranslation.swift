import Foundation

// Animal translation, under test (docs/hub-api.md §40, feature `animal_translation`): one animal's
// sounds learned from the user's recordings, and a guess for a new one.

/// A recording kept for the training, with the context it was made in.
public struct AnimalRecording: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var context: String
    public var name: String?
    public var seconds: Double
    public var addedAt: Date?

    public init(id: String, context: String, name: String? = nil, seconds: Double = 0, addedAt: Date? = nil) {
        self.id = id
        self.context = context
        self.name = name
        self.seconds = seconds
        self.addedAt = addedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        context = try c.decode(String.self, forKey: .context)
        name = c.lenient(String.self, .name)
        seconds = c.lenient(Double.self, .seconds) ?? 0
        addedAt = c.lenient(Date.self, .addedAt)
    }

    enum CodingKeys: String, CodingKey {
        case id, context, name, seconds
        case addedAt = "added_at"
    }
}

/// How many recordings a context has, and how many it still needs.
public struct AnimalContext: Codable, Hashable, Sendable, Identifiable {
    public var context: String
    public var count: Int
    public var missing: Int

    public var id: String { context }
    public var isReady: Bool { missing == 0 }

    public init(context: String, count: Int, missing: Int) {
        self.context = context
        self.count = count
        self.missing = missing
    }
}

/// Where the training stands: no guess before `minContexts` contexts have `minPerContext` recordings.
public struct AnimalTraining: Codable, Hashable, Sendable {
    public var trained: Bool
    public var recordings: Int
    public var contexts: [AnimalContext]
    public var minPerContext: Int
    public var minContexts: Int
    /// The least to add before the first guess.
    public var missingRecordings: Int

    public init(
        trained: Bool = false, recordings: Int = 0, contexts: [AnimalContext] = [], minPerContext: Int = 3, minContexts: Int = 2,
        missingRecordings: Int = 0
    ) {
        self.trained = trained
        self.recordings = recordings
        self.contexts = contexts
        self.minPerContext = minPerContext
        self.minContexts = minContexts
        self.missingRecordings = missingRecordings
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trained = c.lenient(Bool.self, .trained) ?? false
        recordings = c.lenient(Int.self, .recordings) ?? 0
        contexts = c.lenientList(AnimalContext.self, .contexts)
        minPerContext = c.lenient(Int.self, .minPerContext) ?? 3
        minContexts = c.lenient(Int.self, .minContexts) ?? 2
        missingRecordings = c.lenient(Int.self, .missingRecordings) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case trained, recordings, contexts
        case minPerContext = "min_per_context"
        case minContexts = "min_contexts"
        case missingRecordings = "missing_recordings"
    }
}

/// `GET /animal-translation`.
public struct AnimalTranslationPage: Codable, Hashable, Sendable {
    public var animal: String?
    public var training: AnimalTraining
    /// Newest first.
    public var recordings: [AnimalRecording]

    public init(animal: String? = nil, training: AnimalTraining = AnimalTraining(), recordings: [AnimalRecording] = []) {
        self.animal = animal
        self.training = training
        self.recordings = recordings
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        animal = c.lenient(String.self, .animal)
        training = try c.decode(AnimalTraining.self, forKey: .training)
        recordings = c.lenientList(AnimalRecording.self, .recordings)
    }

    enum CodingKeys: String, CodingKey {
        case animal, training, recordings
    }
}

/// A level a later hub adds is read as `low`: a guess is never shown surer than it is.
public enum AnimalGuessLevel: String, LenientEnum, CaseIterable {
    case high, medium, low

    public static let unknownValue = AnimalGuessLevel.low
}

public struct AnimalRanking: Codable, Hashable, Sendable, Identifiable {
    public var context: String
    public var probability: Double

    public var id: String { context }

    public init(context: String, probability: Double) {
        self.context = context
        self.probability = probability
    }
}

/// The likeliest context for a sound: a supposition, never a translation.
public struct AnimalGuess: Codable, Hashable, Sendable {
    public var context: String
    public var confidence: Double
    public var level: AnimalGuessLevel
    /// `false` when the sound is unlike anything learned.
    public var familiar: Bool
    /// Every context learned, the likeliest first.
    public var ranking: [AnimalRanking]

    public init(context: String, confidence: Double, level: AnimalGuessLevel, familiar: Bool = true, ranking: [AnimalRanking] = []) {
        self.context = context
        self.confidence = confidence
        self.level = level
        self.familiar = familiar
        self.ranking = ranking
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        context = try c.decode(String.self, forKey: .context)
        confidence = c.lenient(Double.self, .confidence) ?? 0
        level = c.lenient(AnimalGuessLevel.self, .level) ?? .low
        familiar = c.lenient(Bool.self, .familiar) ?? true
        ranking = c.lenientList(AnimalRanking.self, .ranking)
    }

    enum CodingKeys: String, CodingKey {
        case context, confidence, level, familiar, ranking
    }
}

public struct AnimalInterpretation: Codable, Hashable, Sendable {
    public var guess: AnimalGuess

    public init(guess: AnimalGuess) {
        self.guess = guess
    }
}

/// The answer to a recording added or put under another context.
public struct AnimalRecordingResponse: Codable, Hashable, Sendable {
    public var recording: AnimalRecording
    public var training: AnimalTraining

    public init(recording: AnimalRecording, training: AnimalTraining) {
        self.recording = recording
        self.training = training
    }
}

/// A sound as it is sent: its bytes in a base64 data URL.
public struct AnimalSound: Hashable, Sendable {
    /// What the hub takes, decoded.
    public static let maxBytes = 12 * 1024 * 1024

    public var data: Data
    public var mimetype: String
    public var name: String?

    public init(data: Data, mimetype: String, name: String? = nil) {
        self.data = data
        self.mimetype = mimetype
        self.name = name
    }

    public var dataURL: String { "data:\(mimetype);base64,\(data.base64EncodedString())" }

    /// 16-bit mono little-endian samples as a WAV file.
    public static func wav(pcm: Data, rate: Int) -> Data {
        var file = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) }
        }
        file.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + pcm.count))
        file.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(rate))
        append(UInt32(rate * 2))
        append(UInt16(2))
        append(UInt16(16))
        file.append(contentsOf: "data".utf8)
        append(UInt32(pcm.count))
        file.append(pcm)
        return file
    }
}

extension KeyedDecodingContainer {
    fileprivate func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    fileprivate func lenientList<T: Decodable>(_ type: T.Type, _ key: Key) -> [T] {
        ((try? decodeIfPresent([AnimalLenientItem<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
}

private struct AnimalLenientItem<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}
