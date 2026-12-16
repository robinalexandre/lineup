import Foundation
import Testing

@testable import HubCore

@Suite("Live activity at the transcript's end")
struct RemoteActivityTailTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func tool(_ seq: Int, _ name: String, _ text: String) -> RemoteActivityItem {
        RemoteActivityItem(seq: seq, commandID: "rc_1", kind: .tool, tool: name, text: text, at: Self.start.addingTimeInterval(Double(seq)))
    }

    private func reply(_ seq: Int, _ key: String, _ text: String) -> RemoteActivityItem {
        RemoteActivityItem(seq: seq, commandID: "rc_1", kind: .text, key: key, text: text, at: Self.start.addingTimeInterval(Double(seq)))
    }

    private func end(_ seq: Int, _ text: String? = nil) -> RemoteActivityItem {
        RemoteActivityItem(seq: seq, commandID: "rc_1", kind: .turnEnd, text: text, at: Self.start.addingTimeInterval(Double(seq)))
    }

    private func tools(_ index: Int, at offset: Double, _ calls: [ToolCall]) -> Message {
        Message(index: index, ts: Self.start.addingTimeInterval(offset), role: .assistant, kind: .tools, tools: calls)
    }

    private func text(_ index: Int, at offset: Double, _ text: String) -> Message {
        Message(index: index, ts: Self.start.addingTimeInterval(offset), role: .assistant, kind: .text, text: text)
    }

    private func tail(
        _ items: [RemoteActivityItem], _ messages: [Message], active: Bool = true, after seconds: Double = 10
    ) -> RemoteActivityTail {
        var feed = RemoteActivityFeed()
        feed.apply(RemoteActivityPage(items: items, last: items.last?.seq ?? 0, active: active))
        return RemoteActivityTail(feed: feed, messages: messages, prompt: "Run the tests again", startedAt: Self.start, now: Self.start.addingTimeInterval(seconds))
    }

    @Test("Everything shows until the transcript holds it, then leaves")
    func handsOver() {
        let live = [tool(1, "Bash", "Running Bash: npm test"), reply(2, "m:0", "All green"), tool(3, "Read", "Reading a.py")]
        #expect(tail(live, []).items.map(\.seq) == [1, 2, 3])
        let ran = tools(5, at: 1, [ToolCall(name: "Bash", label: "npm test")])
        #expect(tail(live, [ran]).items.map(\.seq) == [2, 3])
        let said = text(6, at: 2, "All green so far.")
        #expect(tail(live, [ran, said]).items.map(\.seq) == [3])
        let all = tail(live, [ran, said, tools(7, at: 3, [ToolCall(name: "Read", label: "a.py")])])
        #expect(all.items.isEmpty && all.isRunning && !all.isEmpty)
    }

    @Test("An earlier turn's messages hide nothing")
    func earlierTurn() {
        let before = [tools(1, at: -60, [ToolCall(name: "Bash", label: "npm test")]), text(2, at: -50, "All green.")]
        let live = [tool(1, "Bash", "Running Bash: npm test"), reply(2, "m:0", "All")]
        #expect(tail(live, before).items.map(\.seq) == [1, 2])
    }

    @Test("A computer whose clock is late still hands over: its messages follow the one that was sent")
    func lateClock() {
        let recorded = [
            text(1, at: -90, "Done."),
            Message(index: 2, ts: Self.start.addingTimeInterval(-60), role: .user, kind: .prompt, text: "Run the tests again"),
            tools(3, at: -59, [ToolCall(name: "Bash", label: "npm test")]),
        ]
        let live = [tool(1, "Bash", "Running Bash: npm test"), reply(2, "m:0", "Done.")]
        #expect(tail(live, recorded).items.map(\.seq) == [2])
        #expect(tail(live, recorded + [text(4, at: -58, "Done.")]).items.isEmpty)
    }

    @Test("The same call run twice leaves once per call recorded")
    func repeatedCall() {
        let live = [tool(1, "Bash", "Running Bash: npm test"), tool(2, "Bash", "Running Bash: npm test")]
        let once = tools(1, at: 1, [ToolCall(name: "Bash", label: "npm test")])
        #expect(tail(live, [once]).items.map(\.seq) == [2])
    }

    @Test("A new reply that starts like the one before still shows")
    func repeatedStart() {
        let live = [reply(1, "m:0", "I look at the tests"), reply(2, "n:0", "I")]
        #expect(tail(live, [text(1, at: 1, "I look at the tests first.")]).items.map(\.seq) == [2])
    }

    @Test("Lines only one side has do not stop the handover")
    func missingLines() {
        let live = [tool(4, "Grep", "Searching importer"), tool(5, "Read", "Reading a.py"), tool(6, "Edit", "Editing a.py")]
        let recorded = tools(1, at: 1, [ToolCall(name: "Bash", label: "ls"), ToolCall(name: "Read", label: "a.py")])
        #expect(tail(live, [recorded]).items.map(\.seq) == [6])
    }

    @Test("A finished run keeps its reply until it is recorded, for a minute at most")
    func finished() {
        let live = [tool(1, "Read", "Reading a.py"), reply(2, "m:0", "Done."), end(3)]
        let waiting = tail(live, [], active: false)
        #expect(waiting.items.map(\.seq) == [2] && !waiting.isRunning)
        #expect(tail(live, [text(1, at: 2, "Done.")], active: false).isEmpty)
        #expect(tail(live, [], active: false, after: 120).isEmpty)
    }

    @Test("A failed turn says why")
    func failed() {
        let failed = tail([tool(1, "Read", "Reading a.py"), end(2, "Claude Code ended: error_max_turns")], [])
        #expect(failed.failure == "Claude Code ended: error_max_turns" && !failed.isRunning)
    }
}
