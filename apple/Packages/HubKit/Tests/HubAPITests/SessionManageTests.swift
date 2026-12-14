import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Renaming, pinning, archiving and deleting a session (hub-api.md §8.3)")
struct SessionManageTests {
    @Test("The routes are a PATCH with the changed fields only, and a DELETE")
    func routes() throws {
        let manage = Routes.Sessions.manage("s 1", SessionChanges(title: "Importer", pinned: true, doneMeans: "CI green"))
        #expect(manage.routeDescription == "PATCH /sessions/s%201")
        let body = try #require(manage.body)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["title"] as? String == "Importer" && sent["pinned"] as? Bool == true && sent["done_means"] as? String == "CI green")
        #expect(sent["archived"] == nil && sent["note"] == nil)
        #expect(Routes.Sessions.delete("s1").routeDescription == "DELETE /sessions/s1")
        #expect(Routes.Sessions.list(.init(archivedOnly: true)).query.contains { $0.name == "archived" && $0.value == "only" })
    }

    @Test("An older hub sends none of the fields; a newer one does")
    func summary() throws {
        let base = #""id": "s", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 1, "prompts": 1, "prs": [], "open": false, "agents": 0"#
        let older = try HubJSON.decode(SessionSummary.self, from: Data("{\(base)}".utf8))
        #expect(!older.isPinned && !older.isArchived && older.doneMeans == nil && older.hasNote == nil)
        let json = "{\(base), \"pinned\": true, \"archived\": true, \"done_means\": \"Merged\", \"has_note\": true}"
        let newer = try HubJSON.decode(SessionSummary.self, from: Data(json.utf8))
        #expect(newer.isPinned && newer.isArchived && newer.doneMeans == "Merged" && newer.hasNote == true)
        let wrapped = "{\"session\": \(json), \"note\": \"## Plan\"}"
        let detail = try HubJSON.decode(SessionDetail.self, from: Data(wrapped.utf8))
        #expect(detail.note == "## Plan")
        #expect(HubFeature(rawValue: "sessions_manage") == .sessionsManage)
    }

    @Test("A change shows on the summary as the hub will answer it")
    func applied() {
        let session = SessionSummary(id: "s", machine: "mac", title: "Generated")
        var next = SessionChanges(title: "Mine", pinned: true, note: "x", doneMeans: "Done").applied(to: session)
        #expect(next.title == "Mine" && next.isPinned && next.hasNote == true && next.doneMeans == "Done")
        next = SessionChanges(note: " ", doneMeans: "").applied(to: next)
        #expect(next.hasNote == false && next.doneMeans == nil && next.title == "Mine")
    }

    @Test("The mock renames, pins, archives, keeps a note and deletes")
    func mock() async throws {
        let client = MockHubClient()
        let first = try #require(try await client.send(Routes.Sessions.list()).sessions.first)
        let detail = try await client.send(Routes.Sessions.manage(first.id, SessionChanges(title: "Mine", pinned: true, note: "## Plan")))
        #expect(detail.session.title == "Mine" && detail.session.isPinned && detail.note == "## Plan")
        #expect(try await client.send(Routes.Sessions.list()).sessions.first?.id == first.id, "pinned opens the list")
        _ = try await client.send(Routes.Sessions.manage(first.id, SessionChanges(archived: true)))
        #expect(try await client.send(Routes.Sessions.list()).sessions.contains { $0.id == first.id } == false)
        let archived = try await client.send(Routes.Sessions.list(.init(archivedOnly: true)))
        #expect(archived.sessions.map(\.id) == [first.id])
        _ = try await client.send(Routes.Sessions.delete(first.id))
        await #expect(throws: APIError.notFound) { try await client.send(Routes.Sessions.delete(first.id)) }
    }
}
