import Foundation

// The chat with the assistant inside the app (docs/hub-api.md §20). Every `text` and `summary`
// comes from the model and from what it read: shown as text or markdown, never as HTML.

/// A chat the hub runs: `lineup` is the app's own; `whatsapp` and `telegram` are only ever named
/// to list or answer what waits there (§20.1).
public struct ChatThread: Codable, Hashable, Identifiable, Sendable {
    public static let lineup = "lineup"

    public var id: String
    public var label: String
    /// The assistant is answering in this thread.
    public var working: Bool
    public var turn: String?
    public var since: Date?
    /// What it is doing, in a few words ("Reading your inbox").
    public var progress: String?
    /// How many actions wait for the user's go there.
    public var pending: Int
    /// What the server does with voice, on `lineup` only.
    public var voice: ChatVoice?

    public init(
        id: String, label: String, working: Bool = false, turn: String? = nil, since: Date? = nil,
        progress: String? = nil, pending: Int = 0, voice: ChatVoice? = nil
    ) {
        self.id = id
        self.label = label
        self.working = working
        self.turn = turn
        self.since = since
        self.progress = progress
        self.pending = pending
        self.voice = voice
    }

    public var isLineup: Bool { id == Self.lineup }

    enum CodingKeys: String, CodingKey {
        case id, label, working, turn, since, progress, pending, voice
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? id
        working = try c.decodeIfPresent(Bool.self, forKey: .working) ?? false
        turn = try c.decodeIfPresent(String.self, forKey: .turn)
        since = try c.decodeIfPresent(Date.self, forKey: .since)
        progress = try c.decodeIfPresent(String.self, forKey: .progress)
        pending = try c.decodeIfPresent(Int.self, forKey: .pending) ?? 0
        voice = try c.decodeIfPresent(ChatVoice.self, forKey: .voice)
    }
}

/// `voice` of the `lineup` thread: whether a voice message is understood, whether the
/// assistant answers one aloud, and how long one may be.
public struct ChatVoice: Codable, Hashable, Sendable {
    public var transcription: Bool
    public var replies: Bool
    public var maxSeconds: Int

    public init(transcription: Bool, replies: Bool = false, maxSeconds: Int = 300) {
        self.transcription = transcription
        self.replies = replies
        self.maxSeconds = maxSeconds
    }

    enum CodingKeys: String, CodingKey {
        case transcription, replies
        case maxSeconds = "max_seconds"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transcription = try c.decodeIfPresent(Bool.self, forKey: .transcription) ?? false
        replies = try c.decodeIfPresent(Bool.self, forKey: .replies) ?? false
        maxSeconds = try c.decodeIfPresent(Int.self, forKey: .maxSeconds) ?? 300
    }
}

/// `GET /chat`: the app's thread, then every chat set up.
public struct ChatOverview: Codable, Hashable, Sendable {
    public var thread: ChatThread
    public var threads: [ChatThread]

    public init(thread: ChatThread, threads: [ChatThread]) {
        self.thread = thread
        self.threads = threads
    }

    /// The other chats with something waiting for the user's go.
    public var othersWaiting: [ChatThread] { threads.filter { !$0.isLineup && $0.pending > 0 } }
}

public enum ChatRole: String, LenientEnum, CaseIterable {
    case user, assistant, unknown

    public static let unknownValue = ChatRole.unknown
}

public enum ChatMessageKind: String, LenientEnum, CaseIterable {
    /// The user's words, or the assistant's reply.
    case text
    /// A voice message, the user's or the assistant's spoken reply: the audio in `files`, what
    /// it says in `transcript`.
    case voice
    /// A line the assistant says while it works: small, folded once the reply is there.
    case progress
    /// Something it says by itself: a task's report, the briefing.
    case report
    /// The card of what waits for the user's go.
    case proposals
    /// A question with a few answers to tap.
    case choice
    /// What ran on the user's go.
    case result
    /// A line of the code's: a turn cancelled, a failure.
    case notice
    case unknown

    public static let unknownValue = ChatMessageKind.unknown
}

public enum ChatMark: String, LenientEnum, CaseIterable {
    case waiting, done, failed, unknown

    public static let unknownValue = ChatMark.unknown
}

/// A file of a message, read with `GET /chat/files/{sha256}`.
public struct ChatFile: Codable, Hashable, Sendable {
    public var name: String
    public var mimetype: String
    public var size: Int
    public var sha256: String

    public init(name: String, mimetype: String, size: Int, sha256: String) {
        self.name = name
        self.mimetype = mimetype
        self.size = size
        self.sha256 = sha256
    }

    public var isImage: Bool { mimetype.lowercased().hasPrefix("image/") }

    public var isAudio: Bool { mimetype.lowercased().hasPrefix("audio/") }

    /// The name the image cache keeps it under: `<sha256>.<ext>`, `nil` for what is not a
    /// picture the cache takes.
    public var imageCacheName: String? {
        guard isImage, sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil else { return nil }
        let ext: String =
            switch mimetype.lowercased() {
            case "image/png": "png"
            case "image/webp": "webp"
            case "image/heic", "image/heif": "heic"
            default: "jpg"
            }
        return "\(sha256).\(ext)"
    }
}

public enum ChatItemStatus: String, LenientEnum, CaseIterable {
    /// `replaced`: a newer card asking for a proof of the same kind took its place.
    case pending, running, done, failed, declined, expired, replaced, unknown

    public static let unknownValue = ChatItemStatus.unknown

    /// Nothing more will happen to it.
    public var isFinal: Bool { [.done, .failed, .declined, .expired, .replaced].contains(self) }
}

/// One action of a proposals card: approved by its `number` and `rev`.
public struct ChatItem: Codable, Hashable, Sendable, Identifiable {
    public var number: Int
    public var rev: String
    /// The exact line of what will run.
    public var summary: String
    /// The same in one short line, its long texts cut; `nil` from an older hub.
    public var short: String?
    public var read: ChatRead
    public var status: ChatItemStatus
    public var note: String?
    /// The email it sends, as it will go (`mail_send`); `nil` for any other action, and for an
    /// email preview this build cannot read.
    public var email: ChatEmail?
    /// It sends an email, its preview read or not: approved by its own tap, never with others.
    public var sendsEmail: Bool
    /// A send approved and held for its last seconds: cancelled with this id until `undoUntil`.
    public var hold: String?
    public var undoUntil: Date?
    /// What its own card shows; `nil` for any other action, and for a proof this build cannot read.
    public var proof: ChatProof?
    /// It runs only with the user's proof, its card read or not: never approved with others.
    public var needsProof: Bool

    public init(
        number: Int, rev: String, summary: String, short: String? = nil, read: ChatRead = .none, status: ChatItemStatus, note: String? = nil,
        email: ChatEmail? = nil, sendsEmail: Bool? = nil, hold: String? = nil, undoUntil: Date? = nil,
        proof: ChatProof? = nil, needsProof: Bool? = nil
    ) {
        self.proof = proof
        self.needsProof = needsProof ?? (proof != nil)
        self.number = number
        self.rev = rev
        self.summary = summary
        self.short = short
        self.read = read
        self.status = status
        self.note = note
        self.email = email
        self.sendsEmail = sendsEmail ?? (email != nil)
        self.hold = hold
        self.undoUntil = undoUntil
    }

    public var id: Int { number }

    /// The short line that stands for the exact one, folded under it; `nil` when the exact line is
    /// all there is to show.
    public var foldedLine: String? {
        guard let short, !short.allSatisfy(\.isWhitespace), short != summary else { return nil }
        return short
    }

    /// Still cancellable at `now`: held (the hub clears `hold` once the send is over, whatever the
    /// item's status says meanwhile) and its seconds not over.
    public func isHeld(at now: Date) -> Bool {
        guard hold != nil, let undoUntil else { return false }
        return now < undoUntil
    }

    /// An email approved and not over yet: held, or on its way.
    public var isSending: Bool { sendsEmail && (hold != nil || status == .running) }

    enum CodingKeys: String, CodingKey {
        case number, rev, summary, short, read, status, note, email, hold, proof
        case undoUntil = "undo_until"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = try c.decode(Int.self, forKey: .number)
        rev = try c.decodeIfPresent(String.self, forKey: .rev) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        short = try? c.decodeIfPresent(String.self, forKey: .short)
        read = ChatRead.warning(try c.decodeIfPresent(ChatRead.self, forKey: .read))
        status = try c.decodeIfPresent(ChatItemStatus.self, forKey: .status) ?? .unknown
        note = try c.decodeIfPresent(String.self, forKey: .note)
        let send = try EmailSendFields(from: decoder)
        email = send.email
        sendsEmail = send.sendsEmail
        hold = send.hold
        undoUntil = send.undoUntil
        let proving = try ProofFields(from: decoder)
        proof = proving.proof
        needsProof = proving.needsProof
    }
}

/// A question of the assistant's, or of the code's, with a few answers.
public struct ChatChoice: Codable, Hashable, Sendable {
    public var id: String
    public var question: String
    public var options: [String]
    public var multiple: Bool
    /// What was picked, once answered.
    public var answered: [String]?
    /// The other chat it was asked in too (`whatsapp`, `telegram`), whose conversation takes the
    /// tap and replies there; `nil` for a question of this thread, and from older hubs.
    public var thread: String?

    public init(
        id: String, question: String, options: [String], multiple: Bool = false, answered: [String]? = nil,
        thread: String? = nil
    ) {
        self.id = id
        self.question = question
        self.options = options
        self.multiple = multiple
        self.answered = answered
        self.thread = thread
    }

    /// The other chat's name as its app spells it.
    public var threadLabel: String? {
        guard let thread else { return nil }
        switch thread {
        case "whatsapp": return "WhatsApp"
        case "telegram": return "Telegram"
        default: return thread.prefix(1).uppercased() + thread.dropFirst()
        }
    }
}

/// What a coding job's report is about (§20.2): shown in short, its `detail` folded.
public struct ChatJobReport: Codable, Hashable, Sendable {
    /// Its title and its state, in the hub's words.
    public var head: String
    /// The report under it, markdown; empty when there is none.
    public var detail: String
    public var pullRequest: String?
    /// What it leaves for the user: the question it asks, what to do.
    public var needs: String?

    public init(head: String, detail: String, pullRequest: String? = nil, needs: String? = nil) {
        self.head = head
        self.detail = detail
        self.pullRequest = pullRequest
        self.needs = needs
    }

    enum CodingKeys: String, CodingKey {
        case head, detail, needs
        case pullRequest = "pull_request"
    }

    /// The pull request as a markdown link, which goes through the chat's link check.
    public var pullRequestLink: String? {
        guard let pullRequest, pullRequest.hasPrefix("https://"), !pullRequest.contains(where: { $0.isWhitespace || "()<>[]".contains($0) })
        else { return nil }
        let parts = pullRequest.split(separator: "/")
        let number = parts.firstIndex { $0 == "pull" || $0 == "merge_requests" }
            .flatMap { parts.indices.contains($0 + 1) ? Int(parts[$0 + 1]) : nil }
        return "[Pull request\(number.map { " #\($0)" } ?? "")](\(pullRequest))"
    }

    /// Whether the detail holds more than what is always in sight.
    public var saysMore: Bool { !detail.isEmpty && detail != needs && detail != pullRequest }
}

public struct ChatMessage: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var seq: Int
    public var role: ChatRole
    public var kind: ChatMessageKind
    public var text: String
    public var files: [ChatFile]
    /// A voice message: what it says, `nil` until it is transcribed.
    public var transcript: String?
    public var createdAt: Date
    public var turn: String?
    public var device: String?
    public var replyTo: String?
    public var mark: ChatMark?
    public var items: [ChatItem]
    public var choice: ChatChoice?
    /// What the request that wrote it had read: its links ask first when it read others'
    /// content (`LinkCheck`). An assistant message from a hub that does not say reads
    /// `others`.
    public var read: ChatRead
    /// The other side's emoji on it (§20.9): the user's on the assistant's message, the
    /// assistant's on the user's. `nil` from a hub that predates them.
    public var reaction: String?
    /// The look the assistant gave its face with this reply (§44.1): a name this app may not
    /// know. `nil` for a reply that says nothing of it, and from a hub before level 9.
    public var expression: String?
    /// A coding job's report; `nil` for any other message, and from a hub that predates it.
    public var job: ChatJobReport?

    public init(
        id: String, seq: Int, role: ChatRole, kind: ChatMessageKind = .text, text: String = "",
        files: [ChatFile] = [], transcript: String? = nil, createdAt: Date, turn: String? = nil, device: String? = nil,
        replyTo: String? = nil, mark: ChatMark? = nil, items: [ChatItem] = [], choice: ChatChoice? = nil,
        read: ChatRead = .none, reaction: String? = nil, expression: String? = nil,
        job: ChatJobReport? = nil
    ) {
        self.job = job
        self.expression = expression
        self.id = id
        self.seq = seq
        self.role = role
        self.kind = kind
        self.read = read
        self.reaction = reaction
        self.text = text
        self.files = files
        self.transcript = transcript
        self.createdAt = createdAt
        self.turn = turn
        self.device = device
        self.replyTo = replyTo
        self.mark = mark
        self.items = items
        self.choice = choice
    }

    enum CodingKeys: String, CodingKey {
        case id, seq, role, kind, text, files, transcript, turn, device, mark, items, choice, read, reaction, expression, job
        case createdAt = "created_at"
        case replyTo = "reply_to"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seq = try c.decode(Int.self, forKey: .seq)
        role = try c.decodeIfPresent(ChatRole.self, forKey: .role) ?? .unknown
        kind = try c.decodeIfPresent(ChatMessageKind.self, forKey: .kind) ?? .unknown
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        files = try c.decodeIfPresent([ChatFile].self, forKey: .files) ?? []
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        turn = try c.decodeIfPresent(String.self, forKey: .turn)
        device = try c.decodeIfPresent(String.self, forKey: .device)
        replyTo = try c.decodeIfPresent(String.self, forKey: .replyTo)
        mark = try c.decodeIfPresent(ChatMark.self, forKey: .mark)
        items = try c.decodeIfPresent([ChatItem].self, forKey: .items) ?? []
        choice = try c.decodeIfPresent(ChatChoice.self, forKey: .choice)
        read = try c.decodeIfPresent(ChatRead.self, forKey: .read) ?? (role == .user ? .none : .others)
        reaction = try c.decodeIfPresent(String.self, forKey: .reaction)
        expression = try? c.decodeIfPresent(String.self, forKey: .expression)
        job = try? c.decodeIfPresent(ChatJobReport.self, forKey: .job)
    }

    public var isFromUser: Bool { role == .user }

    /// Whether the user can put an emoji on it: something the assistant said. A card and a
    /// question are answered by their own buttons, never by an emoji (§20.9).
    public var canReact: Bool { role == .assistant && [.text, .voice, .report, .result].contains(kind) }

    /// The voice note of a voice message.
    public var audio: ChatFile? { kind == .voice ? files.first(where: \.isAudio) ?? files.first : nil }

    /// The items still waiting for the user's go.
    public var pendingItems: [ChatItem] { items.filter { $0.status == .pending } }
}

extension Sequence<ChatMessage> {
    /// What the assistant wrote after the message `seen`, its progress lines left out; none
    /// while nothing has been seen.
    public func unread(after seen: Int?) -> Int {
        guard let seen else { return 0 }
        return count(where: { $0.seq > seen && !$0.isFromUser && $0.kind != .progress })
    }
}

/// `GET /chat/messages`: oldest first; `before` is the cursor of the next older page.
public struct ChatMessagesPage: Codable, Hashable, Sendable {
    public var messages: [ChatMessage]
    public var before: Int?

    public init(messages: [ChatMessage], before: Int? = nil) {
        self.messages = messages
        self.before = before
    }
}

public enum ChatTurnStatus: String, LenientEnum, CaseIterable {
    case queued, running, done, failed, cancelled, unknown

    public static let unknownValue = ChatTurnStatus.unknown

    public var isOver: Bool { [.done, .failed, .cancelled].contains(self) }
}

/// One message of the user's and the assistant's work on it; turns run one at a time.
public struct ChatTurn: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var status: ChatTurnStatus
    public var message: String
    public var reply: String?
    public var createdAt: Date
    public var startedAt: Date?
    public var finishedAt: Date?

    public init(
        id: String, status: ChatTurnStatus, message: String, reply: String? = nil, createdAt: Date,
        startedAt: Date? = nil, finishedAt: Date? = nil
    ) {
        self.id = id
        self.status = status
        self.message = message
        self.reply = reply
        self.createdAt = createdAt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, status, message, reply
        case createdAt = "created_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }
}

public struct ChatTurnResponse: Codable, Hashable, Sendable {
    public var turn: ChatTurn

    public init(turn: ChatTurn) { self.turn = turn }
}

/// `POST /chat/choices/{id}`: a question of the assistant's starts a turn; the code's does not.
public struct ChatChoiceResponse: Codable, Hashable, Sendable {
    public var turn: ChatTurn?

    public init(turn: ChatTurn? = nil) { self.turn = turn }
}

/// `202` to `POST /chat/messages`: the message kept, and the turn that answers it.
public struct ChatSent: Codable, Hashable, Sendable {
    public var message: ChatMessage
    public var turn: ChatTurn

    public init(message: ChatMessage, turn: ChatTurn) {
        self.message = message
        self.turn = turn
    }
}

/// A file sent with a message, inline (§20.3): 4 at most, 10 MiB each, 15 MiB together.
public struct ChatUpload: Codable, Hashable, Sendable {
    public static let maxCount = 4
    public static let maxBytes = 10 * 1024 * 1024
    public static let maxTotalBytes = 15 * 1024 * 1024

    public var name: String
    public var mimetype: String
    public var data: Data

    public init(name: String, mimetype: String, data: Data) {
        self.name = name
        self.mimetype = mimetype
        self.data = data
    }

    enum CodingKeys: String, CodingKey {
        case name, mimetype, data
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        mimetype = try c.decode(String.self, forKey: .mimetype)
        let text = try c.decode(String.self, forKey: .data)
        guard let decoded = Data(base64Encoded: text) else {
            throw DecodingError.dataCorruptedError(forKey: .data, in: c, debugDescription: "data must be base64.")
        }
        data = decoded
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(mimetype, forKey: .mimetype)
        try c.encode(data.base64EncodedString(), forKey: .data)
    }
}

/// `POST /chat/messages`.
public struct ChatMessageIn: Codable, Hashable, Sendable {
    public static let textLimit = 4000

    public var text: String
    public var files: [ChatUpload]?
    /// Sent from a locked device (§20.3): the turn reads, every write waits for a tap. Left
    /// out of the body when false.
    public var locked: Bool?
    /// The id of the message this one replies to; the hub quotes it to the assistant. Left out
    /// of the body when absent (a hub that predates it refuses an unknown field).
    public var replyTo: String?
    /// `ChatCards.proof` for a hub that lists `proof_cards`, else `nil`.
    public var cards: [String]?
    /// This app shows the assistant's reaction on the message (§20.9): only for a hub that
    /// lists `chat_reactions`. Left out of the body when false.
    public var reactions: Bool?
    /// The screen the message is written from (§20.10): only for a hub that lists
    /// `chat_context`. Left out of the body when nil.
    public var context: ChatScreenContext?

    public init(
        text: String, files: [ChatUpload]? = nil, locked: Bool = false, replyTo: String? = nil, cards: [String]? = nil,
        reactions: Bool = false, context: ChatScreenContext? = nil
    ) {
        self.text = text
        self.files = files?.isEmpty == true ? nil : files
        self.locked = locked ? true : nil
        self.replyTo = replyTo
        self.cards = cards
        self.reactions = reactions ? true : nil
        self.context = context
    }

    enum CodingKeys: String, CodingKey {
        case text, files, locked, cards, reactions, context
        case replyTo = "reply_to"
    }
}

/// The screen of the app a chat message is written from (§20.10): its name, the item open on
/// it and the state that matters, as references and never as the page's text. Built through
/// `init(screen:item:state:)`, which keeps only what the hub takes: a screen of `nameOnly`
/// (settings, keys, payments) keeps its name alone.
public struct ChatScreenContext: Codable, Hashable, Sendable {
    public struct Item: Codable, Hashable, Sendable {
        public var type: String
        public var id: String
        public var title: String?

        public init(type: String, id: String, title: String? = nil) {
            self.type = type
            self.id = id
            self.title = title
        }
    }

    /// A state's value: one word (a filter, a day) or a list of words (a selection).
    public enum Value: Codable, Hashable, Sendable {
        case word(String)
        case words([String])

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let word = try? container.decode(String.self) {
                self = .word(word)
            } else {
                self = .words(try container.decode([String].self))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .word(let word): try container.encode(word)
            case .words(let words): try container.encode(words)
            }
        }
    }

    public static let nameOnly: Set<String> = [
        "settings", "accounts", "models", "passkeys", "pairing", "payments", "security", "devices", "tools",
    ]
    public static let titleLimit = 200
    public static let idLimit = 200
    public static let valueLimit = 64
    public static let stateLimit = 8
    public static let selectionLimit = 20

    public var screen: String
    public var item: Item?
    public var state: [String: Value]?

    public init(screen: String, item: Item? = nil, state: [String: Value] = [:]) {
        let name = Self.screenName(screen)
        self.screen = name
        self.item = nil
        self.state = nil
        guard !Self.nameOnly.contains(name) else { return }
        if let item, Self.isName(item.type), Self.isWord(item.id, limit: Self.idLimit) {
            let title = (item.title ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            self.item = Item(type: item.type, id: item.id, title: title.isEmpty ? nil : String(title.prefix(Self.titleLimit)))
        }
        var kept: [String: Value] = [:]
        for key in state.keys.sorted() where Self.isName(key) && kept.count < Self.stateLimit {
            switch state[key] {
            case .word(let word)?:
                if Self.isWord(word, limit: Self.valueLimit) { kept[key] = .word(word) }
            case .words(let words)?:
                let words = words.filter { Self.isWord($0, limit: Self.valueLimit) }.prefix(Self.selectionLimit)
                if !words.isEmpty { kept[key] = .words(Array(words)) }
            case nil:
                break
            }
        }
        if !kept.isEmpty { self.state = kept }
    }

    /// A screen's name as the hub takes it: `pullRequests` is `pull_requests`, `proReminders`
    /// and `persoReminders` are both `reminders`; "app" for a name that cannot be one.
    public static func screenName(_ raw: String) -> String {
        var raw = Substring(raw)
        for space in ["pro", "perso"] where raw.hasPrefix(space) {
            let rest = raw.dropFirst(space.count)
            if rest.first?.isUppercase == true { raw = rest }
        }
        var name = ""
        for character in raw where character.isASCII {
            if character.isUppercase {
                name += "_" + character.lowercased()
            } else if character.isLowercase || character.isNumber || character == "_" {
                name.append(character)
            }
        }
        while let first = name.first, !first.isLowercase { name.removeFirst() }
        name = String(name.prefix(40))
        return isName(name) ? name : "app"
    }

    private static let wordCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.:@/+=~#-")

    static func isWord(_ value: String, limit: Int) -> Bool {
        !value.isEmpty && value.count <= limit && value.allSatisfy { wordCharacters.contains($0) }
    }

    static func isName(_ value: String) -> Bool {
        guard let first = value.first, first.isASCII, first.isLowercase, value.count <= 40 else { return false }
        return value.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") }
    }
}

/// `PUT /chat/messages/{id}/reaction` (§20.9): the user's emoji on a message of the
/// assistant's, `nil` to take it back.
public struct ChatReactionIn: Codable, Hashable, Sendable {
    /// The emojis the apps offer; the hub takes any other too.
    public static let offered = ["👍", "👎", "❤️", "🙏", "😂", "🎉"]

    public var emoji: String?
    /// As on a message: only for a hub that lists `proof_cards`.
    public var cards: [String]?

    public init(emoji: String?, cards: [String]? = nil) {
        self.emoji = emoji
        self.cards = cards
    }

    enum CodingKeys: String, CodingKey {
        case emoji, cards
    }

    /// `emoji` is always in the body: `null` takes the reaction back.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(emoji, forKey: .emoji)
        try c.encodeIfPresent(cards, forKey: .cards)
    }
}

/// The message with its reaction, and the turn it started when it answers something.
public struct ChatReactionResponse: Codable, Hashable, Sendable {
    public var message: ChatMessage
    public var turn: ChatTurn?

    public init(message: ChatMessage, turn: ChatTurn? = nil) {
        self.message = message
        self.turn = turn
    }
}

/// What the request that parked an action had read (§20.5).
public enum ChatRead: String, LenientEnum, CaseIterable {
    /// Asked first in a clean request.
    case none
    /// An email, a page, a file: someone else's words may have steered it.
    case others
    /// Words aimed at an assistant were found in what it read.
    case hostile
    case unknown

    public static let unknownValue = ChatRead.unknown

    /// The level to warn at: missing reads as `others`, a level this build does not know as
    /// `hostile`, so an older app never under-warns.
    static func warning(_ read: ChatRead?) -> ChatRead {
        switch read {
        case nil: .others
        case .unknown?: .hostile
        case let known?: known
        }
    }
}

public enum ChatProposalKind: String, LenientEnum, CaseIterable {
    case write, plan, unknown

    public static let unknownValue = ChatProposalKind.unknown
}

/// An action that waits for the user's go, named by `number` and `rev` to approve it.
public struct ChatProposal: Codable, Hashable, Sendable, Identifiable {
    public var thread: String
    public var number: Int
    public var rev: String
    public var summary: String
    /// The same in one short line, as on the card's item.
    public var short: String?
    public var tool: String
    public var kind: ChatProposalKind
    public var read: ChatRead
    /// The card it is on, in `lineup`.
    public var message: String?
    public var createdAt: Date
    public var expiresAt: Date
    /// The email it sends (`mail_send`), as on the card's item.
    public var email: ChatEmail?
    public var hold: String?
    public var undoUntil: Date?
    private var emailField: Bool
    /// What its own card shows, as on the card's item.
    public var proof: ChatProof?
    public private(set) var needsProof: Bool

    /// The tool whose proposals send an email.
    public static let sendEmailTool = "send_email_draft"

    public init(
        thread: String = ChatThread.lineup, number: Int, rev: String, summary: String, short: String? = nil, tool: String,
        kind: ChatProposalKind = .write, read: ChatRead = .none, message: String? = nil, createdAt: Date,
        expiresAt: Date, email: ChatEmail? = nil, hold: String? = nil, undoUntil: Date? = nil, proof: ChatProof? = nil
    ) {
        self.proof = proof
        needsProof = proof != nil
        self.thread = thread
        self.number = number
        self.rev = rev
        self.summary = summary
        self.short = short
        self.tool = tool
        self.kind = kind
        self.read = read
        self.message = message
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.email = email
        self.hold = hold
        self.undoUntil = undoUntil
        emailField = email != nil
    }

    public var id: String { "\(thread)#\(number)" }

    /// It sends an email: approved by its own tap, never with others.
    public var sendsEmail: Bool { emailField || tool == Self.sendEmailTool }

    /// As a card's item, for the poll that answers it.
    public var item: ChatItem {
        ChatItem(
            number: number, rev: rev, summary: summary, short: short, read: read, status: .pending, email: email,
            sendsEmail: sendsEmail, hold: hold, undoUntil: undoUntil, proof: proof, needsProof: needsProof)
    }

    enum CodingKeys: String, CodingKey {
        case thread, number, rev, summary, short, tool, kind, read, message, email, hold, proof
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case undoUntil = "undo_until"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        thread = try c.decodeIfPresent(String.self, forKey: .thread) ?? ChatThread.lineup
        number = try c.decode(Int.self, forKey: .number)
        rev = try c.decode(String.self, forKey: .rev)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        short = try? c.decodeIfPresent(String.self, forKey: .short)
        tool = try c.decodeIfPresent(String.self, forKey: .tool) ?? ""
        kind = try c.decodeIfPresent(ChatProposalKind.self, forKey: .kind) ?? .write
        read = ChatRead.warning(try c.decodeIfPresent(ChatRead.self, forKey: .read))
        message = try c.decodeIfPresent(String.self, forKey: .message)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        expiresAt = try c.decode(Date.self, forKey: .expiresAt)
        let send = try EmailSendFields(from: decoder)
        email = send.email
        emailField = send.sendsEmail
        hold = send.hold
        undoUntil = send.undoUntil
        let proving = try ProofFields(from: decoder)
        proof = proving.proof
        needsProof = proving.needsProof
    }
}

public struct ChatProposalsResponse: Codable, Hashable, Sendable {
    public var proposals: [ChatProposal]

    public init(proposals: [ChatProposal]) { self.proposals = proposals }
}

/// `POST /chat/proposals/approve` and `/decline`: all or nothing, each item by number and rev.
public struct ChatProposalSelection: Codable, Hashable, Sendable {
    public struct Item: Codable, Hashable, Sendable {
        public var number: Int
        public var rev: String
        /// The digest of the email card this app drew, on an approve only: the hub sends no email
        /// without it (`409 card_unseen`). Absent from every other item, which older hubs reject.
        public var email: String?
        /// The user's proof, on the approve of an item that needs one, sent alone.
        public var proof: ChatProofAnswer?

        public init(number: Int, rev: String, email: String? = nil, proof: ChatProofAnswer? = nil) {
            self.number = number
            self.rev = rev
            self.email = email
            self.proof = proof
        }
    }

    public var thread: String
    public var items: [Item]
    /// As on a message: only for a hub that lists `proof_cards`, and never on a decline.
    public var cards: [String]?

    public init(thread: String, items: [Item], cards: [String]? = nil) {
        self.thread = thread
        self.items = items
        self.cards = cards
    }

    /// One item with the user's proof.
    public init(proving item: ChatItem, with proof: ChatProofAnswer) {
        self.init(
            thread: ChatThread.lineup, items: [Item(number: item.number, rev: item.rev, proof: proof)], cards: ChatCards.proof)
    }

    /// The items of a card of the `lineup` thread, each email naming the card drawn.
    public init(cardItems: [ChatItem]) {
        self.init(thread: ChatThread.lineup, items: cardItems.map { Item(number: $0.number, rev: $0.rev, email: $0.email?.digest) })
    }

    public init(_ proposals: [ChatProposal]) {
        self.init(
            thread: proposals.first?.thread ?? ChatThread.lineup,
            items: proposals.map { Item(number: $0.number, rev: $0.rev, email: $0.email?.digest) })
    }

    /// The same items without the cards' digests: a decline names none.
    public var declining: ChatProposalSelection {
        ChatProposalSelection(thread: thread, items: items.map { Item(number: $0.number, rev: $0.rev) })
    }
}

public struct ChatOutcome: Codable, Hashable, Sendable {
    public struct Done: Codable, Hashable, Sendable {
        public var number: Int
        public var summary: String
        public var note: String?
        /// An email send held after the tap, when the hub says so here already.
        public var hold: String?
        public var undoUntil: Date?

        public init(number: Int, summary: String, note: String? = nil, hold: String? = nil, undoUntil: Date? = nil) {
            self.number = number
            self.summary = summary
            self.note = note
            self.hold = hold
            self.undoUntil = undoUntil
        }

        enum CodingKeys: String, CodingKey {
            case number, summary, note, hold
            case undoUntil = "undo_until"
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            number = try c.decode(Int.self, forKey: .number)
            summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
            note = try c.decodeIfPresent(String.self, forKey: .note)
            hold = try? c.decodeIfPresent(String.self, forKey: .hold)
            undoUntil = try? c.decodeIfPresent(Date.self, forKey: .undoUntil)
        }
    }

    public struct Failed: Codable, Hashable, Sendable {
        public var number: Int
        public var summary: String
        public var error: String

        public init(number: Int, summary: String, error: String) {
            self.number = number
            self.summary = summary
            self.error = error
        }
    }

    public var thread: String
    public var done: [Done]
    public var failed: [Failed]
    public var declined: [Int]
    /// The result as the lineup thread shows it; `null` for another thread.
    public var message: ChatMessage?

    public init(
        thread: String = ChatThread.lineup, done: [Done] = [], failed: [Failed] = [], declined: [Int] = [],
        message: ChatMessage? = nil
    ) {
        self.thread = thread
        self.done = done
        self.failed = failed
        self.declined = declined
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case thread, done, failed, declined, message
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        thread = try c.decodeIfPresent(String.self, forKey: .thread) ?? ChatThread.lineup
        done = try c.decodeIfPresent([Done].self, forKey: .done) ?? []
        failed = try c.decodeIfPresent([Failed].self, forKey: .failed) ?? []
        declined = try c.decodeIfPresent([Int].self, forKey: .declined) ?? []
        message = try c.decodeIfPresent(ChatMessage.self, forKey: .message)
    }
}

public struct ChatOutcomeResponse: Codable, Hashable, Sendable {
    public var outcome: ChatOutcome

    public init(outcome: ChatOutcome) { self.outcome = outcome }
}

public struct ChatChoiceAnswer: Codable, Hashable, Sendable {
    public var selected: [String]
    /// As on a message: only for a hub that lists `proof_cards`.
    public var cards: [String]?

    public init(selected: [String], cards: [String]? = nil) {
        self.selected = selected
        self.cards = cards
    }
}

/// The `state` event: whether the assistant works, since when, on what.
public struct ChatState: Codable, Hashable, Sendable {
    public var working: Bool
    public var turn: String?
    public var since: Date?
    public var progress: String?

    public init(working: Bool, turn: String? = nil, since: Date? = nil, progress: String? = nil) {
        self.working = working
        self.turn = turn
        self.since = since
        self.progress = progress
    }

    enum CodingKeys: String, CodingKey {
        case working, turn, since, progress
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        working = try c.decodeIfPresent(Bool.self, forKey: .working) ?? false
        turn = try c.decodeIfPresent(String.self, forKey: .turn)
        since = try c.decodeIfPresent(Date.self, forKey: .since)
        progress = try c.decodeIfPresent(String.self, forKey: .progress)
    }

    public init(_ thread: ChatThread) {
        self.init(working: thread.working, turn: thread.turn, since: thread.since, progress: thread.progress)
    }
}

/// One event of `GET /chat/events` (§20.4), decoded from its `event:` name and `data:` JSON.
public enum ChatEvent: Hashable, Sendable {
    case message(ChatMessage)
    case messageChanged(ChatMessage)
    case turn(ChatTurn)
    case state(ChatState)
    case proposals(thread: String, [ChatProposal])

    private struct ProposalsData: Decodable {
        var thread: String?
        var proposals: [ChatProposal]
    }

    /// `nil` for an event this build does not know, or whose data does not decode.
    public init?(name: String, data: Data) {
        let decoder = HubJSON.decoder()
        switch name {
        case "message":
            guard let value = try? decoder.decode(ChatMessage.self, from: data) else { return nil }
            self = .message(value)
        case "message_changed":
            guard let value = try? decoder.decode(ChatMessage.self, from: data) else { return nil }
            self = .messageChanged(value)
        case "turn":
            guard let value = try? decoder.decode(ChatTurn.self, from: data) else { return nil }
            self = .turn(value)
        case "state":
            guard let value = try? decoder.decode(ChatState.self, from: data) else { return nil }
            self = .state(value)
        case "proposals":
            guard let value = try? decoder.decode(ProposalsData.self, from: data) else { return nil }
            self = .proposals(thread: value.thread ?? ChatThread.lineup, value.proposals)
        default:
            return nil
        }
    }
}

/// Reads a `text/event-stream` line by line (the WHATWG rules the hub's stream needs: `event`,
/// `data` over several lines, `id`, comments, a blank line ending each event).
public struct ServerSentEventParser: Sendable {
    public struct Event: Hashable, Sendable {
        public var name: String
        public var data: String
        public var id: String?

        public init(name: String, data: String, id: String? = nil) {
            self.name = name
            self.data = data
            self.id = id
        }
    }

    private var name = ""
    private var data: [String] = []
    private var id: String?
    /// The last `id` seen, for `Last-Event-ID` on a reconnect.
    public private(set) var lastEventID: String?

    public init(lastEventID: String? = nil) {
        self.lastEventID = lastEventID
    }

    /// Feeds one line without its line break; returns the event a blank line completes.
    public mutating func feed(_ rawLine: String) -> Event? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty {
            defer {
                name = ""
                data = []
                id = nil
            }
            guard !data.isEmpty else { return nil }
            return Event(name: name.isEmpty ? "message" : name, data: data.joined(separator: "\n"), id: id)
        }
        if line.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": data.append(String(value))
        case "id" where !value.contains("\0"):
            id = String(value)
            lastEventID = String(value)
        default: break
        }
        return nil
    }
}
