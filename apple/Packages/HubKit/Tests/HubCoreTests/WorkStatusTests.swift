import Foundation
import Testing
@testable import HubCore

@Suite("The status vocabulary: five states, every model mapped once")
struct WorkStatusTests {
    private func session(_ state: String?, prState: String? = nil) -> SessionSummary {
        SessionSummary(id: "s", machine: "mac", prState: prState, state: state)
    }

    private func item(_ tone: Tone, _ reason: AttentionReason, kind: AttentionKind = .pr) -> AttentionItem {
        AttentionItem(kind: kind, itemID: "1", space: .pro, title: "Sam’s PR", reason: reason, tone: tone)
    }

    @Test func sessionsFromWhatTheirComputerReports() {
        #expect(session("running").workStatus == .working)
        #expect(session("silent").workStatus == .working)
        #expect(session("waiting").workStatus == .needsYou)
        #expect(session("cut").workStatus == .failed)
        #expect(session(nil).workStatus == .idle)
        #expect(session(nil, prState: "done").workStatus == .done)
        #expect(session("a-later-state").workStatus == .idle)
    }

    @Test func sessionsSharpenedByDrivingThem() {
        #expect(session("running").workStatus(waitingPrompts: 1, commandRunning: false) == .needsYou)
        #expect(session(nil).workStatus(waitingPrompts: 0, commandRunning: true) == .working)
        #expect(session("waiting").workStatus(waitingPrompts: 0, commandRunning: true) == .needsYou)
        #expect(session("cut").workStatus(waitingPrompts: 0, commandRunning: false) == .failed)
    }

    @Test func commandsChecksRunsAndHandoffs() {
        #expect(RemoteCommandState.allCases.map(WorkStatus.init(command:)) == [.idle, .working, .done, .failed, .idle, .idle, .idle])
        #expect(WorkStatus(check: .passed) == .done)
        #expect(WorkStatus(check: .broken) == .failed)
        #expect(WorkStatus(check: .expired) == .failed)
        #expect(WorkStatus(check: .running) == .working)
        #expect(WorkStatus(check: .skipped) == .idle)
        #expect(WorkStatus(build: .partiallySucceeded) == .done)
        #expect(WorkStatus(build: .canceled) == .idle)
        #expect(WorkStatus(build: .failed) == .failed)
        #expect(WorkStatus(handoffRun: .needsYou) == .needsYou)
        #expect(WorkStatus(handoffRun: nil) == .idle)
    }

    @Test func aRedCIIsAFailureWhateverElseThePRWaitsFor() {
        #expect(WorkStatus(waitingCode: .ciFix) == .failed)
        #expect(WorkStatus(waitingCode: .conflictFix) == .needsYou)
        #expect(WorkStatus(waitingCode: .ciRequeue) == .failed)
        #expect(item(.attention, .ciRequeue).workStatus == .failed)
        #expect(WorkStatus(waitingCode: .ci) == .working)
        #expect(WorkStatus(waitingCode: .merge) == .done)
        #expect(WorkStatus(waitingCode: .merged) == .done)
        #expect(WorkStatus(waitingCode: .review) == .idle)
    }

    @Test func todayRowsSharpenTheirToneWithTheReason() {
        #expect(item(.attention, .runFailed, kind: .build).workStatus == .failed)
        #expect(item(.attention, .ciFix).workStatus == .failed)
        #expect(item(.attention, .conflictFix).workStatus == .needsYou)
        #expect(item(.attention, .needsYou, kind: .handoff).workStatus == .needsYou)
        #expect(item(.attention, .failed, kind: .handoff).workStatus == .failed)
        #expect(item(.pending, .reviewRequested, kind: .review).workStatus == .needsYou)
        #expect(item(.pending, .running, kind: .handoff).workStatus == .working)
        #expect(item(.pending, .updated, kind: .issue).workStatus == .idle)
        #expect(item(.ok, .ciGreen).workStatus == .done)
        #expect(item(.quiet, .unknown, kind: .reminder).workStatus == .idle)
    }

    @Test func needsYouRowsWaitForTheUser() {
        #expect(item(.attention, .prompt, kind: .prompt).workStatus == .needsYou)
        #expect(item(.attention, .question, kind: .prompt).workStatus == .needsYou)
        #expect(item(.attention, .plan, kind: .prompt).workStatus == .needsYou)
        #expect(item(.attention, .deployWaiting, kind: .deployment).workStatus == .needsYou)
        // Even when the hub's tone is calmer: the row waits for an answer.
        #expect(item(.pending, .deployWaiting, kind: .deployment).workStatus == .needsYou)
    }

    @Test func groupsNeedsYouWorkingIdleKeepingTheOrderInside() {
        let states: [(String, WorkStatus)] = [("a", .idle), ("b", .working), ("c", .failed), ("d", .needsYou), ("e", .done)]
        let groups = StatusGroup.group(states) { $0.1 }
        #expect(groups.map(\.group) == [.needsYou, .working, .idle])
        #expect(groups.map { $0.items.map(\.0) } == [["c", "d"], ["b"], ["a", "e"]])
        #expect(StatusGroup.group([("a", WorkStatus.idle)]) { $0.1 }.map(\.group) == [.idle])
    }

    @Test func mostUrgentFirst() {
        #expect(WorkStatus.allCases.sorted() == [.needsYou, .failed, .working, .done, .idle])
    }
}
