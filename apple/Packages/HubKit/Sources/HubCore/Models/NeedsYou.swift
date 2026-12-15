import Foundation

// Today's one "Needs you" inbox (hub-api.md §5.1, feature `needs_you`): what was opened, read
// on every device, and the mutes and sounds every device shares.

/// `POST /overview/seen`: the rows of "À traiter" the user opened, each at the version shown.
public struct SeenRequest: Codable, Hashable, Sendable {
    public struct Item: Codable, Hashable, Sendable {
        public var kind: String
        public var id: String
        public var version: String
        /// Marked handled (`needs_you_handled`): the row leaves Today until something new
        /// happens on it. Left out of the body when not set, so an older hub never sees it.
        public var handled: Bool?

        public init(kind: String, id: String, version: String, handled: Bool? = nil) {
            self.kind = kind
            self.id = id
            self.version = version
            self.handled = handled
        }
    }

    public var items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    /// The rows that carry a version (from a hub with "Needs you"), at most the hub's 100;
    /// `handled` marks them handled, not only opened.
    public init(_ rows: [AttentionItem], handled: Bool = false) {
        items = rows.prefix(100).compactMap { row in
            row.version.map { Item(kind: row.kind.rawValue, id: row.itemID, version: $0, handled: handled ? true : nil) }
        }
    }
}

public struct SeenResponse: Codable, Hashable, Sendable {
    /// `kind:id` of each row recorded.
    public var seen: [String]

    public init(seen: [String] = []) {
        self.seen = seen
    }
}

/// A push category's sound: the system's, or none (the banner shows, silently).
public enum NotificationSound: String, LenientEnum, CaseIterable {
    case `default`
    case none

    public static let unknownValue = NotificationSound.default
}

/// `GET /needs-you/settings`: the repositories and computers whose pushes stop (their rows stay
/// in Today), and a sound per push category.
public struct NeedsYouSettings: Codable, Hashable, Sendable {
    public var mutedRepos: [String]
    public var mutedMachines: [String]
    /// Every push category of §11.1 (`pr_attention`, `session_prompt`…) and its sound.
    public var sounds: [String: NotificationSound]
    public var soundChoices: [NotificationSound]

    public init(
        mutedRepos: [String] = [], mutedMachines: [String] = [], sounds: [String: NotificationSound] = [:],
        soundChoices: [NotificationSound] = NotificationSound.allCases
    ) {
        self.mutedRepos = mutedRepos
        self.mutedMachines = mutedMachines
        self.sounds = sounds
        self.soundChoices = soundChoices
    }

    enum CodingKeys: String, CodingKey {
        case sounds
        case mutedRepos = "muted_repos"
        case mutedMachines = "muted_machines"
        case soundChoices = "sound_choices"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mutedRepos = (try? c.decodeIfPresent([String].self, forKey: .mutedRepos)) ?? []
        mutedMachines = (try? c.decodeIfPresent([String].self, forKey: .mutedMachines)) ?? []
        sounds = (try? c.decodeIfPresent([String: NotificationSound].self, forKey: .sounds)) ?? [:]
        soundChoices = (try? c.decodeIfPresent([NotificationSound].self, forKey: .soundChoices)) ?? NotificationSound.allCases
    }

    /// Names compare without case, as the hub compares them.
    public func mutes(repo: String?) -> Bool {
        guard let repo else { return false }
        return mutedRepos.contains { $0.caseInsensitiveCompare(repo) == .orderedSame }
    }

    public func mutes(machine: String?) -> Bool {
        guard let machine else { return false }
        return mutedMachines.contains { $0.caseInsensitiveCompare(machine) == .orderedSame }
    }

    public func sound(for category: String) -> NotificationSound {
        sounds[category] ?? .default
    }

    public func sound(for category: PushCategory) -> NotificationSound {
        sound(for: category.rawValue)
    }

    /// The same settings with a repository muted or not.
    public func muting(repo: String, _ muted: Bool) -> NeedsYouSettings {
        var copy = self
        copy.mutedRepos = Self.toggled(mutedRepos, repo, muted)
        return copy
    }

    public func muting(machine: String, _ muted: Bool) -> NeedsYouSettings {
        var copy = self
        copy.mutedMachines = Self.toggled(mutedMachines, machine, muted)
        return copy
    }

    private static func toggled(_ names: [String], _ name: String, _ on: Bool) -> [String] {
        var kept = names.filter { $0.caseInsensitiveCompare(name) != .orderedSame }
        if on { kept.append(name) }
        return kept.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// `PUT /needs-you/settings`: the fields sent replace the hub's, the others stay, so a device
/// muting a repository never undoes another device's sound.
public struct NeedsYouSettingsUpdate: Codable, Hashable, Sendable {
    public var mutedRepos: [String]?
    public var mutedMachines: [String]?
    public var sounds: [String: NotificationSound]?

    public init(mutedRepos: [String]? = nil, mutedMachines: [String]? = nil, sounds: [String: NotificationSound]? = nil) {
        self.mutedRepos = mutedRepos
        self.mutedMachines = mutedMachines
        self.sounds = sounds
    }

    enum CodingKeys: String, CodingKey {
        case sounds
        case mutedRepos = "muted_repos"
        case mutedMachines = "muted_machines"
    }
}

extension Overview {
    /// The rows of "À traiter" in `scope` not opened yet: the badge of Today with "Needs you".
    public func unseen(in scope: Scope) -> Int {
        attention.filter { scope.contains($0.space) && $0.seen == false }.count
    }
}
