import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// The programs that read the hub over MCP and what they ask to send (hub-api.md §39, feature
/// `mcp_server`). A hub without the feature answers `404`: then `isAbsent` is set and Réglages shows
/// nothing of it. A new token's secret is handed to the sheet that asked for it and never kept here.
@MainActor
@Observable
final class ConnectedToolsStore {
    @ObservationIgnored let repository: Repository

    private(set) var page: ConnectedToolsPage?
    private(set) var pageError: APIError?
    private(set) var requestsError: APIError?
    /// The hub answered `404`: no connected tools on this server.
    private(set) var isAbsent = false
    private var requests: [ToolRequest] = []
    /// A tool may sign in through a browser page on this server (§39.3).
    private(set) var takesSignIns = false
    /// The notes tools saved (§39.4), none where none may.
    private(set) var notes: [ToolNote] = []

    init(repository: Repository) {
        self.repository = repository
    }

    /// What waits for the user's go now, oldest first.
    func waiting(at now: Date) -> [ToolRequest] {
        requests.filter { $0.isWaiting(at: now) }.sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }

    /// Enough to know whether the hub serves connected tools at all.
    func probe() async {
        guard page == nil else { return }
        await loadTools()
    }

    func refresh() async {
        async let tools: Void = loadTools()
        async let asked: Void = loadRequests()
        async let signIn: Void = loadSignIn()
        async let saved: Void = loadNotes()
        _ = await (tools, asked, signIn, saved)
    }

    /// An older hub, or one without an address of its own, has no such route: nothing is offered.
    private func loadSignIn() async {
        do throws(APIError) {
            _ = try await repository.client.send(Routes.ConnectedTools.signIn())
            takesSignIns = true
        } catch {
            if error.isNotOnThisServer { takesSignIns = false }
        }
    }

    private func loadNotes() async {
        do throws(APIError) {
            notes = try await repository.client.send(Routes.ConnectedTools.notes()).notes
        } catch {
            if error.isNotOnThisServer { notes = [] }
        }
    }

    func openSignIn() async throws(APIError) -> ToolSignIn {
        try await repository.client.send(Routes.ConnectedTools.openSignIn())
    }

    /// It closes by itself a little later when this is lost.
    func closeSignIn() async {
        _ = try? await repository.client.send(Routes.ConnectedTools.closeSignIn())
    }

    func signIn(showing code: String) async throws(APIError) -> ToolSignInAsk {
        try await repository.client.send(Routes.ConnectedTools.readSignIn(code))
    }

    func answerSignIn(_ answer: ToolSignInAnswer) async throws(APIError) {
        _ = try await repository.client.send(Routes.ConnectedTools.answerSignIn(answer))
        await loadTools()
    }

    func delete(_ note: ToolNote) async throws(APIError) {
        do throws(APIError) {
            _ = try await repository.client.send(Routes.ConnectedTools.deleteNote(note.id))
        } catch {
            // Already gone, from another device.
            guard error == .notFound else { throw error }
        }
        notes.removeAll { $0.id == note.id }
    }

    private func loadTools() async {
        do throws(APIError) {
            page = try await repository.client.send(Routes.ConnectedTools.list())
            pageError = nil
            isAbsent = false
        } catch {
            guard error != .cancelled else { return }
            if error.isNotOnThisServer {
                isAbsent = true
                page = nil
                requests = []
            }
            pageError = error
        }
    }

    func loadRequests() async {
        do throws(APIError) {
            requests = try await repository.client.send(Routes.ConnectedTools.requests()).requests
            requestsError = nil
        } catch {
            guard error != .cancelled else { return }
            requestsError = error
        }
    }

    /// The tool created, with the secret the hub gives this once. After a lost answer the tool may
    /// exist with a secret nobody saw, so the list is read again: the user disconnects it there.
    func create(_ tool: NewConnectedTool) async throws(APIError) -> CreatedConnectedTool {
        do throws(APIError) {
            let created = try await repository.client.send(Routes.ConnectedTools.create(tool))
            await loadTools()
            return created
        } catch {
            if !error.isRefusal { await loadTools() }
            throw error
        }
    }

    func disconnect(_ tool: ConnectedTool) async throws(APIError) {
        do throws(APIError) {
            _ = try await repository.client.send(Routes.ConnectedTools.disconnect(tool.id))
        } catch {
            // Already gone, from another device.
            guard error == .notFound else { throw error }
        }
        await refresh()
    }

    func calls(of tool: ConnectedTool) async throws(APIError) -> [ConnectedToolCall] {
        try await repository.client.send(Routes.ConnectedTools.calls(tool.id)).calls
    }

    /// Answers the request as it was shown: `shown.digest` names the text that was on screen. The
    /// list is read again whatever happened, so a request answered elsewhere leaves it.
    func answer(_ shown: ToolRequest, _ decision: ToolRequestAnswer.Decision) async throws(APIError) -> ToolRequest {
        do throws(APIError) {
            let after = try await repository.client.send(Routes.ConnectedTools.answer(shown, decision)).request
            await loadRequests()
            return after
        } catch {
            await loadRequests()
            throw error
        }
    }
}

extension APIError {
    /// The hub itself said no, so nothing happened. Anything else (no network, a timeout, a
    /// gateway's answer, an answer that did not read) leaves what happened unknown.
    var isRefusal: Bool {
        switch self {
        case .offline, .timedOut, .transport, .decoding, .cancelled: false
        case .server(let status, let code, _): code != nil && status < 500
        default: true
        }
    }
}
