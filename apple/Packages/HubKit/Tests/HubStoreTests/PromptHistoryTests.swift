import Foundation
import HubCore
import Testing

@testable import HubStore

@Suite("The messages recalled in a session's composer (#570)")
struct PromptHistoryTests {
    let location = StorageLocation.temporary()

    @Test("Messages are kept per session, newest first, across a relaunch")
    func kept() async throws {
        let state = LocalState(location: location)
        try await state.rememberPrompt("First", for: "a")
        try await state.rememberPrompt("Second", for: "a")
        try await state.rememberPrompt("Other", for: "b")
        try await state.rememberPrompt("First", for: "a")
        let again = LocalState(location: location)
        #expect(await again.promptHistory(for: "a") == ["First", "Second"])
        #expect(await again.promptHistory(for: "b") == ["Other"])
        #expect(await again.promptHistory(for: "c").isEmpty)
    }

    @Test("A shell command or a blank message is never kept")
    func notKept() async throws {
        let state = LocalState(location: location)
        try await state.rememberPrompt("!ls -la", for: "a")
        try await state.rememberPrompt("   ", for: "a")
        #expect(await state.promptHistory(for: "a").isEmpty)
    }

    @Test("Twenty messages a session and thirty sessions are kept, the oldest dropped first")
    func capped() async throws {
        let state = LocalState(location: location)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for number in 1...25 { try await state.rememberPrompt("m\(number)", for: "a", at: start.addingTimeInterval(-1_000)) }
        let kept = await state.promptHistory(for: "a")
        #expect(kept.count == 20 && kept.first == "m25" && kept.last == "m6")
        for number in 1...31 {
            try await state.rememberPrompt("hello", for: "s\(number)", at: start.addingTimeInterval(Double(number)))
        }
        #expect(await state.value.promptHistory.count == ComposerAids.historySessions)
        #expect(await state.promptHistory(for: "a").isEmpty)
        #expect(await state.promptHistory(for: "s31") == ["hello"])
    }

    @Test("A session's messages can be forgotten")
    func forgotten() async throws {
        let state = LocalState(location: location)
        try await state.rememberPrompt("One", for: "a")
        try await state.forgetPromptHistory(for: "a")
        #expect(await state.promptHistory(for: "a").isEmpty)
    }
}
