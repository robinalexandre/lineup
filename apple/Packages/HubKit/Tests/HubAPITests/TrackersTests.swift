import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Linear and Jira issue trackers")
struct TrackersTests {
    private static let accounts = #"""
        {"providers": [
           {"kind": "linear", "label": "Linear", "default_host": "api.linear.app", "scope_word": "team",
            "needs_site": false, "needs_email": false, "token_url": "https://linear.app/settings/api"},
           {"kind": "jira", "label": "Jira Cloud", "default_host": "atlassian.net", "scope_word": "project",
            "needs_site": true, "needs_email": true, "token_url": "http://insecure.example"}, 4],
         "accounts": [
           {"id": "a1", "provider": "linear", "host": "api.linear.app", "email": null, "label": "Linear · Ada",
            "login": "ada", "has_token": true, "paused": false, "write": true,
            "scopes": [{"id": "t-uuid", "key": "ENG", "name": "Engineering"}, {"nope": 1}],
            "error": null, "added": "2026-12-15T10:00:00Z"},
           {"id": "a2", "provider": "jira", "label": "Jira · acme", "has_token": true, "paused": true,
            "error": "token_refused", "scopes": []}, "bad"]}
        """#

    @Test("Providers say what a form needs; accounts say has_token and never a token")
    func accountsPage() throws {
        let page = try HubJSON.decode(TrackersPage.self, from: Data(Self.accounts.utf8))
        #expect(page.providers.map(\.kind) == ["linear", "jira"])
        let jira = try #require(page.providers.last)
        #expect(jira.needsSite && jira.needsEmail && jira.scopeWord == "project")
        #expect(jira.tokenPage == nil)
        #expect(page.providers.first?.tokenPage?.absoluteString == "https://linear.app/settings/api")
        #expect(page.accounts.map(\.id) == ["a1", "a2"])
        let linear = try #require(page.accounts.first)
        #expect(linear.hasToken && linear.write && !linear.paused && !linear.tokenRefused)
        #expect(linear.login == "ada" && linear.added != nil)
        #expect(linear.scopes.map(\.id) == ["t-uuid"] && linear.scopes.first?.title == "Engineering (ENG)")
        #expect(page.accounts[1].paused && page.accounts[1].tokenRefused)
    }

    @Test("Issues read their status, category, assignee, priority and whether they can be moved")
    func issuesPage() throws {
        let json = #"""
            {"issues": [
               {"id": "a1/uuid-1", "account": "a1", "ref": "uuid-1", "key": "ENG-12", "title": "Fix the build",
                "url": "https://linear.app/acme/issue/ENG-12", "status": "In Progress", "category": "doing",
                "assignee": "Ada", "priority": "urgent", "priority_label": "Urgent",
                "updated": "2026-12-15T10:00:00Z", "scope": "Engineering", "write": true},
               {"id": "a2/OPS-3", "account": "a2", "ref": "OPS-3", "key": "OPS-3", "title": "Rotate keys",
                "url": "javascript:alert(1)", "status": "To Do", "category": "weird", "assignee": null,
                "priority": "critical", "priority_label": "Critical", "updated": null}, {"title": "no id"}],
             "errors": [{"account": "a3", "code": "upstream"}, 3],
             "accounts": []}
            """#
        let page = try HubJSON.decode(TrackerIssuesPage.self, from: Data(json.utf8))
        #expect(page.issues.map(\.key) == ["ENG-12", "OPS-3"])
        let first = page.issues[0]
        #expect(first.category == .doing && first.priority == .urgent && first.write)
        #expect(first.assignee == "Ada" && first.page?.host == "linear.app")
        let second = page.issues[1]
        #expect(second.category == .other && second.priority == .other && second.priorityLabel == "Critical")
        #expect(second.assignee == nil && !second.write && second.updated == nil)
        #expect(second.page == nil)
        #expect(page.errors == [TrackerIssueFailure(account: "a3", code: "upstream")])
    }

    @Test("Scopes and states are read with what is followed and what an issue may move to")
    func scopesAndStates() throws {
        let scopes = try HubJSON.decode(
            TrackerScopesPage.self,
            from: Data(#"{"scopes": [{"id": "t1", "key": "ENG", "name": "Engineering", "followed": true}, {"id": "t2", "name": "Ops"}]}"#.utf8))
        #expect(scopes.scopes.map(\.followed) == [true, false])
        #expect(scopes.scopes[1].title == "Ops")
        let states = try HubJSON.decode(
            TrackerStatesPage.self,
            from: Data(#"{"states": [{"id": "s1", "name": "Done", "category": "done"}, {"id": "s2", "name": "Later", "category": "x"}, {}]}"#.utf8))
        #expect(states.states.map(\.name) == ["Done", "Later"])
        #expect(states.states.map(\.category) == [.done, .other])
    }

    @Test("The routes name an account, send the token once in the body and hide it from descriptions")
    func routes() throws {
        let add = Routes.Trackers.add(
            NewTrackerAccount(provider: "jira", token: "secret-token", site: "acme", email: "ada@example.test"), idempotencyKey: "k-1")
        #expect(add.method == .post && add.path == "/dev/trackers" && add.idempotencyKey == "k-1")
        let body = bodyObject(add.body)
        #expect(body["provider"] as? String == "jira" && body["token"] as? String == "secret-token")
        #expect(body["site"] as? String == "acme" && body["email"] as? String == "ada@example.test")
        #expect(body["write"] == nil)
        let account = NewTrackerAccount(provider: "linear", token: "secret-token")
        #expect(!account.description.contains("secret-token") && !account.debugDescription.contains("secret-token"))
        #expect(!"\(account)".contains("secret-token"))
        #expect(bodyObject(Routes.Trackers.add(account).body)["site"] == nil)
        #expect(Routes.Trackers.add(account).idempotencyKey != nil)

        #expect(Routes.Trackers.accounts().path == "/dev/trackers")
        #expect(Routes.Trackers.issues().path == "/dev/trackers/issues")
        #expect(Routes.Trackers.scopes(account: "a1").path == "/dev/trackers/a1/scopes")
        #expect(Routes.Trackers.remove("a1").method == .delete)

        let update = Routes.Trackers.update("a1", TrackerAccountUpdate(write: true))
        #expect(update.method == .put && update.path == "/dev/trackers/a1")
        #expect(String(decoding: try #require(update.body), as: UTF8.self) == #"{"write":true}"#)
        let follow = Routes.Trackers.follow(account: "a1", scopes: ["t1", "t2"])
        #expect(follow.path == "/dev/trackers/a1/follow")
        #expect(String(decoding: try #require(follow.body), as: UTF8.self) == #"{"scopes":["t1","t2"]}"#)

        #expect(Routes.Trackers.states(account: "a1", ref: "ENG-12").path == "/dev/trackers/a1/issues/ENG-12/states")
        let status = Routes.Trackers.setStatus(account: "a1", ref: "a/b", state: "s1")
        #expect(status.method == .put && status.path == "/dev/trackers/a1/issues/a%2Fb/status")
        #expect(String(decoding: try #require(status.body), as: UTF8.self) == #"{"state":"s1"}"#)
    }

    @Test("A refused token, a duplicate and an action that is off keep their codes")
    func refusals() async throws {
        let transport = StubTransport([
            .init(status: 409, json: #"{"detail": "Already added.", "code": "exists"}"#),
            .init(status: 409, json: #"{"detail": "Actions are off.", "code": "write_off"}"#),
            .init(status: 404, json: #"{"detail": "No trackers.", "code": "not_found"}"#),
        ])
        let client = makeClient(transport)
        await #expect(throws: APIError.server(status: 409, code: "exists", detail: "Already added.")) {
            _ = try await client.send(Routes.Trackers.add(NewTrackerAccount(provider: "linear", token: "t")))
        }
        await #expect(throws: APIError.server(status: 409, code: "write_off", detail: "Actions are off.")) {
            _ = try await client.send(Routes.Trackers.setStatus(account: "a1", ref: "r", state: "s"))
        }
        await #expect(throws: APIError.notFound) {
            _ = try await client.send(Routes.Trackers.accounts())
        }
    }
}
