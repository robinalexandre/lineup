import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A session's files")
struct SessionFilesTests {
    private func json(_ data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    @Test("The routes name the session, one segment, and the search and the path go in the query")
    func routes() {
        let tree = Routes.SessionFiles.tree(session: "s/1", search: "  api ")
        #expect(tree.routeDescription == "GET /sessions/s%2F1/files")
        #expect(tree.query == [QueryItem("q", "api")])
        #expect(Routes.SessionFiles.tree(session: "s").query.isEmpty)
        #expect(Routes.SessionFiles.tree(session: "s", search: "   ").query.isEmpty)
        let content = Routes.SessionFiles.content(session: "s", path: "src/app.py")
        #expect(content.routeDescription == "GET /sessions/s/files/content")
        #expect(content.query == [QueryItem("path", "src/app.py")])
        let upload = Routes.SessionFiles.upload(session: "s", SessionFileUpload(dir: "src", name: "a.png", data: Data("hi".utf8)), idempotencyKey: "k-1")
        #expect(upload.routeDescription == "POST /sessions/s/files/upload" && upload.idempotencyKey == "k-1")
        #expect(json(upload.body) as NSDictionary == ["dir": "src", "name": "a.png", "data": "aGk=", "confirmed": true])
    }

    @Test("The tree is read leniently: a file with no path is skipped, a bad field never fails the rest")
    func decodingTree() throws {
        let body = #"""
            {"session_id": "s", "name": "importer", "branch": "feat/x", "truncated": true, "later": {"x": 1},
             "files": [{"path": "README.md", "size": 120}, {"size": 3}, {"path": "a/b.py", "size": "big"}, {"path": ""}]}
            """#
        let tree = try HubJSON.decode(SessionFileTree.self, from: Data(body.utf8))
        #expect(tree.sessionID == "s" && tree.name == "importer" && tree.branch == "feat/x" && tree.truncated)
        #expect(tree.files.map(\.path) == ["README.md", "a/b.py"])
        #expect(tree.files[0].size == 120 && tree.files[1].size == 0)
        #expect(tree.files[1].name == "b.py" && tree.files[0].fileExtension == "md")
        let bare = try HubJSON.decode(SessionFileTree.self, from: Data("{}".utf8))
        #expect(bare.isEmpty && !bare.truncated && bare.name == nil)
    }

    @Test("A file's content has a kind, the bytes of an image or a PDF, and says when it was cut or masked")
    func decodingContent() throws {
        let text = try HubJSON.decode(
            SessionFileContent.self,
            from: Data(##"{"path": "docs/guide.md", "size": 9, "kind": "text", "type": null, "text": "# Hi", "truncated": true, "redacted": true}"##.utf8))
        #expect(text.kind == .text && text.isMarkdown && text.text == "# Hi" && text.truncated && text.redacted)
        let image = try HubJSON.decode(
            SessionFileContent.self, from: Data(#"{"path": "logo.png", "size": 2, "kind": "image", "type": "image/png", "data": "aGk="}"#.utf8))
        #expect(image.kind == .image && image.bytes == Data("hi".utf8) && image.type == "image/png" && !image.isMarkdown)
        let big = try HubJSON.decode(SessionFileContent.self, from: Data(#"{"path": "x.bin", "size": 9000000, "kind": "too_large"}"#.utf8))
        #expect(big.kind == .tooLarge && big.bytes == nil)
        let odd = try HubJSON.decode(SessionFileContent.self, from: Data(#"{"path": "x", "kind": "hologram", "size": -4}"#.utf8))
        #expect(odd.kind == .unknown && odd.size == 0)
        #expect(SessionFileKind(rawValue: "pdf") == .pdf && SessionFileKind(rawValue: "binary") == .binary)
    }

    @Test("A flat list becomes a tree, folders first, and a folder's lines show only when it is open")
    func tree() {
        let files = ["README.md", "src/app.py", "src/util/io.py", "docs/a.md", "src/b.py"].map { SessionFileEntry(path: $0, size: 1) }
        let nodes = SessionFileNode.tree(files)
        #expect(nodes.map(\.name) == ["docs", "src", "README.md"])
        #expect(nodes[1].children.map(\.name) == ["util", "app.py", "b.py"])
        #expect(nodes[1].children[0].path == "src/util" && nodes[1].children[0].isFolder)
        #expect(SessionFileNode.rows(nodes, expanded: []).map(\.node.path) == ["docs", "src", "README.md"])
        let open = SessionFileNode.rows(nodes, expanded: ["src", "src/util"])
        #expect(open.map(\.node.path) == ["docs", "src", "src/util", "src/util/io.py", "src/app.py", "src/b.py", "README.md"])
        #expect(open.map(\.depth) == [0, 0, 1, 2, 1, 1, 0])
        #expect(SessionFileNode.folders(of: files) == ["src", "docs", "src/util"])
    }

    @Test("A name to add is one plain component, and a .env file or a key is never added")
    func names() {
        #expect(SessionFileUpload.check(name: "photo.png") == .ok)
        #expect(SessionFileUpload.check(name: ".gitignore") == .ok)
        #expect(SessionFileUpload.check(name: "") == .bad)
        #expect(SessionFileUpload.check(name: "..") == .bad)
        #expect(SessionFileUpload.check(name: "a/b.png") == .bad)
        #expect(SessionFileUpload.check(name: " a.png") == .bad)
        #expect(SessionFileUpload.check(name: ".env") == .secret)
        #expect(SessionFileUpload.check(name: ".env.local") == .secret)
        #expect(SessionFileUpload.check(name: "server.PEM") == .secret)
        #expect(SessionFileUpload.check(name: "id_rsa") == .secret)
        #expect(SessionFileUpload(dir: "", name: "a.txt", data: Data()).path == "a.txt")
        #expect(SessionFileUpload(dir: "src", name: "a.txt", data: Data()).path == "src/a.txt")
    }

    @Test("A mention is appended as inline code, apart from the words before it")
    func mention() {
        #expect(SessionMention.apply([], to: "Look") == "Look")
        #expect(SessionMention.apply(["src/a.py"], to: "") == "`src/a.py` ")
        #expect(SessionMention.apply(["src/a.py", "b`c.md"], to: "Read") == "Read `src/a.py` `b'c.md` ")
        #expect(SessionMention.apply(["a"], to: "Read ") == "Read `a` ")
    }

    @Test("The view needs sessions_files; an older hub lists none")
    func gating() {
        #expect(HubAbout(features: ["sessions", "sessions_files"]).readsSessionFiles)
        #expect(!HubAbout(features: ["sessions"]).readsSessionFiles)
        #expect(!HubAbout().readsSessionFiles)
        #expect(HubFeature(rawValue: "sessions_files") == .sessionsFiles)
    }

    @Test("The mock hub lists the demo folder, searches it, reads each kind and adds a file once")
    func mock() async throws {
        let mock = MockHubClient()
        let session = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
        let all = try await mock.send(Routes.SessionFiles.tree(session: session))
        #expect(all.files.map(\.path).contains("README.md") && all.files.count == 5)
        let found = try await mock.send(Routes.SessionFiles.tree(session: session, search: "STATEMENTS"))
        #expect(found.files.map(\.path) == ["src/importer/statements.py", "tests/test_statements.py"])
        let readme = try await mock.send(Routes.SessionFiles.content(session: session, path: "README.md"))
        #expect(readme.kind == .text && readme.isMarkdown && readme.text?.hasPrefix("# Importer") == true)
        let picture = try await mock.send(Routes.SessionFiles.content(session: session, path: "assets/logo.png"))
        #expect(picture.kind == .image && picture.bytes != nil)
        let pdf = try await mock.send(Routes.SessionFiles.content(session: session, path: "docs/schema.pdf"))
        #expect(pdf.kind == .pdf && pdf.bytes?.starts(with: Data("%PDF".utf8)) == true)
        await #expect(throws: APIError.notFound) { try await mock.send(Routes.SessionFiles.content(session: session, path: "nope.txt")) }

        let note = SessionFileUpload(dir: "docs", name: "notes.txt", data: Data("hello".utf8))
        let added = try await mock.send(Routes.SessionFiles.upload(session: session, note, idempotencyKey: "k"))
        #expect(added.path == "docs/notes.txt" && added.size == 5)
        await #expect(throws: APIError.self) { try await mock.send(Routes.SessionFiles.upload(session: session, note, idempotencyKey: "k2")) }
        let secret = SessionFileUpload(dir: "", name: ".env", data: Data("A=1".utf8))
        await #expect(throws: APIError.self) { try await mock.send(Routes.SessionFiles.upload(session: session, secret, idempotencyKey: "k3")) }
        let again = try await mock.send(Routes.SessionFiles.tree(session: session))
        #expect(again.files.map(\.path).contains("docs/notes.txt"))
        await #expect(throws: APIError.notFound) { try await mock.send(Routes.SessionFiles.tree(session: "nope")) }
    }
}
