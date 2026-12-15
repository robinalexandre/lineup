import Foundation

/// "Add a computer" (hub-api.md §8.11, feature `computers_setup`): one setup code, valid ten
/// minutes and once, and the one line the hub writes for it. The person pastes that line in a
/// terminal on the computer; it installs and pairs everything there. The app never builds the
/// line itself: it shows `command` as the hub wrote it.
public enum ComputerSetup {
    /// The apps are trusted ones (iPhone, Mac), so a new code lets Lineup drive the computer's
    /// sessions unless the person turns it off; the web, never trusted, does not offer it.
    public static let drivesByDefault = true

    /// The folder to send with the code: what was typed, trimmed, only when Lineup drives.
    public static func folder(_ typed: String, drive: Bool) -> String? {
        let folder = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return drive && !folder.isEmpty ? folder : nil
    }

    /// The hub's rule for a computer's name: `^[a-z0-9][a-z0-9._-]{0,39}$`.
    public static func isValidMachine(_ name: String) -> Bool {
        name.wholeMatch(of: /[a-z0-9][a-z0-9._-]{0,39}/) != nil
    }

    /// A name the hub takes, made from any text (a Mac's name, "Jo's MacBook Air" →
    /// `jos-macbook-air`); `nil` when nothing usable is left.
    public static func machineName(from text: String) -> String? {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .lowercased()
        var name = ""
        for character in folded {
            if character.isASCII, character.isLetter || character.isNumber {
                name.append(character)
            } else if character == " " || character == "-" || character == "_" || character == "." {
                if let last = name.last, last != "-" { name.append("-") }
            }
        }
        while name.hasSuffix("-") { name.removeLast() }
        name = String(name.prefix(40))
        while name.hasSuffix("-") { name.removeLast() }
        return isValidMachine(name) ? name : nil
    }
}

/// One computer in Settings › Devices: its status (§8.9) and the devices paired for it
/// (§2.3), so a computer shows once, whatever reports it.
public struct ComputerEntry: Hashable, Sendable, Identifiable {
    public var machine: String
    public var status: ComputerStatus?
    /// Its live `session_upload.py` devices: it sends its sessions.
    public var uploaders: [Device]
    /// Its live `session_remote.py` devices: the app drives its sessions.
    public var runners: [Device]

    public var id: String { machine }

    /// Without the device list (an older hub, a failure), what runs there reads from the
    /// versions the computer reported.
    public var sends: Bool { !uploaders.isEmpty || status?.uploaderVersion != nil }
    public var driven: Bool { !runners.isEmpty || status?.runnerVersion != nil }

    /// The latest sign of life: the status's, else the devices'.
    public var lastSeen: Date? {
        let dates = [status?.lastSeenAt ?? status?.observedAt] + (uploaders + runners).map { $0.lastSeenAt ?? $0.createdAt }
        return dates.compactMap { $0 }.max()
    }

    public var platform: DevicePlatform? { (uploaders + runners).first?.platform }

    public init(machine: String, status: ComputerStatus? = nil, uploaders: [Device] = [], runners: [Device] = []) {
        self.machine = machine
        self.status = status
        self.uploaders = uploaders
        self.runners = runners
    }

    /// One entry per computer: those the status knows, in its order, then those only paired
    /// devices name, by name. A computer's device without a `machine` is keyed by its name.
    public static func entries(statuses: [ComputerStatus], devices: [Device]) -> [ComputerEntry] {
        let computers = devices.filter { !$0.isRevoked && ($0.kind == .uploader || $0.kind == .runner) }
        func key(_ device: Device) -> String { device.machine ?? device.name }
        var machines = statuses.map(\.machine)
        machines += Set(computers.map(key)).subtracting(machines).sorted()
        return machines.map { machine in
            let mine = computers.filter { key($0) == machine }
            return ComputerEntry(
                machine: machine, status: statuses.first { $0.machine == machine },
                uploaders: mine.filter { $0.kind == .uploader }, runners: mine.filter { $0.kind == .runner })
        }
    }

    /// Whether the line minted at `since` has done its work: a live device of each part asked
    /// for, created or seen since then (a minute of clock skew allowed).
    public func arrived(since: Date, drive: Bool) -> Bool {
        sends(since: since) && (!drive || driven(since: since))
    }

    /// What sends its sessions answered since `since` (less a minute of clock skew).
    public func sends(since: Date) -> Bool { Self.fresh(uploaders, since: since) }

    /// What lets the app drive its sessions answered since `since` (less a minute).
    public func driven(since: Date) -> Bool { Self.fresh(runners, since: since) }

    private static func fresh(_ devices: [Device], since: Date) -> Bool {
        let floor = since.addingTimeInterval(-60)
        return devices.contains { $0.createdAt >= floor || ($0.lastSeenAt ?? .distantPast) >= floor }
    }
}

/// `POST /computers/setup`
public struct ComputerSetupBody: Codable, Hashable, Sendable {
    public var machine: String
    /// The app may also drive the computer's sessions (its runner): a trusted app only.
    public var drive: Bool
    /// Where the app may start new sessions there (`~/dev`); only with `drive`.
    public var folder: String?
    /// "Configurer ce Mac": this app runs on that computer. Once the computer claims the code, the hub
    /// gives this app's device the computer's name as its `machine`, so Devices lists the two as one.
    /// Sent only when true; an older hub ignores it.
    public var thisDevice: Bool

    public init(machine: String, drive: Bool, folder: String? = nil, thisDevice: Bool = false) {
        self.machine = machine
        self.drive = drive
        self.folder = folder
        self.thisDevice = thisDevice
    }

    enum CodingKeys: String, CodingKey {
        case machine, drive, folder
        case thisDevice = "this_device"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machine = try c.decode(String.self, forKey: .machine)
        drive = try c.decode(Bool.self, forKey: .drive)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        thisDevice = try c.decodeIfPresent(Bool.self, forKey: .thisDevice) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(machine, forKey: .machine)
        try c.encode(drive, forKey: .drive)
        try c.encodeIfPresent(folder, forKey: .folder)
        if thisDevice { try c.encode(true, forKey: .thisDevice) }
    }
}

/// The setup code and the line to paste on the computer.
public struct ComputerSetupCode: Codable, Hashable, Sendable {
    public var code: String
    public var expiresAt: Date
    public var machine: String
    public var drive: Bool
    public var folder: String?
    /// The line with the code, as the hub wrote it: shown and copied verbatim.
    public var command: String
    /// The same line without a code: it updates a computer already set up.
    public var updateCommand: String?

    public init(
        code: String, expiresAt: Date, machine: String, drive: Bool, folder: String? = nil, command: String,
        updateCommand: String? = nil
    ) {
        self.code = code
        self.expiresAt = expiresAt
        self.machine = machine
        self.drive = drive
        self.folder = folder
        self.command = command
        self.updateCommand = updateCommand
    }

    enum CodingKeys: String, CodingKey {
        case code, machine, drive, folder, command
        case expiresAt = "expires_at"
        case updateCommand = "update_command"
    }
}
