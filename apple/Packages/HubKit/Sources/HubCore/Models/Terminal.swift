import Foundation

/// An interactive terminal in a session's folder (hub-api.md §8.22, feature `sessions_terminal`):
/// a real shell on a pseudo-terminal its computer's runner owns. Nothing typed or shown is kept
/// anywhere, here either: the screen lives in the app's window and goes with it.

/// Why a computer cannot open a terminal now, so the app can say how to fix it.
public enum TerminalBlocker: Hashable, Sendable {
    /// The computer's own switch is off: `session_remote.py terminal on` there.
    case off
    /// The runner did not say (older than 1.22, or a hub without terminals).
    case unsaid
}

public enum TerminalState: String, LenientEnum, CaseIterable {
    /// Asked, and the runner has not taken it yet.
    case opening
    case open
    /// Ended; the hub keeps the state alone for two minutes.
    case closed
    case unknown

    public static let unknownValue = TerminalState.unknown
}

/// `Terminal` of §8.22.
public struct RemoteTerminal: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var machine: String
    public var sessionID: String
    public var state: TerminalState
    public var cols: Int
    public var rows: Int
    /// The shell's exit code once it ended.
    public var exitCode: Int?
    /// Why it ended, in the hub's words.
    public var detail: String?

    public init(
        id: String, machine: String = "", sessionID: String = "", state: TerminalState = .opening, cols: Int = 80,
        rows: Int = 24, exitCode: Int? = nil, detail: String? = nil
    ) {
        self.id = id
        self.machine = machine
        self.sessionID = sessionID
        self.state = state
        self.cols = cols
        self.rows = rows
        self.exitCode = exitCode
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case id, machine, state, cols, rows, detail
        case sessionID = "session_id"
        case exitCode = "exit_code"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        machine = (try? c.decodeIfPresent(String.self, forKey: .machine)) ?? ""
        sessionID = (try? c.decodeIfPresent(String.self, forKey: .sessionID)) ?? ""
        state = (try? c.decodeIfPresent(TerminalState.self, forKey: .state)) ?? .unknown
        cols = (try? c.decodeIfPresent(Int.self, forKey: .cols)) ?? 80
        rows = (try? c.decodeIfPresent(Int.self, forKey: .rows)) ?? 24
        exitCode = try? c.decodeIfPresent(Int.self, forKey: .exitCode)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
    }

    public var isClosed: Bool { state == .closed }
}

/// `POST /sessions/remote/terminals`: only after the user chose to open one (`confirmed`).
public struct TerminalOpen: Codable, Hashable, Sendable {
    public var sessionID: String
    public var cols: Int
    public var rows: Int
    public var confirmed: Bool

    public static let colsRange = 10...400
    public static let rowsRange = 5...200

    public init(sessionID: String, cols: Int = 80, rows: Int = 24, confirmed: Bool = true) {
        self.sessionID = sessionID
        self.cols = min(max(cols, Self.colsRange.lowerBound), Self.colsRange.upperBound)
        self.rows = min(max(rows, Self.rowsRange.lowerBound), Self.rowsRange.upperBound)
        self.confirmed = confirmed
    }

    enum CodingKeys: String, CodingKey {
        case cols, rows, confirmed
        case sessionID = "session_id"
    }
}

/// `201 {"terminal": Terminal}` and the answer of a close.
public struct TerminalAnswer: Codable, Hashable, Sendable {
    public var terminal: RemoteTerminal

    public init(terminal: RemoteTerminal) {
        self.terminal = terminal
    }
}

/// `GET /sessions/remote/terminals?session_id=`: this device's open ones.
public struct TerminalList: Codable, Hashable, Sendable {
    public var terminals: [RemoteTerminal]

    public init(terminals: [RemoteTerminal] = []) {
        self.terminals = terminals
    }

    enum CodingKeys: String, CodingKey { case terminals }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        terminals = c.lossy(RemoteTerminal.self, .terminals)
    }
}

/// `GET /sessions/remote/terminals/{id}?after=&wait=`: what it said from a character offset on.
public struct TerminalOutput: Codable, Hashable, Sendable {
    public var terminal: RemoteTerminal
    public var data: String
    /// Where the next read starts.
    public var offset: Int
    /// `after` was no longer kept: the screen starts again from `data`.
    public var reset: Bool

    public init(terminal: RemoteTerminal, data: String = "", offset: Int = 0, reset: Bool = false) {
        self.terminal = terminal
        self.data = data
        self.offset = offset
        self.reset = reset
    }

    enum CodingKeys: String, CodingKey { case terminal, data, offset, reset }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        terminal = try c.decode(RemoteTerminal.self, forKey: .terminal)
        data = (try? c.decodeIfPresent(String.self, forKey: .data)) ?? ""
        offset = (try? c.decodeIfPresent(Int.self, forKey: .offset)) ?? 0
        reset = (try? c.decodeIfPresent(Bool.self, forKey: .reset)) ?? false
    }
}

/// `POST …/{id}/input`: keys for the shell, 1 to 8192 characters.
public struct TerminalInput: Codable, Hashable, Sendable {
    public var data: String

    public init(data: String) {
        self.data = data
    }
}

/// `POST …/{id}/resize`.
public struct TerminalResize: Codable, Hashable, Sendable {
    public var cols: Int
    public var rows: Int

    public init(cols: Int, rows: Int) {
        self.cols = min(max(cols, TerminalOpen.colsRange.lowerBound), TerminalOpen.colsRange.upperBound)
        self.rows = min(max(rows, TerminalOpen.rowsRange.lowerBound), TerminalOpen.rowsRange.upperBound)
    }
}

/// `{"kept": …}`, the answer of an input and of a resize.
public struct TerminalKept: Codable, Hashable, Sendable {
    public var kept: Bool

    public init(kept: Bool = false) {
        self.kept = kept
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kept = (try? c.decodeIfPresent(Bool.self, forKey: .kept)) ?? false
    }

    enum CodingKeys: String, CodingKey { case kept }
}

/// The keys of a terminal on a phone, as the shell takes them (the web app's `terminalKeys.ts`):
/// Escape, Tab and the arrows as the escape sequences an xterm sends, sticky Ctrl and Alt applied
/// to the next key typed, and a long paste cut in pieces the hub accepts.
public enum TerminalKeys {
    public static let escape = "\u{1B}"
    public static let tab = "\t"
    public static let up = "\u{1B}[A"
    public static let down = "\u{1B}[B"
    public static let right = "\u{1B}[C"
    public static let left = "\u{1B}[D"

    /// The hub takes 1 to 8192 characters a time; a piece stays well under.
    public static let piece = 1024

    /// What a typed character becomes with Ctrl and Alt held: Ctrl-C is `\u{03}`, Alt prefixes Escape.
    public static func applying(ctrl: Bool, alt: Bool, to data: String) -> String {
        var out = data
        if ctrl, out.unicodeScalars.count == 1, let scalar = out.unicodeScalars.first {
            // a to z count as A to Z: Ctrl-c and Ctrl-C are the same key.
            var code = scalar.value
            if code >= 0x61 && code <= 0x7A { code -= 0x20 }
            if code >= 0x40 && code <= 0x5F, let control = Unicode.Scalar(code - 0x40) {
                out = String(Character(control))
            } else if out == " " {
                out = "\u{00}"
            } else if out == "?" {
                out = "\u{7F}"
            }
        }
        return alt ? escape + out : out
    }

    /// Keys in order, each piece at most `piece` characters.
    public static func pieces(of data: String) -> [String] {
        guard !data.isEmpty else { return [] }
        var out: [String] = []
        var current = ""
        for character in data {
            current.append(character)
            if current.count >= piece {
                out.append(current)
                current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// A key the user defined for the terminal's key row: a label and what it sends when tapped, written
/// the way the web app's key editor does (`\n`, `\t`, `\e`, `\r`, `\\` and `\x03`). Kept on this
/// device only, never sent to the hub; it sends exactly what the user wrote, when tapped, and
/// nothing runs by itself when a terminal opens.
public struct TerminalCustomKey: Codable, Hashable, Sendable, Identifiable {
    public var label: String
    public var keys: String

    public var id: String { label + "\u{0}" + keys }

    public init(label: String, keys: String) {
        self.label = label
        self.keys = keys
    }

    /// What the key sends: its escapes turned into the characters they stand for.
    public var data: String { TerminalCustomKeys.parse(keys) }
}

public enum TerminalCustomKeys {
    /// The same limits as the web app's key row.
    public static let maxCount = 12
    public static let maxLabel = 12
    public static let maxKeys = 64

    /// A key as the user typed it, or `nil` when the label or the text is empty or too long.
    public static func make(label: String, keys: String) -> TerminalCustomKey? {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= maxLabel, !keys.isEmpty, keys.count <= maxKeys else { return nil }
        return TerminalCustomKey(label: name, keys: keys)
    }

    /// The list a stored text holds, cleaned: bad entries dropped, the limits applied.
    public static func decode(_ stored: String) -> [TerminalCustomKey] {
        guard let data = stored.data(using: .utf8), let found = try? JSONDecoder().decode([TerminalCustomKey].self, from: data) else {
            return []
        }
        return Array(found.compactMap { make(label: $0.label, keys: $0.keys) }.prefix(maxCount))
    }

    public static func encode(_ keys: [TerminalCustomKey]) -> String {
        guard let data = try? JSONEncoder().encode(Array(keys.prefix(maxCount))) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// `\n`, `\t`, `\r`, `\e`, `\\` and `\x03` turned into the characters they stand for; any other
    /// backslash is kept as typed.
    public static func parse(_ text: String) -> String {
        var out = ""
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            guard character == "\\", index + 1 < characters.count else {
                out.append(character)
                index += 1
                continue
            }
            let next = characters[index + 1]
            switch next {
            case "n": out.append("\n")
            case "t": out.append("\t")
            case "r": out.append("\r")
            case "e": out.append("\u{1B}")
            case "\\": out.append("\\")
            case "x":
                if index + 3 < characters.count,
                    let value = UInt8(String(characters[index + 2...index + 3]), radix: 16)
                {
                    out.append(Character(Unicode.Scalar(value)))
                    index += 4
                    continue
                }
                out.append("\\x")
            default:
                out.append("\\")
                out.append(next)
            }
            index += 2
        }
        return out
    }
}
