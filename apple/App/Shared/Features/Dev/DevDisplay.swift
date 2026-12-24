import Foundation
import HubCore
import HubDesign

// How dev items read on screen: their status, their section, their freshness (DESIGN §4.2, §6.2).

extension PullRequest {
    var devStatus: ItemStatus {
        if parked != nil { return .parked }
        if ack != nil && !attention { return .acknowledged }
        if status.isFinal { return waitingCode.isMerged ? .ready : .quiet }
        return Self.status(tone: tone, code: waitingCode, ciState: ciState)
    }

    /// The server's tone, which already quiets acked and reviewed PRs, read in the shared
    /// vocabulary, as Today does: a CI to handle is a failure, the rest needs the user.
    private static func status(tone: Tone, code: WaitingCode, ciState: CIState) -> ItemStatus {
        switch tone {
        case .attention: return [.ciFix, .ciRequeue].contains(code) ? .failed : .attention
        case .ok: return .ready
        case .pending: return ciState == .running || code == .ci ? .running : .waiting
        case .quiet: return .quiet
        }
    }

    var devURL: URL? { URL(string: url) }

    /// What the PR needs from Sam when its waiting phrase does not say it: a conflict, or a
    /// person's unread comment ("Commentaire de Jane Doe").
    var attentionReason: String? {
        guard attention, !waitingCode.isOurs else { return nil }
        if conflicts { return DevCopy.string("dev.waiting.conflict_fix") }
        guard unread > 0, let comment = changes.first(where: \.isHumanComment) else { return nil }
        return ChangeLine(comment, votes: votes).rowHeadline
    }

    /// The waiting phrase's own status: its code's tone when the attention comes from
    /// `attentionReason`, the PR's status otherwise.
    var waitingStatus: ItemStatus {
        guard attentionReason != nil else { return devStatus }
        return Self.status(tone: waitingCode.tone, code: waitingCode, ciState: ciState)
    }

    /// Why pr-watch follows the PR, from the server's English note.
    enum TrackingNote: String {
        case opened = "opened by you"
        case approved = "approved by you"
        case assigned = "assigned to you"
        case reviewRequested = "review requested"
    }

    var trackingNote: TrackingNote? { note.flatMap(TrackingNote.init(rawValue:)) }

    /// "jusqu'au 2 déc." or "jusqu'à ce qu'elle change", for an acked PR.
    func ackPhrase(ages: RelativeAge = RelativeAge()) -> String? {
        guard let ack else { return nil }
        if let day = ack.untilDay, let date = day.start(in: .current) {
            return DevCopy.string("dev.ack.until \(ages.shortDate(date, now: HubClock.now))")
        }
        return DevCopy.string("dev.ack.open")
    }

    /// The row's section of DESIGN §6.2.
    var devSection: PRSection {
        if status.isFinal { return .recent }
        if parked != nil { return .parked }
        if attention { return .attention }
        if waitingCode != .changesFromUs, reviewed || waitingCode == .merge { return .ready }
        return .others
    }

    /// The text Azure DevOps's PC or GitHub let through: the description, never markdown.
    var descriptionLines: [Substring] {
        description.split(separator: "\n", omittingEmptySubsequences: false)
    }
}

/// The sections of the PR list, in order (DESIGN §6.2).
enum PRSection: String, CaseIterable, Identifiable, Hashable {
    case attention
    case review
    case others
    case ready
    case parked
    case recent

    var id: String { rawValue }

    var title: String { DevCopy.named("dev.section.\(rawValue)") }

    /// De côté and the recent ones start collapsed.
    var collapsedByDefault: Bool { self == .parked || self == .recent }
}

extension ReviewRequest {
    var devURL: URL? { URL(string: url) }
}

extension Build {
    var devStatus: ItemStatus {
        if ack != nil && status == .failed { return .acknowledged }
        return ItemStatus(WorkStatus(build: status))
    }

    var runTitle: String { "\(pipeline) \(number)" }
    var devURL: URL? { URL(string: url) }

    /// "4 min 12", or nil before it starts.
    func runDuration(now: Date = HubClock.now) -> String? {
        duration(now: now).map { Formatters.duration(Int($0)) }
    }
}

extension TrackedIssue {
    var devStatus: ItemStatus {
        if state == .closed { return .quiet }
        return unread > 0 ? .waiting : .quiet
    }

    var devURL: URL? { URL(string: url) }
    var devRepoPath: String { "\(owner)/\(repo)" }
}

extension RecentPR {
    var devURL: URL? { URL(string: url) }
}

extension DevActivity {
    var githubFreshness: Freshness {
        Freshness(
            source: .github, refreshedAt: sources.github?.refreshedAt, refreshedBy: sources.github?.refreshedBy,
            lowPower: sources.github?.isLowPower ?? false, errors: sources.github?.errors ?? [])
    }

    var workFreshness: Freshness {
        Freshness(
            source: .work, refreshedAt: sources.ado?.refreshedAt, refreshedBy: sources.ado?.refreshedBy,
            lowPower: sources.ado?.isLowPower ?? false, errors: sources.ado?.errors ?? [])
    }

    func freshness(for host: DevHost) -> Freshness {
        host.isWork ? workFreshness : githubFreshness
    }

    /// Azure DevOps rows past the stale threshold are drawn "as last seen" (DESIGN §4.4).
    func isAsLastSeen(_ host: DevHost, now: Date = .now) -> Bool {
        host.isWork && workFreshness.level(now: now) == .stale
    }

    /// The hosts the given items come from, GitHub first.
    func hosts(of items: [DevHost]) -> [DevHost] {
        [DevHost.github, .ado].filter { items.contains($0) }
    }
}

/// Items grouped by repo, keeping the server's order (repo, then merge order).
struct RepoGroup<Item: Identifiable>: Identifiable {
    let repo: String
    var items: [Item]
    var id: String { repo }

    static func group(_ items: [Item], by repo: (Item) -> String) -> [RepoGroup] {
        var groups: [RepoGroup] = []
        for item in items {
            let key = repo(item)
            if let index = groups.firstIndex(where: { $0.repo == key }) {
                groups[index].items.append(item)
            } else {
                groups.append(RepoGroup(repo: key, items: [item]))
            }
        }
        return groups
    }
}

// MARK: Change lines

/// One line of "Nouveautés" as the screen tells it, in French, from pr-watch's English line.
struct ChangeLine: Identifiable, Hashable {
    enum Kind: Hashable {
        case comment
        case vote
        case status
        case check
        case conflict
        case ciGreen
        case other
    }

    let id: String
    let kind: Kind
    let headline: String
    let author: String?
    let isBot: Bool
    let file: String?
    /// Someone else's words: plain quoted text, links never live.
    let quote: String?
    /// A machine line in monospaced: `build passed → failed`.
    let detail: String?
    private let isLabel: Bool
    private let failed: Bool
    private let isIssue: Bool

    var symbol: String {
        switch kind {
        case .comment: "text.bubble"
        case .vote: "hand.thumbsup"
        case .status: "arrow.right"
        case .check: failed ? "xmark.seal" : "checkmark.seal"
        case .ciGreen: "checkmark.seal"
        case .conflict: "arrow.triangle.merge"
        case .other: "circle.fill"
        }
    }

    init(_ change: Change, votes: [Vote] = [], issue: Bool = false) {
        id = change.id
        author = change.author
        isBot = change.bot
        file = change.file
        isIssue = issue
        let lower = change.text.lowercased().trimmingCharacters(in: .whitespaces)
        failed = lower.contains("-> failed") || lower.hasSuffix("failed")
        isLabel = lower.hasPrefix("labeled ") || lower.hasPrefix("unlabeled ")
        switch change.kind {
        case .comment:
            kind = .comment
            let who = change.author ?? DevCopy.string("dev.change.someone")
            headline = issue ? ChangeLine.issueComment(by: change.author) : who
            quote = change.excerpt.map(ChangeLine.unlinked)
            detail = nil
        case .vote:
            kind = .vote
            let who = change.author ?? DevCopy.string("dev.change.someone")
            if let vote = votes.first(where: { $0.reviewer == who }) {
                headline = "\(who) \(DevCopy.vote(vote.vote))"
            } else {
                headline = DevCopy.string("dev.change.voted \(who)")
            }
            quote = nil
            detail = nil
        case .status:
            kind = .status
            headline = ChangeLine.statusHeadline(change.text, issue: issue)
            quote = nil
            detail = nil
        case .check:
            kind = .check
            headline = ChangeLine.checkHeadline(change.text)
            quote = nil
            detail = ChangeLine.machineLine(change.text)
        case .conflict:
            kind = .conflict
            headline = DevCopy.string("dev.change.conflict")
            quote = nil
            detail = ChangeLine.machineLine(change.text)
        case .ciGreen:
            kind = .ciGreen
            headline = DevCopy.string("dev.change.ci_green")
            quote = nil
            detail = nil
        case .unknown:
            kind = .other
            headline = ChangeLine.unlinked(change.text)
            quote = nil
            detail = nil
        }
    }

    /// pr-watch writes "build passed -> failed https://…": arrows become →, URLs are dropped
    /// so no link from someone else's data is ever live, and the check states on either side of
    /// the arrow read in French, as the check rows say them ("build réussi → échoué").
    static func machineLine(_ text: String) -> String {
        let line = unlinked(text).replacingOccurrences(of: "->", with: "→").trimmingCharacters(in: .whitespaces)
        return line.replacing(/(\S+)( → )(\S+)/) { match in
            "\(frenchState(String(match.output.1)))\(match.output.2)\(frenchState(String(match.output.3)))"
        }
    }

    private static func frenchState(_ word: String) -> String {
        guard let state = CheckState(rawValue: word.lowercased()), state != .unknown else { return word }
        return DevCopy.check(state)
    }

    static func unlinked(_ text: String) -> String {
        text.replacing(/https?:\/\/\S+/, with: "").replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func checkHeadline(_ text: String) -> String {
        let lower = text.lowercased()
        if lower == "ci failed" { return DevCopy.string("dev.ci.failed") }
        if lower == "ci green" || lower == "ci passed" { return DevCopy.string("dev.ci.green") }
        if lower.contains("-> failed") { return DevCopy.string("dev.change.check_failed") }
        if lower.contains("-> passed") { return DevCopy.string("dev.change.check_passed") }
        return DevCopy.string("dev.change.check")
    }

    /// "nouveau commentaire de Jane", "nouveau commentaire de Sam" (DESIGN §6.4).
    static func issueComment(by author: String?) -> String {
        guard let author, !author.isEmpty else { return DevCopy.string("dev.issue.change.comment") }
        if startsWithVowel(author) {
            return DevCopy.string("dev.issue.change.comment_elided \(author)")
        }
        return DevCopy.string("dev.issue.change.comment_by \(author)")
    }

    /// The line in an unfolded row, where no quote follows: a comment says whose it is
    /// ("Commentaire de jane (bot)"); the detail's `ChangeRow` keeps the author alone.
    var rowHeadline: String {
        guard kind == .comment, !isIssue else { return headline }
        let who = author ?? DevCopy.string("dev.change.someone")
        var text = ChangeLine.startsWithVowel(who)
            ? DevCopy.string("dev.change.comment_elided \(who)")
            : DevCopy.string("dev.change.comment_by \(who)")
        if isBot { text += " " + DevCopy.string("dev.change.bot") }
        return text
    }

    /// The first line of someone else's words, for an unfolded row.
    var rowExcerpt: String? {
        guard let quote else { return nil }
        let first = quote.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces)
        return first?.isEmpty == false ? first : nil
    }

    static func startsWithVowel(_ name: String) -> Bool {
        guard let first = name.first else { return false }
        return "aeiouyàâäéèêëîïôöùûü".contains(first.lowercased())
    }

    /// Whether the line tells the item's state (closed, reopened, merged), not a label.
    var tellsState: Bool { kind == .status && !isLabel }

    /// "closed (not planned)" → "fermée (non planifiée)", "labeled bug" → "étiquette bug". The
    /// lines of an issue are in lower case, as DESIGN §6.4 gives them.
    private static func statusHeadline(_ text: String, issue: Bool) -> String {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        if lower == "closed (not planned)" { return DevCopy.string("dev.issue.closed.not_planned") }
        if lower == "closed (completed)" { return DevCopy.string("dev.issue.closed.completed") }
        if lower == "reopened" { return issue ? DevCopy.string("dev.issue.change.reopened") : DevCopy.string("dev.change.reopened") }
        if lower.hasPrefix("labeled ") {
            let label = String(text.dropFirst(8))
            return issue ? DevCopy.string("dev.issue.change.labeled \(label)") : DevCopy.string("dev.change.labeled \(label)")
        }
        if lower.hasPrefix("unlabeled ") {
            let label = String(text.dropFirst(10))
            return issue ? DevCopy.string("dev.issue.change.unlabeled \(label)") : DevCopy.string("dev.change.unlabeled \(label)")
        }
        if let arrow = lower.range(of: "->") {
            let to = lower[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
            switch to {
            case "merged", "completed": return DevCopy.string("dev.change.merged")
            case "closed": return issue ? DevCopy.string("dev.issue.closed") : DevCopy.string("dev.change.closed")
            case "abandoned": return DevCopy.string("dev.change.abandoned")
            case "open", "active": return DevCopy.string("dev.change.reopened")
            default: break
            }
        }
        return machineLine(text)
    }
}
