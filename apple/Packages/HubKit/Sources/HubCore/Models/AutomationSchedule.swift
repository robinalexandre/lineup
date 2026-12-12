import Foundation

/// The shapes of a cron line the app writes and reads back in words ("Every day at 03:00");
/// any other line is `custom` and shown as written. Hours and minutes are the server's
/// (`AutomationsPage.timezone`), weekdays counted as cron does: 0 is Sunday.
public enum AutomationSchedule: Hashable, Sendable {
    case hourly(minute: Int)
    case daily(hour: Int, minute: Int)
    /// Monday to Friday.
    case weekdays(hour: Int, minute: Int)
    case weekly(weekday: Int, hour: Int, minute: Int)
    case custom(String)

    public init(cron line: String) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        switch text.lowercased() {
        case "@hourly":
            self = .hourly(minute: 0)
            return
        case "@daily", "@midnight":
            self = .daily(hour: 0, minute: 0)
            return
        case "@weekly":
            self = .weekly(weekday: 0, hour: 0, minute: 0)
            return
        default: break
        }
        let fields = text.split(whereSeparator: \.isWhitespace).map { String($0).lowercased() }
        guard fields.count == 5, fields[2] == "*", fields[3] == "*", let minute = Self.number(fields[0], in: 0...59) else {
            self = .custom(text)
            return
        }
        if fields[1] == "*" {
            self = fields[4] == "*" ? .hourly(minute: minute) : .custom(text)
            return
        }
        guard let hour = Self.number(fields[1], in: 0...23) else {
            self = .custom(text)
            return
        }
        switch fields[4] {
        case "*": self = .daily(hour: hour, minute: minute)
        case "1-5", "mon-fri": self = .weekdays(hour: hour, minute: minute)
        default:
            if let day = Self.weekday(fields[4]) {
                self = .weekly(weekday: day, hour: hour, minute: minute)
            } else {
                self = .custom(text)
            }
        }
    }

    /// The line sent to the hub.
    public var cron: String {
        switch self {
        case .hourly(let minute): "\(minute) * * * *"
        case .daily(let hour, let minute): "\(minute) \(hour) * * *"
        case .weekdays(let hour, let minute): "\(minute) \(hour) * * 1-5"
        case .weekly(let weekday, let hour, let minute): "\(minute) \(hour) * * \(weekday)"
        case .custom(let line): line.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// "03:00", whatever the device's clock style: the time of the server's zone.
    public var time: String? {
        switch self {
        case .daily(let hour, let minute), .weekdays(let hour, let minute), .weekly(_, let hour, let minute):
            String(format: "%02d:%02d", hour, minute)
        case .hourly, .custom: nil
        }
    }

    private static let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    private static func number(_ field: String, in range: ClosedRange<Int>) -> Int? {
        guard !field.isEmpty, field.allSatisfy(\.isASCII), field.allSatisfy(\.isNumber), let value = Int(field),
            range.contains(value)
        else { return nil }
        return value
    }

    private static func weekday(_ field: String) -> Int? {
        if let index = names.firstIndex(of: field) { return index }
        guard let value = number(field, in: 0...7) else { return nil }
        return value % 7
    }
}
