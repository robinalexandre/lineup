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
