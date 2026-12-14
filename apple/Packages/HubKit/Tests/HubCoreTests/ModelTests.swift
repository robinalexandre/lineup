import Foundation
import HubCore
import HubFixtures
import Testing

// MARK: - Coding conventions

@Test func instantsAreReadInEveryFormTheServerWrites() throws {
    let expected = Fixtures.now
    for text in [
        "2026-11-26T14:30:00Z", "2026-11-26T14:30:00.000Z", "2026-11-26T14:30Z", "2026-11-26T15:30:00+01:00",
    ] {
        #expect(Instant.parse(text) == expected, "\(text)")
    }
    #expect(Instant.parse("2026-11-26") == nil)
    #expect(Instant.parse("") == nil)
    #expect(Instant.format(expected) == "2026-11-26T14:30:00Z")
}

@Test func aMalformedInstantFailsTheDecode() {
    let data = Data(#"{"code": "B5", "expires_at": "tomorrow", "pair_url": "hub://pair"}"#.utf8)
    #expect(throws: DecodingError.self) { try HubJSON.decode(PairingCode.self, from: data) }
}

@Test func anUnknownEnumValueNeverBreaksADecode() throws {
    struct Row: Codable { var code: WaitingCode; var tone: Tone; var space: Space; var kind: MessageKind }
    let data = Data(#"{"code": "new_thing", "tone": "loud", "space": "work", "kind": "hologram"}"#.utf8)
    let row = try HubJSON.decode(Row.self, from: data)
    #expect(row.code == .unknown)
    #expect(row.tone == .quiet)
    #expect(row.space == .perso)
    #expect(row.kind == .unknown)
}

/// An unknown value becomes `unknown`, never a real case the app would act on.
@Test func unknownValuesNeverPassForARealCase() throws {
    func read<T: LenientEnum>(_ type: T.Type) throws -> T {
        try HubJSON.decode([T].self, from: Data(#"["from_a_newer_server"]"#.utf8))[0]
    }
    #expect(try read(Source.self) == .unknown)
    #expect(try read(ReminderState.self) == .unknown)
    #expect(try read(HandoffState.self) == .unknown)
    #expect(try read(AssistantTaskState.self) == .unknown)
    #expect(try read(MealMoment.self) == .unknown)
    #expect(try read(IssueState.self) == .unknown)
    #expect(try read(SessionKind.self) == .unknown)
    #expect(try read(GuideKind.self) == .unknown)
    #expect(try read(LogSource.self) == .unknown)
    #expect(try read(CIState.self) == .unknown)
    #expect(try read(PushKind.self) == .unknown)
    #expect(Sources()[.unknown] == nil && !Source.known.contains(.unknown))
    #expect(MealsDay(date: Fixtures.today, moments: ["lunch": "Déjeuner"]).label(of: .unknown) == nil)
    #expect(throws: DecodingError.self) { try HubJSON.decode([BadgeCount].self, from: Data(#"["loud"]"#.utf8)) }
}

@Test func theClockCanBePinned() {
    Fixtures.pinClock()
    #expect(HubClock.now == Fixtures.now)
    #expect(HubClock.today(in: Fixtures.timeZone) == Fixtures.today)
    HubClock.reset()
    #expect(abs(HubClock.now.timeIntervalSinceNow) < 5)
}

@Test func localDaysTimesAndMoments() throws {
    let day = try #require(LocalDay("2026-11-26"))
    #expect(day == LocalDay(year: 2026, month: 11, day: 26))
    #expect(day.description == "2026-11-26")
    #expect(day.adding(days: 5).description == "2026-12-01")
    #expect(day.adding(days: -26).description == "2026-10-31")
    #expect(LocalDay(Fixtures.now, in: Fixtures.timeZone) == Fixtures.today)
    #expect(LocalDay("2026-13-01") == nil)
    #expect(LocalDay("26/11/2026") == nil)

    #expect(LocalTime("09:05") == LocalTime(hour: 9, minute: 5))
    #expect(LocalTime("24:00") == nil)
    #expect(LocalTime("9:05")?.description == "09:05")
    #expect(LocalTime("123:05") == nil)

    let moment = try #require(LocalMoment("2026-12-05 09:00"))
    #expect(moment.day == LocalDay(year: 2026, month: 12, day: 5))
    #expect(moment.time == LocalTime(hour: 9, minute: 0))
    #expect(LocalMoment("2026-12-05")?.time == nil)
    #expect(LocalMoment("") == nil)
    #expect(LocalMoment("2026-12-05") ?? moment < moment)
    #expect(LocalMoment("2026-11-26 15:30")?.date(in: Fixtures.timeZone) == Fixtures.now)
}

@Test func anErrorCarriesTheCurrentItem() throws {
    let error = try Fixtures.decode(ErrorBody.self, from: "error-changed-elsewhere")
    #expect(error.code == .changedElsewhere)
    let current = try #require(try error.current(as: Reminder.self))
    #expect(current.title == "Appeler le comptable")
    let invalid = try Fixtures.decode(ErrorBody.self, from: "error-invalid")
    #expect(invalid.code == .invalid)
    #expect(invalid.field == "title")
    #expect(try invalid.current(as: Reminder.self) == nil)
    #expect(try Fixtures.decode(ErrorBody.self, from: "error-runs-by-itself").code == .runsByItself)
    #expect(try Fixtures.decode(ErrorBody.self, from: "error-unauthorized").code == .unauthorized)
}

// MARK: - Space and scope

@Test func scopes() {
    #expect(Scope.all.contains(.pro) && Scope.all.contains(.perso))
    #expect(Scope.pro.contains(.pro) && !Scope.pro.contains(.perso))
    #expect(Scope(.perso) == .perso)
    #expect(Scope.all.space == nil)
    #expect(Space.pro.other == .perso)
}

@Test func theScopedOverviewsHoldOnlyTheirSpace() throws {
    let pro = try Fixtures.decode(Overview.self, from: "overview-pro")
    let perso = try Fixtures.decode(Overview.self, from: "overview-perso")
    #expect(pro.space == .pro && perso.space == .perso)
    #expect(pro.attention.allSatisfy { $0.space == .pro })
    #expect(perso.attention.allSatisfy { $0.space == .perso })
    #expect(perso.today.meals != nil && pro.today.meals == nil)
    #expect(pro.recentSessions.count == 3 && perso.recentSessions.isEmpty)
    let all = try Fixtures.overview
    #expect(all.attention.inScope(.pro) == pro.attention)
}

// MARK: - Attention

@Test func attentionComesBySeverityThenOldestFirst() throws {
    let overview = try Fixtures.overview
    #expect(overview.attention.count == overview.counts.attention)
    #expect(overview.attention == overview.attention.sorted(by: AttentionItem.attentionOrder))
    #expect(overview.attention.first?.severity == Severity.handoffWaiting)
    #expect(overview.attention.last?.severity == Severity.handoffElsewhere)
    let preview = overview.attentionPreview()
    #expect(preview.shown.count == 5 && preview.total == overview.attention.count)
    let reasons = Set(overview.attention.map(\.reason) + overview.news.map(\.reason) + overview.running.map(\.reason))
    #expect(!reasons.contains(.unknown))
}

@Test func theCrossSpaceDotCountsWhatTheScopeHides() throws {
    let overview = try Fixtures.overview
    let urgent = overview.attention.filter(\.isUrgent)
    #expect(overview.hiddenUrgent(in: .pro)[.perso] == urgent.filter { $0.space == .perso }.count)
    #expect(overview.hiddenUrgent(in: .pro)[.pro] == nil)
    #expect(overview.hiddenUrgent(in: .all).isEmpty)
    #expect(overview.counts.attention(in: .pro) == overview.attention.filter { $0.space == .pro }.count)
    #expect(overview.counts.attention(in: .pro) == 10)
}

@Test func tonesOrderMostUrgentFirst() {
    #expect([Tone.quiet, .ok, .attention, .pending].sorted() == [.attention, .pending, .ok, .quiet])
}

// MARK: - Pull requests and waiting codes

@Test func waitingCodesClassify() {
    #expect(WaitingCode.allCases.filter(\.isOurs) == [.conflictFix, .ciRequeue, .ciFix, .changesFromUs])
    #expect(WaitingCode.allCases.filter(\.isFinal) == [.merged, .completed, .closed, .abandoned])
    #expect(WaitingCode.ci.tone == .pending && WaitingCode.merge.tone == .ok && WaitingCode.review.tone == .quiet)
    #expect(WaitingCode.completed.copyKey == "waiting.merged")
    #expect(WaitingCode.mergeFirst.copyKey == "waiting.merge_first")
}

@Test func pullRequestsAgreeWithTheirWaitingCode() throws {
    let dev = try Fixtures.dev
    #expect(!dev.prs.isEmpty)
    for pr in dev.prs {
        #expect(pr.waitingCode != .unknown, "\(pr.id)")
        #expect(pr.canMerge == (pr.waitingCode == .merge && !pr.conflicts), "\(pr.id)")
        if pr.attention {
            #expect(pr.tone == .attention, "\(pr.id)")
            #expect(pr.waitingCode.isOurs || pr.conflicts || pr.changes.contains(where: \.isHumanComment))
        } else if pr.parked != nil || pr.ack != nil {
            #expect(pr.tone == .quiet, "\(pr.id)")
        } else if !pr.reviewed {
            #expect(pr.tone == (pr.waitingCode.tone == .attention ? .quiet : pr.waitingCode.tone), "\(pr.id)")
        }
        if pr.waitingCode == .mergeFirst {
            #expect(pr.isStacked || pr.waitingFor != nil)
        }
    }
    #expect(dev.prs.contains { $0.isWork } && dev.prs.contains { $0.host == .github })
    #expect(dev.prs.flatMap(\.checks).allSatisfy { $0.state != .unknown })
    #expect(dev.prs.flatMap(\.votes).allSatisfy { $0.vote != .unknown })
    #expect(dev.prs.flatMap(\.changes).allSatisfy { $0.kind != .unknown })
}

@Test func buildsAndTheirSteps() throws {
    let dev = try Fixtures.dev
    #expect(dev.builds.allSatisfy { $0.status != .unknown && $0.trigger != .unknown })
    let detail = try Fixtures.decode(BuildDetail.self, from: "dev-build")
    #expect(detail.stepsAvailable && !detail.steps.isEmpty)
    #expect(detail.jobs.flatMap(\.steps) .count == detail.steps.count)
    #expect(detail.steps.allSatisfy { $0.state != .unknown })
    let none = try Fixtures.decode(BuildDetail.self, from: "dev-build-no-steps")
    #expect(!none.stepsAvailable && none.steps.isEmpty)
    let running = try #require(dev.builds.first { $0.status == .running })
    #expect((running.duration(now: Fixtures.now) ?? 0) > 0)
}

@Test func checkJobsAndTheirSteps() throws {
    let failed = try Fixtures.decode(CheckJob.self, from: "dev-check-job")
    #expect(failed.job.state == .failed && failed.check.name == failed.job.name)
    #expect(failed.steps.allSatisfy { $0.state != .unknown && $0.duration != nil })
    let step = try #require(failed.steps.first { $0.number == failed.failedStep })
    #expect(step.state == .failed && failed.log?.step == step.number)
    #expect(failed.log.map { $0.text.split(separator: "\n", omittingEmptySubsequences: false).count } == failed.log?.lines)
    let passed = try Fixtures.decode(CheckJob.self, from: "dev-check-job-passed")
    #expect(passed.job.state == .passed && passed.log == nil && passed.failedStep == nil)
    #expect(try Fixtures.decode(ErrorBody.self, from: "error-not-github").code == .notGithub)
}

@Test func onlyAnActionsJobOfThePRsRepoIsRead() throws {
    let dev = try Fixtures.dev
    let pr = try #require(dev.prs.first { $0.id == "widgets-412-117f2240" })
    func reads(_ link: String?) -> Bool { pr.readsJob(of: Check(name: "x", state: .failed, link: link)) }
    #expect(reads("https://github.com/acme/widgets/actions/runs/1/job/11"))
    #expect(reads("https://github.com/Acme/Widgets/actions/runs/1/job/11"))
    #expect(!reads("https://github.com/evil/widgets/actions/runs/1/job/11"))
    #expect(!reads("https://github.com/acme/widgets/actions/runs/1/job/11/"))
    #expect(!reads("https://github.com/acme/widgets/actions/runs/1/job/11?pr=1"))
    #expect(!reads("https://github.com/acme/widgets/actions/runs/1"))
    #expect(!reads("http://github.com/acme/widgets/actions/runs/1/job/11"))
    #expect(!reads(nil))
    let work = try #require(dev.prs.first { $0.host == .ado })
    #expect(!work.readsJob(of: Check(name: "x", state: .failed, link: "https://github.com/acme/widgets/actions/runs/1/job/11")))
}

@Test func issuesAndReviews() throws {
    let dev = try Fixtures.dev
    let issue = try #require(dev.issues.first)
    #expect(issue.ref == "\(issue.owner)/\(issue.repo)#\(issue.number)")
    #expect(dev.reviews.allSatisfy { $0.host != .unknown })
    let acked = try Fixtures.decode(PRResponse.self, from: "dev-pr-acked").pr
    #expect(acked.ack?.untilDay == LocalDay(year: 2026, month: 12, day: 2))
    #expect(!acked.attention && acked.tone == .quiet)
    let parked = try Fixtures.decode(PRResponse.self, from: "dev-pr-parked").pr
    #expect(parked.parked?.why == "en attente d'une décision")
    let noReason = try Fixtures.decode(PRResponse.self, from: "dev-pr-parked-no-reason").pr
    #expect(noReason.parked != nil && noReason.parked?.why == nil && noReason.parked?.at == Fixtures.now)
    let unacked = try Fixtures.decode(PRResponse.self, from: "dev-pr-unacked").pr
    #expect(unacked.ack == nil && unacked.attention)
    #expect(try Fixtures.decode(BuildResponse.self, from: "dev-build-unacked").build.ack == nil)
}

@Test func hostActionsShowOnGitHubItemsOnly() throws {
    let dev = try Fixtures.dev
    #expect(dev.prs.allSatisfy { $0.hostActions == ($0.host == .github) })
    #expect(dev.reviews.allSatisfy { $0.hostActions == ($0.host == .github) })
    let rerunnable = dev.prs.flatMap(\.checks).filter(\.canRerun)
    #expect(!rerunnable.isEmpty && rerunnable.allSatisfy { $0.state == .failed })
    let ready = try #require(dev.prs.first { $0.canMerge && $0.ack == nil })
    #expect(ready.tone == .ok && ready.waitingCode == .merge && ready.hostActions)
    let overview = try Fixtures.overview
    #expect(overview.ready.contains { $0.itemID == ready.id && $0.tone == .ok })

    let approved = try Fixtures.decode(PRResponse.self, from: "dev-pr-approved").pr
    #expect(approved.reviewed && approved.waitingCode == .merge && approved.canMerge)
    let merged = try Fixtures.decode(PRResponse.self, from: "dev-pr-merged").pr
    #expect(merged.id == ready.id && merged.status == .merged && !merged.canMerge)
    let rerun = try Fixtures.decode(PRResponse.self, from: "dev-check-rerun").pr
    #expect(rerun.checks.contains { $0.canRerun })
    let run = try Fixtures.decode(BuildResponse.self, from: "dev-build-rerun").build
    #expect(run.host == .github)

    let codes = try ["error-host-unreachable", "error-host-refused", "error-disabled", "error-upstream"]
        .map { try Fixtures.decode(ErrorBody.self, from: $0).code }
    #expect(codes == [.hostUnreachable, .hostRefused, .disabled, .upstream])
}

@Test func staleAndFailingSourcesSayWhy() throws {
    let stale = try Fixtures.decode(Overview.self, from: "overview-stale")
    let github = try #require(stale.sources.github)
    #expect(github.stale && github.hasErrors)
    #expect(github.level(for: .github, at: Fixtures.staleNow) == .stale)
    #expect(stale.sources.ado?.level(for: .ado, at: Fixtures.staleNow) == .stale)
    #expect(stale.sources.notes?.stale == true)
    let uploads = try #require(stale.sources.sessions?.machines)
    #expect(uploads.allSatisfy { Fixtures.staleNow.timeIntervalSince($0.lastUploadAt ?? .distantPast) > 2 * 86_400 })
    #expect(try Fixtures.decode(DevActivity.self, from: "dev-stale").sources.github?.hasErrors == true)

    let down = try Fixtures.decode(Overview.self, from: "overview-dev-down")
    #expect(down.sources.github?.refreshedAt == nil && down.sources.github?.hasErrors == true)
    #expect(down.attention.allSatisfy { ![.pr, .review, .build, .issue].contains($0.kind) })
    #expect(!down.attention.isEmpty)
}

@Test func emptyAnswersDecode() throws {
    let overview = try Fixtures.decode(Overview.self, from: "overview-empty")
    #expect(overview.isClear && overview.recentSessions.isEmpty && overview.today.remindersLater.isEmpty)
    let dev = try Fixtures.decode(DevActivity.self, from: "dev-empty")
    #expect(dev.prs.isEmpty && dev.sources.github == nil)
    #expect(try Fixtures.decode(RemindersResponse.self, from: "reminders-empty").reminders.isEmpty)
    #expect(try Fixtures.decode(HandoffsResponse.self, from: "handoffs-empty").handoffs.isEmpty)
    #expect(try Fixtures.decode(TasksResponse.self, from: "tasks-empty").tasks.isEmpty)
    #expect(try Fixtures.decode(SessionsPage.self, from: "sessions-empty").sessions.isEmpty)
    #expect(try Fixtures.decode(GuidesResponse.self, from: "guides-empty").guides.isEmpty)
}

@Test func moreErrorsCarryTheirCode() throws {
    let gap = try Fixtures.decode(ErrorBody.self, from: "error-gap")
    #expect(gap.code == .gap && gap.expectedFromLine == 6)
    #expect(try Fixtures.decode(ErrorBody.self, from: "error-too-large").code == .tooLarge)
    #expect(try Fixtures.decode(ErrorBody.self, from: "error-rate-limited").code == .rateLimited)
}

// MARK: - Notes

@Test func remindersCarryTheirStateAndLocalTimes() throws {
    let response = try Fixtures.reminders
    let byState = Dictionary(grouping: response.reminders, by: \.state)
    #expect(byState[.due]?.isEmpty == false)
    #expect(byState[.later]?.isEmpty == false)
    #expect(byState[.expired]?.isEmpty == false)
    #expect(byState[.past]?.isEmpty == false)
    let vitamins = try #require(response.reminders.first { $0.id == "2026-11-01-vitamines" })
    #expect(vitamins.repeats && vitamins.localTimes == [LocalTime(hour: 8, minute: 0), LocalTime(hour: 20, minute: 0)])
    #expect(vitamins.nextMoment == LocalMoment("2026-11-26 20:00"))
    let team = try #require(response.reminders.first { $0.where != nil })
    #expect(team.space == .pro && team.folderName == "shop-api")
    let work = try #require(response.reminders.first { $0.group == "Travail" })
    #expect(work.space == .pro)
    #expect(response.reminders.allSatisfy { $0.editable })
    let plain = try Fixtures.decode(ReminderResponse.self, from: "reminder-plain").reminder
    #expect(!plain.editable && plain.on.isEmpty && plain.onMoment == nil && plain.title == plain.id)
    let updated = try Fixtures.decode(ReminderResponse.self, from: "reminder-updated").reminder
    #expect(updated.onMoment == LocalMoment("2026-12-03 18:00") && updated.group == "Maison")
    #expect(response.groups == ["Maison", "Travail"])
    #expect(response.sources.notes?.refreshedBy == "startup")
    let snoozed = try Fixtures.decode(ReminderResponse.self, from: "reminder-snoozed").reminder
    #expect(snoozed.onMoment == LocalMoment("2026-11-30 09:00"))
    let done = try Fixtures.decode(ReminderResponse.self, from: "reminder-done").reminder
    #expect(done.state == .past && done.closedMoment != nil)
    let today = try Fixtures.decode(ReminderResponse.self, from: "reminder-done-today").reminder
    #expect(today.doneDay == Fixtures.today && today.state == .later)
}

@Test func handoffsWaitForTheDeviceThatReadsThem() throws {
    let phone = try Fixtures.handoffs
    let mac = try Fixtures.decode(HandoffsResponse.self, from: "handoffs-mac")
    func waiting(_ list: HandoffsResponse) -> Set<String> { Set(list.handoffs.filter(\.waitsForYou).map(\.id)) }
    #expect(waiting(phone).contains("2026-11-25-payments-review"))
    #expect(waiting(mac).contains("2026-11-25-payments-review"))
    let importer = try #require(phone.handoffs.first { $0.id == "2026-11-26-fix-the-importer" })
    #expect(importer.runsByItself && !importer.editable && importer.takesReply)
    #expect(importer.status == .needsYou && importer.scope == .edit && importer.for == "windows")
    #expect(importer.repoName == "widgets")
    let states = Set(phone.handoffs.map(\.state))
    #expect(states == [.open, .done, .canceled])
    #expect(phone.handoffs.allSatisfy { $0.status != .unknown && $0.scope != .unknown })
    let failed = try #require(phone.handoffs.first { $0.status == .failed })
    #expect(failed.signed && failed.takesReply && failed.waitsForYou)
    #expect(phone.handoffs.filter(\.signed).map(\.id) == [failed.id])
    let created = try Fixtures.decode(HandoffResponse.self, from: "handoff-created").handoff
    #expect(created.from == "iphone" && !created.runsByItself && created.editable)
    #expect(try Fixtures.decode(HandoffResponse.self, from: "handoff-canceled").handoff.state == .canceled)
    #expect(try Fixtures.decode(HandoffResponse.self, from: "handoff-restored").handoff.state == .open)
    #expect(try Fixtures.decode(HandoffResponse.self, from: "handoff-updated").handoff.body.contains("étagères"))
    let draft = try Fixtures.decode(HandoffDraft.self, from: "handoff-draft")
    #expect(!draft.prompt.isEmpty && draft.handoff().goal == draft.goal)
}

@Test func aHandoffIsLaunchedOnAComputerUntilItsRunStarts() throws {
    let list = try Fixtures.handoffs.handoffs
    func note(_ id: String) throws -> Handoff { try #require(list.first { $0.id == id }) }
    #expect(try note("2026-11-24-salon-ideas").launchable)
    // Set for later and not started: its computer and time may still change.
    let later = try note("2026-11-26-nightly-cleanup")
    #expect(later.launchable && later.runsByItself && !later.editable)
    #expect(try !note("2026-11-26-fix-the-importer").launchable)
    #expect(try !note("2026-11-20-release-notes").launchable)
    let launched = try Fixtures.decode(HandoffResponse.self, from: "handoff-launched").handoff
    #expect(launched.for == "mac" && launched.scope == .edit && launched.launchable && !launched.runsByItself)
    // A server from before the field: nothing is offered.
    let old = #"{"id": "x", "rev": "r", "space": "pro", "state": "open", "title": "t", "editable": true, "waits_for_you": false, "body": ""}"#
    #expect(try !HubJSON.decode(Handoff.self, from: Data(old.utf8)).launchable)
}

@Test func aRunGivenAnotherRepoGoesOnUnderANewIdAndANoteIsCopiedForASecondRepo() throws {
    let moved = try Fixtures.decode(HandoffResponse.self, from: "handoff-moved")
    let replaced = try #require(moved.replaces)
    #expect(moved.handoff.id != replaced && moved.handoff.repo == "sam/lineup-api" && moved.handoff.branch == "main")
    #expect(moved.handoff.status == .queued && moved.handoff.signed && moved.handoff.runBy == nil)
    #expect(moved.handoff.body.contains("Relancée avec le dépôt sam/lineup-api au lieu de none"))
    let copied = try Fixtures.decode(HandoffResponse.self, from: "handoff-copied")
    #expect(copied.replaces == nil && copied.handoff.repo == "sam/lineup-db" && copied.handoff.scope == .push)
    #expect(copied.handoff.status == nil && copied.handoff.signed && copied.handoff.title.hasSuffix("(lineup-db)"))
    #expect(try Fixtures.decode(ReposResponse.self, from: "repos").repos.contains("sam/lineup-db"))
    // A plain note is copied; a run a computer signed is not.
    let list = try Fixtures.handoffs.handoffs
    #expect(list.first { $0.id == "2026-11-24-salon-ideas" }?.copyable == true)
    #expect(list.first { $0.id == "2026-11-26-fix-the-importer" }?.copyable == false)
    // A draft from before the field names its one repo.
    let old = #"{"title": "t", "repo": "o/r", "goal": "g"}"#
    #expect(try HubJSON.decode(HandoffDraft.self, from: Data(old.utf8)).repos == ["o/r"])
}

@Test func aRunTheHubSignedIsRunAgainWithTheScopeItAskedFor() throws {
    let asking = try Fixtures.decode(HandoffResponse.self, from: "handoff-rescopable").handoff
    #expect(asking.rescopable && asking.takesReply && asking.scope == .push && asking.status == .needsYou)
    let rescoped = try Fixtures.decode(HandoffResponse.self, from: "handoff-rescoped").handoff
    #expect(rescoped.scope == .ops && rescoped.status == .queued && rescoped.signed && !rescoped.rescopable)
    #expect(rescoped.body.contains("Portée changée de push à ops"))
    // Signed by a computer: only that computer changes it.
    #expect(try !Fixtures.handoffs.handoffs.contains { $0.rescopable })
    // A server from before the field: nothing is offered.
    let old = #"{"id": "x", "rev": "r", "space": "pro", "state": "open", "title": "t", "editable": true, "waits_for_you": false, "body": "", "scope": "ops"}"#
    let decoded = try HubJSON.decode(Handoff.self, from: Data(old.utf8))
    #expect(!decoded.rescopable && decoded.scope == .ops)
    let body = try HubJSON.encode(HandoffRescope(scope: .ops, text: "Vas-y"))
    let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(object["scope"] as? String == "ops" && object["text"] as? String == "Vas-y")
}

@Test func aLaterRunIsWrittenAsHandoffShReadsIt() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 7, minute: 5)))
    #expect(HandoffLaunch.run(at: date, calendar: calendar) == "2026-12-03 07:05")
}

@Test func aHandoffSentToAssistantCarriesItsJob() throws {
    let sent = try Fixtures.decode(HandoffAssistantResponse.self, from: "handoff-sent-to-assistant")
    #expect(sent.started && sent.job == sent.handoff.assistantJob)
    #expect(!sent.handoff.canSendToAssistant && sent.handoff.body.hasSuffix("job \(sent.job)"))
    let plain = try #require(Fixtures.handoffs.handoffs.first { $0.id == sent.handoff.id })
    #expect(plain.assistantJob == nil && plain.canSendToAssistant)
    // A note written before the field existed decodes too.
    let old = #"{"id": "x", "rev": "r", "space": "pro", "state": "open", "title": "t", "editable": true, "waits_for_you": false, "body": ""}"#
    let decoded = try HubJSON.decode(Handoff.self, from: Data(old.utf8))
    #expect(decoded.assistantJob == nil && !decoded.canSendToAssistant)
}

@Test func tasksAndTheirDigests() throws {
    let tasks = try Fixtures.tasks.tasks
    let briefing = try #require(tasks.first { $0.digest })
    #expect(briefing.digestOf == 2)
    #expect(tasks.filter { $0.foldedInto == briefing.id }.count == 2)
    #expect(tasks.contains { $0.space == .pro })
    #expect(tasks.contains { $0.state == .past })
    #expect(tasks.allSatisfy { $0.agent == "assistant" })
    #expect(try Fixtures.decode(TaskResponse.self, from: "task-canceled").task.state == .past)
    #expect(try Fixtures.decode(TaskResponse.self, from: "task-moved").task.space == .perso)
}

// MARK: - Sessions

@Test func sessionsAndTranscripts() throws {
    let page = try Fixtures.sessions
    #expect(page.sessions.allSatisfy { $0.kind == .interactive })
    #expect(page.sessions.map(\.lastAt) == page.sessions.map(\.lastAt).sorted { ($0 ?? .distantPast) > ($1 ?? .distantPast) })
    let open = try #require(page.sessions.first { $0.open })
    #expect(open.agents == 1 && open.prs.first?.number == 412)
    #expect(open.resumeCommand == "claude --resume \(open.id)")
    let lineup = try #require(page.sessions.first { $0.worktree != nil })
    #expect(lineup.place == "lineup@hub-app")
    let untitled = try #require(page.sessions.first { $0.title == nil })
    #expect(untitled.lastPrompt == nil && untitled.displayTitle == "shop-api")
    #expect(try Fixtures.overview.recentSessions.contains { $0.title == nil })
    #expect(page.sessions.allSatisfy { $0.displayTitle != nil })
    #expect(SessionSummary(id: "x", machine: "mac").displayTitle == nil)
    #expect(page.sessions.allSatisfy { $0.state == nil })
    let reported = try HubJSON.decode(SessionSummary.self, from: Data(#"""
        {"id": "x", "space": "pro", "kind": "automation", "machine": "coder", "messages": 0,
         "prompts": 0, "prs": [], "open": false, "state": "cut", "agents": 0}
        """#.utf8))
    #expect(reported.state == "cut")
    let automation = try Fixtures.decode(SessionsPage.self, from: "sessions-automation")
    #expect(automation.sessions.allSatisfy { $0.kind == .automation } && !automation.sessions.isEmpty)

    let detail = try Fixtures.decode(SessionDetail.self, from: "session")
    #expect(detail.outline.count == 3 && detail.agents.first?.stream == "agent-a7c1")

    let messages = try Fixtures.decode(MessagesPage.self, from: "session-messages")
    #expect(messages.messages.allSatisfy { $0.kind != .unknown && $0.role != .unknown })
    let tools = try #require(messages.messages.first { $0.kind == .tools })
    #expect(tools.toolCounts.first?.name != nil)
    #expect(messages.messages.contains { $0.tools?.contains { $0.agent != nil } == true })
    #expect(messages.messages.contains { $0.kind == .turn && $0.durationMS != nil })
    #expect(messages.messages.contains { $0.kind == .compact })
    #expect(!messages.hasEarlier && !messages.hasLater)
}

@Test func aSessionAndThePullRequestsItWorksOn() throws {
    let session = try HubJSON.decode(SessionSummary.self, from: Data(#"""
        {"id": "x", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 0, "prompts": 0,
         "prs": [{"repo": "acme/widgets", "number": 412, "url": null, "id": "widgets-412-ab12cd34",
                  "status": "merged", "title": "fix: a"},
                 {"repo": "acme/widgets", "number": 413, "url": null, "id": null, "status": "open", "title": null}],
         "pr": {"repo": "acme/widgets", "number": 413, "url": null, "id": null, "status": "open", "title": null},
         "pr_state": "open", "open": false, "agents": 0}
        """#.utf8))
    #expect(session.prs.map(\.status) == ["merged", "open"] && session.prs.first?.id == "widgets-412-ab12cd34")
    #expect(session.pr?.number == 413 && session.prState == "open")
    // An older hub sends the links alone.
    let older = try HubJSON.decode(SessionSummary.self, from: Data(#"""
        {"id": "x", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 0, "prompts": 0,
         "prs": [{"repo": "acme/widgets", "number": 412, "url": null}], "open": false, "agents": 0}
        """#.utf8))
    #expect(older.pr == nil && older.prState == nil && older.prs.first?.status == nil)

    var json = try JSONSerialization.jsonObject(with: Fixtures.data("dev")) as! [String: Any]
    var prs = json["prs"] as! [[String: Any]]
    prs[0]["sessions"] = [["id": "s1", "machine": "mac", "title": "Fix", "branch": "fix/a", "kind": "interactive",
                           "last_at": "2026-11-26T14:00:00Z", "open": true, "state": NSNull()]]
    json["prs"] = prs
    let activity = try HubJSON.decode(DevActivity.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(activity.prs[0].sessions == [PRSession(id: "s1", machine: "mac", title: "Fix", branch: "fix/a", open: true)])
    #expect(activity.prs.dropFirst().allSatisfy { $0.sessions == nil })
}

@Test func devItemsCarryTheirRelatedItems() throws {
    var json = try JSONSerialization.jsonObject(with: Fixtures.data("dev")) as! [String: Any]
    var prs = json["prs"] as! [[String: Any]]
    prs[0]["related"] = [
        ["kind": "issue", "id": "acme-widgets-9", "host": "github", "repo": "widgets", "number": 9,
         "title": "Crash", "state": "open", "url": "https://github.com/acme/widgets/issues/9", "relation": "closes"],
        ["kind": "work_item", "id": NSNull(), "host": "ado", "repo": "web", "number": "x",
         "title": NSNull(), "state": NSNull(), "url": "http://example.com/9", "relation": NSNull()],
    ]
    json["prs"] = prs
    var builds = json["builds"] as! [[String: Any]]
    builds[0]["related"] = [["kind": "branch", "id": NSNull(), "host": "github", "repo": "widgets",
                             "number": NSNull(), "title": "main", "state": NSNull(),
                             "url": "https://github.com/acme/widgets/tree/main", "relation": NSNull()]]
    json["builds"] = builds
    var issues = json["issues"] as! [[String: Any]]
    issues[0]["related"] = [["kind": "pr", "id": NSNull(), "host": "github", "repo": "widgets", "number": 300,
                             "title": "old try", "state": "merged",
                             "url": "https://github.com/acme/widgets/pull/300", "relation": "mentions"]]
    json["issues"] = issues
    let activity = try HubJSON.decode(DevActivity.self, from: JSONSerialization.data(withJSONObject: json))
    let related = try #require(activity.prs[0].related)
    #expect(related[0] == RelatedItem(
        kind: .issue, itemId: "acme-widgets-9", repo: "widgets", number: 9, title: "Crash", state: "open",
        url: "https://github.com/acme/widgets/issues/9", relation: "closes"))
    // An unknown kind and odd fields are kept as unknown, never failing the answer; no http link.
    #expect(related[1].kind == .unknown && related[1].number == nil && related[1].hostURL == nil)
    #expect(activity.builds[0].related?.first?.kind == .branch)
    #expect(activity.builds[0].related?.first?.hostURL?.absoluteString == "https://github.com/acme/widgets/tree/main")
    #expect(activity.issues[0].related?.first?.state == "merged")
    // An older hub sends none.
    #expect(activity.prs.dropFirst().allSatisfy { $0.related == nil })
    #expect(activity.recent.allSatisfy { $0.related == nil })
}

@Test func searchSnippetsHideTheirMarks() throws {
    let search = try Fixtures.decode(SessionSearch.self, from: "sessions-search")
    #expect(search.totalSessions == search.results.count)
    let snippet = try #require(search.results.first?.hits.first?.snippet)
    let text = HighlightedText(marked: snippet)
    #expect(text.runs.contains { $0.isMatch })
    #expect(!text.plain.contains("«") && !text.plain.contains("»"))
    let marked = HighlightedText(marked: "relance «l'importer» sur «mac»")
    #expect(marked.runs.map(\.isMatch) == [false, true, false, true])
    #expect(marked.plain == "relance l'importer sur mac")
    let empty = try Fixtures.decode(SessionSearch.self, from: "sessions-search-empty")
    #expect(empty.results.isEmpty && empty.totalMessages == 0)
}

// MARK: - Guides, logs, meals

@Test func guidesOfEachKind() throws {
    let list = try Fixtures.guides.guides
    #expect(Set(list.map(\.kind)) == [.workout, .recipe, .guide])
    let workout = try Fixtures.decode(GuideResponse.self, from: "guide-workout")
    #expect(workout.guide.sessions.map(\.name) == ["Séance A", "Séance B"])
    #expect(workout.logs.count == 9)
    let plank = try #require(workout.guide.sessions[0].circuits[1].exercises.first { $0.isTimed })
    let image = try #require(plank.imageName)
    #expect(try !Fixtures.image(image).isEmpty)
    let recipe = try Fixtures.decode(GuideResponse.self, from: "guide-recipe").guide
    #expect(recipe.ingredients.count == 5 && recipe.steps.filter(\.hasTimer).count == 3)
    #expect(recipe.sessions.isEmpty)
}

@Test func logsOfAPeriod() throws {
    let period = try Fixtures.logs
    #expect(period.from == LocalDay(year: 2026, month: 11, day: 23))
    #expect(period.logs.map(\.day) == [LocalDay(year: 2026, month: 11, day: 24)])
    #expect(period.weeks.first?.start == LocalDay(year: 2026, month: 11, day: 23))
    #expect(period.latest?.id == period.logs.first?.id)
    let empty = try Fixtures.decode(LogsPeriod.self, from: "logs-empty")
    #expect(empty.logs.isEmpty && empty.latest != nil)
    let history = try Fixtures.decode(ExerciseHistory.self, from: "exercise-history")
    #expect(history.name == "Pompes" && history.entries.count == 5)
}

@Test func aLogEditsBackAsTheSameLogIn() throws {
    let log = try Fixtures.decode(LogDetail.self, from: "log").log
    let body = try HubJSON.decode(JSONValue.self, from: HubJSON.encode(log.asLogIn))
    guard case .object(let fields) = body else { Issue.record("not an object"); return }
    #expect(Set(fields.keys) == [
        "source", "session", "started_at", "finished_at", "duration_seconds", "completed", "feeling", "notes",
        "circuits", "tz", "local_day", "local_time",
    ])
    #expect(fields["local_day"] == .string("2026-11-24"))
    #expect(fields["started_at"] == .string("2026-11-24T17:35:00Z"))
}

@Test func aLogInTakesItsLocalDayFromThePhone() throws {
    let start = try #require(Instant.parse("2026-11-26T23:30:00Z"))
    let log = LogIn(
        source: .timer, session: "Séance A", startedAt: start, finishedAt: nil, durationSeconds: nil,
        completed: false, feeling: nil, circuits: [], timeZone: Fixtures.timeZone)
    #expect(log.localDay == "2026-11-27" && log.localTime == "00:30" && log.tz == "Europe/Paris")
}

@Test func mealsAndTheirEstimateStates() throws {
    let day = try Fixtures.meals
    #expect(day.meals.count == 3 && day.totals.estimated == 2)
    #expect(day.label(of: .breakfast) == "Petit-déj")
    let states = day.meals.map { day.estimateState(of: $0) }
    #expect(states.filter { if case .shown = $0 { true } else { false } }.count == 2)
    #expect(states.last == .unavailable)
    let estimating = try Fixtures.decode(MealsDay.self, from: "meals-estimating")
    #expect(estimating.estimateState(of: estimating.meals[2]) == .estimating)
    let photo = try #require(day.meals.first(where: \.hasPhoto)?.photo)
    #expect(try !Fixtures.mealPhoto(photo).isEmpty)
    #expect(day.targets.proteinG == Band(low: 100, high: 125))
    #expect(day.days.first?.date == Fixtures.today && day.days.count == 7)
    let corrected = try Fixtures.decode(MealResponse.self, from: "meal-estimate-corrected").meal
    #expect(corrected.estimate?.by == .user && corrected.estimate?.proteinG == 30)
    let asked = try Fixtures.decode(MealResponse.self, from: "meal-estimating")
    #expect(asked.estimating == true && asked.meal.estimate != nil)
    let failedDay = try Fixtures.decode(MealsDay.self, from: "meals-estimate-failed")
    let failed = try #require(failedDay.meals.first { $0.id == asked.meal.id }?.estimate)
    #expect(failed.lastAttemptFailed && failed.proteinG == asked.meal.estimate?.proteinG)
    let moved = try Fixtures.decode(MealResponse.self, from: "meal-updated").meal
    #expect(moved.time == "15:30" && moved.updatedAt != nil)
}

@Test func theDaysAdviceAndItsStates() throws {
    let advised = try Fixtures.decode(MealsDay.self, from: "meals-advised")
    let advice = try #require(advised.advice)
    #expect(!advice.balanced && advice.fresh && !advised.advising && advice.at != nil)
    #expect(advice.headline.hasPrefix("Il manque") && !advice.summary.isEmpty)
    #expect(advice.suggestions.map(\.recipe?.id) == [nil, nil, "poulet-riz-brocoli"])
    #expect(advice.suggestions.last?.recipe?.title == "Poulet, riz et brocoli")
    #expect(advised.adviceState == .shown(advice, stale: false, updating: false))

    let stale = try Fixtures.decode(MealsDay.self, from: "meals-advice-stale")
    #expect(stale.adviceState == .shown(try #require(stale.advice), stale: true, updating: true))

    let asked = try Fixtures.decode(MealAdviceResponse.self, from: "meal-advice-asked")
    #expect(asked.advice == nil && asked.advising)
    var first = try Fixtures.meals
    #expect(first.advice == nil && !first.advising && first.adviceState == .none)
    first.advising = true
    #expect(first.adviceState == .advising)
    #expect(try Fixtures.decode(MealsDay.self, from: "meals-empty").adviceState == .none)
    var emptied = advised
    emptied.meals = []
    #expect(emptied.adviceState == .none)
}

@Test func aDayFromAServerWithoutTheAdviceStillDecodes() throws {
    let original = try HubJSON.decode(JSONValue.self, from: Fixtures.data("meals-advised"))
    guard case .object(var fields) = original else { throw CancellationError() }
    fields["advice"] = nil
    fields["advising"] = nil
    let older = try HubJSON.decode(MealsDay.self, from: HubJSON.encode(JSONValue.object(fields)))
    #expect(older.advice == nil && !older.advising && older.meals.count == 3)

    // A malformed advice is dropped, not the day; missing parts get their defaults.
    fields["advice"] = .string("oops")
    #expect(try HubJSON.decode(MealsDay.self, from: HubJSON.encode(JSONValue.object(fields))).advice == nil)
    fields["advice"] = .object([
        "balanced": .bool(true), "headline": .string("Journée équilibrée"),
        "suggestions": .array([.object(["text": .string("")]), .object(["text": .string("Un fruit"), "recipe": .string("x")])]),
    ])
    let partial = try #require(try HubJSON.decode(MealsDay.self, from: HubJSON.encode(JSONValue.object(fields))).advice)
    #expect(partial.balanced && partial.summary.isEmpty && partial.fresh && partial.at == nil)
    #expect(partial.suggestions == [MealAdvice.Suggestion(text: "Un fruit")])
}

// MARK: - Building models in the app

@Test func modelsCanBeBuiltOutsideTheirDecoder() throws {
    let pending = Reminder(id: "pending-1", title: "Rappeler le garage", on: "2026-11-27 10:00", group: "Maison")
    #expect(pending.space == .perso && pending.editable && pending.onMoment == LocalMoment("2026-11-27 10:00"))
    let meal = Meal(id: "pending-2", date: Fixtures.today, time: "12:40", moment: .lunch, text: "Poulet")
    #expect(meal.estimate == nil && !meal.hasPhoto)
    let log = WorkoutLog(id: "pending-3", guideID: "programme-haut-du-corps", session: "Séance A", day: Fixtures.today)
    #expect(log.source == .timer && log.space == .perso)
    let handoff = Handoff(id: "pending-4", title: "Relire", from: "iphone")
    #expect(!handoff.runsByItself && handoff.editable)
    let pr = PullRequest(
        id: "widgets-1-x", repo: "widgets", number: 1, title: "t", waitingCode: .ciFix,
        changes: [Change(kind: .comment, text: "new comment by jane: x", author: "jane")], attention: true)
    #expect(pr.tone == .attention && pr.unread == 1 && pr.ref == "widgets #1")

    // A3's workout runner builds plans by hand.
    let plank = Exercise(name: "Gainage", duration: 40)
    let circuit = Circuit(name: "Circuit", rounds: 3, restBetweenRounds: 60, exercises: [Exercise(name: "Pompes", reps: "12"), plank])
    let guide = Guide(
        id: "g", kind: .workout, title: "Programme", sessions: [WorkoutSession(name: "Séance A", circuits: [circuit])])
    #expect(guide.session(named: "Séance A")?.circuits.first?.exercises.last?.isTimed == true)
    let again = try HubJSON.decode(Guide.self, from: HubJSON.encode(guide))
    #expect(again == guide)

    // A built model survives the API's coding as a decoded one does.
    let reminderAgain = try HubJSON.decode(Reminder.self, from: HubJSON.encode(pending))
    #expect(reminderAgain == pending)
}

@Test func rowsHaveUniqueIdentities() throws {
    let overview = try Fixtures.overview
    for list in [overview.attention, overview.running, overview.news, overview.sinceYesterday, overview.ready] {
        #expect(Set(list.map(\.id)).count == list.count)
    }
    let same = [
        AttentionItem(kind: .reminder, itemID: "2026-11-26-x", space: .perso, title: "a", reason: .due, tone: .attention),
        AttentionItem(kind: .handoff, itemID: "2026-11-26-x", space: .pro, title: "b", reason: .needsYou, tone: .attention),
    ]
    #expect(Set(same.map(\.id)).count == 2)
    let dev = try Fixtures.dev
    for pr in dev.prs {
        #expect(Set(pr.checks.map(\.id)).count == pr.checks.count)
        #expect(Set(pr.changes.map(\.id)).count == pr.changes.count)
    }
    let detail = try Fixtures.decode(BuildDetail.self, from: "dev-build")
    #expect(Set(detail.steps.map(\.id)).count == detail.steps.count)
    let meals = try Fixtures.meals
    #expect(Set(meals.days.map(\.id)).count == meals.days.count)
}

// MARK: - Freshness, devices, settings

@Test func freshnessFollowsDesignThresholds() throws {
    let sources = try Fixtures.overview.sources
    let github = try #require(sources.github)
    #expect(github.level(for: .github, at: Fixtures.now) == .fresh)
    #expect(github.level(for: .github, at: Fixtures.now.addingTimeInterval(45 * 60)) == .aging)
    #expect(github.level(for: .github, at: Fixtures.now.addingTimeInterval(3 * 3600)) == .stale)
    let ado = try #require(sources.ado)
    #expect(ado.refreshedBy == "windows")
    #expect(ado.level(for: .ado, at: Fixtures.now) == .fresh)
    #expect(ado.level(for: .ado, at: Fixtures.now.addingTimeInterval(6 * 3600)) == .aging)
    #expect(sources.notes?.commit?.count == 7)
    #expect(sources.sessions?.machines.map(\.machine) == ["mac", "windows"])
    #expect(SourceFreshness(refreshedAt: nil, refreshedBy: nil, stale: true).level(for: .notes, at: .now) == .unknown)
    let refresh = try Fixtures.decode(RefreshResponse.self, from: "refresh")
    #expect(refresh.refreshing == [.notes, .github] && refresh.skip(for: .ado) == .pcOnly)
    #expect(refresh.sources?.github?.refreshedBy == "assistant" && refresh.pending.isEmpty)
}

@Test func devicesAndPairing() throws {
    let pair = try Fixtures.decode(PairResponse.self, from: "device-pair")
    #expect(pair.token.hasPrefix("hub_") && pair.device.isMe && pair.device.platform == .ios)
    let code = try Fixtures.decode(PairingCode.self, from: "pairing-code")
    #expect(code.pairURL == "hub://pair?host=hub.example.com&code=\(code.code)")
    #expect(code.expiresAt == Fixtures.now.addingTimeInterval(600))
    let devices = try Fixtures.devices.devices
    #expect(devices.filter(\.isMe).count == 1)
    #expect(Set(devices.map(\.kind)) == [.app, .uploader])
    let settings = try Fixtures.settings
    #expect(settings.proGroups == ["work"] && settings.timeZone == Fixtures.timeZone)
    let note = try Fixtures.decode(NotificationText.self, from: "notification")
    #expect(note.kind == .prAttention && note.space == .pro)
    let revoked = try #require(devices.first { $0.isRevoked })
    #expect(revoked.name == "iPad" && !revoked.isMe)
    let pushed = try Fixtures.decode(DeviceResponse.self, from: "device-push").device
    #expect(pushed.push.registered && pushed.push.environment == .sandbox && pushed.isMe)
}

// MARK: - Push payloads

@Test func alertPushesCarryTheirItemUnlessWork() throws {
    let alert = try Fixtures.decode(AlertPush.self, from: "push-alert")
    #expect(alert.aps.category == .prAttention && alert.hub.kind == .prAttention)
    #expect(alert.hub.notificationID.hasPrefix("n_") && !alert.hub.isWork)
    #expect(alert.hub.url == "hub://pr/\(try #require(alert.hub.id))")
    #expect(alert.hub.kind.category == .prAttention && alert.hub.kind.attentionKind == .pr)
    let work = try Fixtures.decode(AlertPush.self, from: "push-alert-work")
    #expect(work.hub.isWork && work.hub.url == nil && work.aps.mutableContent == 1)
    #expect(work.hub.withheld && work.hub.kind == .unknown && work.hub.space == .pro)
    #expect(work.aps.category == nil && !alert.hub.withheld)
    let silent = try Fixtures.decode(SilentPush.self, from: "push-silent")
    #expect(silent.aps.contentAvailable == 1 && silent.hub.changed.contains("dev"))
    #expect(silent.hub.cleared.allSatisfy { $0.hasPrefix("n_") })
}

@Test func pushPayloadsReadFromAUserInfo() throws {
    let object = try JSONSerialization.jsonObject(with: Fixtures.data("push-alert"))
    let userInfo = try #require(object as? [String: Any]) as [AnyHashable: Any]
    let hub = try #require(PushPayload(userInfo: userInfo))
    #expect(hub.kind == .prAttention && hub.space == .perso)
    let silentObject = try JSONSerialization.jsonObject(with: Fixtures.data("push-silent"))
    let silentInfo = try #require(silentObject as? [String: Any]) as [AnyHashable: Any]
    #expect(SilentRefresh(userInfo: silentInfo)?.cleared.count == 1)
    #expect(PushPayload(userInfo: ["aps": ["alert": "x"]]) == nil)
    #expect(PushKind(rawValue: "kb.updated") == nil)
    let row = try HubJSON.decode(NotificationText.self, from: Data(
        #"{"title": "t", "subtitle": "", "body": "", "kind": "kb.updated", "id": "x", "space": "pro"}"#.utf8))
    #expect(row.kind == .unknown && row.kind.category == nil)
}

// MARK: - Request bodies

private func keys(of value: some Encodable) throws -> [String: JSONValue] {
    guard case .object(let fields) = try HubJSON.decode(JSONValue.self, from: HubJSON.encode(value)) else {
        return [:]
    }
    return fields
}

@Test func requestBodiesUseTheServersKeys() throws {
    let reminder = try keys(of: ReminderForm(title: "Appeler", on: "2026-12-05 09:00", every: "day", space: .perso))
    #expect(Set(reminder.keys) == ["title", "on", "every", "space"])
    let handoff = try keys(of: NewHandoff(
        title: "Relire", goal: "But", whereItStands: "Ici", nextSteps: "Ensuite", for: "windows", space: .pro))
    #expect(Set(handoff.keys) == ["title", "goal", "where_it_stands", "next_steps", "for", "space"])
    let scoped = try keys(of: NewHandoff(title: "Relire", goal: "But", nextSteps: "Ensuite", scope: .read))
    #expect(scoped["scope"] == .string("read"))
    let draft = try keys(of: HandoffDraftRequest(about: .init(kind: .pr, id: "x"), mode: .continue, scope: .push))
    #expect(draft["mode"] == .string("continue") && draft["scope"] == .string("push"))
    let ack = try keys(of: AckRequest(until: LocalDay("2026-12-02"), note: "démo", remindOn: LocalMoment("2026-12-02 09:00")))
    #expect(ack["until"] == .string("2026-12-02") && ack["remind"] == .object(["on": .string("2026-12-02 09:00")]))
    #expect(try keys(of: SettingsUpdate(proGroups: ["work"])) == ["pro_groups": .array([.string("work")])])
    #expect(try keys(of: RefreshRequest(sources: [.notes, .github])) == ["sources": .array([.string("notes"), .string("github")])])
    #expect(try keys(of: PairRequest(code: "C", name: "iPhone", platform: .ios))["platform"] == .string("ios"))
    #expect(try keys(of: DeviceUpdate(name: "iPhone Duo")) == ["name": .string("iPhone Duo")])
    #expect(try keys(of: DeviceUpdate(machine: .clear)) == ["machine": .null])
    #expect(try keys(of: DeviceUpdate(machine: .set("mac"))) == ["machine": .string("mac")])
    #expect(try keys(of: SettingsUpdate(proGroups: [])) == ["pro_groups": .array([])])
}

@Test func aMealSendsItsPhotoOnlyWhenItChanges() throws {
    let base = MealIn(date: Fixtures.today, time: LocalTime(hour: 12, minute: 40), moment: .lunch, text: "Poulet", photo: .keep)
    #expect(try keys(of: base)["photo"] == nil)
    var removed = base
    removed.photo = .remove
    #expect(try keys(of: removed)["photo"] == .null)
    var added = base
    added.photo = .jpeg(Data([0xFF, 0xD8]))
    #expect(try keys(of: added)["photo"] == .string("data:image/jpeg;base64,/9g="))
    #expect(try keys(of: base)["date"] == .string("2026-11-26") && keys(of: base)["time"] == .string("12:40"))
    let correction = try keys(of: EstimateCorrection(proteinG: 30, kcal: 410))
    #expect(Set(correction.keys) == ["protein_g", "kcal"])
}

@Test func pushRegistrationNamesEveryCategory() throws {
    let body = try keys(of: PushRegistration(apnsToken: "ab12", environment: .sandbox))
    guard case .object(let categories) = body["categories"] else { Issue.record("no categories"); return }
    #expect(Set(categories.keys) == Set(PushCategory.allCases.map(\.rawValue)))
    #expect(categories["meal_estimated"] == .bool(false) && categories["pr_attention"] == .bool(true))
    #expect(body["bundle_id"] == .string("org.example.lineup") && body["badge"] == .string("pro"))
    #expect(body["hide_work_titles"] == .bool(true))
}
