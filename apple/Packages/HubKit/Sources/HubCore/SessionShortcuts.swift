import Foundation

/// A key chord of the shortcut map: `key` is a character or one of the names `up`, `down`,
/// `return`, `delete`, `escape`.
public struct ShortcutKey: Hashable, Sendable {
    public let key: String
    public let command: Bool
    public let option: Bool
    public let shift: Bool
    public let control: Bool

    public init(_ key: String, command: Bool = false, option: Bool = false, shift: Bool = false, control: Bool = false) {
        self.key = key
        self.command = command
        self.option = option
        self.shift = shift
        self.control = control
    }

    /// "⌃⌥⇧⌘↓", in the order the system menus write them.
    public var display: String {
        let glyphs = ["up": "↑", "down": "↓", "return": "↩", "delete": "⌫", "escape": "⎋"]
        let name = glyphs[key] ?? key.uppercased()
        return (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + name
    }
}

/// The shortcuts of the sessions screens, on the Mac and on an iPad with a keyboard. The web app
/// has the same list in `sessionKeys.ts`; the help sheet shows this one.
public enum SessionShortcut: String, CaseIterable, Sendable {
    case palette, help
    case next, previous, composer, sendNow, changes
    case approve, deny

    public enum Group: String, CaseIterable, Sendable {
        case general, sessions, prompt
    }

    public var group: Group {
        switch self {
        case .palette, .help: .general
        case .next, .previous, .composer, .sendNow, .changes: .sessions
        case .approve, .deny: .prompt
        }
    }

    /// Answers a prompt or sends a message: never broadcast, only given to the visible card or
    /// composer of the key window, after a grace period, and never on a question.
    public var isGuarded: Bool {
        switch self {
        case .approve, .deny, .sendNow: true
        default: false
        }
    }

    public var key: ShortcutKey {
        switch self {
        case .palette: ShortcutKey("k", command: true)
        case .help: ShortcutKey("/", command: true)
        case .next: ShortcutKey("down", command: true, control: true)
        case .previous: ShortcutKey("up", command: true, control: true)
        case .composer: ShortcutKey("p", command: true, option: true)
        case .sendNow: ShortcutKey("return", command: true, shift: true)
        case .changes: ShortcutKey("e", command: true, option: true)
        case .approve: ShortcutKey("y", command: true, option: true)
        case .deny: ShortcutKey("n", command: true, option: true)
        }
    }

    /// The keys the apps already bind (the menus, the transcript, the composers); no shortcut
    /// above may take one.
    public static let reserved: [ShortcutKey] = [
        ShortcutKey("n", command: true), ShortcutKey("n", command: true, shift: true),
        ShortcutKey("r", command: true), ShortcutKey("c", command: true, option: true),
        ShortcutKey("delete", command: true), ShortcutKey("f", command: true), ShortcutKey("f", command: true, shift: true),
        ShortcutKey("i", command: true, option: true), ShortcutKey("0", command: true, option: true),
        ShortcutKey("0", command: true), ShortcutKey("+", command: true), ShortcutKey("-", command: true),
        ShortcutKey("1", command: true), ShortcutKey("2", command: true), ShortcutKey("3", command: true),
        ShortcutKey("t", command: true), ShortcutKey("[", command: true), ShortcutKey("]", command: true),
        ShortcutKey("return", command: true), ShortcutKey("l", command: true, option: true),
        ShortcutKey("up", command: true, option: true), ShortcutKey("down", command: true, option: true),
        ShortcutKey("s", command: true),
    ]

    /// The shortcuts of one group, in the help sheet's order.
    public static func list(in group: Group) -> [SessionShortcut] {
        allCases.filter { $0.group == group }
    }
}

/// The confirmation a key opens before a prompt is allowed: it takes no answer for a moment, and
/// its default button is Cancel, so pressing Return twice never allows.
public enum AllowConfirmation {
    public static let settleDelay: TimeInterval = 0.5

    public static func accepts(openedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(openedAt) >= settleDelay
    }

    /// What Return does on the sheet.
    public enum DefaultButton: Sendable { case cancel, allow }
    public static let defaultButton = DefaultButton.cancel
}

public enum SessionStepper {
    /// The session after (`+1`) or before (`-1`) the open one, stopping at the ends; the first, or
    /// the last, when none is open.
    public static func step(_ ids: [String], from current: String?, by direction: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return direction > 0 ? ids.first : ids.last
        }
        return ids[min(max(index + direction, 0), ids.count - 1)]
    }
}
