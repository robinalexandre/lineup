import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Worktree clean-up preview")
struct CleanupPreviewTests {
    private static func machine(_ cleanup: String?) throws -> RemoteMachine {
        let extra = cleanup.map { #", "cleanup": \#($0)"# } ?? ""
        return try HubJSON.decode(RemoteMachine.self, from: Data(#"{"machine": "mac", "runner": true\#(extra)}"#.utf8))
    }

    @Test("A full preview reads the switch, the report time, and each worktree's fate")
    func full() throws {
        let preview = try #require(
            try Self.machine(
                #"""
                {"removal": "on", "reported_at": "2026-12-13T09:00:00Z", "worktrees": [
                  {"id": "w1", "repo": "widgets", "branch": "fix/cart", "remove": true, "kept": null,
                   "archive": "pending", "sessions": ["s1"], "prs": [{"number": 4}]},
                  {"id": "w2", "repo": "lineup", "branch": "feat/x", "remove": false, "kept": "pr_open", "archive": null},
                  {"id": "w3", "repo": "lineup", "branch": "feat/y", "remove": false, "kept": "archive_failed", "archive": "timeout"}]}
                """#
            ).cleanup)
        #expect(preview.removal == .on)
        #expect(preview.reportedAt != nil)
        #expect(preview.isPreviewOnly == false)
        #expect(preview.toRemove.map(\.id) == ["w1"])
        #expect(preview.toRemove.first?.archive == .pending)
        #expect(preview.toRemove.first?.sessions == ["s1"])
        #expect(preview.kept.map(\.keptReason) == [.prOpen, .archiveFailed])
        #expect(preview.kept.last?.archive == .timeout)
        #expect(preview.kept.last?.archive?.isFailure == true)
    }

    @Test("A switch that is off makes the list a preview only")
    func previewOnly() throws {
        let preview = try #require(try Self.machine(#"{"removal": "off", "reported_at": null, "worktrees": []}"#).cleanup)
        #expect(preview.isPreviewOnly)
        #expect(preview.reportedAt == nil)
        #expect(preview.worktrees.isEmpty)
        let unsaid = try #require(try Self.machine(#"{"removal": null, "worktrees": []}"#).cleanup)
        #expect(unsaid.removal == nil)
        #expect(unsaid.isPreviewOnly == false)
    }

    @Test("An older hub or runner sends no cleanup")
    func absent() throws {
        #expect(try Self.machine(nil).cleanup == nil)
        #expect(try Self.machine("3").cleanup == nil)
    }

    @Test("A reason or archive state this app does not know falls back instead of failing")
    func unknownValues() throws {
        let preview = try #require(
            try Self.machine(
                #"""
                {"removal": "on", "worktrees": [
                  {"id": "w1", "repo": "a", "branch": "b", "remove": false, "kept": "brand_new_reason", "archive": "exploded"},
                  {"id": "w2", "repo": "a", "branch": "c", "remove": false, "kept": "unknown"}]}
                """#
            ).cleanup)
        #expect(preview.worktrees.map(\.keptReason) == [.other, .unknown])
        #expect(preview.worktrees.first?.archive == .other)
        #expect(preview.worktrees.first?.archive?.isFailure == false)
    }

    @Test("A worktree that does not decode is left out, the others stay")
    func badEntry() throws {
        let preview = try #require(
            try Self.machine(
                #"""
                {"removal": "on", "worktrees": [
                  {"repo": "no id", "branch": "x", "remove": true},
                  {"id": "w2", "repo": "ok", "branch": "y", "remove": true},
                  "junk", 7]}
                """#
            ).cleanup)
        #expect(preview.worktrees.map(\.id) == ["w2"])
    }

    @Test("The demo's mock serves a preview for the computer with a runner, none for the others")
    func mockPreview() async throws {
        let mock = fixedMock()
        let overview = try await mock.send(Routes.SessionsRemote.overview())
        let preview = try #require(overview.machine("mac")?.cleanup)
        #expect(preview.removal == .on)
        #expect(preview.reportedAt != nil)
        #expect(preview.toRemove.count == 2)
        #expect(preview.toRemove.contains { $0.archive == .pending })
        let reasons = Set(preview.kept.compactMap(\.keptReason))
        #expect(reasons.contains(.archiveFailed))
        #expect(reasons.count >= 3)
        #expect(overview.machines.filter { !$0.runner }.allSatisfy { $0.cleanup == nil })
    }
}
