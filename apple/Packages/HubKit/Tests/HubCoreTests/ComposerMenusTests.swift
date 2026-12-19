import Foundation
import Testing

@testable import HubCore

@Suite("The message box's menus")
struct ComposerMenusTests {
    private func at(_ text: String, files: Bool = true, command: Character? = "/") -> ComposerMenus.Trigger? {
        ComposerMenus.trigger(in: text, caret: text.count, files: files, command: command)
    }

    @Test("@ opens the files menu on a word that starts with it, never on an email address")
    func files() {
        #expect(at("look at @src/ap") == .init(kind: .file, start: 8, end: 15, query: "src/ap"))
        #expect(at("@")?.query == "")
        #expect(at("see\n@README")?.query == "README")
        #expect(at("a @\"my")?.query == "my")
        #expect(at("a @my fi") == nil)
        #expect(at("write to me@example.com") == nil)
        #expect(at("user@") == nil)
        #expect(at("see (@src") == nil)
        #expect(at("@src", files: false) == nil)
    }

    @Test("The command sign opens its menu only at the start, while a name could follow")
    func commands() {
        #expect(at("/co") == .init(kind: .command, start: 0, end: 3, query: "co"))
        #expect(at("  /fix-issue")?.query == "fix-issue")
        #expect(at("/plugin:lint")?.query == "plugin:lint")
        #expect(at("/")?.query == "")
        #expect(at("then /compact") == nil)
        #expect(at("/usr/bin/env") == nil)
        #expect(at("/etc/hosts") == nil)
        #expect(at("$sh", command: "$")?.query == "sh")
        #expect(at("/sh", command: "$") == nil)
        #expect(at("$5 for lunch", command: "$") == nil)
        #expect(at("$HOME/bin", command: "$") == nil)
        #expect(at("/co", command: nil) == nil)
    }

    @Test("Nothing opens in the middle of a word, and a pick replaces only the word")
    func caret() throws {
        #expect(ComposerMenus.trigger(in: "@src/app", caret: 3, files: true, command: "/") == nil)
        #expect(ComposerMenus.trigger(in: "@src app", caret: 4, files: true, command: "/")?.query == "src")
        #expect(ComposerMenus.trigger(in: "", caret: 0, files: true, command: "/") == nil)
        let trigger = try #require(ComposerMenus.trigger(in: "fix @src/ap now", caret: 11, files: true, command: "/"))
        let next = ComposerMenus.replace(trigger, in: "fix @src/ap now", with: "@src/app.py ")
        #expect(next.text == "fix @src/app.py  now" && next.caret == 16)
    }

    @Test("Paths are ranked by name, then path, then letters in order; folders are found too")
    func search() {
        let files = ["README.md", "src/app.py", "src/lib/util.py", "src/lib/app_test.py", "docs/guide.md", "my notes/todo.txt", "Makefile"]
        let folders = ComposerMenus.folders(of: files)
        #expect(folders == ["src", "docs", "src/lib", "my notes"])
        #expect(ComposerMenus.search(files: files, folders: folders, query: "").map(\.path) == ["docs", "my notes", "src", "Makefile", "README.md"])
        let found = ComposerMenus.search(files: files, folders: folders, query: "app").map(\.path)
        #expect(Array(found.prefix(2)) == ["src/app.py", "src/lib/app_test.py"])
        #expect(ComposerMenus.search(files: files, folders: folders, query: "sbu").map(\.path) == ["src/lib/util.py"])
        #expect(ComposerMenus.search(files: files, folders: folders, query: "ReadMe").map(\.path) == ["README.md"])
        #expect(ComposerMenus.search(files: files, folders: folders, query: "src/lib/").map(\.path).contains("src/lib"))
        #expect(ComposerMenus.search(files: files, folders: folders, query: "zzz").isEmpty)
    }

    @Test("A large repository is searched quickly")
    func large() {
        let big = (0..<20_000).map { "packages/p\($0 % 200)/src/module\($0)/index.ts" }
        let folders = ComposerMenus.folders(of: big)
        let start = Date()
        let found = ComposerMenus.search(files: big, folders: folders, query: "mod12345", limit: 40)
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(found.count <= 40 && !found.isEmpty)
    }

    @Test("A path is written the way the agent expects, quoted when it needs it, and refused when it cannot be")
    func mentions() {
        #expect(ComposerMenus.mention(agent: "claude", path: "src/app.py", isFolder: false) == "@src/app.py")
        #expect(ComposerMenus.mention(agent: "gemini", path: "src/app.py", isFolder: false) == "@src/app.py")
        #expect(ComposerMenus.mention(agent: "codex", path: "src/app.py", isFolder: false) == "src/app.py")
        #expect(ComposerMenus.mention(agent: "claude", path: "my notes/todo (1).txt", isFolder: false) == "@\"my notes/todo (1).txt\"")
        #expect(ComposerMenus.mention(agent: "codex", path: "my notes/todo.txt", isFolder: false) == "\"my notes/todo.txt\"")
        #expect(ComposerMenus.mention(agent: "claude", path: "a&b/c$d.txt", isFolder: false) == "@\"a&b/c$d.txt\"")
        #expect(ComposerMenus.mention(agent: "claude", path: "dossier/été.md", isFolder: false) == "@\"dossier/été.md\"")
        #expect(ComposerMenus.mention(agent: "claude", path: "say \"hi\".txt", isFolder: false) == nil)
        #expect(ComposerMenus.mention(agent: "claude", path: "back\\slash", isFolder: false) == nil)
        #expect(ComposerMenus.mention(agent: "claude", path: "line\nbreak", isFolder: false) == nil)
        #expect(ComposerMenus.insertion(agent: "claude", hit: .init(path: "src/app.py", isFolder: false)) == "@src/app.py ")
        #expect(ComposerMenus.insertion(agent: "claude", hit: .init(path: "src", isFolder: true)) == "@src/")
        #expect(ComposerMenus.insertion(agent: "claude", hit: .init(path: "my dir", isFolder: true)) == "@\"my dir/\" ")
        #expect(ComposerMenus.insertion(agent: "claude", hit: .init(path: "q\"x", isFolder: true)) == nil)
    }

    @Test("Commands are filtered by name first, then description, and written with the agent's sign")
    func slash() {
        let items = [
            SlashItem(name: "compact", kind: .command, scope: .builtin),
            SlashItem(name: "ship", kind: .skill, scope: .project, description: "Open the pull request"),
            SlashItem(name: "fix-issue", kind: .command, scope: .user, description: "Fix a GitHub issue"),
            SlashItem(name: "tools:lint", kind: .skill, scope: .plugin, description: "Lint everything"),
        ]
        #expect(ComposerMenus.filter(items, query: "").count == 4)
        #expect(ComposerMenus.filter(items, query: "sh").map(\.name) == ["ship"])
        #expect(ComposerMenus.filter(items, query: "lint").map(\.name) == ["tools:lint"])
        #expect(ComposerMenus.filter(items, query: "issue").map(\.name) == ["fix-issue"])
        #expect(ComposerMenus.filter(items, query: "pull").map(\.name) == ["ship"])
        #expect(ComposerMenus.filter(items, query: "nothing").isEmpty)
        #expect(ComposerMenus.insertion(sign: "/", item: items[1]) == "/ship ")
        #expect(ComposerMenus.insertion(sign: "$", item: items[3]) == "$tools:lint ")
        #expect(ComposerMenus.commandSign(agent: "claude") == "/" && ComposerMenus.commandSign(agent: "codex") == "$")
        #expect(ComposerMenus.commandSign(agent: "gemini") == nil)
    }

    @Test("A saved prompt goes at the caret on a line of its own, the repository's before the ones for all")
    func prompts() {
        #expect(ComposerMenus.inserting("Do it", into: "", caret: 0) == ("Do it", 5))
        #expect(ComposerMenus.inserting("Do it", into: "Context here", caret: 12) == ("Context here\n\nDo it", 19))
        #expect(ComposerMenus.inserting("Do it", into: "Before After", caret: 6).text == "Before\n\nDo it\n\nAfter")
        let page = SavedPromptsPage(
            all: [SavedPrompt(serverID: "a", text: "all")], repos: [RepoSavedPrompts(repo: "widgets", prompts: [SavedPrompt(serverID: "r", text: "repo")])])
        #expect(ComposerMenus.prompts(in: page, repo: "widgets").repo.map(\.id) == ["r"])
        #expect(ComposerMenus.prompts(in: page, repo: "other").repo.isEmpty)
        #expect(ComposerMenus.prompts(in: page, repo: nil).all.map(\.id) == ["a"])
        #expect(ComposerMenus.prompts(in: nil, repo: "widgets").all.isEmpty)
    }
}
