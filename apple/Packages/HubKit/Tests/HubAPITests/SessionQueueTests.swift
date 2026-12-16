import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A session's queue under the user's hand")
struct SessionQueueTests {
    private static let json = #"""
        {"id": "rc_1", "machine": "mac", "kind": "send", "session_id": "s1", "state": "queued",
         "text": "Run the tests", "editable": true, "position": 2, "paused": false, "retryable": false,
         "cut_off": null}
        """#

    private func command(_ extra: String = "") throws -> RemoteCommand {
        let body = extra.isEmpty ? Self.json : String(Self.json.dropLast()) + ", " + extra + "}"
        return try HubJSON.decode(RemoteCommand.self, from: Data(body.utf8))
    }

    @Test("A command reads its place, whether it can change, and how its reply was cut")
    func fields() throws {
        let waiting = try command()
        #expect(waiting.editable && waiting.position == 2 && !waiting.paused && !waiting.isCutOff)
        let failed = try HubJSON.decode(
            RemoteCommand.self,
            from: Data(#"{"id": "rc_2", "state": "failed", "paused": true, "retryable": true}"#.utf8))
        #expect(failed.paused && failed.retryable && !failed.editable)
        let cut = try HubJSON.decode(
            RemoteCommand.self, from: Data(#"{"id": "rc_3", "state": "done", "cut_off": "max_tokens"}"#.utf8))
        #expect(cut.isCutOff && cut.cutOff == "max_tokens")
    }

    @Test("An older hub sends none of it, and a wrong shape reads as off")
    func older() throws {
        let plain = try HubJSON.decode(RemoteCommand.self, from: Data(#"{"id": "rc_4", "editable": "yes"}"#.utf8))
        #expect(!plain.editable && plain.position == nil && !plain.paused && !plain.retryable && !plain.isCutOff)
    }

    @Test("The waiting messages come in the order the computer takes them")
    func order() throws {
        let one = try command(), two = RemoteCommand(id: "rc_9", machine: "mac", sessionID: "s1", editable: true, position: 1)
        let ended = RemoteCommand(id: "rc_8", machine: "mac", sessionID: "s1", state: .done)
        #expect(RemoteCommand.waiting(in: [one, ended, two]).map(\.id) == ["rc_9", "rc_1"])
    }

    @Test("A send names pausable only when the hub lists the feature")
    func pausable() throws {
        func body(_ pausable: Bool) throws -> String {
            let data = try HubJSON.encode(RemoteSend(sessionID: "s1", text: "Hi", pausable: pausable))
            return String(decoding: data, as: UTF8.self)
        }
        #expect(try body(true).contains(#""pausable":true"#))
        #expect(try !body(false).contains("pausable"))
    }

    @Test("The routes carry only ids and text")
    func routes() throws {
        let edit = Routes.SessionQueueRoutes.edit("rc_1", text: "Run them twice")
        #expect(edit.path == "/sessions/remote/commands/rc_1/edit")
        #expect(String(decoding: try #require(edit.body), as: UTF8.self) == #"{"text":"Run them twice"}"#)
        let order = Routes.SessionQueueRoutes.reorder(sessionID: "s1", ids: ["rc_2", "rc_1"])
        #expect(order.path == "/sessions/remote/reorder")
        #expect(String(decoding: try #require(order.body), as: UTF8.self).contains(#""ids":["rc_2","rc_1"]"#))
        #expect(Routes.SessionQueueRoutes.merge(["rc_1", "rc_2"]).path == "/sessions/remote/merge")
        #expect(Routes.SessionQueueRoutes.retry("rc_1").path.hasSuffix("/rc_1/retry"))
        #expect(Routes.SessionQueueRoutes.discard("rc_1").path.hasSuffix("/rc_1/discard"))
        let stop = Routes.SessionQueueRoutes.stopTask(sessionID: "s1", taskID: "a1b2")
        #expect(stop.path == "/sessions/remote/stop-task")
        #expect(String(decoding: try #require(stop.body), as: UTF8.self).contains(#""task_id":"a1b2""#))
    }

    @Test("A stop answer is stopped, pending or not")
    func stop() throws {
        let done = try HubJSON.decode(RemoteTaskStopAnswer.self, from: Data(#"{"stop": {"state": "stopped"}}"#.utf8))
        #expect(done.stop.stopped && !done.stop.pending)
        let waiting = try HubJSON.decode(RemoteTaskStopAnswer.self, from: Data(#"{"stop": {"state": "sent"}}"#.utf8))
        #expect(waiting.stop.pending)
        let agents = try HubJSON.decode(AgentSupports.self, from: Data(#"{"stop_task": true}"#.utf8))
        #expect(agents.stopTask && !AgentSupports.everything.stopTask)
    }

    @Test("Everything needs sessions_queue; an older hub lists none")
    func feature() {
        #expect(HubAbout(features: ["sessions", "sessions_queue"]).controlsSessionQueue)
        #expect(!HubAbout(features: ["sessions", "computers_clis"]).controlsSessionQueue)
        #expect(HubFeature(rawValue: "sessions_queue") == .sessionsQueue)
    }

    @Test("A message says it may close the terminal only once agreed, and why it waits there")
    func takeOver() throws {
        func body(_ send: RemoteSend) throws -> String { String(decoding: try JSONEncoder().encode(send), as: UTF8.self) }
        #expect(try !body(RemoteSend(sessionID: "s1", text: "a")).contains("take_over"))
        #expect(try body(RemoteSend(sessionID: "s1", text: "a", takeOver: true)).contains(#""take_over":true"#))
        let now = Routes.SessionQueueRoutes.sendNow("rc_1")
        #expect(now.path == "/sessions/remote/commands/rc_1/send-now")
        #expect(try String(decoding: JSONEncoder().encode(RemoteSendNow()), as: UTF8.self) == #"{"confirmed":true}"#)
        #expect(["open_in_terminal", "terminal_busy", "terminal_stays"].allSatisfy { RemoteCommandHeld(rawValue: $0)?.isTerminal == true })
        #expect(!RemoteCommandHeld.busy.isTerminal)
        let agents = try HubJSON.decode(AgentSupports.self, from: Data(#"{"take_over": true}"#.utf8))
        #expect(agents.takeOver && !AgentSupports.everything.takeOver)
        #expect(HubAbout(features: ["sessions_take_over"]).takesSessionsOver && !HubAbout(features: ["sessions_queue"]).takesSessionsOver)
    }

    @Test("A session is in a terminal unless the app's own message keeps it open")
    func inTerminal() {
        let now = Date(timeIntervalSince1970: 10_000)
        func command(_ state: RemoteCommandState, ended: TimeInterval? = nil) -> RemoteCommand {
            RemoteCommand(
                id: "rc_1", machine: "mac", sessionID: "s1", state: state, startedAt: state == .queued ? nil : now,
                finishedAt: ended.map { now.addingTimeInterval(-$0) })
        }
        func open(_ commands: [RemoteCommand]) -> Bool { RemoteCommand.openInTerminal(true, commands: commands, now: now) }
        #expect(open([]) && open([command(.queued)]) && open([command(.done, ended: 3600)]))
        #expect(!open([command(.running)]) && !open([command(.done, ended: 60)]))
        #expect(!RemoteCommand.openInTerminal(false, commands: [], now: now))
    }
}
