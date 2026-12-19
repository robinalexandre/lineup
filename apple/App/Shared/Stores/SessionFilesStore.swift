import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// A session's files (hub-api.md §8.21, feature `sessions_files`): the tree of its folder, a file
/// opened read-only, a file added from this trusted device. Read live on the session's computer
/// by its runner: nothing is cached on this device (no `CacheKey`), and what was opened is
/// dropped when the screen goes away.
@MainActor
@Observable
final class SessionFilesStore {
    @ObservationIgnored let repository: Repository

    private(set) var trees: [String: Loadable<SessionFileTree>] = [:]
    /// What a search by name found on the hub, for a folder too big to be listed whole.
    private(set) var searches: [String: Loadable<SessionFileTree>] = [:]
    private(set) var contents: [String: Loadable<SessionFileContent>] = [:]
    /// The sessions a file is being added to.
    private(set) var uploading: Set<String> = []

    init(repository: Repository) {
        self.repository = repository
    }

    func tree(_ session: String) -> Loadable<SessionFileTree> { trees[session] ?? .empty }

    func searchResult(_ session: String) -> Loadable<SessionFileTree> { searches[session] ?? .empty }

    func content(_ session: String, path: String) -> Loadable<SessionFileContent> { contents[Self.key(session, path)] ?? .empty }

    func isUploading(_ session: String) -> Bool { uploading.contains(session) }

    /// Previews and snapshots: a tree shown as if the hub had sent it.
    func show(_ tree: SessionFileTree, session id: String) {
        trees[id] = .fresh(tree, at: HubClock.now)
    }

    func load(session id: String) async {
        await repository.load(Routes.SessionFiles.tree(session: id), current: tree(id)) { self.trees[id] = $0 }
    }

    /// Searches the paths on the hub: for a folder listed in part only, the one search that can
    /// find the files the list left out.
    func search(session id: String, text: String) async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searches[id] = nil
            return
        }
        await repository.load(Routes.SessionFiles.tree(session: id, search: query), current: searchResult(id)) { self.searches[id] = $0 }
    }

    func clearSearch(session id: String) {
        searches[id] = nil
    }

    func open(session id: String, path: String) async {
        let key = Self.key(id, path)
        await repository.load(Routes.SessionFiles.content(session: id, path: path), current: contents[key] ?? .empty) {
            self.contents[key] = $0
        }
    }

    /// Nothing of a session's folder is kept once the view is closed.
    func forget(session id: String) {
        trees[id] = nil
        searches[id] = nil
        contents = contents.filter { !$0.key.hasPrefix(id + Self.separator) }
    }

    func forgetContent(session id: String, path: String) {
        contents[Self.key(id, path)] = nil
    }

    /// Adds one file, after the user confirmed its exact path. Never queued for later: a file
    /// goes only to a computer that answers now. The tree is read again on success.
    func upload(session id: String, _ file: SessionFileUpload, key: String) async throws(APIError) -> SessionFileUploaded {
        uploading.insert(id)
        defer { uploading.remove(id) }
        let added = try await repository.client.send(Routes.SessionFiles.upload(session: id, file, idempotencyKey: key))
        await load(session: id)
        return added
    }

    private static let separator = "\u{1F}"

    private static func key(_ session: String, _ path: String) -> String { session + separator + path }

    /// The code of a refusal: the hub's own (`files_off`, `exists`…), or the case it maps to.
    static func code(_ error: APIError) -> String { error.code }
}
