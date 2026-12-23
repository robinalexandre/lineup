import Foundation
import HubAPI
import HubCore
import HubDesign

/// Where each overview row goes, and how the server's words map onto the design system's.
/// Named apart (`today…`) so the feature items built beside this one never collide with it.
enum TodayMapping {
    static func route(for item: AttentionItem) -> Route? {
        switch item.kind {
        case .pr: .dev(.pullRequest(id: item.itemID))
        case .review: .dev(.review(id: item.itemID))
        case .build: .dev(.run(id: item.itemID))
        case .issue: .dev(.issue(id: item.itemID))
        case .reminder: .reminders(.detail(id: item.itemID))
        case .handoff: .handoffs(.detail(id: item.itemID))
        case .task: .tasks(.list)
        // A session's prompt is answered in its session, where its card waits (§8.4).
        case .prompt: item.sessionID.map { .sessions(.transcript(id: $0, message: nil)) }
        case .deployment: .dev(.deployment(id: item.itemID))
        // A terminal session waiting in its terminal: its transcript, to read what it asks.
        case .terminal: .sessions(.transcript(id: item.sessionID ?? item.itemID, message: nil))
        // A chat that needs the user: Settings › Assistant, where the chat says what to do.
        case .channel: .settings(.section(.assistant))
        // What a connected tool asks to send: Connected tools, where its whole text is read (§39).
        case .tool: .settings(.tools)
        // "L’assistant a estimé tes repas" comes with no kind of its own.
        case .unknown: item.reason == .estimated ? .meals(.day(nil)) : nil
        }
    }

    /// A reminder of later today as a row of Today, so it takes the reminders' actions.
    static func item(_ reminder: Reminder) -> AttentionItem {
        AttentionItem(
            kind: .reminder, itemID: reminder.id, space: reminder.space, title: reminder.title, ref: reminder.group,
            reason: .unknown, tone: .quiet)
    }

    /// A task the assistant runs today as a row of Today.
    static func item(_ task: AssistantTask) -> AttentionItem {
        AttentionItem(kind: .task, itemID: task.id, space: task.space, title: task.title, reason: .unknown, tone: .quiet)
    }

    /// Refs of dev items are drawn monospaced (`widgets #412`); the others are plain text.
    static func isRef(_ item: AttentionItem) -> Bool {
        switch item.kind {
        case .pr, .review, .build, .issue: true
        default: false
        }
    }

    /// The toast of a write the server refused (DESIGN §10).
    static func writeFailure(_ error: APIError) -> String {
        switch errorCase(error, dataFrom: nil) {
        case .unknown, .offline: CommonCopy.sendFailed
        case let other: ErrorCopy.message(for: other)
        }
    }

    static func status(for item: AttentionItem) -> ItemStatus {
        ItemStatus(item.workStatus)
    }

    static func space(_ space: Space) -> SpaceKind {
        space == .pro ? .pro : .perso
    }

    static func scopeKind(_ scope: Scope) -> ScopeKind {
        switch scope {
        case .all: .all
        case .pro: .pro
        case .perso: .perso
        }
    }

    static func scope(_ kind: ScopeKind) -> Scope {
        switch kind {
        case .all: .all
        case .pro: .pro
        case .perso: .perso
        }
    }

    /// The copy case of DESIGN §10 for a failed read. `dataFrom` is the time of what stays shown.
    static func errorCase(_ error: APIError, dataFrom: Date?) -> ErrorCase {
        switch error {
        case .unauthorized, .notPaired: .unauthorized
        case .notFound: .notFound
        case .rateLimited, .proofBlocked: .rateLimited
        case .upstream: .upstream(dataFrom: dataFrom)
        case .offline: .offline
        case .timedOut, .server, .transport, .disabled: .server(lastSync: dataFrom)
        case .tooLarge: .tooLarge
        case .changedElsewhere: .changedElsewhere
        case .hostUnreachable: .hostUnreachable
        case .hostRefused(let detail): .hostRefused(detail: detail)
        case .nameTaken: .nameTaken
        case .runsByItself: .runsByItself
        case .invalid(let field, let detail): .invalid(field: field, detail: detail)
        case .badRequest, .forbidden, .gap, .decoding, .encoding, .cancelled: .unknown
        }
    }

    static func freshness(_ source: Source, in sources: Sources) -> Freshness? {
        let kind: FreshnessSource
        switch source {
        case .github: kind = .github
        case .ado: kind = .work
        case .notes: kind = .notes
        case .kb: kind = .kb
        case .unknown: return nil
        }
        guard let value = sources[source] else { return nil }
        return Freshness(
            source: kind, refreshedAt: value.refreshedAt, refreshedBy: value.refreshedBy,
            lowPower: value.isLowPower, errors: value.errors)
    }

    /// One "veille" error chip for the whole footer: the first source reporting errors carries
    /// every distinct error in its popover, the others keep their freshness chip alone.
    static func footerChips(_ chips: [Freshness]) -> [Freshness] {
        var errors: [String] = []
        for chip in chips {
            for error in chip.errors where !errors.contains(error) { errors.append(error) }
        }
        guard let first = chips.firstIndex(where: { !$0.errors.isEmpty }) else { return chips }
        var result = chips
        for index in result.indices { result[index].errors = index == first ? errors : [] }
        return result
    }

    /// The sources a scope shows, in the footer's order (DESIGN §5): Azure DevOps and GitHub are Pro.
    static func sources(in scope: Scope) -> [Source] {
        scope == .perso ? [.notes] : [.github, .ado, .notes]
    }

    /// PR, issue and review titles are written in English; VoiceOver reads them with that voice.
    static func titleLanguage(for item: AttentionItem) -> Locale.Language? {
        switch item.kind {
        case .pr, .review, .issue, .build: Locale.Language(identifier: "en")
        default: nil
        }
    }
}
