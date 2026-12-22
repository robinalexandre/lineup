import Foundation

// The health profile (docs/hub-api.md §43): what the user says about themselves, the day's
// targets in force and what a formula suggests. Metric units; every field may be empty.

/// A value the app does not know (a newer hub) decodes as `.unknown`, shown as not filled in.
public enum ProfileSex: String, LenientEnum, CaseIterable {
    case female, male, unknown

    public static let unknownValue = ProfileSex.unknown
    public static let offered: [ProfileSex] = [.female, .male]
}

public enum ProfileActivity: String, LenientEnum, CaseIterable {
    case sedentary, light, moderate, high, unknown

    public static let unknownValue = ProfileActivity.unknown
    public static let offered: [ProfileActivity] = [.sedentary, .light, .moderate, .high]
}

public enum ProfileGoal: String, LenientEnum, CaseIterable {
    case lose, maintain, gain, unknown

    public static let unknownValue = ProfileGoal.unknown
    public static let offered: [ProfileGoal] = [.lose, .maintain, .gain]
}

public struct HealthProfile: Codable, Hashable, Sendable {
    public var weightKg: Double?
    public var heightCm: Double?
    public var birthYear: Int?
    public var sex: ProfileSex?
    public var activity: ProfileActivity?
    public var goal: ProfileGoal?
    public var goalWords: String?
    public var kcal: Band?
    public var proteinG: Band?
    /// `nil`: the hub's own setting applies.
    public var weightUnasked: Bool?

    public init(
        weightKg: Double? = nil, heightCm: Double? = nil, birthYear: Int? = nil, sex: ProfileSex? = nil,
        activity: ProfileActivity? = nil, goal: ProfileGoal? = nil, goalWords: String? = nil,
        kcal: Band? = nil, proteinG: Band? = nil, weightUnasked: Bool? = nil
    ) {
        self.weightKg = weightKg
        self.heightCm = heightCm
        self.birthYear = birthYear
        self.sex = sex
        self.activity = activity
        self.goal = goal
        self.goalWords = goalWords
        self.kcal = kcal
        self.proteinG = proteinG
        self.weightUnasked = weightUnasked
    }

    enum CodingKeys: String, CodingKey {
        case sex, activity, goal, kcal
        case weightKg = "weight_kg"
        case heightCm = "height_cm"
        case birthYear = "birth_year"
        case goalWords = "goal_words"
        case proteinG = "protein_g"
        case weightUnasked = "weight_unasked"
    }

    /// The fields that differ from `other`, as `PUT /health-profile` takes them: an emptied one is
    /// sent as `null`, one that did not change is not sent.
    public func changes(from other: HealthProfile) -> HealthProfilePatch {
        var patch = HealthProfilePatch()
        func add<T: Equatable>(_ key: CodingKeys, _ path: KeyPath<HealthProfile, T?>, _ value: (T) -> HealthProfilePatch.Value) {
            guard self[keyPath: path] != other[keyPath: path] else { return }
            patch.fields[key.rawValue] = self[keyPath: path].map(value) ?? .empty
        }
        add(.weightKg, \.weightKg) { .number($0) }
        add(.heightCm, \.heightCm) { .number($0) }
        add(.birthYear, \.birthYear) { .whole($0) }
        add(.sex, \.sex) { .text($0.rawValue) }
        add(.activity, \.activity) { .text($0.rawValue) }
        add(.goal, \.goal) { .text($0.rawValue) }
        add(.goalWords, \.goalWords) { .text($0) }
        add(.kcal, \.kcal) { .band($0) }
        add(.proteinG, \.proteinG) { .band($0) }
        add(.weightUnasked, \.weightUnasked) { .flag($0) }
        return patch
    }
}

public struct HealthProfilePatch: Encodable, Hashable, Sendable {
    public enum Value: Hashable, Sendable {
        case number(Double), whole(Int), text(String), flag(Bool), band(Band), empty
    }

    public var fields: [String: Value]

    public init(fields: [String: Value] = [:]) {
        self.fields = fields
    }

    public var isEmpty: Bool { fields.isEmpty }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        for (name, value) in fields {
            let key = Key(stringValue: name)
            switch value {
            case .number(let value): try c.encode(value, forKey: key)
            case .whole(let value): try c.encode(value, forKey: key)
            case .text(let value): try c.encode(value, forKey: key)
            case .flag(let value): try c.encode(value, forKey: key)
            case .band(let value): try c.encode(value, forKey: key)
            case .empty: try c.encodeNil(forKey: key)
            }
        }
    }
}

public struct HealthProfilePage: Codable, Hashable, Sendable {
    public struct Weight: Codable, Hashable, Sendable {
        public var value: Double?
        /// `measured` by a scale or Apple Health, `typed` by the user, or `nil`.
        public var source: String?

        public init(value: Double? = nil, source: String? = nil) {
            self.value = value
            self.source = source
        }

        public var isMeasured: Bool { source == "measured" }
    }

    public struct Target: Codable, Hashable, Sendable {
        public var band: Band
        public var source: String

        public init(band: Band, source: String) {
            self.band = band
            self.source = source
        }

        /// Set by the server's own settings, not by the user in the app.
        public var isFromServer: Bool { source == "server" }
    }

    public struct Targets: Codable, Hashable, Sendable {
        public var kcal: Target?
        public var proteinG: Target?

        public init(kcal: Target? = nil, proteinG: Target? = nil) {
            self.kcal = kcal
            self.proteinG = proteinG
        }

        enum CodingKeys: String, CodingKey {
            case kcal
            case proteinG = "protein_g"
        }
    }

    public struct Suggestion: Codable, Hashable, Sendable {
        public var kcal: Band?
        public var proteinG: Band?
        /// The names of the fields the calories still need.
        public var missing: [String]
        /// `minor`: nothing is suggested under 18. `underweight`: the figures keep the weight.
        public var held: String?

        public init(kcal: Band? = nil, proteinG: Band? = nil, missing: [String] = [], held: String? = nil) {
            self.kcal = kcal
            self.proteinG = proteinG
            self.missing = missing
            self.held = held
        }

        enum CodingKeys: String, CodingKey {
            case kcal, missing, held
            case proteinG = "protein_g"
        }
    }

    public var profile: HealthProfile
    public var weight: Weight
    public var targets: Targets
    public var suggested: Suggestion
    public var weightUnasked: Bool

    public init(
        profile: HealthProfile = HealthProfile(), weight: Weight = Weight(), targets: Targets = Targets(),
        suggested: Suggestion = Suggestion(), weightUnasked: Bool = true
    ) {
        self.profile = profile
        self.weight = weight
        self.targets = targets
        self.suggested = suggested
        self.weightUnasked = weightUnasked
    }

    enum CodingKeys: String, CodingKey {
        case profile, weight, targets, suggested
        case weightUnasked = "weight_unasked"
    }
}
