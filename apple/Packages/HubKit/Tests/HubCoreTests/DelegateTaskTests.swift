import Testing
@testable import HubCore

@Suite("Confier à un agent: one task for a mode and a scope")
struct DelegateTaskTests {
    let about = HandoffDraftRequest.About(kind: .pr, id: "widgets-412-117f2240")

    @Test("A PR whose CI is red can be diagnosed, and the diagnosis fixes and pushes on its branch by default")
    func redCIIsDiagnosedAndPushedByDefault() {
        let pr = PullRequest(id: "widgets-412-117f2240", repo: "widgets", number: 412, title: "Bump", ciState: .failed)
        #expect(pr.hasFailedCI)
        #expect(pr.delegateFocus == .diagnose)
        let subject = DelegateSubject(kind: .pr, focus: pr.delegateFocus)
        #expect(subject.defaultTask == .push)
        let request = subject.draftRequest(about, task: subject.defaultTask, for: "mac")
        #expect(request == HandoffDraftRequest(about: about, mode: .diagnose, for: "mac", scope: .push))
    }

    @Test("An optional check that failed makes the CI red too, though its summary is green")
    func failedOptionalCheckIsRed() {
        let pr = PullRequest(
            id: "a", repo: "widgets", number: 1, title: "t", ciState: .green,
            checks: [Check(name: "lint", state: .passed), Check(name: "e2e", state: .broken, required: false)])
        #expect(pr.hasFailedCI)
        let green = PullRequest(id: "b", repo: "widgets", number: 2, title: "t", ciState: .green, checks: [Check(name: "lint", state: .passed)])
        #expect(!green.hasFailedCI)
        #expect(green.delegateFocus == .review)
        var attention = green
        attention.attention = true
        #expect(attention.delegateFocus == .fix)
    }

    @Test("Every task sends one of the scopes the hub and the signed notes know")
    func tasksMapOnTheHubScopes() {
        #expect(DelegateTask.allCases.map(\.scope) == [.read, .review, .edit, .push, .ops])
        for scope in [HandoffScope.read, .review, .edit, .push, .ops] {
            #expect(DelegateTask(scope: scope)?.scope == scope)
        }
        #expect(DelegateTask(scope: .unknown) == nil)
        #expect(!DelegateTask.production.canGoToAssistant)
        #expect(DelegateTask.push.canGoToAssistant)
    }

    @Test("A posted review is a review; the other tasks keep what the work is about")
    func modeFollowsTheSubject() {
        let subject = DelegateSubject(kind: .pr, focus: .diagnose)
        #expect(subject.mode(for: .postReview) == .review)
        #expect(subject.mode(for: .report) == .diagnose)
        #expect(subject.mode(for: .production) == .diagnose)
    }

    @Test("The tasks and the default follow the item")
    func tasksAndDefaultsByKind() {
        #expect(DelegateSubject(kind: .pr, focus: .fix).defaultTask == .push)
        #expect(DelegateSubject(kind: .pr, focus: .review).defaultTask == .report)
        #expect(DelegateSubject(kind: .review, focus: .review).defaultTask == .report)
        #expect(DelegateSubject(kind: .build, focus: .diagnose).defaultTask == .report)
        #expect(DelegateSubject(kind: .reminder, focus: .continue).defaultTask == .commit)
        #expect(!DelegateSubject(kind: .review, focus: .review).tasks.contains(.production))
        #expect(!DelegateSubject(kind: .build, focus: .diagnose).tasks.contains(.postReview))
        #expect(DelegateSubject(kind: .pr, focus: .diagnose).pushesToPullRequest)
        #expect(!DelegateSubject(kind: .build, focus: .diagnose).pushesToPullRequest)
        for kind in HandoffDraftRequest.AboutKind.allCases {
            for focus in HandoffDraftRequest.Mode.allCases {
                let subject = DelegateSubject(kind: kind, focus: focus)
                #expect(subject.tasks.contains(subject.defaultTask))
            }
        }
    }

    @Test("A Today row offers the diagnosis when its PR's CI is red")
    func todayRowWithRedCI() {
        let fix = AttentionItem(kind: .pr, itemID: "a", space: .pro, title: "t", reason: .ciFix, tone: .attention)
        let asked = AttentionItem(kind: .pr, itemID: "b", space: .pro, title: "t", reason: .reviewRequested, tone: .pending, also: [.ciFailing])
        let conflict = AttentionItem(kind: .pr, itemID: "c", space: .pro, title: "t", reason: .conflictFix, tone: .attention)
        #expect(fix.hasFailingCI && asked.hasFailingCI)
        #expect(!conflict.hasFailingCI)
    }
}

@Suite("Confier à un agent: the assistant beside Mac and PC")
struct DelegateDestinationTests {
    @Test("A red CI on a GitHub PR can go to the assistant, with the default fix-and-push task")
    func redCIOnAGitHubPRGoesToAssistant() {
        let subject = DelegateSubject(kind: .pr, focus: .diagnose)
        #expect(subject.assistantBlocker(task: subject.defaultTask, repo: "acme/widgets", draftLoaded: true) == nil)
        // Before the draft comes back, The assistant stays open: nothing says it cannot take it yet.
        #expect(subject.assistantBlocker(task: subject.defaultTask, repo: nil, draftLoaded: false) == nil)
        #expect(DelegateDestination.allCases == [.mac, .windows, .assistant])
        #expect(DelegateDestination.assistant.computer == nil)
        #expect(DelegateDestination.windows.computer == "windows")
    }

    @Test("The assistant is refused, with its reason, where the hub would refuse it")
    func assistantBlockers() {
        let pr = DelegateSubject(kind: .pr, focus: .diagnose)
        #expect(pr.assistantBlocker(task: .production, repo: "acme/widgets", draftLoaded: true) == .production)
        #expect(pr.assistantBlocker(task: .push, repo: nil, draftLoaded: true) == .noGitHubRepo)
        #expect(pr.assistantBlocker(task: .push, repo: "widgets", draftLoaded: true) == .noGitHubRepo)
        let run = DelegateSubject(kind: .build, focus: .diagnose)
        #expect(run.assistantBlocker(task: .report, repo: nil, draftLoaded: false) == .noGitHubRepo)
    }
}
