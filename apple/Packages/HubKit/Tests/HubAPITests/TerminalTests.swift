import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A terminal in a session's folder (hub-api.md §8.22)")
struct TerminalTests {
    private func object(_ body: Data?) throws -> [String: Any] {
        let data = try #require(body)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("The routes name the terminal; opening carries the confirmation and a key, input is never keyed")
    func routes() throws {
        let open = Routes.SessionTerminals.open(TerminalOpen(sessionID: "s1", cols: 100, rows: 30), idempotencyKey: "k-1")
        #expect(open.routeDescription == "POST /sessions/remote/terminals")
        #expect(open.idempotencyKey == "k-1")
        let body = try object(open.body)
        #expect(body["session_id"] as? String == "s1")
        #expect(body["cols"] as? Int == 100 && body["rows"] as? Int == 30)
        #expect(body["confirmed"] as? Bool == true)

        let list = Routes.SessionTerminals.list(sessionID: "s 1")
        #expect(list.routeDescription == "GET /sessions/remote/terminals")
        #expect(list.query == [QueryItem("session_id", "s 1")])

        let output = Routes.SessionTerminals.output("tm_a", after: 120, wait: 99)
        #expect(output.routeDescription == "GET /sessions/remote/terminals/tm_a")
        #expect(output.query == [QueryItem("after", "120"), QueryItem("wait", "25")])
        #expect(output.timeout == .seconds(40))
        #expect(Routes.SessionTerminals.output("tm_a", after: -4).query == [QueryItem("after", "0"), QueryItem("wait", "0")])

        let input = Routes.SessionTerminals.input("tm_a", data: "ls\r")
        #expect(input.routeDescription == "POST /sessions/remote/terminals/tm_a/input")
        #expect(input.idempotencyKey == nil)
        #expect(try object(input.body)["data"] as? String == "ls\r")

        let resize = Routes.SessionTerminals.resize("tm_a", cols: 9_999, rows: 1)
        #expect(resize.routeDescription == "POST /sessions/remote/terminals/tm_a/resize")
        let size = try object(resize.body)
        #expect(size["cols"] as? Int == 400 && size["rows"] as? Int == 5)

        #expect(Routes.SessionTerminals.close("tm_a").routeDescription == "POST /sessions/remote/terminals/tm_a/close")
    }

    @Test("A terminal reads, with what it said, and one of another shape is not fatal")
    func answers() throws {
        let json = #"""
            {"terminal": {"id": "tm_a", "machine": "mac", "session_id": "s1", "state": "closed", "cols": 80,
                          "rows": 24, "exit_code": 130, "detail": "Closed after 30 minutes.", "later": 1},
             "data": "$ ", "offset": 2, "reset": true}
            """#
        let read = try HubJSON.decode(TerminalOutput.self, from: Data(json.utf8))
        #expect(read.terminal.id == "tm_a" && read.terminal.state == .closed && read.terminal.isClosed)
        #expect(read.terminal.exitCode == 130 && read.terminal.detail == "Closed after 30 minutes.")
        #expect(read.data == "$ " && read.offset == 2 && read.reset)

        let bare = try HubJSON.decode(TerminalOutput.self, from: Data(#"{"terminal": {"id": "tm_b", "state": "later"}}"#.utf8))
        #expect(bare.terminal.state == .unknown && bare.data.isEmpty && bare.offset == 0 && !bare.reset)
        #expect(bare.terminal.cols == 80 && bare.terminal.rows == 24 && bare.terminal.exitCode == nil)

        let list = try HubJSON.decode(
            TerminalList.self,
            from: Data(#"{"terminals": [{"id": "tm_a", "state": "open"}, {"state": "open"}, {"id": "tm_c", "state": "opening"}]}"#.utf8))
        #expect(list.terminals.map(\.id) == ["tm_a", "tm_c"])
        #expect(try HubJSON.decode(TerminalList.self, from: Data("{}".utf8)).terminals.isEmpty)
        #expect(try HubJSON.decode(TerminalKept.self, from: Data(#"{"kept": false}"#.utf8)).kept == false)
    }

    @Test("A computer's terminal switch is read, and what blocks a terminal is told apart")
    func machines() throws {
        let json = #"""
            {"machines": [
              {"machine": "mac", "terminal": "on"},
              {"machine": "linux", "terminal": "off"},
              {"machine": "old"},
              {"machine": "odd", "terminal": "later"}]}
            """#
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(json.utf8))
        let mac = try #require(overview.machine("mac"))
        #expect(mac.runsTerminal && mac.terminalBlocker == nil)
        #expect(overview.machine("linux")?.terminalBlocker == .off)
        #expect(overview.machine("old")?.terminalBlocker == .unsaid && overview.machine("old")?.runsTerminal == false)
        #expect(overview.machine("odd")?.terminalBlocker == .unsaid)
    }

    @Test("A refusal of the hub is told apart from the ones of a send")
    func refusals() {
        #expect(APIError.server(status: 409, code: "terminal_off", detail: nil).terminalRefusal == .terminalOff)
        #expect(APIError.server(status: 409, code: "terminal_closed", detail: nil).terminalRefusal == .terminalClosed)
        #expect(APIError.server(status: 409, code: "runner_too_old", detail: nil).terminalRefusal == .runnerTooOld)
        #expect(APIError.server(status: 429, code: "too_many_terminals", detail: nil).terminalRefusal == .tooManyTerminals)
        #expect(APIError.server(status: 403, code: "untrusted_pairing", detail: nil).terminalRefusal == nil)
        #expect(APIError.server(status: 403, code: "untrusted_pairing", detail: nil).sessionRemoteRefusal?.isTrust == true)
    }

    @Test("A hub that lists the feature is told apart from one that does not")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_terminal") == .sessionsTerminal)
    }

    @Test("Esc, Tab and the arrows are the sequences an xterm sends")
    func keys() {
        #expect(TerminalKeys.escape == "\u{1B}" && TerminalKeys.tab == "\t")
        #expect(TerminalKeys.up == "\u{1B}[A" && TerminalKeys.down == "\u{1B}[B")
        #expect(TerminalKeys.right == "\u{1B}[C" && TerminalKeys.left == "\u{1B}[D")
    }

    @Test("Ctrl and Alt apply to the next key: Ctrl-C is 3, Alt prefixes Escape")
    func modifiers() {
        #expect(TerminalKeys.applying(ctrl: true, alt: false, to: "c") == "\u{03}")
        #expect(TerminalKeys.applying(ctrl: true, alt: false, to: "C") == "\u{03}")
        #expect(TerminalKeys.applying(ctrl: true, alt: false, to: "[") == "\u{1B}")
        #expect(TerminalKeys.applying(ctrl: true, alt: false, to: " ") == "\u{00}")
        #expect(TerminalKeys.applying(ctrl: true, alt: false, to: "?") == "\u{7F}")
        #expect(TerminalKeys.applying(ctrl: true, alt: false, to: "1") == "1")
        #expect(TerminalKeys.applying(ctrl: true, alt: false, to: "ls") == "ls")
        #expect(TerminalKeys.applying(ctrl: false, alt: true, to: "b") == "\u{1B}b")
        #expect(TerminalKeys.applying(ctrl: true, alt: true, to: "d") == "\u{1B}\u{04}")
        #expect(TerminalKeys.applying(ctrl: false, alt: false, to: "x") == "x")
    }

    @Test("A key the user defined sends exactly what was written, the escapes read as the web app reads them")
    func customKeys() {
        #expect(TerminalCustomKeys.parse("ls -la\\n") == "ls -la\n")
        #expect(TerminalCustomKeys.parse("\\e[A\\t\\r\\\\") == "\u{1B}[A\t\r\\")
        #expect(TerminalCustomKeys.parse("\\x03") == "\u{03}" && TerminalCustomKeys.parse("\\x1B") == "\u{1B}")
        #expect(TerminalCustomKeys.parse("\\xZZ\\q\\") == "\\xZZ\\q\\")
        #expect(TerminalCustomKeys.parse("plain") == "plain")
        #expect(TerminalCustomKey(label: "Quit", keys: "q\\n").data == "q\n")
    }

    @Test("The user's keys are limited in number and length, kept as text, and a damaged list reads empty")
    func customKeyLimits() {
        #expect(TerminalCustomKeys.make(label: "  ", keys: "x") == nil)
        #expect(TerminalCustomKeys.make(label: "ok", keys: "") == nil)
        #expect(TerminalCustomKeys.make(label: String(repeating: "a", count: 13), keys: "x") == nil)
        #expect(TerminalCustomKeys.make(label: "ok", keys: String(repeating: "x", count: 65)) == nil)
        #expect(TerminalCustomKeys.make(label: " Quit ", keys: "q")?.label == "Quit")
        let many = (0..<20).map { TerminalCustomKey(label: "k\($0)", keys: "x") }
        let stored = TerminalCustomKeys.encode(many)
        #expect(TerminalCustomKeys.decode(stored).count == TerminalCustomKeys.maxCount)
        #expect(TerminalCustomKeys.decode("not json").isEmpty && TerminalCustomKeys.decode("[]").isEmpty)
        let mixed = #"[{"label": "ok", "keys": "a"}, {"label": "", "keys": "b"}, {"label": "x", "keys": ""}]"#
        #expect(TerminalCustomKeys.decode(mixed) == [TerminalCustomKey(label: "ok", keys: "a")])
    }

    @Test("A long paste goes in pieces the hub accepts, in order")
    func pieces() {
        #expect(TerminalKeys.pieces(of: "").isEmpty)
        #expect(TerminalKeys.pieces(of: "ls") == ["ls"])
        let long = String(repeating: "a", count: TerminalKeys.piece * 2 + 5)
        let cut = TerminalKeys.pieces(of: long)
        #expect(cut.map(\.count) == [TerminalKeys.piece, TerminalKeys.piece, 5])
        #expect(cut.joined() == long)
    }
}
