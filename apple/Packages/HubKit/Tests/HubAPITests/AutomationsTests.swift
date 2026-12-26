import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Automations")
struct AutomationsTests {
    // MARK: Reading what the hub says

    @Test("The list reads each automation, skips one it cannot read, and falls back on what it does not know")
    func list() throws {
        let json = #"""
            {"automations": [
               {"id": "au_0123456789ab", "name": "Nightly dependency bump", "prompt": "Bump the deps", "enabled": true,
                "target": {"kind": "session", "machine": "mac", "repo": "widgets", "branch": "chore/deps", "mode": "acceptEdits"},
                "trigger": {"kind": "schedule", "cron": "0 3 * * *", "next_at": "2026-12-13T02:00:00Z"},
                "created_at": "2026-12-01T09:00:00Z", "updated_at": "2026-12-01T09:00:00Z", "enabled_at": null,
                "last_run": {"id": "ar_1", "at": "2026-12-12T02:00:00Z", "cause": "schedule", "tainted": false, "event": null,
                             "status": "started", "mode": "acceptEdits",
                             "result": {"state": "done", "session_id": "s1", "held": null}}, "later": [1]},
               {"id": "au_1", "name": "Later kinds", "enabled": "yes",
                "target": {"kind": "container", "image": "x"}, "trigger": {"kind": "on_merge", "repo": "me/widgets"},
                "last_run": {"id": "ar_2", "cause": "chat", "status": "deferred", "result": {"state": "paused"}}},
               {"id": "au_2", "name": "Job", "target": {"kind": "job", "repo": "me/widgets", "complexity": 3},
                "trigger": {"kind": "webhook", "url": "https://hub.example.com/hub/v1/automations/au_2/webhook"}},
               {"name": "no id"}],
             "targets": {"session": true, "job": false, "container": "maybe"},
             "triggers": {"schedule": true, "check_failed": false, "issue_labeled": true, "webhook": true},
             "timezone": "Europe/Paris", "session_modes": [], "complexities": ["simple", "normal", "complex"],
             "causes": ["schedule", "event", "webhook", "manual"], "limits": {"automations": "many", "runs_per_hour": 4}}
            """#
        let page = try HubJSON.decode(AutomationsPage.self, from: Data(json.utf8))
        #expect(page.automations.map(\.id) == ["au_0123456789ab", "au_1", "au_2"])
        let nightly = page.automations[0]
        #expect(nightly.target == .session(machine: "mac", repo: "widgets", branch: "chore/deps", mode: "acceptEdits"))
        #expect(nightly.trigger.nextAt == Instant.parse("2026-12-13T02:00:00Z"))
        #expect(nightly.lastRun?.result.sessionID == "s1" && nightly.lastRun?.state == .done)

        let later = page.automations[1]
        #expect(later.enabled == false)
        #expect(later.target == .unknown(kind: "container") && later.target.kind == AutomationTargetKind.unknown)
        #expect(later.trigger == .unknown(kind: "on_merge"))
        #expect(later.lastRun?.cause == .unknown && later.lastRun?.status == .unknown && later.lastRun?.state == .unknown)

        #expect(page.automations[2].target == .job(repo: "me/widgets", complexity: "normal"))
        #expect(page.automations[2].trigger == .webhook(url: "https://hub.example.com/hub/v1/automations/au_2/webhook"))

        #expect(page.offers(.session) && !page.offers(.job) && !page.offers(AutomationTargetKind.unknown))
        #expect(!page.offers(.checkFailed) && page.offers(.webhook))
        #expect(page.targets["container"] == nil)
        #expect(page.timezone == "Europe/Paris")
        #expect(page.sessionModes == AutomationsPage.knownModes)
        #expect(page.limits.automations == 50 && page.limits.runsPerHour == 4)
    }

    @Test("A hub with the new capabilities: GitHub events, a precheck, a grace, templates, what a run left")
    func capabilities() throws {
        let json = #"""
            {"automations": [
               {"id": "au_1", "name": "Merged", "enabled": true,
                "target": {"kind": "session", "machine": "mac", "repo": "widgets", "mode": "auto",
                           "precheck": "git diff --quiet", "precheck_digest": "3f9a0c1e5b7d2a44"},
                "trigger": {"kind": "pr_merged", "repo": "me/widgets", "branch": "", "label": "agent", "author_me": true},
                "last_run": {"id": "ar_1", "cause": "event", "status": "started", "note": "Update the runner.",
                             "event": {"kind": "pr_merged", "repo": "me/widgets", "number": 4, "author": "alex",
                                       "labels": ["agent"], "result": "approved"},
                             "result": {"state": "done", "last_reply": "All done.",
                                        "usage": {"input_tokens": 100, "output_tokens": 50, "cache_read_tokens": 10,
                                                  "cost_usd": 0.12, "estimated": true}}}},
               {"id": "au_2", "name": "Nightly", "enabled": true,
                "target": {"kind": "continue", "session_id": "abc-1", "mode": "plan"},
                "trigger": {"kind": "schedule", "cron": "0 3 * * *", "grace_minutes": 0},
                "last_run": {"id": "ar_2", "cause": "schedule", "status": "started",
                             "result": {"state": "skipped_precheck", "detail": "failed (exit 1)"}}}],
             "capabilities": ["triggers", "precheck", "continue", "grace", "templates", "outcome"],
             "targets": {"session": true, "continue": true, "job": true},
             "triggers": {"schedule": true, "pr_merged": true},
             "templates": [{"id": "pr_review", "name": "Daily PR review", "prompt": "Review.",
                            "trigger": {"kind": "schedule", "cron": "0 9 * * 1-5"}}, {"id": "bad"}],
             "limits": {"precheck": 500, "grace_minutes": 720, "default_grace_minutes": 10}}
            """#
        let page = try HubJSON.decode(AutomationsPage.self, from: Data(json.utf8))
        let merged = page.automations[0]
        #expect(merged.trigger == .github(event: .prMerged, repo: "me/widgets", branch: nil, label: "agent", authorMe: true))
        #expect(merged.trigger.isEvent && merged.trigger.kind == .github)
        #expect(merged.precheck == "git diff --quiet" && merged.precheckDigest == "3f9a0c1e5b7d2a44")
        #expect(merged.lastRun?.note == "Update the runner.")
        #expect(merged.lastRun?.event?.author == "alex" && merged.lastRun?.event?.labels == ["agent"])
        #expect(merged.lastRun?.result.usage == AutomationRunUsage(tokens: 160, costUSD: 0.12))
        #expect(merged.lastRun?.result.lastReply == "All done.")
        let nightly = page.automations[1]
        #expect(nightly.target == .continueSession(sessionID: "abc-1", mode: "plan"))
        #expect(nightly.graceMinutes == 0 && nightly.precheck == nil)
        #expect(nightly.lastRun?.state == .skippedPrecheck)
        #expect(page.has("precheck") && page.offers(.continueSession) && page.offers(.github))
        #expect(page.offers(.prMerged) && !page.offers(.prOpened))
        #expect(page.templates == [AutomationTemplate(id: "pr_review", name: "Daily PR review", prompt: "Review.", cron: "0 9 * * 1-5")])
        #expect(page.limits.precheck == 500 && page.limits.graceMinutes == 720 && page.limits.defaultGraceMinutes == 10)
    }

    @Test("An older hub offers none of it, and what the app sends stays as it was")
    func olderHub() throws {
        let page = try HubJSON.decode(AutomationsPage.self, from: Data(#"{"automations": []}"#.utf8))
        #expect(page.capabilities.isEmpty && page.templates.isEmpty)
        #expect(!page.offers(.continueSession) && !page.offers(.github) && !page.offers(.prOpened))
        let plain = AutomationInput(
            target: .session(machine: "mac", repo: "w", branch: nil, mode: "default"),
            trigger: .schedule(cron: "0 3 * * *", nextAt: nil))
        let body = bodyObject(Routes.Automations.update("au_1", plain).body)
        #expect((body["target"] as? [String: Any])?.keys.sorted() == ["kind", "machine", "mode", "repo"])
        #expect((body["trigger"] as? [String: String]) == ["kind": "schedule", "cron": "0 3 * * *"])
    }

    @Test("A target's agent is sent inside it and read back")
    func agent() throws {
        let input = AutomationInput(target: .session(machine: "mac", repo: "w", branch: nil, mode: "default"), agent: "codex")
        let body = bodyObject(Routes.Automations.update("au_1", input).body)
        #expect((body["target"] as? [String: String])?["agent"] == "codex")
        let read = try HubJSON.decode(Automation.self, from: Data(#"""
            {"id": "au_1", "target": {"kind": "session", "machine": "mac", "repo": "w", "mode": "default", "agent": "codex"}}
            """#.utf8))
        #expect(read.agent == "codex")
    }

    @Test("A precheck, a grace, an event and a session to continue are sent inside the target and the trigger")
    func newBodies() throws {
        let input = AutomationInput(
            target: .session(machine: "mac", repo: "w", branch: nil, mode: "default"),
            trigger: .schedule(cron: "0 3 * * *", nextAt: nil), precheck: "make check", graceMinutes: 30)
        let body = bodyObject(Routes.Automations.update("au_1", input).body)
        #expect((body["target"] as? [String: String])?["precheck"] == "make check")
        #expect((body["trigger"] as? [String: Any])?["grace_minutes"] as? Int == 30)
        let event = bodyObject(
            Routes.Automations.update(
                "au_1",
                AutomationInput(
                    target: .continueSession(sessionID: "abc-1", mode: "plan"),
                    trigger: .github(event: .reviewRequested, repo: nil, branch: "main", label: nil, authorMe: false),
                    precheck: "ignored for a continue target")
            ).body)
        #expect((event["target"] as? [String: String]) == ["kind": "continue", "session_id": "abc-1", "mode": "plan"])
        let trigger = try #require(event["trigger"] as? [String: Any])
        #expect(trigger["kind"] as? String == "review_requested" && trigger["branch"] as? String == "main")
        #expect(trigger["repo"] == nil && trigger["author_me"] as? Bool == false)
    }

    @Test("A run reads its event's facts, its refusal and its job; a refused or skipped run shows as such")
    func runs() throws {
        let json = #"""
            {"automation": {"id": "au_3", "name": "Fix CI", "enabled": true,
               "target": {"kind": "session", "machine": "mac", "repo": "widgets", "branch": null, "mode": "acceptEdits"},
               "trigger": {"kind": "check_failed", "repo": "me/widgets", "check": null}},
             "runs": [
               {"id": "ar_1", "at": "2026-12-12T09:00:00Z", "cause": "event", "tainted": true,
                "event": {"kind": "check_failed", "repo": "me/widgets", "number": 12, "check": "test", "branch": "fix/x", "body": "ignored"},
                "status": "started", "mode": "default",
                "result": {"state": "running", "session_id": "s1", "held": "busy"}},
               {"id": "ar_2", "cause": "event", "event": {"kind": "issue_labeled", "number": "seven"},
                "status": "refused", "code": "computer_off", "result": {"state": "refused"}},
               {"id": "ar_3", "cause": "webhook", "status": "skipped", "code": "rate_limited", "result": {"state": "queued"}},
               {"id": "ar_4", "cause": "manual", "tainted": false, "status": "started",
                "result": {"state": "done", "job": "a3f1", "pull_request": "https://github.com/me/widgets/pull/418"}},
               {"id": "ar_5", "status": "started", "result": {"state": "done", "pull_request": "javascript:alert(1)"}},
               {"cause": "manual"}]}
            """#
        let detail = try HubJSON.decode(AutomationDetail.self, from: Data(json.utf8))
        #expect(detail.automation.trigger == .checkFailed(repo: "me/widgets", check: nil))
        #expect(detail.automation.trigger.isEvent)
        #expect(detail.runs.map(\.id) == ["ar_1", "ar_2", "ar_3", "ar_4", "ar_5"])
        let event = detail.runs[0]
        #expect(event.tainted && event.cause == .event && event.mode == "default")
        #expect(event.event == AutomationEvent(kind: "check_failed", repo: "me/widgets", number: 12, check: "test", branch: "fix/x"))
        #expect(event.result.held == .busy && event.state == .running && event.state.isActive)
        #expect(detail.runs[1].tainted, "an event's run is tainted even when the field is missing")
        #expect(detail.runs[1].event?.number == nil && detail.runs[1].code == "computer_off" && detail.runs[1].state == .refused)
        #expect(detail.runs[2].state == .skipped, "a skipped run shows skipped whatever its result says")
        #expect(detail.runs[3].result.pullRequest?.absoluteString == "https://github.com/me/widgets/pull/418")
        #expect(!detail.runs[3].tainted)
        #expect(detail.runs[4].result.pullRequest == nil, "only an https link is kept")
    }

    @Test("The hub's answers to a write: the secret once, a new secret, a run")
    func answers() throws {
        let made = try HubJSON.decode(
            AutomationResponse.self,
            from: Data(#"{"automation": {"id": "au_4", "name": "Hook", "target": {"kind": "job", "repo": "me/w"}, "trigger": {"kind": "webhook"}}, "webhook_secret": "s3cret"}"#.utf8))
        #expect(made.webhookSecret == "s3cret" && !made.automation.enabled)
        #expect(made.automation.trigger == .webhook(url: nil))
        let plain = try HubJSON.decode(AutomationResponse.self, from: Data(#"{"automation": {"id": "au_4"}}"#.utf8))
        #expect(plain.webhookSecret == nil && plain.automation.target == .unknown(kind: ""))
        let secret = try HubJSON.decode(AutomationWebhookSecret.self, from: Data(#"{"webhook_secret": "n3w"}"#.utf8))
        #expect(secret.webhookSecret == "n3w")
        let run = try HubJSON.decode(AutomationRunResponse.self, from: Data(#"{"run": {"id": "ar_9", "cause": "manual", "status": "started", "result": {"state": "queued"}}}"#.utf8))
        #expect(run.run.state == .queued && !run.run.tainted)
    }

    // MARK: Requests

    @Test("Each route says what the API says; a write sends only what changes, the hub's own fields never")
    func routes() throws {
        #expect(Routes.Automations.list().routeDescription == "GET /automations")
        #expect(Routes.Automations.detail("au_1").routeDescription == "GET /automations/au_1")
        #expect(Routes.Automations.runs("au_1").routeDescription == "GET /automations/au_1/runs")
        #expect(Routes.Automations.delete("au_1").routeDescription == "DELETE /automations/au_1")
        #expect(Routes.Automations.newWebhookSecret("au_1").routeDescription == "POST /automations/au_1/webhook-secret")

        let input = AutomationInput(
            name: "Nightly", prompt: "Bump\nthe deps",
            target: .session(machine: "mac", repo: "widgets", branch: nil, mode: "default"),
            trigger: .schedule(cron: "0 3 * * *", nextAt: nil))
        let create = Routes.Automations.create(input, idempotencyKey: "key-1")
        #expect(create.routeDescription == "POST /automations")
        #expect(create.idempotencyKey == "key-1")
        #expect(Routes.Automations.create(input).idempotencyKey != nil)
        let body = bodyObject(create.body)
        #expect(body.keys.sorted() == ["name", "prompt", "target", "trigger"])
        #expect((body["target"] as? [String: Any])?.keys.sorted() == ["kind", "machine", "mode", "repo"])
        #expect((body["trigger"] as? [String: String]) == ["kind": "schedule", "cron": "0 3 * * *"])

        let patch = Routes.Automations.update("au_1", AutomationInput(trigger: .webhook(url: nil)))
        #expect(patch.routeDescription == "PATCH /automations/au_1")
        #expect(bodyObject(patch.body).keys.sorted() == ["trigger"])
        #expect((bodyObject(patch.body)["trigger"] as? [String: String]) == ["kind": "webhook"])

        let job = bodyObject(Routes.Automations.update("au_1", AutomationInput(target: .job(repo: "me/widgets", complexity: "complex"))).body)
        #expect((job["target"] as? [String: String]) == ["kind": "job", "repo": "me/widgets", "complexity": "complex"])
        let check = bodyObject(Routes.Automations.update("au_1", AutomationInput(trigger: .checkFailed(repo: "me/widgets", check: nil))).body)
        #expect((check["trigger"] as? [String: String]) == ["kind": "check_failed", "repo": "me/widgets"])

        let on = Routes.Automations.setEnabled("au_1", true)
        #expect(on.routeDescription == "PUT /automations/au_1/enabled")
        #expect(bodyObject(on.body)["enabled"] as? Bool == true)

        let run = Routes.Automations.run("au_1", idempotencyKey: "run-1")
        #expect(run.routeDescription == "POST /automations/au_1/run" && run.idempotencyKey == "run-1")
    }

    @Test("Refusals read from their code: too many, a trust refusal, a field")
    func refusals() {
        func error(_ status: Int, _ body: String) -> APIError {
            APIError.from(status: status, body: Data(body.utf8), retryAfter: nil)
        }
        #expect(error(409, #"{"code": "too_many", "detail": "x"}"#).isTooManyAutomations)
        #expect(!error(409, #"{"code": "paused", "detail": "x"}"#).isTooManyAutomations)
        #expect(error(403, #"{"code": "untrusted_pairing", "detail": "x"}"#).sessionRemoteRefusal == .untrustedPairing)
        #expect(error(422, #"{"code": "invalid", "detail": "bad", "field": "trigger.cron"}"#).problem(on: "trigger.cron") == "bad")
    }

    // MARK: Feature detection

    @Test("The feature is named automations; an older hub that lists its features hides it")
    func feature() {
        #expect(HubFeature(rawValue: "automations") == .automations)
        #expect(HubFeature(rootPath: "/automations") == .automations)
        #expect(HubAbout(features: ["sessions", "sessions_remote"]).runsAutomations == false)
        #expect(HubAbout(features: ["sessions", "automations"]).runsAutomations)
        #expect(HubAbout().runsAutomations, "a hub that lists nothing is left to its 404")
    }

    // MARK: Schedules in words

    @Test("Common cron lines read as a shape and write back the same; others stay as written")
    func schedules() {
        #expect(AutomationSchedule(cron: "0 3 * * *") == .daily(hour: 3, minute: 0))
        #expect(AutomationSchedule(cron: " 30  9 * * 1-5 ") == .weekdays(hour: 9, minute: 30))
        #expect(AutomationSchedule(cron: "30 9 * * MON-FRI") == .weekdays(hour: 9, minute: 30))
        #expect(AutomationSchedule(cron: "15 18 * * fri") == .weekly(weekday: 5, hour: 18, minute: 15))
        #expect(AutomationSchedule(cron: "0 8 * * 7") == .weekly(weekday: 0, hour: 8, minute: 0))
        #expect(AutomationSchedule(cron: "5 * * * *") == .hourly(minute: 5))
        #expect(AutomationSchedule(cron: "@daily") == .daily(hour: 0, minute: 0))
        #expect(AutomationSchedule(cron: "@weekly") == .weekly(weekday: 0, hour: 0, minute: 0))
        for custom in ["*/15 * * * *", "0 3 1 * *", "0 3 * * 1,3", "0 25 * * *", "0 3 * *", "@monthly", "0 3 * * 1-3", "0 * * * 1"] {
            #expect(AutomationSchedule(cron: custom) == .custom(custom), "\(custom)")
        }
        #expect(AutomationSchedule.daily(hour: 3, minute: 0).cron == "0 3 * * *")
        #expect(AutomationSchedule.weekdays(hour: 9, minute: 30).cron == "30 9 * * 1-5")
        #expect(AutomationSchedule.weekly(weekday: 1, hour: 9, minute: 5).cron == "5 9 * * 1")
        #expect(AutomationSchedule.weekly(weekday: 1, hour: 9, minute: 5).time == "09:05")
        #expect(AutomationSchedule.custom(" */15 * * * * ").cron == "*/15 * * * *")
    }

    // MARK: The mock hub

    @Test("Mock: the demo lists every kind, with an event's run asking first, a refused and a skipped one")
    func mockList() async throws {
        let mock = fixedMock()
        let page = try await mock.send(Routes.Automations.list())
        #expect(page.automations.count == 5)
        #expect(Set(page.automations.map(\.target.kind)) == [.session, .job])
        #expect(Set(page.automations.map(\.trigger.kind)) == [.schedule, .checkFailed, .issueLabeled, .webhook])
        let nightly = try #require(page.automations.first { $0.name == "Nightly dependency bump" })
        #expect(nightly.enabled && nightly.trigger.nextAt != nil)
        let weekly = try #require(page.automations.first { $0.name == "Weekly dependency report" })
        #expect(!weekly.enabled && weekly.trigger.nextAt == nil && weekly.lastRun == nil)

        let ci = try #require(page.automations.first { $0.trigger.kind == .checkFailed })
        let detail = try await mock.send(Routes.Automations.detail(ci.id))
        #expect(detail.runs.first?.tainted == true && detail.runs.first?.mode == "default")
        #expect(detail.runs.contains { $0.status == .refused && $0.code == "computer_off" })
        let hook = try #require(page.automations.first { $0.trigger.kind == .webhook })
        let hookRuns = try await mock.send(Routes.Automations.runs(hook.id)).runs
        #expect(hookRuns.contains { $0.status == .skipped } && hookRuns.contains { $0.cause == .manual && !$0.tainted })
        #expect(hookRuns.map { $0.at ?? .distantPast } == hookRuns.map { $0.at ?? .distantPast }.sorted(by: >))
    }

    @Test("Mock: made off, a webhook's secret once, turned on, run by hand, a new secret, deleted")
    func mockLifecycle() async throws {
        let mock = fixedMock()
        let made = try await mock.send(
            Routes.Automations.create(
                AutomationInput(
                    name: "  Deploy  notes ", prompt: "Write the notes", target: .session(machine: "mac", repo: "widgets", branch: "docs/notes", mode: "plan"),
                    trigger: .webhook(url: nil)), idempotencyKey: "once"))
        #expect(!made.automation.enabled && made.automation.name == "Deploy notes")
        let secret = try #require(made.webhookSecret)
        #expect(made.automation.trigger == .webhook(url: "https://hub.example.com/hub/v1/automations/\(made.automation.id)/webhook"))
        let again = try await mock.send(
            Routes.Automations.create(
                AutomationInput(name: "Deploy notes", prompt: "Write the notes", target: .job(repo: "me/w", complexity: "normal"), trigger: .webhook(url: nil)),
                idempotencyKey: "once"))
        #expect(again.automation.id == made.automation.id, "the same key makes it once")

        let on = try await mock.send(Routes.Automations.setEnabled(made.automation.id, true))
        #expect(on.automation.enabled && on.webhookSecret == nil)
        let run = try await mock.send(Routes.Automations.run(made.automation.id)).run
        #expect(run.cause == .manual && !run.tainted && run.state == .queued)
        #expect(try await mock.send(Routes.Automations.detail(made.automation.id)).automation.lastRun?.id == run.id)
        let renewed = try await mock.send(Routes.Automations.newWebhookSecret(made.automation.id)).webhookSecret
        #expect(renewed != secret)

        let changed = try await mock.send(
            Routes.Automations.update(made.automation.id, AutomationInput(trigger: .schedule(cron: "0 6 * * 1-5", nextAt: nil))))
        #expect(changed.webhookSecret == nil && changed.automation.trigger.nextAt != nil && changed.automation.enabled)
        await #expect(throws: APIError.notFound) { _ = try await mock.send(Routes.Automations.newWebhookSecret(made.automation.id)) }

        _ = try await mock.send(Routes.Automations.delete(made.automation.id))
        _ = try await mock.send(Routes.Automations.delete(made.automation.id))
        await #expect(throws: APIError.notFound) { _ = try await mock.send(Routes.Automations.detail(made.automation.id)) }
    }

    @Test("Mock: a field refused names itself; past the limit it is too many")
    func mockRefusals() async throws {
        let mock = fixedMock()
        await #expect(throws: APIError.invalid(field: "target.repo", detail: "repo is one of the folders the computer offers.")) {
            _ = try await mock.send(
                Routes.Automations.create(
                    AutomationInput(
                        name: "x", prompt: "y", target: .session(machine: "mac", repo: "elsewhere", branch: nil, mode: "default"),
                        trigger: .webhook(url: nil))))
        }
        await #expect(throws: APIError.invalid(field: "trigger.cron", detail: "cron is a cron line: minute hour day month weekday.")) {
            _ = try await mock.send(
                Routes.Automations.update("au_6e1f0c2a9b31", AutomationInput(trigger: .schedule(cron: "every night", nextAt: nil))))
        }
        await #expect(throws: APIError.invalid(field: "name", detail: "name is required.")) {
            _ = try await mock.send(Routes.Automations.update("au_6e1f0c2a9b31", AutomationInput(name: "   ")))
        }
        await mock.server.edit { $0.automations.limits.automations = 5 }
        let full = await #expect(throws: APIError.self) {
            _ = try await mock.send(
                Routes.Automations.create(
                    AutomationInput(name: "x", prompt: "y", target: .job(repo: "me/w", complexity: "normal"), trigger: .webhook(url: nil))))
        }
        #expect(full?.isTooManyAutomations == true)
    }

    @Test("Mock: the empty demo has none, so the screen shows what fills it")
    func mockEmpty() async throws {
        let page = try await fixedMock(.empty).send(Routes.Automations.list())
        #expect(page.automations.isEmpty && page.timezone == "Europe/Paris")
    }
}
