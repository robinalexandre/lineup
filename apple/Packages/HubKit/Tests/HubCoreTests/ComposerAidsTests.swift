import Foundation
import Testing

@testable import HubCore

@Suite("What helps to write a message to a session (#570)")
struct ComposerAidsTests {
    @Test("A prompt goes on top, without duplicate, and twenty are kept")
    func remembered() {
        #expect(ComposerAids.remembered(["b", "a"], adding: "c") == ["c", "b", "a"])
        #expect(ComposerAids.remembered(["b", "a"], adding: "  a \n") == ["a", "b"])
        let full = (1...20).map { "p\($0)" }
        let next = ComposerAids.remembered(full, adding: "new")
        #expect(next.count == ComposerAids.historyPerSession && next.first == "new" && !next.contains("p20"))
    }

    @Test("A blank, a huge or a shell prompt is not kept")
    func notKept() {
        let list = ["a"]
        #expect(ComposerAids.remembered(list, adding: "  \n") == list)
        #expect(ComposerAids.remembered(list, adding: String(repeating: "x", count: ComposerAids.historyEntryMax + 1)) == list)
        #expect(ComposerAids.remembered(list, adding: "!rm -rf build") == list)
        #expect(ComposerAids.remembered(list, adding: String(repeating: "x", count: ComposerAids.historyEntryMax)).count == 2)
    }

    @Test("A selection becomes a Markdown quote, cut at its limit")
    func quote() {
        #expect(ComposerAids.quote(of: "  \n ").isEmpty)
        #expect(ComposerAids.quote(of: "one") == "> one")
        #expect(ComposerAids.quote(of: "one\r\n\r\ntwo\n") == "> one\n>\n> two")
        let long = ComposerAids.quote(of: String(repeating: "a", count: ComposerAids.quoteMax + 50))
        #expect(long == "> " + String(repeating: "a", count: ComposerAids.quoteMax) + "…")
    }

    @Test("A quote is added after what is there, with a blank line for the answer")
    func withQuote() {
        #expect(ComposerAids.withQuote("", selected: "hi") == "> hi\n\n")
        #expect(ComposerAids.withQuote("Why?  \n", selected: "hi") == "Why?\n\n> hi\n\n")
        #expect(ComposerAids.withQuote("Why?", selected: "  ") == "Why?")
    }

    @Test("What was said is added with one space, never a double one")
    func withSpoken() {
        #expect(ComposerAids.withSpoken("", spoken: " hello ") == "hello")
        #expect(ComposerAids.withSpoken("Fix", spoken: "the bug") == "Fix the bug")
        #expect(ComposerAids.withSpoken("Fix ", spoken: "the bug") == "Fix the bug")
        #expect(ComposerAids.withSpoken("Fix\n", spoken: "it") == "Fix\nit")
        #expect(ComposerAids.withSpoken("Fix", spoken: "  ") == "Fix")
    }

    @Test("Each language of the app has a speech locale")
    func locales() {
        #expect(HubLanguage.supported.map(ComposerAids.speechLocaleIdentifier(for:)) == ["en-US", "fr-FR", "es-ES", "zh-CN"])
        #expect(ComposerAids.speechLocaleIdentifier(for: "de") == "en-US")
    }

    @Test("The four ACP agents are told apart from Claude Code and Codex")
    func acpAgents() {
        for id in ["gemini", "opencode", "copilot", "cursor"] { #expect(MachineAgent.isACP(id)) }
        #expect(!MachineAgent.isACP("claude") && !MachineAgent.isACP("codex") && !MachineAgent.isACP(nil))
        #expect(MachineAgent.acp.map { MachineAgent.name(of: $0) } == ["Gemini CLI", "OpenCode", "GitHub Copilot CLI", "Cursor CLI"])
    }
}
