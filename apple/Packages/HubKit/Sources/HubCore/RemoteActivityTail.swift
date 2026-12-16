import Foundation

/// What a run did that its transcript does not hold yet, shown at the transcript's end. The
/// uploader brings the same tool calls and replies a few seconds later: each leaves the tail
/// as its message arrives, so nothing shows twice.
public struct RemoteActivityTail: Hashable, Sendable {
    /// Tool lines and replies, in the order they came.
    public var items: [RemoteActivityItem] = []
    /// The run still goes on.
    public var isRunning = false
    /// Why the turn failed, when it did.
    public var failure: String?

    public var isEmpty: Bool { items.isEmpty && !isRunning && failure == nil }

    /// A finished run's reply waits this long for its message, then gives way in any case.
    public static let keptAfterEnd: TimeInterval = 60
    /// How far the computer's clock may be behind the hub's, when only the time tells the run's
    /// messages from the earlier ones.
    static let clockSlack: TimeInterval = 2
    /// The same for the message that started the run, recognised by its words.
    static let promptSlack: TimeInterval = 5 * 60

    public init() {}

    /// - Parameters:
    ///   - messages: the end of the session's main stream.
    ///   - prompt: the message that started the run; what follows it in the transcript is the run's.
    ///   - startedAt: when the activity's command started; the first line's time when unknown.
    public init(feed: RemoteActivityFeed, messages: [Message], prompt: String?, startedAt: Date?, now: Date) {
        guard let first = feed.items.first else { return }
        let end = feed.turnEnded
        if !feed.active {
            guard let at = end?.at, now.timeIntervalSince(at) < Self.keptAfterEnd else { return }
        }
        isRunning = feed.active && end == nil
        failure = feed.active ? end?.text : nil

        let start = startedAt ?? first.at ?? .distantPast
        let asked = Self.plain(prompt ?? "")
        let promptIndex = asked.isEmpty ? nil : messages.last {
            $0.role == .user && ($0.ts ?? .distantPast) >= start.addingTimeInterval(-Self.promptSlack)
                && Self.plain($0.text ?? "") == asked
        }?.index
        let recorded = messages.filter { message in
            guard message.role != .user else { return false }
            if let promptIndex { return message.index > promptIndex }
            return (message.ts ?? .distantPast) >= start.addingTimeInterval(-Self.clockSlack)
        }
        let pendingTools = Self.pending(
            feed.items.filter { $0.kind == .tool }, recorded: recorded.flatMap { $0.tools ?? [] }, matches: Self.isSame)
        let pendingTexts = Self.pending(
            feed.items.filter { $0.kind == .text && !($0.text ?? "").isEmpty }, recorded: recorded.compactMap { $0.tools == nil ? $0.text : nil },
            matches: Self.isSame)
        // Once the run is over, only its reply is worth waiting for.
        items = ((feed.active ? pendingTools : []) + pendingTexts).sorted { $0.seq < $1.seq }
    }

    /// The live items after the last one recorded. Both run in the same order, but either may
    /// miss some: the hub lists the latest lines only, and a sub-agent's are not in the main stream.
    private static func pending<Record>(
        _ live: [RemoteActivityItem], recorded: [Record], matches: (RemoteActivityItem, Record) -> Bool
    ) -> [RemoteActivityItem] {
        var next = live.startIndex
        for record in recorded {
            if let found = live[next...].firstIndex(where: { matches($0, record) }) { next = found + 1 }
        }
        return Array(live[next...])
    }

    private static func isSame(_ item: RemoteActivityItem, _ call: ToolCall) -> Bool {
        guard item.tool == nil || item.tool == call.name else { return false }
        guard let label = call.label, !label.isEmpty, let text = item.text else { return true }
        // A few tools have a line of their own, without the label ("Updating its to-do list").
        if let tool = item.tool, ["TodoWrite", "AskUserQuestion", "ExitPlanMode"].contains(tool) { return true }
        return plain(text).contains(plain(label).prefix(60))
    }

    /// The live text is the start of the message: it stops at a whole word, and at 4 000 characters.
    private static func isSame(_ item: RemoteActivityItem, _ message: String) -> Bool {
        var live = plain(item.text ?? "")
        while live.hasSuffix("…") { live.removeLast() }
        return plain(message).hasPrefix(live.trimmingCharacters(in: .whitespaces))
    }

    private static func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
