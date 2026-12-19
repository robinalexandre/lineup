import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// GitHub Projects (hub-api.md §38, served with `dev`): the projects the hub's GitHub token reaches,
/// one opened as a board by its Status field or as a table, and a card moved to another status.
/// A hub with the dev activity off, an older one, or one with no GitHub token answers `404`: then
/// `isAbsent` is set and Réglages shows nothing of it. A token without the `project` scope is not a
/// failure: `scopeMissing` says so in words.
@MainActor
@Observable
final class GithubProjectsStore {
    /// What a move came to.
    enum Move: Equatable {
        case moved(to: String?)
        /// The card was not as shown: nothing was written and it was read again.
        case changed
    }

    @ObservationIgnored let repository: Repository

    private(set) var projects: [GithubProject] = []
    private(set) var more = false
    private(set) var listError: APIError?
    private(set) var isLoaded = false
    private(set) var isLoading = false
    private(set) var isAbsent = false

    /// The project open, with its cards, and the field its board groups by (nil: Status).
    private(set) var view: GithubProjectView?
    private(set) var viewError: APIError?
    private(set) var isLoadingView = false
    private(set) var grouping: String?
    private var openID: String?

    init(repository: Repository) {
        self.repository = repository
    }

    /// The token has no `project` scope: the hub says so with `409 scope_missing`.
    var scopeMissing: Bool { Self.isScopeMissing(listError) || Self.isScopeMissing(viewError) }

    static func isScopeMissing(_ error: APIError?) -> Bool {
        if case .server(_, "scope_missing"?, _)? = error { return true }
        return false
    }

    /// Enough to know whether the hub serves projects at all; a token without the scope still shows the row.
    func probe() async {
        guard !isLoaded, !isLoading, listError == nil else { return }
        await refresh()
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do throws(APIError) {
            let page = try await repository.client.send(Routes.GithubProjects.projects())
            projects = page.projects
            more = page.more
            listError = nil
            isAbsent = false
            isLoaded = true
        } catch {
            guard error != .cancelled else { return }
            if error.isNotOnThisServer {
                isAbsent = true
                projects = []
            }
            listError = error
        }
    }

    /// Opens a project, or reads the one open again (a card changed, a pull to refresh).
    func open(_ id: String, grouping field: String? = nil) async {
        if openID != id {
            view = nil
            grouping = nil
        }
        openID = id
        if let field { grouping = field }
        isLoadingView = true
        defer { isLoadingView = false }
        do throws(APIError) {
            let fresh = try await repository.client.send(Routes.GithubProjects.project(id, field: grouping))
            guard openID == id else { return }
            view = fresh
            viewError = nil
        } catch {
            guard error != .cancelled, openID == id else { return }
            viewError = error
        }
    }

    func group(by field: String?) async {
        guard let id = openID else { return }
        grouping = field
        await open(id, grouping: field)
    }

    func close() {
        openID = nil
        view = nil
        viewError = nil
        grouping = nil
    }

    /// Moves a card to an option (nil clears it), sending what the app showed. A card that changed on
    /// GitHub since is read again with the rest of the project, and nothing is written.
    @discardableResult
    func move(_ card: ProjectCard, to option: String?) async throws(APIError) -> Move {
        guard let view, let board = view.board else { return .changed }
        do throws(APIError) {
            let answer = try await repository.client.send(
                Routes.GithubProjects.move(
                    project: view.project.id, card: card.id,
                    ProjectCardMove(option: option, from: card.status, seen: card.updated ?? "", field: board.id)))
            if let index = self.view?.items.firstIndex(where: { $0.id == card.id }) { self.view?.items[index] = answer.item }
            return .moved(to: option)
        } catch {
            if case .server(409, "card_changed"?, _) = error {
                await open(view.project.id)
                return .changed
            }
            throw error
        }
    }
}
