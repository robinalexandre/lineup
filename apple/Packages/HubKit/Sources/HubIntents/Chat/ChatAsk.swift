import Foundation
import HubAPI
import HubCore
import HubStore
import WidgetKit

/// A message to the assistant from Siri, Shortcuts or the Action button (hub-api §20): sent to
/// the app's chat, then its reply awaited for a bounded time so Siri can say it. A turn that
/// runs longer is answered in the app, and by a `chat.reply` push while no app has the chat
/// open. Actions it proposes are never approved by voice: only a tap on the card runs them.
public struct ChatAsk: Sendable {
    public enum Outcome: Sendable, Equatable {
        /// The assistant answered in time.
        case replied(Reply)
        /// Still working when the wait ended: the reply arrives in Lineup.
        case later
        /// No network: the message waits on this device and leaves as soon as it can.
        case queued
        /// The turn failed or was stopped.
        case failed
        /// Sent from a locked device: nothing of the reply is said there; it comes as the
        /// usual push, and its writes wait for a tap (§20.3, `locked`).
        case sentLocked
    }

    public struct Reply: Sendable, Equatable {
        /// What the assistant said, as plain text to be spoken.
        public var text: String
        /// The actions waiting for the user's go on the cards of this reply.
        public var waiting: Int

        public init(text: String, waiting: Int) {
            self.text = text
            self.waiting = waiting
        }
    }

    /// Sends the message; nil when it was queued for later.
    public typealias Post = @Sendable (ChatMessageIn) async throws(APIError) -> ChatSent?

    let client: any HubClientProtocol
    let post: Post
    /// How long Siri waits for the reply.
    let budget: Duration
    /// How often the turn is asked about while it runs.
    let interval: Duration

    public init(client: any HubClientProtocol, budget: Duration = .seconds(20), interval: Duration = .seconds(1), post: @escaping Post) {
        self.client = client
        self.post = post
        self.budget = budget
        self.interval = interval
    }

    /// - Parameter locked: the device is locked: the message says so to the hub, and the
    ///   reply is not awaited, since nothing of it may be said there.
    public func run(_ text: String, locked: Bool = false) async throws(APIError) -> Outcome {
        let words = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(ChatMessageIn.textLimit))
        guard let sent = try await post(ChatMessageIn(text: words, locked: locked, cards: FeatureAvailability.cards)) else {
            return .queued
        }
        if locked { return .sentLocked }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: budget)
        var turn = sent.turn
        while !turn.status.isOver {
            guard clock.now < deadline else { return .later }
            try? await Task.sleep(for: interval)
            turn = try await client.send(Routes.Chat.turn(turn.id)).turn
        }
        guard turn.status == .done else { return .failed }
        let page = try await client.send(Routes.Chat.messages(after: sent.message.seq, limit: 50))
        return .replied(Self.reply(in: page.messages, turn: turn.id))
    }

    /// The reply of a turn: what the assistant said in it, without its progress lines, and the
    /// actions its cards hold.
    static func reply(in messages: [ChatMessage], turn: String) -> Reply {
        let mine = messages.filter { $0.turn == turn && $0.role == .assistant }
        var lines: [String] = []
        for message in mine {
            switch message.kind {
            case .text, .result, .notice, .report:
                lines.append(spoken(message.text))
            case .voice:
                lines.append(spoken(message.transcript ?? message.text))
            case .choice:
                lines.append(spoken(message.choice?.question ?? message.text))
            case .progress, .proposals, .unknown:
                break
            }
        }
        let waiting = mine.filter { $0.kind == .proposals }.reduce(0) { $0 + $1.pendingItems.count }
        return Reply(text: lines.filter { !$0.isEmpty }.joined(separator: "\n"), waiting: waiting)
    }

    /// Markdown as words to say: link texts without their addresses, no emphasis marks, no
    /// list bullets or heading signs, at most `limit` characters.
    public static func spoken(_ markdown: String, limit: Int = 600) -> String {
        var text = markdown.replacing(/\[([^\]]+)\]\([^)]*\)/) { String($0.1) }
        text = text.replacing(/(?m)^\s{0,3}(#{1,6}\s+|[-*+]\s+|>\s?)/, with: "")
        text = text.replacing(/\*\*|__|`/, with: "")
        text = text.replacing(/\*(\S[^*\n]*?)\*/) { String($0.1) }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let joined = lines.joined(separator: "\n")
        guard joined.count > limit else { return joined }
        let cut = joined.prefix(limit)
        let end = cut.lastIndex(where: { ".!?\n".contains($0) }) ?? cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<end]).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// The assistant's name as the hub gives it (`GET /about`), written by the app in the App Group
/// so Siri, the controls and the Shortcuts sheet can say it.
public enum AssistantName {
    private static let key = "lineup.assistant-name"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: StorageLocation.appGroup) }

    /// The last name the app saved, nil when the hub gave none yet.
    public static var given: String? {
        let name = defaults?.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    /// The last name the app saved, else "l’assistant". A new name redraws the assistant widget.
    public static var saved: String {
        get { given ?? WidgetCopy.string("widgets.assistant.default") }
        set {
            let before = given
            defaults?.set(newValue, forKey: key)
            if given != before { WidgetCenter.shared.reloadTimelines(ofKind: HubIntents.Kind.assistant) }
        }
    }

    public static func forget() {
        defaults?.removeObject(forKey: key)
    }
}
