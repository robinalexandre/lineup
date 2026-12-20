import Foundation
import Testing

@testable import HubCore

@Suite("Start from an issue or a pull request")
struct StartFromIssueTests {
    @Test("A number, a hash number and the addresses of both hosts are understood")
    func parsing() {
        #expect(StartSourceParser.parse("#123") == .number(123))
        #expect(StartSourceParser.parse(" 7 ") == .number(7))
        #expect(
            StartSourceParser.parse("https://github.com/acme/widgets/issues/9")
                == .url(kind: .issue, number: 9, url: "https://github.com/acme/widgets/issues/9", host: "github"))
        #expect(
            StartSourceParser.parse("https://github.com/acme/widgets/pull/12/files?x=1")
                == .url(kind: .pr, number: 12, url: "https://github.com/acme/widgets/pull/12", host: "github"))
        #expect(
            StartSourceParser.parse("https://gitlab.com/group/sub/proj/-/merge_requests/4")
                == .url(kind: .pr, number: 4, url: "https://gitlab.com/group/sub/proj/-/merge_requests/4", host: "gitlab"))
        #expect(
            StartSourceParser.parse("https://gitlab.example.org/g/p/-/issues/3")
                == .url(kind: .issue, number: 3, url: "https://gitlab.example.org/g/p/-/issues/3", host: "gitlab"))
    }

    @Test("Anything else is no reference")
    func notReferences() {
        for text in ["", "abc", "#", "#0", "http://github.com/a/b/issues/1", "https://example.com/a/b/issues/1",
            "https://github.com/a/b/issues/x", "https://github.com/a/b", "https://u@github.com/a/b/issues/1"]
        {
            #expect(StartSourceParser.parse(text) == nil, "\(text)")
        }
    }

    @Test("The branch is proposed from the number and the title, and is always a plain branch")
    func proposal() {
        #expect(StartSourceParser.proposedBranch(number: 123, title: "Export is slow") == "fix/123-export-is-slow")
        #expect(StartSourceParser.proposedBranch(number: 5, title: "Café: crash à l'ouverture !") == "fix/5-cafe-crash-a-l-ouverture")
        #expect(StartSourceParser.proposedBranch(number: 8, title: "日本語") == "fix/8")
        let long = StartSourceParser.proposedBranch(number: 1, title: String(repeating: "word ", count: 40))
        #expect(RemoteStart.isPlainBranch(long) && long.count <= 60)
    }

    @Test("A base is valid only in the shapes the hub takes")
    func bases() {
        #expect(StartBase(kind: .default).isValid)
        #expect(StartBase(kind: .branch, ref: "origin/release/1.2").isValid)
        #expect(!StartBase(kind: .branch, ref: "--force").isValid)
        #expect(!StartBase(kind: .branch).isValid)
        #expect(StartBase(kind: .commit, ref: "abc1234").isValid)
        #expect(!StartBase(kind: .commit, ref: "main").isValid)
        #expect(!StartBase(kind: .commit, ref: "ABC1234").isValid)
        #expect(StartBase(sparse: "docs").isValid)
        #expect(StartBase(kind: .default, sparse: "web-app_2").isValid)
        #expect(!StartBase().isValid)
        #expect(!StartBase(sparse: "Docs").isValid)
        #expect(!StartBase(sparse: "-docs").isValid)
    }

    @Test("A start leaves the new fields out when there are none, and sends them when there are")
    func encoding() throws {
        let plain = try JSONEncoder().encode(RemoteStart(machine: "mac", text: "hi"))
        let object = try #require(try JSONSerialization.jsonObject(with: plain) as? [String: Any])
        #expect(object["source"] == nil && object["base"] == nil)

        let source = StartSource(kind: .pr, number: 9, url: "https://github.com/a/b/pull/9", title: "T", host: "github", head: "fix/x")
        let full = try JSONEncoder().encode(
            RemoteStart(machine: "mac", branch: "feat/x", text: "", source: source, base: StartBase(kind: .commit, ref: "abc1234")))
        let sent = try #require(try JSONSerialization.jsonObject(with: full) as? [String: Any])
        let sentSource = try #require(sent["source"] as? [String: Any])
        #expect(sentSource["kind"] as? String == "pr" && sentSource["head"] as? String == "fix/x")
        #expect(sentSource["body"] == nil)
        #expect((sent["base"] as? [String: Any])?["ref"] as? String == "abc1234")
    }

    @Test("The hub's feature, the runner's support and the session's source decode, absent from an older hub")
    func decoding() throws {
        #expect(HubFeature(rawValue: "sessions_from_issue") == .sessionsFromIssue)
        #expect(HubAbout(features: ["sessions", "sessions_from_issue"]).startsFromIssue)
        #expect(!HubAbout(features: ["sessions"]).startsFromIssue)
        let supports = try JSONDecoder().decode(AgentSupports.self, from: Data(#"{"start_source": true}"#.utf8))
        #expect(supports.startSource)
        #expect(!(try JSONDecoder().decode(AgentSupports.self, from: Data("{}".utf8))).startSource)
        let source = try JSONDecoder().decode(
            SessionSource.self, from: Data(#"{"kind":"issue","number":3,"url":"https://github.com/a/b/issues/3","title":"T"}"#.utf8))
        #expect(source.number == 3 && source.kind == .issue)
        #expect(source.link != nil)
        #expect(SessionSource(kind: .issue, number: 1, url: "http://x/y").link == nil)
    }

    @Test("The templates page reads the hub's answer")
    func templates() throws {
        let page = try JSONDecoder().decode(
            IssueTemplatesPage.self,
            from: Data(
                #"{"repos":[{"repo":"widgets","template":"Fix {{issue_url}}"}],"default":"D","limits":{"template":500}}"#.utf8))
        #expect(page.template(for: "widgets") == "Fix {{issue_url}}")
        #expect(page.template(for: "other").isEmpty)
        #expect(page.default == "D" && page.limit == 500)
    }
}
