import Foundation
import HubCore

// A session's files and the git actions on its folder (`docs/hub-api.md` §8.19 and §8.21): the
// demo session's folder (a few files, a picture and a PDF to draw), its git state with two
// files to commit, and the answers a trusted app gets. Kept in memory and changed by the
// writes; a session the hub does not hold answers `404`.

/// What the mock hub keeps of the sessions' files and git folders.
struct MockSessionFolders: Sendable {
    /// The files added from the app, by session.
    var uploaded: [String: [SessionFileEntry]] = [:]
    /// The git state last read, by session; the demo's until a write changes it.
    var git: [String: SessionGitState] = [:]
    var requests: [String: [GitRequest]] = [:]
    var gitReadAt: [String: Date] = [:]
    /// The text of an added file, to read it back.
    var uploadedText: [String: String] = [:]
}

extension MockServer {
    static let demoPicture =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

    static let demoPDF = Data(
        """
        %PDF-1.1
        1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj
        2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj
        3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 100]>>endobj
        trailer<</Root 1 0 R/Size 4>>
        %%EOF
        """.utf8)

    static let demoFileTexts: [String: String] = [
        "README.md": "# Importer\n\nReads a bank statement and files each line on its day.\n\n- `src/importer/statements.py` parses the lines\n- `tests/test_statements.py` covers them\n",
        "src/importer/statements.py": "import csv\nfrom datetime import datetime\nfrom zoneinfo import ZoneInfo\n\nPARIS = ZoneInfo(\"Europe/Paris\")\n\n\ndef parse_date(value):\n    text = value.strip()\n    parsed = datetime.strptime(text, \"%d/%m/%Y %H:%M\")\n    return parsed.replace(tzinfo=PARIS)\n",
        "tests/test_statements.py": "from importer.statements import parse_date\n\n\ndef test_a_late_evening_line_stays_on_its_day():\n    assert parse_date(\"31/03/2025 23:30\").day == 31\n",
    ]

    func sessionFilesRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        // parts: [id, "files", …]
        let session = parts[0]
        guard db.sessions.contains(where: { $0.id == session }) else { throw .notFound }
        let all = demoFolder(session)
        switch (request.method, Array(parts.dropFirst(2))) {
        case ("GET", []):
            let needle = (request.value("q") ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let files = needle.isEmpty ? all : all.filter { $0.path.lowercased().contains(needle) }
            let branch = db.sessions.first { $0.id == session }?.branch
            return .json(SessionFileTree(sessionID: session, name: "importer", branch: branch, files: files))

        case ("GET", ["content"]):
            let path = request.value("path") ?? ""
            guard let entry = all.first(where: { $0.path == path }) else { throw .notFound }
            if let text = Self.demoFileTexts[path] {
                return .json(SessionFileContent(path: path, size: entry.size, kind: .text, text: text))
            }
            switch SessionFileKind.fileExtension(of: path) {
            case "png":
                return .json(SessionFileContent(path: path, size: entry.size, kind: .image, type: "image/png", data: Self.demoPicture))
            case "pdf":
                return .json(
                    SessionFileContent(
                        path: path, size: entry.size, kind: .pdf, type: "application/pdf", data: Self.demoPDF.base64EncodedString()))
            default:
                if let text = db.sessionFolders.uploadedText[path] {
                    return .json(SessionFileContent(path: path, size: entry.size, kind: .text, text: text))
                }
                return .json(SessionFileContent(path: path, size: entry.size, kind: .binary))
            }

        case ("POST", ["upload"]):
            let upload = try request.decode(SessionFileUpload.self)
            guard upload.confirmed else { throw .invalid(field: "confirmed", detail: "confirmed must be true.") }
            guard SessionFileUpload.check(name: upload.name) == .ok else {
                throw .invalid(field: "name", detail: "name is one plain file name.")
            }
            guard let bytes = Data(base64Encoded: upload.data), bytes.count <= SessionFileUpload.maxBytes else {
                throw .invalid(field: "data", detail: "data is base64, 4 MB at most.")
            }
            guard upload.dir.isEmpty || all.contains(where: { $0.path.hasPrefix(upload.dir + "/") }) else {
                throw .invalid(field: "dir", detail: "dir is a folder of the worktree.")
            }
            guard !all.contains(where: { $0.path == upload.path }) else {
                throw .server(status: 409, code: "exists", detail: "A file of this name already exists.")
            }
            db.sessionFolders.uploaded[session, default: []].append(SessionFileEntry(path: upload.path, size: bytes.count))
            if let text = String(data: bytes, encoding: .utf8) { db.sessionFolders.uploadedText[upload.path] = text }
            return .json(SessionFileUploaded(path: upload.path, size: bytes.count), status: 201)

        default:
            throw .notFound
        }
    }

    private func demoFolder(_ session: String) -> [SessionFileEntry] {
        let seeded = [
            SessionFileEntry(path: "README.md", size: Self.demoFileTexts["README.md"]?.utf8.count ?? 0),
            SessionFileEntry(path: "assets/logo.png", size: 70),
            SessionFileEntry(path: "docs/schema.pdf", size: Self.demoPDF.count),
            SessionFileEntry(path: "src/importer/statements.py", size: Self.demoFileTexts["src/importer/statements.py"]?.utf8.count ?? 0),
            SessionFileEntry(path: "tests/test_statements.py", size: Self.demoFileTexts["tests/test_statements.py"]?.utf8.count ?? 0),
        ]
        return (seeded + (db.sessionFolders.uploaded[session] ?? [])).sorted { $0.path < $1.path }
    }

    // MARK: Git

    func sessionGitRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        // parts: [id, "git", …]
        let session = parts[0]
        guard let summary = db.sessions.first(where: { $0.id == session }) else { throw .notFound }
        let rest = Array(parts.dropFirst(2))
        var state = db.sessionFolders.git[session] ?? Self.demoGitState(branch: summary.branch ?? "feat/importer", head: db.nextHex(40))
        let now = db.clock.now
        if db.sessionFolders.git[session] == nil { db.sessionFolders.git[session] = state }
        switch (request.method, rest) {
        case ("GET", []):
            return .json(gitAnswer(session, machine: summary.machine, state: state))

        case ("POST", ["refresh"]):
            db.sessionFolders.git[session] = state
            db.sessionFolders.gitReadAt[session] = now
            return .json(GitRequestAccepted(request: record(.state, .done, session: session)), status: 202)

        case ("POST", ["commit"]):
            let body = try request.decode(GitCommitBody.self)
            guard body.confirmed else { throw .invalid(field: "confirmed", detail: "confirmed must be true.") }
            let message = body.message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !message.isEmpty, message.count <= GitCommitBody.maxMessage else {
                throw .invalid(field: "message", detail: "message is the commit message, 1 to 4000 characters.")
            }
            guard body.fingerprint == state.fingerprint else {
                throw .server(status: 409, code: "changed", detail: "The folder changed since it was read.")
            }
            guard !state.files.isEmpty else {
                return .json(
                    GitRequestAccepted(request: record(.commit, .refused, code: "nothing", session: session)), status: 202)
            }
            // The demo's pre-commit hook refuses a message that says so.
            if message.localizedCaseInsensitiveContains("hook") {
                let output = "lint failed: src/importer/statements.py:41 unused import `os`"
                return .json(
                    GitRequestAccepted(request: record(.commit, .failed, code: "hook_failed", detail: output, session: session)),
                    status: 202)
            }
            state.files = []
            state.ahead += 1
            state.head = db.nextHex(40)
            state.fingerprint = db.nextHex(16)
            state.commits.append(String(message.split(separator: "\n").first ?? ""))
            db.sessionFolders.git[session] = state
            db.sessionFolders.gitReadAt[session] = now
            return .json(GitRequestAccepted(request: record(.commit, .done, session: session)), status: 202)

        case ("POST", ["push"]):
            let body = try request.decode(GitPushBody.self)
            guard body.confirmed else { throw .invalid(field: "confirmed", detail: "confirmed must be true.") }
            guard body.head == state.head else {
                throw .server(status: 409, code: "changed", detail: "The folder changed since it was read.")
            }
            if body.force, state.branchIsProtected {
                return .json(
                    GitRequestAccepted(request: record(.push, .refused, code: "protected", session: session)), status: 202)
            }
            state.upstream = "origin/" + (state.branch ?? "")
            state.ahead = 0
            db.sessionFolders.git[session] = state
            db.sessionFolders.gitReadAt[session] = now
            return .json(GitRequestAccepted(request: record(.push, .done, session: session)), status: 202)

        case ("POST", ["draft"]):
            let body = try request.decode(GitDraftBody.self)
            guard body.confirmed else { throw .invalid(field: "confirmed", detail: "confirmed must be true.") }
            switch body.scope {
            case .commit:
                guard body.fingerprint == state.fingerprint else {
                    throw .server(status: 409, code: "changed", detail: "The folder changed since it was read.")
                }
                let written = GitDraftedText(message: "fix(importer): keep the Paris time zone on parsed dates\n\nDates lost their zone when read.")
                return .json(
                    GitRequestAccepted(request: record(.draft, .done, session: session, scope: "commit", drafted: written)), status: 202)
            case .pullRequest:
                guard body.head == state.head else {
                    throw .server(status: 409, code: "changed", detail: "The folder changed since it was read.")
                }
                let written = GitDraftedText(title: "fix(importer): keep the Paris time zone", body: "Dates lost their zone when read; they keep it now.")
                return .json(
                    GitRequestAccepted(request: record(.draft, .done, session: session, scope: "pull_request", drafted: written)),
                    status: 202)
            }

        case ("GET", ["fix-draft"]):
            guard let id = request.value("request_id"),
                let failed = db.sessionFolders.requests[session]?.first(where: { $0.id == id && ($0.code == "hook_failed" || $0.code == "push_rejected") })
            else { throw .notFound }
            let text =
                "The commit I asked for from the app did not go through. Read git's output below, fix the cause in the working folder.\n\n=====OUTPUT demo\n\(failed.detail ?? "")\n=====OUTPUT demo"
            return .json(GitFixDraft(request: id, kind: failed.code == "hook_failed" ? "commit" : "push", text: text))

        case ("GET", ["pull-request", "draft"]):
            guard state.upstream != nil, state.ahead == 0, let repo = state.repo else {
                throw .server(status: 409, code: "not_pushed", detail: "Push the branch first.")
            }
            let title = state.commits.last ?? "Importer"
            return .json(
                PullRequestDraft(
                    repo: repo, head: state.branch ?? "", base: state.defaultBranch ?? "main", draft: false, template: false,
                    title: title, body: "## Summary\n\n" + state.commits.map { "- \($0)" }.joined(separator: "\n") + "\n"))

        case ("POST", ["pull-request"]):
            let body = try request.decode(NewSessionPullRequest.self)
            guard body.confirmed else { throw .invalid(field: "confirmed", detail: "confirmed must be true.") }
            guard !body.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw .invalid(field: "title", detail: "title is the pull request's title.")
            }
            guard state.upstream != nil, state.ahead == 0 else {
                throw .server(status: 409, code: "not_pushed", detail: "Push the branch first.")
            }
            return .json(
                OpenedSessionPullRequest(
                    repo: state.repo ?? "acme/importer", number: 4_212, url: "https://github.com/\(state.repo ?? "acme/importer")/pull/4212",
                    draft: body.draft),
                status: 201)

        default:
            throw .notFound
        }
    }

    private func gitAnswer(_ session: String, machine: String, state: SessionGitState) -> SessionGitAnswer {
        SessionGitAnswer(
            sessionID: session, machine: machine, runner: .ready, writes: .on, state: state,
            readAt: db.sessionFolders.gitReadAt[session] ?? db.clock.now.addingTimeInterval(-3 * 60),
            requests: db.sessionFolders.requests[session] ?? [])
    }

    private func record(
        _ kind: GitRequest.Kind, _ state: GitRequest.State, code: String? = nil, detail: String? = nil, session: String,
        scope: String? = nil, drafted: GitDraftedText? = nil
    ) -> GitRequest {
        let made = GitRequest(
            id: "gr_" + db.nextHex(16), kind: kind, state: state, code: code, detail: detail, createdAt: db.clock.now, scope: scope,
            drafted: drafted)
        db.sessionFolders.requests[session, default: []].append(made)
        return made
    }

    /// The demo folder: a branch with two files to commit and nothing ahead of its upstream.
    static func demoGitState(branch: String, head: String) -> SessionGitState {
        SessionGitState(
            branch: branch, upstream: "origin/" + branch, ahead: 0, behind: 0, head: head, fingerprint: "fp_demo_0001",
            files: [
                GitChangedFile(path: "src/importer/statements.py", status: "modified"),
                GitChangedFile(path: "tests/test_statements.py", status: "modified"),
            ],
            repo: "acme/importer", defaultBranch: "main", commits: ["Keep the Paris time zone on parsed dates"])
    }
}
