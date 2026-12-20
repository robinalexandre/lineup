import Foundation
import HubCore
import Observation

/// "Mention in message" (hub-api.md §8.21): the paths of files picked in a session's Files view
/// wait here, in memory only, for that session's message box, which takes them the next time it
/// is shown and writes them as inline code. Nothing is sent, nothing is kept on disk.
@MainActor
@Observable
final class SessionMentionsStore {
    private(set) var waiting: [String: [String]] = [:]

    init() {}

    func paths(for session: String) -> [String] { waiting[session] ?? [] }

    func mention(_ path: String, in session: String) {
        var list = waiting[session] ?? []
        guard !list.contains(path) else { return }
        list.append(path)
        waiting[session] = list
    }

    /// The paths waiting for this session's message box, handed over once.
    func take(session: String) -> [String] {
        let list = waiting[session] ?? []
        waiting[session] = nil
        return list
    }

    /// The message with what waits appended, handed over once.
    func apply(to text: String, session: String) -> String {
        SessionMention.apply(take(session: session), to: text)
    }
}
