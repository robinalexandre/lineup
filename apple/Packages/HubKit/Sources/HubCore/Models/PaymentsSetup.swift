import Foundation

// Payments set up step by step (hub-api.md §45.1), with the feature off: the hub makes the key
// that encrypts the card, and keeps the user's validation code once a first code proved their
// authenticator app holds it. That secret comes once and lives in the screen's memory only.

/// `GET /features/payments/setup`, `POST …/setup/key`, `PUT …/setup/code`.
public struct PaymentsSetupAnswer: Codable, Hashable, Sendable {
    public var setup: PaymentsSetup

    public init(setup: PaymentsSetup) {
        self.setup = setup
    }
}

public struct PaymentsSetup: Codable, Hashable, Sendable {
    /// False when the hub cannot encrypt a card.
    public var available: Bool
    public var browserSet: Bool
    public var keySet: Bool
    /// A validation code is set up: it is changed on the server only.
    public var codeSet: Bool
    /// Payments run now, with a code to ask for.
    public var running: Bool
    /// False when the user restarts the server by hand.
    public var restartAvailable: Bool

    public var isComplete: Bool { browserSet && keySet && codeSet }

    public init(
        available: Bool = true, browserSet: Bool = false, keySet: Bool = false, codeSet: Bool = false, running: Bool = false,
        restartAvailable: Bool = true
    ) {
        self.available = available
        self.browserSet = browserSet
        self.keySet = keySet
        self.codeSet = codeSet
        self.running = running
        self.restartAvailable = restartAvailable
    }

    enum CodingKeys: String, CodingKey {
        case available, running
        case browserSet = "browser_set"
        case keySet = "key_set"
        case codeSet = "code_set"
        case restartAvailable = "restart_available"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys, or fallback: Bool) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? fallback }
        available = flag(.available, or: true)
        browserSet = flag(.browserSet, or: false)
        keySet = flag(.keySet, or: false)
        codeSet = flag(.codeSet, or: false)
        running = flag(.running, or: false)
        restartAvailable = flag(.restartAvailable, or: true)
    }
}

/// `POST /features/payments/setup/code`.
public struct CodeEnrollmentAnswer: Codable, Sendable {
    public var enrollment: CodeEnrollment

    public init(enrollment: CodeEnrollment) {
        self.enrollment = enrollment
    }
}

/// The secret for the authenticator app. Printing it shows nothing.
public struct CodeEnrollment: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var uri: String
    public var secret: String

    public init(uri: String, secret: String) {
        self.uri = uri
        self.secret = secret
    }

    /// What an authenticator app opens; nil when the hub sent any other address.
    public var url: URL? {
        uri.hasPrefix("otpauth://totp/") ? URL(string: uri) : nil
    }

    public var description: String { "CodeEnrollment(•••)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// The body of `PUT /features/payments/setup/code`.
public struct FirstCode: Codable, Sendable {
    public var code: String

    public init(code: String) {
        self.code = code
    }
}
