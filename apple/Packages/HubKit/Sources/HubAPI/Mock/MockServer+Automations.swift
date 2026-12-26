import Foundation
import HubCore

/// The automations of the demo hub (§34): a nightly session on "mac", one fired by a failed
/// check, a coding job fired by a label, one behind a webhook, and one never turned on, with
/// runs of every cause, an event's run asking before acting, one refused and one skipped.
struct MockAutomations: Sendable {
    var automations: [Automation] = []
    var runs: [String: [AutomationRun]] = [:]
    var secrets: [String: String] = [:]
    var timezone = "Europe/Paris"
    var limits = AutomationLimits()

    static let webhookBase = "https://hub.example.com/hub/v1/automations"

    /// The hub's four starting points (docs/hub-api.md §34 `templates`).
    static let templates: [AutomationTemplate] = [
        AutomationTemplate(
            id: "dependency_bump", name: "Nightly dependency bump",
            prompt: "Update the project's dependencies, keep the updates whose tests pass and open a pull request.",
            cron: "0 3 * * *"),
        AutomationTemplate(
            id: "flaky_sweep", name: "Weekly flaky-test sweep",
            prompt: "Run the tests several times, list the flaky ones and fix those that are simple to.", cron: "0 4 * * 1"),
        AutomationTemplate(
            id: "pr_review", name: "Daily PR review",
            prompt: "Review the open pull requests waiting for review and write a short report.", cron: "0 9 * * 1-5"),
        AutomationTemplate(
            id: "release_notes", name: "Release notes draft",
            prompt: "Draft the release notes from the pull requests merged since the last release.", cron: "0 16 * * 5"),
    ]

    static func demo(now: Date) -> MockAutomations {
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        let hour: TimeInterval = 3600
        var demo = MockAutomations()

        let nightly = Automation(
            id: "au_6e1f0c2a9b31", name: "Nightly dependency bump",
            prompt: "Bump the dependencies that have a new patch or minor release, run the tests, and open a pull request if they pass.",
            enabled: true, target: .session(machine: "mac", repo: "widgets", branch: "chore/deps", mode: "acceptEdits"),
            trigger: .schedule(cron: "0 3 * * *", nextAt: nil), createdAt: ago(20 * 24 * hour), updatedAt: ago(20 * 24 * hour),
            enabledAt: ago(20 * 24 * hour))
        demo.runs[nightly.id] = [
            AutomationRun(
                id: "ar_1a2b3c4d5e6f", at: ago(9 * hour), cause: .schedule, mode: "acceptEdits",
                result: AutomationResult(state: .done, sessionID: "d1e2f3a4-b5c6-4d7e-8f9a-0b1c2d3e4f5a")),
            AutomationRun(
                id: "ar_2b3c4d5e6f70", at: ago(33 * hour), cause: .schedule, mode: "acceptEdits",
                result: AutomationResult(
                    state: .failed, sessionID: "e5f6a7b8-c9d0-4e1f-8a2b-3c4d5e6f7a8b",
                    detail: "The runner stopped before the turn ended.")),
        ]

        let ci = Automation(
            id: "au_2c7d94e0f5a8", name: "Fix failing CI",
            prompt: "A check failed on this pull request. Find out why, fix it on its branch and push the fix.",
            enabled: true, target: .session(machine: "mac", repo: "widgets", branch: nil, mode: "acceptEdits"),
            trigger: .checkFailed(repo: "me/widgets", check: "test"), createdAt: ago(9 * 24 * hour), updatedAt: ago(9 * 24 * hour),
            enabledAt: ago(9 * 24 * hour))
        demo.runs[ci.id] = [
            AutomationRun(
                id: "ar_3c4d5e6f7081", at: ago(25 * 60), cause: .event, tainted: true,
                event: AutomationEvent(kind: "check_failed", repo: "me/widgets", number: 412, check: "test", branch: "feat/export-csv"),
                mode: "default",
                result: AutomationResult(state: .running, sessionID: "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f")),
            AutomationRun(
                id: "ar_4d5e6f708192", at: ago(50 * hour), cause: .event, tainted: true,
                event: AutomationEvent(kind: "check_failed", repo: "me/widgets", number: 409, check: "test", branch: "fix/rounding"),
                status: .refused, code: "computer_off", result: AutomationResult(state: .refused)),
        ]

        let triage = Automation(
            id: "au_91b3e6d27c40", name: "Triage agent issues",
            prompt: "Read the issue, reproduce it with a failing test, fix it and open a pull request that closes it.",
            enabled: false, target: .job(repo: "me/widgets", complexity: "normal"),
            trigger: .issueLabeled(repo: "me/widgets", label: "agent"), createdAt: ago(6 * 24 * hour), updatedAt: ago(2 * 24 * hour))
        demo.runs[triage.id] = [
            AutomationRun(
                id: "ar_5e6f708192a3", at: ago(3 * 24 * hour), cause: .event, tainted: true,
                event: AutomationEvent(kind: "issue_labeled", repo: "me/widgets", number: 87, label: "agent"),
                result: AutomationResult(
                    state: .done, job: "a3f1", pullRequest: URL(string: "https://github.com/me/widgets/pull/418")))
        ]

        let deploy = Automation(
            id: "au_4f08a1d5c9e2", name: "Release notes on deploy",
            prompt: "Write the release notes for what was just deployed, from the merged pull requests since the last tag.",
            enabled: true, target: .session(machine: "mac", repo: "lineup", branch: nil, mode: "plan"),
            trigger: .webhook(url: "\(webhookBase)/au_4f08a1d5c9e2/webhook"), createdAt: ago(4 * 24 * hour),
            updatedAt: ago(4 * 24 * hour), enabledAt: ago(4 * 24 * hour))
        demo.secrets[deploy.id] = "lw_demo_5Jm2r8QkTn4vXa7Lp0Zc1Yb6Hd3Wf9Gs"
        demo.runs[deploy.id] = [
            AutomationRun(
                id: "ar_6f708192a3b4", at: ago(5 * hour - 40), cause: .webhook, tainted: true, event: AutomationEvent(kind: "webhook"),
                status: .skipped, code: "still_running", result: AutomationResult(state: .skipped)),
            AutomationRun(
                id: "ar_708192a3b4c5", at: ago(5 * hour), cause: .webhook, tainted: true, event: AutomationEvent(kind: "webhook"),
                mode: "default", result: AutomationResult(state: .done, sessionID: "a2b3c4d5-e6f7-4a8b-9c0d-1e2f3a4b5c6d")),
            AutomationRun(
                id: "ar_8192a3b4c5d6", at: ago(26 * hour), cause: .manual, mode: "plan",
                result: AutomationResult(state: .done, sessionID: "8b1c2d3e-4f5a-4b6c-8d7e-9f0a1b2c3d4e")),
        ]

        let weekly = Automation(
            id: "au_d7e2b9f41a06", name: "Weekly dependency report",
            prompt: "List the outdated dependencies of the repository and what upgrading each would take.",
            enabled: false, target: .job(repo: "me/lineup", complexity: "simple"),
            trigger: .schedule(cron: "30 9 * * 1", nextAt: nil), createdAt: ago(26 * hour), updatedAt: ago(26 * hour))

        demo.automations = [nightly, ci, triage, deploy, weekly]
        return demo
    }

    /// The automation as the hub shows it now: its next run, its last run.
    func shown(_ automation: Automation, now: Date) -> Automation {
        var copy = automation
        if case .schedule(let cron, _) = automation.trigger {
            copy.trigger = .schedule(cron: cron, nextAt: automation.enabled ? Self.next(cron, after: now, in: timezone) : nil)
        }
        copy.lastRun = runs[automation.id]?.first
        return copy
    }

    /// The next minute a schedule the app writes matches; nil for any other line.
    static func next(_ cron: String, after now: Date, in zone: String) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        let schedule = AutomationSchedule(cron: cron)
        var parts = DateComponents()
        switch schedule {
        case .hourly(let minute):
            parts.minute = minute
        case .daily(let hour, let minute), .weekdays(let hour, let minute):
            parts.hour = hour
            parts.minute = minute
        case .weekly(let weekday, let hour, let minute):
            parts.weekday = weekday + 1
            parts.hour = hour
            parts.minute = minute
        case .custom:
            return nil
        }
        var found = calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
        if case .weekdays = schedule {
            while let day = found, [1, 7].contains(calendar.component(.weekday, from: day)) {
                found = calendar.nextDate(after: day, matching: parts, matchingPolicy: .nextTime)
            }
        }
        return found
    }
}

extension MockServer {
    func automationsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        let now = db.clock.now
        switch (request.method, Self.shape(parts, words: ["automations", "runs", "enabled", "run", "webhook-secret", "webhook"])) {
        case ("GET", "automations"):
            let book = db.automations
            let events = Dictionary(uniqueKeysWithValues: AutomationGithubEvent.allCases.map { ($0.rawValue, true) })
            return .json(
                AutomationsPage(
                    automations: book.automations.map { book.shown($0, now: now) },
                    targets: ["session": true, "continue": true, "job": true],
                    triggers: ["schedule": true, "check_failed": true, "issue_labeled": true, "webhook": true]
                        .merging(events) { first, _ in first },
                    timezone: book.timezone, limits: book.limits,
                    capabilities: ["triggers", "precheck", "continue", "grace", "templates", "outcome", "agent"],
                    templates: MockAutomations.templates))

        case ("POST", "automations"):
            let input = try request.decode(AutomationInput.self)
            guard db.automations.automations.count < db.automations.limits.automations else {
                throw .server(status: 409, code: "too_many", detail: "At most \(db.automations.limits.automations) automations.")
            }
            guard let name = input.name, let prompt = input.prompt, let target = input.target, let trigger = input.trigger else {
                throw .invalid(field: input.name == nil ? "name" : input.prompt == nil ? "prompt" : input.target == nil ? "target" : "trigger",
                    detail: "name, prompt, target and trigger are required.")
            }
            let id = "au_\(db.nextHex(12))"
            let automation = Automation(
                id: id, name: try checkedName(name), prompt: try checkedPrompt(prompt), enabled: false,
                target: try checked(target), trigger: try checked(trigger, id: id), createdAt: now, updatedAt: now,
                precheck: input.precheck, precheckDigest: input.precheck == nil ? nil : "3f9a0c1e5b7d2a44",
                graceMinutes: input.graceMinutes, agent: input.agent)
            db.automations.automations.append(automation)
            var secret: String?
            if case .webhook = automation.trigger {
                secret = "lw_\(db.nextHex(32))"
                db.automations.secrets[id] = secret
            }
            return .json(AutomationResponse(automation: db.automations.shown(automation, now: now), webhookSecret: secret), status: 201)

        case ("GET", "automations/*"):
            guard let automation = automation(parts[1]) else { throw .notFound }
            return .json(AutomationDetail(automation: db.automations.shown(automation, now: now), runs: db.automations.runs[automation.id] ?? []))

        case ("GET", "automations/*/runs"):
            guard let automation = automation(parts[1]) else { throw .notFound }
            return .json(AutomationRunsPage(runs: db.automations.runs[automation.id] ?? []))

        case ("PATCH", "automations/*"):
            guard let index = db.automations.automations.firstIndex(where: { $0.id == parts[1] }) else { throw .notFound }
            let input = try request.decode(AutomationInput.self)
            var automation = db.automations.automations[index]
            let wasWebhook = automation.trigger.kind == .webhook
            if let name = input.name { automation.name = try checkedName(name) }
            if let prompt = input.prompt { automation.prompt = try checkedPrompt(prompt) }
            if let target = input.target {
                automation.target = try checked(target)
                automation.precheck = input.precheck
                automation.agent = input.agent
                automation.precheckDigest = input.precheck == nil ? nil : "3f9a0c1e5b7d2a44"
            }
            if input.trigger != nil { automation.graceMinutes = input.graceMinutes }
            if let trigger = input.trigger { automation.trigger = try checked(trigger, id: automation.id) }
            automation.updatedAt = now
            db.automations.automations[index] = automation
            var secret: String?
            if automation.trigger.kind == .webhook, !wasWebhook {
                secret = "lw_\(db.nextHex(32))"
                db.automations.secrets[automation.id] = secret
            } else if automation.trigger.kind != .webhook {
                db.automations.secrets[automation.id] = nil
            }
            return .json(AutomationResponse(automation: db.automations.shown(automation, now: now), webhookSecret: secret))

        case ("PUT", "automations/*/enabled"):
            guard let index = db.automations.automations.firstIndex(where: { $0.id == parts[1] }) else { throw .notFound }
            let body = try request.decode(AutomationSwitch.self)
            db.automations.automations[index].enabled = body.enabled
            if body.enabled { db.automations.automations[index].enabledAt = now }
            return .json(AutomationResponse(automation: db.automations.shown(db.automations.automations[index], now: now)))

        case ("DELETE", "automations/*"):
            db.automations.automations.removeAll { $0.id == parts[1] }
            db.automations.runs[parts[1]] = nil
            db.automations.secrets[parts[1]] = nil
            return .noContent

        case ("POST", "automations/*/run"):
            guard let automation = automation(parts[1]) else { throw .notFound }
            var mode: String?
            if case .session(_, _, _, let chosen) = automation.target { mode = chosen }
            let run = AutomationRun(
                id: "ar_\(db.nextHex(12))", at: now, cause: .manual, mode: mode, result: AutomationResult(state: .queued))
            db.automations.runs[automation.id, default: []].insert(run, at: 0)
            return .json(AutomationRunResponse(run: run), status: 202)

        case ("POST", "automations/*/webhook-secret"):
            guard let automation = automation(parts[1]), automation.trigger.kind == .webhook else { throw .notFound }
            let secret = "lw_\(db.nextHex(32))"
            db.automations.secrets[automation.id] = secret
            return .json(AutomationWebhookSecret(webhookSecret: secret))

        default:
            throw .notFound
        }
    }

    private func automation(_ id: String) -> Automation? {
        db.automations.automations.first { $0.id == id }
    }

    private func checkedName(_ name: String) throws(APIError) -> String {
        let kept = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !kept.isEmpty else { throw .invalid(field: "name", detail: "name is required.") }
        guard kept.count <= db.automations.limits.name else {
            throw .invalid(field: "name", detail: "name is too long (at most \(db.automations.limits.name) characters).")
        }
        return kept
    }

    private func checkedPrompt(_ prompt: String) throws(APIError) -> String {
        let kept = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kept.isEmpty else { throw .invalid(field: "prompt", detail: "prompt is required.") }
        guard kept.count <= db.automations.limits.prompt else {
            throw .invalid(field: "prompt", detail: "prompt is too long (at most \(db.automations.limits.prompt) characters).")
        }
        return kept
    }

    /// The target as the hub checks it: a folder the computer offers, a plain branch, a known
    /// mode; a job on an `owner/name`.
    private func checked(_ target: AutomationTarget) throws(APIError) -> AutomationTarget {
        switch target {
        case .session(let machine, let repo, let branch, let mode):
            guard db.sessionsRemote.machines.contains(where: { $0.name == machine }) else {
                throw .invalid(field: "target.machine", detail: "machine is the computer's sync name, such as mac.")
            }
            guard db.sessionsRemote.machines.first(where: { $0.name == machine })?.repos.contains(where: { $0.id == repo }) == true else {
                throw .invalid(field: "target.repo", detail: "repo is one of the folders the computer offers.")
            }
            if let branch, !RemoteStart.isPlainBranch(branch) {
                throw .invalid(field: "target.branch", detail: "branch is a plain branch name (letters, digits, . _ / -).")
            }
            guard AutomationsPage.knownModes.contains(mode) else {
                throw .invalid(field: "mode", detail: "mode must be one of: default, acceptEdits, plan.")
            }
            return target
        case .continueSession(let sessionID, let mode):
            guard !sessionID.isEmpty else {
                throw .invalid(field: "target.session_id", detail: "session_id is the session to continue.")
            }
            guard AutomationsPage.knownModes.contains(mode) || mode == "auto" else {
                throw .invalid(field: "mode", detail: "mode must be one of: default, acceptEdits, plan, auto.")
            }
            return target
        case .job(let repo, let complexity):
            guard Self.isRepo(repo) else { throw .invalid(field: "target.repo", detail: "repo is a GitHub repository, owner/name.") }
            guard AutomationsPage.knownComplexities.contains(complexity) else {
                throw .invalid(field: "complexity", detail: "complexity must be one of: simple, normal, complex.")
            }
            return target
        case .unknown:
            throw .invalid(field: "kind", detail: "kind must be one of: session, job.")
        }
    }

    private func checked(_ trigger: AutomationTrigger, id: String) throws(APIError) -> AutomationTrigger {
        switch trigger {
        case .schedule(let cron, _):
            let fields = cron.split(whereSeparator: \.isWhitespace)
            guard fields.count == 5 || cron.hasPrefix("@") else {
                throw .invalid(field: "trigger.cron", detail: "cron is a cron line: minute hour day month weekday.")
            }
            return .schedule(cron: fields.joined(separator: " "), nextAt: nil)
        case .checkFailed(let repo, let check):
            guard Self.isRepo(repo) else { throw .invalid(field: "trigger.repo", detail: "repo is a GitHub repository, owner/name.") }
            return .checkFailed(repo: repo, check: check?.isEmpty == true ? nil : check)
        case .issueLabeled(let repo, let label):
            guard Self.isRepo(repo) else { throw .invalid(field: "trigger.repo", detail: "repo is a GitHub repository, owner/name.") }
            guard !label.trimmingCharacters(in: .whitespaces).isEmpty, label.count <= 100 else {
                throw .invalid(field: "trigger.label", detail: "label is the label's name, up to 100 characters.")
            }
            return trigger
        case .webhook:
            return .webhook(url: "\(MockAutomations.webhookBase)/\(id)/webhook")
        case .github(_, let repo, _, _, _):
            if let repo, !Self.isRepo(repo) {
                throw .invalid(field: "trigger.repo", detail: "repo is a GitHub repository, owner/name.")
            }
            return trigger
        case .unknown:
            throw .invalid(field: "kind", detail: "kind must be one of: schedule, check_failed, issue_labeled, webhook.")
        }
    }

    private static func isRepo(_ text: String) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && !$0.contains(" ") }
    }
}
