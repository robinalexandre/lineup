import Foundation

// Who the assistant is, set from the app (docs/hub-api.md §44): its name, its character and its
// face. The character and a picture's description are the user's own words: plain text only.

/// Where the character shown comes from.
public enum PersonaSource: String, LenientEnum {
    /// Written in the app.
    case app
    /// The hub's persona file, or nothing.
    case file
    case unknown

    public static var unknownValue: PersonaSource { .unknown }
}

/// One picture kept for the face. A new one is never the face before the user chooses it.
public struct FaceVersion: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// `<sha256>.jpg`, read at `/assistant/faces/<image>`.
    public var image: String
    /// What was asked for a generated picture; empty for an imported one.
    public var description: String
    /// Its portraits by expression (hub-api.md §44.1), each read as `image` is; empty for a
    /// version that is one picture, and from a hub before level 9.
    public var expressions: [String: String]

    public init(id: String, image: String, description: String = "", expressions: [String: String] = [:]) {
        self.id = id
        self.image = image
        self.description = description
        self.expressions = expressions
    }

    enum CodingKeys: String, CodingKey {
        case id, image, description, expressions
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        image = try c.decode(String.self, forKey: .image)
        guard Self.isImageName(image) else {
            throw DecodingError.dataCorruptedError(forKey: .image, in: c, debugDescription: "Not a face's file name.")
        }
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        expressions = Self.looks(try? c.decodeIfPresent([String: LooseString].self, forKey: .expressions))
    }

    /// The expressions whose value is a face's file name; anything else is left out alone.
    static func looks(_ raw: [String: LooseString]?) -> [String: String] {
        (raw ?? [:]).compactMapValues { look in look.text.flatMap { isImageName($0) ? $0 : nil } }
    }

    public static func isImageName(_ name: String) -> Bool {
        name.wholeMatch(of: /[0-9a-f]{64}\.jpg/) != nil
    }
}

/// A value that may be a string: one of another shape reads as none, never as a failure.
struct LooseString: Decodable {
    let text: String?

    init(from decoder: any Decoder) throws {
        text = try? decoder.singleValueContainer().decode(String.self)
    }
}

/// The expressions the hub can give a version, one picture each, each billed by the image
/// provider (hub-api.md §44.1).
public struct FaceExpressions: Codable, Hashable, Sendable {
    public var names: [String]
    public var available: Bool
    /// How an expression moves the face (`FaceMotion`); one absent from it stays still.
    public var motions: [String: String]
    /// Those the assistant added, oldest first; empty from a hub before level 10.
    public var custom: [CustomExpression]
    /// Whether the assistant may add one by itself; `nil` from a hub that cannot.
    public var auto: AutoExpressions?

    public init(
        names: [String] = [], available: Bool = false, motions: [String: String] = [:], custom: [CustomExpression] = [],
        auto: AutoExpressions? = nil
    ) {
        self.names = names
        self.available = available
        self.motions = motions
        self.custom = custom
        self.auto = auto
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        names = (try? c.decodeIfPresent([String].self, forKey: .names)) ?? []
        available = (try? c.decodeIfPresent(Bool.self, forKey: .available)) ?? false
        let moves = (try? c.decodeIfPresent([String: LooseString].self, forKey: .motions)) ?? [:]
        motions = moves.compactMapValues(\.text)
        custom = (try? c.decodeIfPresent([CustomExpression].self, forKey: .custom)) ?? []
        auto = try? c.decodeIfPresent(AutoExpressions.self, forKey: .auto)
    }
}

/// An expression the assistant added to its face (hub-api.md §44.1): a name of its own, the
/// few words it is drawn from and how it moves.
public struct CustomExpression: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var look: String
    public var motion: String

    public var id: String { name }

    public init(name: String, look: String = "", motion: String = "still") {
        self.name = name
        self.look = look
        self.motion = motion
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        look = (try? c.decodeIfPresent(String.self, forKey: .look)) ?? ""
        motion = (try? c.decodeIfPresent(String.self, forKey: .motion)) ?? "still"
    }
}

/// The user's switch for expressions the assistant adds by itself, and how many it may keep.
public struct AutoExpressions: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var limit: Int

    public init(enabled: Bool = false, limit: Int = 12) {
        self.enabled = enabled
        self.limit = limit
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        limit = (try? c.decodeIfPresent(Int.self, forKey: .limit)) ?? 12
    }
}

/// Whether the hub can make a picture, and with whose image provider: each one is billed there.
public struct FaceGeneration: Codable, Hashable, Sendable {
    public var available: Bool
    public var provider: String?
    public var descriptionLimit: Int

    public init(available: Bool = false, provider: String? = nil, descriptionLimit: Int = 500) {
        self.available = available
        self.provider = provider
        self.descriptionLimit = descriptionLimit
    }

    enum CodingKeys: String, CodingKey {
        case available, provider
        case descriptionLimit = "description_limit"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = (try? c.decodeIfPresent(Bool.self, forKey: .available)) ?? false
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        descriptionLimit = (try? c.decodeIfPresent(Int.self, forKey: .descriptionLimit)) ?? 500
    }
}

public struct AssistantIdentity: Codable, Hashable, Sendable {
    public var name: String
    /// Saved in the app: it wins over the hub's own setting until it is given back.
    public var nameSetHere: Bool
    public var nameLimit: Int
    public var persona: String
    public var personaSource: PersonaSource
    public var personaLimit: Int
    /// The chosen version's id; `nil` for the initial.
    public var face: String?
    /// Oldest first.
    public var versions: [FaceVersion]
    public var generation: FaceGeneration
    /// `nil` from a hub that makes no expressions (before level 9): nothing is offered then.
    public var expressions: FaceExpressions?
    /// The reports the hub writes by itself take a new name at its next start.
    public var restartNeeded: Bool

    public init(
        name: String, nameSetHere: Bool = false, nameLimit: Int = 40, persona: String = "", personaSource: PersonaSource = .file,
        personaLimit: Int = 8000, face: String? = nil, versions: [FaceVersion] = [], generation: FaceGeneration = FaceGeneration(),
        restartNeeded: Bool = false, expressions: FaceExpressions? = nil
    ) {
        self.expressions = expressions
        self.name = name
        self.nameSetHere = nameSetHere
        self.nameLimit = nameLimit
        self.persona = persona
        self.personaSource = personaSource
        self.personaLimit = personaLimit
        self.face = face
        self.versions = versions
        self.generation = generation
        self.restartNeeded = restartNeeded
    }

    enum CodingKeys: String, CodingKey {
        case name, persona, face, versions, generation, expressions
        case nameSetHere = "name_set_here"
        case nameLimit = "name_limit"
        case personaSource = "persona_source"
        case personaLimit = "persona_limit"
        case restartNeeded = "restart_needed"
    }

    /// Only the name is required; a version this build cannot read is left out alone.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        nameSetHere = (try? c.decodeIfPresent(Bool.self, forKey: .nameSetHere)) ?? false
        nameLimit = (try? c.decodeIfPresent(Int.self, forKey: .nameLimit)) ?? 40
        persona = (try? c.decodeIfPresent(String.self, forKey: .persona)) ?? ""
        personaSource = (try? c.decodeIfPresent(PersonaSource.self, forKey: .personaSource)) ?? .unknown
        personaLimit = (try? c.decodeIfPresent(Int.self, forKey: .personaLimit)) ?? 8000
        face = try? c.decodeIfPresent(String.self, forKey: .face)
        versions = ((try? c.decodeIfPresent([Readable].self, forKey: .versions)) ?? []).compactMap(\.version)
        generation = (try? c.decodeIfPresent(FaceGeneration.self, forKey: .generation)) ?? FaceGeneration()
        restartNeeded = (try? c.decodeIfPresent(Bool.self, forKey: .restartNeeded)) ?? false
        expressions = try? c.decodeIfPresent(FaceExpressions.self, forKey: .expressions)
    }

    private struct Readable: Decodable {
        let version: FaceVersion?

        init(from decoder: any Decoder) throws {
            version = try? FaceVersion(from: decoder)
        }
    }

    public func version(_ id: String?) -> FaceVersion? {
        versions.first { $0.id == id }
    }
}

public struct AssistantIdentityResponse: Codable, Hashable, Sendable {
    public var identity: AssistantIdentity
    /// The version just added, by an import or a generation.
    public var version: FaceVersion?

    public init(identity: AssistantIdentity, version: FaceVersion? = nil) {
        self.identity = identity
        self.version = version
    }
}

/// `PUT /assistant/identity`: a field left alone is not sent, one given back to the hub's own
/// settings is sent as `null`.
public struct AssistantIdentityPatch: Encodable, Hashable, Sendable {
    public enum Field: Hashable, Sendable {
        case kept
        case server
        case text(String)
    }

    public var name: Field
    public var persona: Field

    public init(name: Field = .kept, persona: Field = .kept) {
        self.name = name
        self.persona = persona
    }

    enum CodingKeys: String, CodingKey {
        case name, persona
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        for (key, field) in [(CodingKeys.name, name), (.persona, persona)] {
            switch field {
            case .kept: break
            case .server: try c.encodeNil(forKey: key)
            case .text(let text): try c.encode(text, forKey: key)
            }
        }
    }
}

/// The name and the character as they are being typed.
public struct AssistantIdentityDraft: Hashable, Sendable {
    public var name: String
    public var persona: String

    public init(_ identity: AssistantIdentity) {
        name = identity.name
        persona = identity.persona
    }

    /// What to send; `nil` while nothing changed or the name is empty.
    public func patch(from identity: AssistantIdentity) -> AssistantIdentityPatch? {
        let name = Self.trimmed(name)
        let persona = Self.trimmed(persona)
        guard !name.isEmpty, name != identity.name || persona != Self.trimmed(identity.persona) else { return nil }
        return AssistantIdentityPatch(
            name: name == identity.name ? .kept : .text(name),
            persona: persona == Self.trimmed(identity.persona) ? .kept : .text(persona))
    }

    /// Takes what the hub now says, except in a field with words not saved yet.
    public mutating func follow(from old: AssistantIdentity, to new: AssistantIdentity) {
        if name == old.name { name = new.name }
        if persona == old.persona { persona = new.persona }
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A picture of the user's own, as `POST /assistant/face/versions` takes it.
public struct FaceUpload: Hashable, Sendable {
    public static let maxBytes = 12 * 1024 * 1024
    /// The short side of a picture drawn again before it is sent: the hub keeps 768 pixels.
    public static let shortSide = 1024

    public var mimeType: String
    public var data: Data

    public init(mimeType: String, data: Data) {
        self.mimeType = mimeType
        self.data = data
    }

    public var dataURL: String { "data:\(mimeType);base64,\(data.base64EncodedString())" }

    /// A PNG or a WebP the hub takes as it is, so what is transparent in it stays so. Anything
    /// else (a photo and its position, a HEIC, a file too big) is drawn again as a JPEG first.
    public init?(asIs data: Data) {
        guard data.count <= Self.maxBytes, let type = Self.transparentType(of: data) else { return nil }
        self.init(mimeType: type, data: data)
    }

    private static func transparentType(of data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "image/png" }
        if head.count == 12, head.starts(with: Array("RIFF".utf8)), head[8...].elementsEqual("WEBP".utf8) { return "image/webp" }
        return nil
    }

    /// The long side to draw a picture at so that its short side is `shortSide`, never larger
    /// than it is.
    public static func longSide(width: Double, height: Double) -> Double {
        let long = max(width, height)
        let short = max(min(width, height), 1)
        return (long * min(1, Double(shortSide) / short)).rounded(.up)
    }
}

extension HubAbout {
    /// The assistant's name, character and face are set from the app on this hub (docs/compat.md, level 8).
    public var changesIdentity: Bool { level >= 8 }
}
