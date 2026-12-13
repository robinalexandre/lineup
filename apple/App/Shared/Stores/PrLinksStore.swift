import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// A PR as a session links to it, from wherever the app holds it: a row of the dev activity (named
/// by its id, its `repo` being the name alone), or what a session's own link says.
struct PullRequestRef: Hashable, Sendable {
    var id: String?
    /// `owner/name`, when it can be told: a typed number needs it, a row of the dev activity does not.
    var repo: String?
    var number: Int
    var url: String?
    var status: String?
    var title: String?

    init(id: String? = nil, repo: String?, number: Int, url: String? = nil, status: String? = nil, title: String? = nil) {
        self.id = id
        self.repo = repo
        self.number = number
        self.url = url
        self.status = status
        self.title = title
    }

    init(_ pr: PullRequest) {
        self.init(
            id: pr.id, repo: Self.ownerRepo(url: pr.url, name: pr.repo), number: pr.number, url: pr.url, status: pr.status.linkStatus,
            title: pr.title)
    }

    init(_ pr: RecentPR) {
        self.init(
            id: pr.id, repo: Self.ownerRepo(url: pr.url, name: pr.repo), number: pr.number, url: pr.url, status: pr.status.linkStatus,
            title: pr.title)
    }

    init(_ link: SessionPR) {
        self.init(id: link.id, repo: link.repo, number: link.number, url: link.url, status: link.status, title: link.title)
    }

    /// `#412`, with the repository's name before it when there is one: `widgets #412`.
    var label: String { repo.map { "\($0.split(separator: "/").last.map(String.init) ?? $0) #\(number)" } ?? "#\(number)" }

    /// What the session lists once linked.
    var link: SessionPR { SessionPR(repo: repo, number: number, url: url, id: id, status: status, title: title, manual: true) }

    /// `acme/widgets` from a PR's link and its repository's name, as the hub names it
    /// (`github.com/acme/widgets/pull/12`: the owner is the first segment); `nil` when the
    /// link says nothing of it.
    static func ownerRepo(url: String, name: String) -> String? {
        guard let parts = URL(string: url)?.pathComponents.filter({ $0 != "/" }), let owner = parts.first, !owner.isEmpty else { return nil }
        return "\(owner)/\(name)"
    }

    /// The hub routes `repo` only as `owner/name`.
    static func isRepository(_ text: String) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return parts.count == 2
            && parts.allSatisfy { !$0.isEmpty && $0.count <= 100 && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }
}

extension PRStatus {
    /// `open`, `merged` or `closed`, as a session's PR names the state.
    fileprivate var linkStatus: String? {
        if isMerged { return "merged" }
        if self == .closed || self == .abandoned { return "closed" }
        return isOpen ? "open" : nil
    }
}

/// A PR linked to a session, or unlinked, by hand (DESIGN §4.5, hub-api.md §8.8). Optimistic:
/// the session and the PR row change at once, the hub's answer replaces what was shown, and a
/// refusal puts back this write's own change with a toast. Not queued: it makes no sense later.
@Observable @MainActor
final class PrLinksStore {
    private let repository: Repository
    private let sessions: SessionsStore
    private let dev: DevStore

    init(repository: Repository, sessions: SessionsStore, dev: DevStore) {
        self.repository = repository
        self.sessions = sessions
        self.dev = dev
    }

    @discardableResult
    func link(_ pr: PullRequestRef, to session: SessionSummary) async -> OptimisticOutcome<SessionPrLinks> {
        let before = session.prs.first { $0.names(repo: pr.repo, number: pr.number) }
        let place = session.prs.firstIndex { $0.names(repo: pr.repo, number: pr.number) }
        let endpoint =
            pr.id != nil
            ? Routes.Sessions.linkPR(session.id, pr: pr.id ?? "")
            : Routes.Sessions.linkPR(session.id, repo: pr.repo ?? "", number: pr.number)
        let shown = PRSession(id: session.id, machine: session.machine, title: session.title, branch: session.branch, open: session.open)
        return await repository.mutate(
            SessionsCopy.string("sessions.prlinks.label.link \(pr.label)"), endpoint, queues: false,
            apply: {
                self.sessions.change(session.id) { $0.link(pr.link) }
                if let id = pr.id { self.dev.changeSessions(ofPR: id) { $0.removeAll { $0.id == session.id }; $0.insert(shown, at: 0) } }
            },
            rollback: {
                self.sessions.change(session.id) { $0.restore(before, at: place, repo: pr.repo, number: pr.number) }
                if let id = pr.id, before == nil { self.dev.changeSessions(ofPR: id) { $0.removeAll { $0.id == session.id } } }
            },
            settle: { answer in self.sessions.change(session.id) { $0.apply(answer) } })
    }

    @discardableResult
    func unlink(_ pr: PullRequestRef, from session: SessionSummary) async -> OptimisticOutcome<SessionPrLinks> {
        let before = session.prs.first { $0.names(repo: pr.repo, number: pr.number) }
        let place = session.prs.firstIndex { $0.names(repo: pr.repo, number: pr.number) }
        let endpoint =
            pr.id != nil
            ? Routes.Sessions.unlinkPR(session.id, pr: pr.id ?? "")
            : Routes.Sessions.unlinkPR(session.id, repo: pr.repo ?? "", number: pr.number)
        let shown = PRSession(id: session.id, machine: session.machine, title: session.title, branch: session.branch, open: session.open)
        return await repository.mutate(
            SessionsCopy.string("sessions.prlinks.label.unlink \(pr.label)"), endpoint, queues: false,
            apply: {
                self.sessions.change(session.id) { $0.unlink(repo: pr.repo, number: pr.number) }
                if let id = pr.id { self.dev.changeSessions(ofPR: id) { $0.removeAll { $0.id == session.id } } }
            },
            rollback: {
                self.sessions.change(session.id) { $0.restore(before, at: place, repo: pr.repo, number: pr.number) }
                if let id = pr.id, before != nil {
                    self.dev.changeSessions(ofPR: id) { sessions in
                        if !sessions.contains(where: { $0.id == session.id }) { sessions.insert(shown, at: 0) }
                    }
                }
            },
            settle: { answer in self.sessions.change(session.id) { $0.apply(answer) } })
    }
}
