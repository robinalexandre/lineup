import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A PR linked to a session, or unlinked, by hand (hub-api.md §8.8)")
struct SessionPrLinksTests {
    @Test("A PR is named by owner, name and number, or by its id; every part is encoded")
    func paths() {
        let named = Routes.Sessions.linkPR("s1", repo: "acme/widgets", number: 412)
        #expect(named.routeDescription == "PUT /sessions/s1/pr-links/acme/widgets/412")
        let named2 = Routes.Sessions.unlinkPR("s 1", repo: "ac me/wid#gets", number: 7)
        #expect(named2.routeDescription == "DELETE /sessions/s%201/pr-links/ac%20me/wid%23gets/7")
        #expect(Routes.Sessions.linkPR("s1", pr: "widgets-12-ab12cd34").routeDescription == "PUT /sessions/s1/pr-links/widgets-12-ab12cd34")
        #expect(Routes.Sessions.unlinkPR("s1", pr: "w-1").routeDescription == "DELETE /sessions/s1/pr-links/w-1")
    }

    @Test("Both are idempotent: no Idempotency-Key, no body")
    func noKey() {
        for endpoint in [Routes.Sessions.linkPR("s", repo: "a/b", number: 1), Routes.Sessions.unlinkPR("s", pr: "p")] {
            #expect(endpoint.idempotencyKey == nil && endpoint.body == nil)
        }
    }

    @Test("The answer reads, and a PR without the mark is automatic")
    func answer() throws {
        let json = #"""
            {"session_id": "s1", "pr_state": "open",
             "prs": [{"repo": "acme/widgets", "number": 412, "url": "https://github.com/acme/widgets/pull/412", "id": "w-412", "status": "open", "title": "fix"},
                     {"repo": "acme/gadgets", "number": 9, "url": null, "id": null, "status": null, "title": null, "manual": true}],
             "pr": {"repo": "acme/gadgets", "number": 9, "manual": true}}
            """#
        let links = try HubJSON.decode(SessionPrLinks.self, from: Data(json.utf8))
        #expect(links.sessionID == "s1" && links.prState == "open")
        #expect(links.prs.map(\.manual) == [false, true])
        #expect(links.pr?.number == 9)
        let none = try HubJSON.decode(SessionPR.self, from: Data(#"{"number": 3}"#.utf8))
        #expect(none.manual == false && none.repo == nil)
    }

    @Test("The mock links and unlinks, and a PR row names the session")
    func mock() async throws {
        let client = MockHubClient()
        let page = try await client.send(Routes.Sessions.list())
        let session = try #require(page.sessions.first)
        let dev = try await client.send(Routes.Dev.activity())
        let pr = try #require(dev.prs.first { !($0.sessions ?? []).contains { $0.id == session.id } })
        let linked = try await client.send(Routes.Sessions.linkPR(session.id, pr: pr.id))
        #expect(linked.prs.last?.id == pr.id && linked.prs.last?.manual == true)
        #expect(linked.pr?.id == pr.id)
        let row = try await client.send(Routes.Dev.activity()).prs.first { $0.id == pr.id }
        #expect(row?.sessions?.first?.id == session.id)
        let unlinked = try await client.send(Routes.Sessions.unlinkPR(session.id, pr: pr.id))
        #expect(!unlinked.prs.contains { $0.id == pr.id })
        await #expect(throws: APIError.notFound) {
            try await client.send(Routes.Sessions.unlinkPR("nope", repo: "a/b", number: 1))
        }
    }

    @Test("The summary changes as the hub will answer: linked last, named after, state recomputed")
    func summary() {
        var session = SessionSummary(id: "s", machine: "mac")
        session.link(SessionPR(repo: "acme/widgets", number: 1, status: "merged"))
        #expect(session.pr?.number == 1 && session.prState == "done" && session.prs[0].manual)
        session.link(SessionPR(repo: "Acme/Widgets", number: 2, status: "open"))
        #expect(session.prs.map(\.number) == [1, 2] && session.prState == "open")
        session.link(SessionPR(repo: "ACME/widgets", number: 1, status: "merged"))
        #expect(session.prs.map(\.number) == [2, 1], "linked again, it moves last")
        session.unlink(repo: "acme/WIDGETS", number: 2)
        #expect(session.prs.map(\.number) == [1] && session.prState == "done")
        session.unlink(repo: "acme/widgets", number: 1)
        #expect(session.prs.isEmpty && session.pr == nil && session.prState == nil)
        session.link(SessionPR(repo: "a/b", number: 5))
        #expect(session.prState == nil, "a PR the dev activity does not know has no state")
    }

    @Test("An older hub does not list the feature; a newer one does")
    func feature() throws {
        #expect(HubFeature(rawValue: "sessions_pr_links_manual") == .sessionsPrLinksManual)
        let older = try HubJSON.decoder().decode(HubAbout.self, from: Data(#"{"features": ["sessions", "sessions_plan"]}"#.utf8))
        #expect(older.features?.contains(HubFeature.sessionsPrLinksManual.rawValue) == false)
        let newer = try HubJSON.decoder().decode(HubAbout.self, from: Data(#"{"features": ["sessions", "sessions_pr_links_manual"]}"#.utf8))
        #expect(newer.features?.contains(HubFeature.sessionsPrLinksManual.rawValue) == true)
    }
}
