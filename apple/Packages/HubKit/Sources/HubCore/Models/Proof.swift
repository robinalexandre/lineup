import Foundation

// The user's proof on the card of the action itself (docs/hub-api.md §2.12, §20.5): a code, or a
// signature by a key of this device that Face ID or Touch ID unlocks.

/// The cards this app can draw, named to a hub that lists `proof_cards`; an older hub refuses
/// the field, so it is left out there.
public enum ChatCards {
    public static let proof = ["proof"]
}

public enum ChatProofKind: String, LenientEnum, CaseIterable {
    case door, car, transfer, unknown

    public static let unknownValue = ChatProofKind.unknown
}

/// What a card that needs the user's proof shows. `text` is plain text with its line breaks, and
/// `action` names the button.
public struct ChatProof: Codable, Hashable, Sendable {
    public var kind: ChatProofKind
    public var action: String
    public var text: String
    public var expiresAt: Date

    public init(kind: ChatProofKind, action: String, text: String, expiresAt: Date) {
        self.kind = kind
        self.action = action
        self.text = text
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case kind, action, text
        case expiresAt = "expires_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(ChatProofKind.self, forKey: .kind)) ?? .unknown
        action = try c.decode(String.self, forKey: .action)
        text = try c.decode(String.self, forKey: .text)
        expiresAt = try c.decode(Date.self, forKey: .expiresAt)
        if action.isEmpty || text.isEmpty {
            throw DecodingError.dataCorruptedError(forKey: .text, in: c, debugDescription: "nothing to show")
        }
    }
}

/// `proof` of an item or a proposal.
struct ProofFields {
    /// `nil` when absent or of a shape this build does not read.
    var proof: ChatProof?
    /// A `proof` was there, read or not: the action never runs without one.
    var needsProof: Bool

    enum Keys: String, CodingKey { case proof }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        needsProof = c.contains(.proof) && (try? c.decodeNil(forKey: .proof)) != true
        proof = needsProof ? (try? c.decode(ChatProof.self, forKey: .proof)) : nil
    }
}

/// What to type: the authenticator's digits, or these letters of the secret phrase (from 1).
public struct ProofQuestion: Codable, Hashable, Sendable {
    public var authenticator: Bool
    public var letters: [Int]
    /// When the letters are no longer asked; `nil` without letters.
    public var expiresAt: Date?

    public init(authenticator: Bool, letters: [Int] = [], expiresAt: Date? = nil) {
        self.authenticator = authenticator
        self.letters = letters
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case authenticator, letters
        case expiresAt = "expires_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        authenticator = try c.decodeIfPresent(Bool.self, forKey: .authenticator) ?? false
        letters = try c.decodeIfPresent([Int].self, forKey: .letters) ?? []
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
    }
}

/// What the device's key signs, once, for two minutes.
public struct ProofChallenge: Codable, Hashable, Sendable {
    public var challenge: String
    public var expiresAt: Date

    public init(challenge: String, expiresAt: Date) {
        self.challenge = challenge
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case challenge
        case expiresAt = "expires_at"
    }
}

/// `POST /chat/proposals/proof` answers one of them; `POST /proof/device/options`, both.
public struct ProofOptions: Codable, Hashable, Sendable {
    public var question: ProofQuestion?
    public var device: ProofChallenge?

    public init(question: ProofQuestion? = nil, device: ProofChallenge? = nil) {
        self.question = question
        self.device = device
    }
}

/// `POST /chat/proposals/proof`.
public struct ProofRequest: Codable, Hashable, Sendable {
    public enum Way: String, Codable, Hashable, Sendable {
        case code, device
    }

    public var thread: String
    public var number: Int
    public var rev: String
    public var way: Way

    public init(thread: String = ChatThread.lineup, number: Int, rev: String, way: Way) {
        self.thread = thread
        self.number = number
        self.rev = rev
        self.way = way
    }
}

/// The proof sent with one approval. Printing it, or anything that holds it, shows no secret.
public enum ChatProofAnswer: Codable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    case code(String)
    case signature(String)

    public static let codeLimit = 64

    /// What was typed, trimmed; `nil` when there is nothing to send.
    public init?(typed: String) {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self = .code(String(trimmed.prefix(Self.codeLimit)))
    }

    public var isCode: Bool {
        if case .code = self { return true }
        return false
    }

    public var description: String { isCode ? "code(•••)" : "signature(•••)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }

    enum CodingKeys: String, CodingKey {
        case code, signature
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let code = try c.decodeIfPresent(String.self, forKey: .code) {
            self = .code(code)
        } else {
            self = .signature(try c.decode(String.self, forKey: .signature))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .code(let code): try c.encode(code, forKey: .code)
        case .signature(let signature): try c.encode(signature, forKey: .signature)
        }
    }
}

/// `GET /proof`: this device's key on the hub.
public struct ProofDeviceStatus: Codable, Hashable, Sendable {
    /// This device may enrol a key: a native app paired with a trusted code.
    public var available: Bool
    public var enrolled: Bool
    public var createdAt: Date?
    public var lastUsedAt: Date?

    public init(available: Bool, enrolled: Bool, createdAt: Date? = nil, lastUsedAt: Date? = nil) {
        self.available = available
        self.enrolled = enrolled
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }

    enum CodingKeys: String, CodingKey {
        case available, enrolled
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? false
        enrolled = try c.decodeIfPresent(Bool.self, forKey: .enrolled) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        lastUsedAt = try c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
    }
}

public struct ProofStatusResponse: Codable, Hashable, Sendable {
    public var device: ProofDeviceStatus

    public init(device: ProofDeviceStatus) { self.device = device }
}

/// `PUT /proof/device`. Printing it shows no secret.
public struct ProofEnrollment: Codable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var publicKey: String
    public var signature: String
    public var code: String

    public init(publicKey: String, signature: String, code: String) {
        self.publicKey = publicKey
        self.signature = signature
        self.code = code
    }

    enum CodingKeys: String, CodingKey {
        case signature, code
        case publicKey = "public_key"
    }

    public var description: String { "ProofEnrollment(•••)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// The exact text a device signs (§2.12): `hub_proof.py` rebuilds it to check the signature.
public enum ProofMessage {
    static let cardVersion = "lineup-proof-v1"
    static let enrollVersion = "lineup-proof-enroll-v1"

    public static func card(challenge: String, device: String, thread: String, number: Int, rev: String) -> Data {
        Data([cardVersion, challenge, device, thread, String(number), rev].joined(separator: "\n").utf8)
    }

    public static func enroll(challenge: String, device: String) -> Data {
        Data([enrollVersion, challenge, device].joined(separator: "\n").utf8)
    }
}

extension Data {
    /// Base64url without padding, as the hub reads keys and signatures.
    public var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public init?(base64URL text: String) {
        let standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: standard + String(repeating: "=", count: (4 - standard.count % 4) % 4))
    }
}
