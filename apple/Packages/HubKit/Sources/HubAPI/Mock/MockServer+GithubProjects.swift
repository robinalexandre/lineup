import Foundation
import HubCore

// GitHub Projects (docs/hub-api.md §38): one project with a Status board, whose cards move.

extension MockDatabase {
    static let githubProjectID = "PVT_kwDOMock0001"
    static let githubStatusField = "PVTSSF_mockstatus01"

    static func seedGithubProject() -> GithubProjectView {
        let todo = ProjectOption(id: "f75ad846", name: "Todo")
        let doing = ProjectOption(id: "47fc9ee4", name: "In Progress")
        let done = ProjectOption(id: "98236657", name: "Done")
        let status = ProjectField(id: githubStatusField, name: "Status", type: "single_select", options: [todo, doing, done])
        let note = ProjectField(id: "PVTF_mocknote0001", name: "Note", type: "text")
        func card(_ n: Int, _ title: String, _ option: ProjectOption?, kind: String = "issue") -> ProjectCard {
            ProjectCard(
                id: "PVTI_mockcard\(String(format: "%04d", n))", title: title, kind: kind, number: kind == "draft" ? nil : 40 + n,
                url: kind == "draft" ? nil : "https://github.com/acme/widgets/issues/\(40 + n)",
                repo: kind == "draft" ? nil : "acme/widgets", state: kind == "draft" ? nil : "open",
                updated: "2026-12-01T10:0\(n):00Z", status: option?.id, values: n == 1 ? [note.id: "urgent"] : [:])
        }
        return GithubProjectView(
            project: GithubProject(
                id: githubProjectID, number: 1, title: "Roadmap", url: "https://github.com/orgs/acme/projects/1",
                summary: "What we build", owner: "acme"),
            fields: [note, status], board: status,
            items: [
                card(1, "Fix the export", todo), card(2, "Write the docs", doing), card(3, "Ship 1.2", done),
                card(4, "Sketch the onboarding", nil, kind: "draft"),
            ],
            write: true)
    }
}

extension MockServer {
    /// `/dev/github-projects…`. A move checks the card as the hub does: `from` and `seen` must still
    /// be what the card has, else `409 card_changed` and nothing moves.
    func githubProjectsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, parts.count) {
        case ("GET", 1):
            return .json(GithubProjectsPage(projects: [db.githubProject.project], write: true))

        case ("GET", 2):
            guard parts[1] == MockDatabase.githubProjectID else { throw .notFound }
            return .json(db.githubProject)

        case ("PUT", 5) where parts[2] == "items" && parts[4] == "status":
            guard parts[1] == MockDatabase.githubProjectID,
                let index = db.githubProject.items.firstIndex(where: { $0.id == parts[3] })
            else { throw .notFound }
            let move = try request.decode(ProjectCardMove.self)
            let board = db.githubProject.board
            if let option = move.option, board?.options.contains(where: { $0.id == option }) != true {
                throw .invalid(field: "option", detail: "That is not an option of the field.")
            }
            let card = db.githubProject.items[index]
            guard card.updated == move.seen, card.status == move.from else {
                throw .server(
                    status: 409, code: "card_changed",
                    detail: "The card changed on GitHub since the app showed it: nothing was moved. Look again.")
            }
            db.githubProject.items[index].status = move.option
            db.githubProject.items[index].updated = "2026-12-02T09:00:00Z"
            return .json(ProjectCardResponse(item: db.githubProject.items[index]))

        default:
            throw .notFound
        }
    }
}
