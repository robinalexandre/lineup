import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// The message box's menus (hub-api.md §8.26): a session's commands and skills, read on its
/// computer when its menu opens and kept a minute in memory, and the prompts saved per repository
/// or for all. Nothing here is written to the device, and nothing sends a message.
@MainActor
@Observable
final class SessionAidsStore {
    @ObservationIgnored let repository: Repository

    /// The saved prompts as the hub last said; `nil` before the first read or on a hub without them.
    private(set) var saved: SavedPromptsPage?
    private(set) var menus: [String: Loadable<SlashMenu>] = [:]
    @ObservationIgnored private var menuAt: [String: Date] = [:]

    static let menuFreshFor: TimeInterval = 60

    init(repository: Repository) {
        self.repository = repository
    }

    func menu(_ session: String) -> Loadable<SlashMenu> { menus[session] ?? .empty }

    /// Reads the session's commands and skills, unless they were read a minute ago.
    func loadMenu(session id: String) async {
        if let at = menuAt[id], HubClock.now.timeIntervalSince(at) < Self.menuFreshFor, menus[id]?.value != nil { return }
        await repository.load(Routes.SessionAids.slashCommands(session: id), current: menu(id)) { loaded in
            self.menus[id] = loaded
            if loaded.isFresh { self.menuAt[id] = HubClock.now }
        }
    }

    func forgetMenu(session id: String) {
        menus[id] = nil
        menuAt[id] = nil
    }

    /// A failed read keeps the list as it was: the prompts are a convenience, never a blocker.
    func loadSaved() async {
        if let page = try? await repository.client.send(Routes.SessionAids.savedPrompts()) { saved = page }
    }

    /// Replaces one list (`repo: nil` is the one for all); an empty one forgets it. A trusted app only.
    func save(repo: String?, _ prompts: [SavedPrompt]) async throws(APIError) {
        let answer = try await repository.client.send(Routes.SessionAids.saveSavedPrompts(SavedPromptsSave(repo: repo, prompts: prompts)))
        saved = (saved ?? SavedPromptsPage()).replacing(repo: repo, with: answer.prompts)
    }
}
