import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("GitHub Projects")
struct GithubProjectsTests {
    private static let view = #"""
        {"project": {"id": "PVT_kwDOAAAAAA", "number": 1, "title": "Roadmap", "url": "https://github.com/orgs/acme/projects/1",
                     "closed": false, "description": "What we build", "owner": "acme"},
         "fields": [{"id": "PVTF_note", "name": "Note", "type": "text"},
                    {"id": "PVTSSF_status", "name": "Status", "type": "single_select",
                     "options": [{"id": "o1", "name": "Todo"}, {"id": "o2", "name": "Done"}, 3]}, 4],
         "board": {"id": "PVTSSF_status", "name": "Status", "type": "single_select",
                   "options": [{"id": "o1", "name": "Todo"}, {"id": "o2", "name": "Done"}]},
         "items": [
           {"id": "PVTI_1", "title": "Fix it", "kind": "issue", "number": 7, "url": "https://github.com/acme/api/issues/7",
            "repo": "acme/api", "state": "open", "updated": "2026-12-01T10:00:00Z", "status": "o1", "values": {"PVTF_note": "urgent"}},
           {"id": "PVTI_2", "title": "Draft idea", "kind": "draft", "number": null, "url": "javascript:alert(1)",
            "repo": null, "state": null, "updated": "2026-12-01T10:00:01Z", "status": null, "values": {}},
           {"id": "PVTI_3", "title": "Old option", "kind": "issue", "status": "gone"}, {"title": "no id"}],
         "truncated": true, "write": true}
        """#

    @Test("A project reads its board, its cards and the columns of its options; a card with none or an unknown option is loose")
    func projectView() throws {
        let view = try HubJSON.decode(GithubProjectView.self, from: Data(Self.view.utf8))
        #expect(view.project.title == "Roadmap" && view.project.owner == "acme" && view.project.page?.host == "github.com")
        #expect(view.fields.map(\.name) == ["Note", "Status"])
        #expect(view.board?.options.map(\.name) == ["Todo", "Done"])
        #expect(view.items.map(\.id) == ["PVTI_1", "PVTI_2", "PVTI_3"])
        #expect(view.truncated && view.write)
        #expect(view.items[0].reference == "acme/api#7" && view.items[0].updated == "2026-12-01T10:00:00Z")
        #expect(view.items[1].page == nil && view.items[1].reference == nil)
        let columns = view.columns
        #expect(columns.map(\.option) == [nil, "o1", "o2"])
        #expect(columns[0].cards.map(\.id) == ["PVTI_2", "PVTI_3"])
        #expect(columns[1].cards.map(\.id) == ["PVTI_1"] && columns[2].cards.isEmpty)
        #expect(view.statusName(of: view.items[0]) == "Todo" && view.statusName(of: view.items[1]) == nil)
        #expect(view.tableFields.map(\.id) == ["PVTF_note"] && view.groupings.map(\.id) == ["PVTSSF_status"])
    }

    @Test("A project with no Status field has no board and no columns: a table only")
    func noBoard() throws {
        let json = #"{"project": {"id": "PVT_x", "number": 2, "title": "Flat"}, "fields": [], "board": null, "items": [{"id": "PVTI_1", "title": "A"}]}"#
        let view = try HubJSON.decode(GithubProjectView.self, from: Data(json.utf8))
        #expect(view.board == nil && view.columns.isEmpty && !view.write && !view.truncated)
        #expect(view.items.count == 1)
    }

    @Test("The list reads the projects, whether more exist and whether cards may be moved")
    func projectsPage() throws {
        let json = #"{"projects": [{"id": "PVT_a", "number": 1, "title": "A", "closed": true}, "bad"], "more": true, "write": false}"#
        let page = try HubJSON.decode(GithubProjectsPage.self, from: Data(json.utf8))
        #expect(page.projects.map(\.id) == ["PVT_a"] && page.projects[0].closed && page.more && !page.write)
    }

    @Test("A move names what the app showed, and sends null for no option, never leaves it out")
    func routes() throws {
        #expect(Routes.GithubProjects.projects().path == "/dev/github-projects")
        let project = Routes.GithubProjects.project("PVT_a", field: "PVTSSF_p")
        #expect(project.path == "/dev/github-projects/PVT_a" && project.query == [QueryItem("field", "PVTSSF_p")])
        #expect(Routes.GithubProjects.project("PVT_a").query.isEmpty)

        let move = Routes.GithubProjects.move(
            project: "PVT_a", card: "PVTI_1", ProjectCardMove(option: nil, from: "o1", seen: "2026-12-01T10:00:00Z", field: "PVTSSF_s"))
        #expect(move.method == .put && move.path == "/dev/github-projects/PVT_a/items/PVTI_1/status")
        let body = bodyObject(move.body)
        #expect(body["option"] is NSNull && body["from"] as? String == "o1")
        #expect(body["seen"] as? String == "2026-12-01T10:00:00Z" && body["field"] as? String == "PVTSSF_s")
        #expect(bodyObject(Routes.GithubProjects.move(project: "p", card: "c", ProjectCardMove(option: "o2", from: nil, seen: "t")).body)["from"] is NSNull)
    }

    @Test("A missing scope, a changed card and host actions that are off keep their codes")
    func refusals() async throws {
        let transport = StubTransport([
            .init(status: 409, json: #"{"detail": "The GitHub token cannot use Projects.", "code": "scope_missing"}"#),
            .init(status: 409, json: #"{"detail": "The card changed.", "code": "card_changed", "item": {"id": "PVTI_1", "title": "x"}}"#),
            .init(status: 503, json: #"{"detail": "Host actions are off.", "code": "disabled"}"#),
        ])
        let client = makeClient(transport)
        await #expect(throws: APIError.server(status: 409, code: "scope_missing", detail: "The GitHub token cannot use Projects.")) {
            _ = try await client.send(Routes.GithubProjects.projects())
        }
        let move = ProjectCardMove(option: "o2", from: "o1", seen: "t")
        await #expect(throws: APIError.server(status: 409, code: "card_changed", detail: "The card changed.")) {
            _ = try await client.send(Routes.GithubProjects.move(project: "p", card: "c", move))
        }
        await #expect(throws: APIError.disabled(detail: "Host actions are off.")) {
            _ = try await client.send(Routes.GithubProjects.move(project: "p", card: "c", move))
        }
    }

    @Test("The mock moves a card only when it is as the app showed it")
    func mockMove() async throws {
        let mock = MockHubClient()
        let id = MockDatabase.githubProjectID
        let view = try await mock.send(Routes.GithubProjects.project(id))
        let card = try #require(view.items.first)
        let doing = try #require(view.board?.options.dropFirst().first)
        let moved = try await mock.send(
            Routes.GithubProjects.move(project: id, card: card.id, ProjectCardMove(option: doing.id, from: card.status, seen: card.updated ?? "")))
        #expect(moved.item.status == doing.id && moved.item.updated != card.updated)
        // The same move again, still showing the old card: it changed in the meantime.
        await #expect(throws: APIError.self) {
            _ = try await mock.send(
                Routes.GithubProjects.move(project: id, card: card.id, ProjectCardMove(option: nil, from: card.status, seen: card.updated ?? "")))
        }
        let after = try await mock.send(Routes.GithubProjects.project(id))
        #expect(after.items.first?.status == doing.id)
    }

    @Test("A tracker issue's start gives a source named by its key, with the issue's text")
    func trackerStart() async throws {
        let json = #"""
            {"issue": {"id": "a1/uuid", "account": "a1", "ref": "uuid", "key": "ENG-12", "title": "Crash on start"},
             "source": {"kind": "issue", "number": 12, "url": "https://linear.app/acme/issue/ENG-12/crash",
                        "title": "Crash on start", "tracker": "linear", "key": "ENG-12", "body": "Steps:\nopen it"}}
            """#
        let start = try HubJSON.decode(TrackerStart.self, from: Data(json.utf8))
        #expect(start.source.label == "ENG-12" && start.source.tracker == "linear" && start.source.body == "Steps:\nopen it")
        #expect(start.source.host == nil && start.source.kind == .issue)
        #expect(Routes.Trackers.start(account: "a1", ref: "uuid").path == "/dev/trackers/a1/issues/uuid/start")
        // Sent back as the user left it; a GitHub source carries none of the tracker's fields.
        let sent = String(decoding: try JSONEncoder().encode(start.source), as: UTF8.self)
        #expect(sent.contains("\"key\":\"ENG-12\"") && sent.contains("\"body\""))
        let plain = String(decoding: try JSONEncoder().encode(StartSource(kind: .issue, number: 3, url: "https://github.com/a/b/issues/3", title: "t")), as: UTF8.self)
        #expect(!plain.contains("key") && !plain.contains("body") && !plain.contains("tracker"))
    }

    @Test("A tracker issue proposes a branch named after its key")
    func trackerBranch() {
        #expect(StartSourceParser.proposedBranch(number: 12, title: "Crash on start", key: "ENG-12") == "fix/eng-12-crash-on-start")
        #expect(StartSourceParser.proposedBranch(number: 12, title: "???", key: "ENG-12") == "fix/eng-12")
        #expect(StartSourceParser.proposedBranch(number: 7, title: "Export is slow") == "fix/7-export-is-slow")
    }
}
