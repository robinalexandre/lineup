import Foundation
import HubFixtures
import Testing
@testable import HubCore

@Suite("Claude's plan on a session (hub-api.md §8.3 `plan`)")
struct ClaudePlanTests {
    private let session = #"{"id": "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 4, "prompts": 1, "prs": [], "open": false, "state": null, "agents": 0}"#

    private func detail(plan: String?) throws -> SessionDetail {
        let field = plan.map { #", "plan": \#($0)"# } ?? ""
        let json = #"{"session": \#(session), "outline": [], "agents": []\#(field)}"#
        return try HubJSON.decoder().decode(SessionDetail.self, from: Data(json.utf8))
    }

    @Test("An older hub sends no plan, and a plan that does not read is left out")
    func olderHub() throws {
        #expect(try detail(plan: nil).plan == nil)
        #expect(try detail(plan: "null").plan == nil)
        #expect(try detail(plan: #""a plan""#).plan == nil)
        #expect(try detail(plan: #"{"steps": "x"}"#).plan?.steps == [])
    }

    @Test("Each step is read leniently, in order, with its status")
    func steps() throws {
        let plan = try #require(try detail(plan: #"""
            {"source": "tasks", "live": true, "steps": [
              {"id": "1", "text": "Merge the PR", "active": "Merging", "status": "completed"},
              {"id": "3", "text": "Tidy the board", "active": "Tidying the board", "status": "in_progress"},
              {"text": "", "status": "pending"},
              {"status": "pending"},
              {"id": null, "text": "Write the notes", "active": null, "status": "blocked"}
            ]}
            """#).plan)
        #expect(plan.source == "tasks" && plan.live)
        #expect(plan.steps.map(\.text) == ["Merge the PR", "Tidy the board", "Write the notes"])
        #expect(plan.steps.map(\.status) == [.completed, .inProgress, .unknown])
        #expect(plan.steps.map(\.id) == ["task-1", "task-3", "step-2"])
        #expect((plan.done, plan.inProgress, plan.total) == (1, 1, 3))
        #expect(plan.current?.shownText == "Tidying the board")
        #expect(plan.steps[0].shownText == "Merge the PR")
        #expect(plan.workStatus == .working)
    }

    @Test("Each step takes the shared status glyph: done, working, idle")
    func glyphs() {
        #expect(WorkStatus(planStep: .completed) == .done)
        #expect(WorkStatus(planStep: .inProgress) == .working)
        #expect(WorkStatus(planStep: .pending) == .idle)
        #expect(WorkStatus(planStep: .unknown) == .idle)
        let finished = ClaudePlan(steps: [PlanStep(text: "A", status: .completed)])
        #expect(finished.workStatus == .done)
        #expect(ClaudePlan(steps: [PlanStep(text: "A", status: .pending)]).workStatus == .idle)
        #expect(ClaudePlan(steps: []).workStatus == .idle)
    }

    @Test("The demo session has a plan, and the hub lists the feature by its name")
    func fixture() throws {
        let demo = try Fixtures.decode(SessionDetail.self, from: "session")
        let plan = try #require(demo.plan)
        #expect((plan.done, plan.total) == (2, 4))
        #expect(HubFeature(rawValue: "sessions_plan") == .sessionsPlan)
    }
}
