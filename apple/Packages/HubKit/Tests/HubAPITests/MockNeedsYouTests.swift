import Foundation
import HubCore
import Testing
@testable import HubAPI

@Suite("The mock serves \"Needs you\" as the hub does (hub-api.md §5.1)")
struct MockNeedsYouTests {
    @Test("Without needs_you the overview is an older hub's: no prompts, no read state")
    func olderOverview() async throws {
        let mock = MockHubClient(options: MockOptions())
        let overview = try await mock.send(Routes.overview())
        #expect(!overview.attention.contains { $0.kind == .prompt })
        #expect(overview.attention.allSatisfy { $0.version == nil && $0.seen == nil && $0.repo == nil })
        #expect(overview.counts.unseen == 0)
    }

    @Test("With needs_you the open session's prompt joins À traiter, unread, waiting for an answer")
    func promptRow() async throws {
        let mock = MockHubClient(options: MockOptions())
        let overview = try await mock.send(Routes.overview(needsYou: true))
        let prompt = try #require(overview.attention.first { $0.kind == .prompt })
        #expect(prompt.reason == .prompt)
        #expect(prompt.needsAnswer)
        #expect(prompt.seen == false)
        #expect(prompt.sessionID != nil)
        #expect(prompt.machine != nil)
        #expect(overview.counts.unseen == overview.attention.filter { $0.seen == false }.count)
        #expect(overview.counts.unseen > 0)
    }

    @Test("With live too, a terminal session waiting joins À traiter: informational, answered there")
    func terminalRow() async throws {
        let mock = MockHubClient(options: MockOptions())
        let without = try await mock.send(Routes.overview(needsYou: true))
        #expect(!without.attention.contains { $0.kind == .terminal })
        let overview = try await mock.send(Routes.overview(needsYou: true, live: true))
        let row = try #require(overview.attention.first { $0.kind == .terminal })
        #expect(row.reason == .permission)
        #expect(row.workStatus == .needsYou)
        #expect(!row.needsAnswer)
        #expect(row.informational)
        #expect(row.tool == "Bash")
        #expect(row.sessionID == row.itemID)
        #expect(row.seen == false)
        // Opened like any row: seen on every device.
        _ = try await mock.send(Routes.NeedsYou.seen(SeenRequest([row])))
        let after = try await mock.send(Routes.overview(needsYou: true, live: true))
        #expect(after.attention.first { $0.id == row.id }?.seen == true)
        // The sessions list says where each terminal session stands.
        let page: SessionsPage = try await mock.send(Routes.Sessions.list())
        let waiting = try #require(page.sessions.first { $0.id == row.itemID })
        #expect(waiting.workStatus == WorkStatus.needsYou)
        let working = page.sessions.filter { $0.live?.state == SessionLiveState.working }
        #expect(working.count == 1)
        #expect(working.first?.workStatus == WorkStatus.working)
    }

    @Test("A row opened is seen at its version, and unseen again when it changes")
    func seen() async throws {
        let mock = MockHubClient(options: MockOptions())
        let before = try await mock.send(Routes.overview(needsYou: true))
        let row = try #require(before.attention.first)
        let answer = try await mock.send(Routes.NeedsYou.seen(SeenRequest([row])))
        #expect(answer.seen == [row.id])
        let after = try await mock.send(Routes.overview(needsYou: true))
        #expect(after.attention.first { $0.id == row.id }?.seen == true)
        #expect(after.counts.unseen == before.counts.unseen - 1)

        let stale = SeenRequest(items: [SeenRequest.Item(kind: row.kind.rawValue, id: row.itemID, version: "older")])
        _ = try await mock.send(Routes.NeedsYou.seen(stale))
        #expect(try await mock.send(Routes.overview(needsYou: true)).attention.first { $0.id == row.id }?.seen == false)
    }

    @Test("A row marked handled leaves À traiter, whatever its kind, until it changes")
    func handled() async throws {
        let mock = MockHubClient(options: MockOptions())
        let before = try await mock.send(Routes.overview(needsYou: true))
        let rows = Array(before.attention.prefix(2))
        #expect(rows.count == 2)
        _ = try await mock.send(Routes.NeedsYou.seen(SeenRequest([rows[0]], handled: true)))
        let after = try await mock.send(Routes.overview(needsYou: true))
        #expect(!after.attention.contains { $0.id == rows[0].id })
        #expect(after.attention.contains { $0.id == rows[1].id })
        #expect(after.counts.attention == before.counts.attention - 1)

        // Opened only: still there.
        _ = try await mock.send(Routes.NeedsYou.seen(SeenRequest([rows[1]])))
        #expect(try await mock.send(Routes.overview(needsYou: true)).attention.contains { $0.id == rows[1].id })
    }

    @Test("Mutes and sounds are kept for every device; a row of a muted repository says so")
    func settings() async throws {
        let mock = MockHubClient(options: MockOptions())
        let initial = try await mock.send(Routes.NeedsYou.settings())
        #expect(initial.mutedRepos.isEmpty)
        #expect(initial.sound(for: .sessionPrompt) == .default)

        let overview = try await mock.send(Routes.overview(needsYou: true))
        let repo = try #require(overview.attention.compactMap(\.repo).first)
        let muted = try await mock.send(Routes.NeedsYou.updateSettings(NeedsYouSettingsUpdate(mutedRepos: [repo])))
        #expect(muted.mutedRepos == [repo])
        let sounds = try await mock.send(Routes.NeedsYou.updateSettings(NeedsYouSettingsUpdate(sounds: ["run_failed": .none])))
        #expect(sounds.mutedRepos == [repo], "a field not sent stays")
        #expect(sounds.sound(for: .runFailed) == .none)

        let after = try await mock.send(Routes.overview(needsYou: true))
        let mutedRows = after.attention.filter { $0.repo == repo }
        #expect(mutedRows.allSatisfy { $0.muted })
        #expect(after.attention.contains { $0.repo == repo })

        await #expect(throws: APIError.self) {
            try await mock.send(Routes.NeedsYou.updateSettings(NeedsYouSettingsUpdate(sounds: ["nope": .none])))
        }
    }
}
