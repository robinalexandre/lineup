import Foundation
import HubCore
import Testing
@testable import HubAPI

@Suite("Endpoints")
struct EndpointTests {
    @Test("Reads are GETs with their query, no body and no idempotency key")
    func reads() {
        let overview = Routes.overview(space: .pro)
        #expect(overview.method == .get)
        #expect(overview.path == "/overview")
        #expect(query(overview) == ["space": "pro"])
        #expect(overview.body == nil)
        #expect(overview.idempotencyKey == nil)

        let reminders = Routes.Reminders.list(space: .perso, includePast: true)
        #expect(query(reminders) == ["space": "perso", "include": "past"])
        #expect(Routes.Handoffs.list().query.isEmpty)
        #expect(query(Routes.Handoffs.list(includeDone: true)) == ["include": "done"])
    }

    @Test("Every creating POST carries a fresh idempotency key, and the outbox can pass its own")
    func idempotency() {
        let draft = ReminderForm(title: "Appeler", on: "2026-11-27")
        let first = Routes.Reminders.create(draft)
        let second = Routes.Reminders.create(draft)
        #expect(first.idempotencyKey != nil)
        #expect(first.idempotencyKey != second.idempotencyKey)
        #expect(Routes.Reminders.create(draft, idempotencyKey: "k-1").idempotencyKey == "k-1")

        let creating: [String?] = [
            Routes.Handoffs.create(NewHandoff(title: "t", goal: "g", nextSteps: "n")).idempotencyKey,
            Routes.Guides.addLog(guide: "g", sampleLog).idempotencyKey,
            Routes.Meals.create(MealIn(date: "2026-11-26", time: "12:00", moment: .lunch, text: "x", photo: .keep))
                .idempotencyKey,
            // A reply, and an ack that may write a reminder, are written once when the outbox sends them again.
            Routes.Handoffs.reply("h", text: "ok").idempotencyKey,
            Routes.Dev.ack(pr: "p").idempotencyKey,
        ]
        #expect(creating.allSatisfy { $0 != nil })
        #expect(Routes.Handoffs.reply("h", text: "ok", idempotencyKey: "k-2").idempotencyKey == "k-2")

        let notCreating: [String?] = [
            Routes.Reminders.done("r").idempotencyKey,
            Routes.Reminders.update("r", draft, rev: "1").idempotencyKey,
            Routes.Handoffs.draft(HandoffDraftRequest(about: .init(kind: .pr, id: "p"), mode: .fix)).idempotencyKey,
        ]
        #expect(notCreating.allSatisfy { $0 == nil })
    }

    @Test("Edits of config-repo notes carry the item's rev")
    func ifMatch() {
        let edit = Routes.Reminders.update("r", ReminderForm(title: "t", on: "2026-11-27"), rev: "5d0c")
        #expect(edit.ifMatch == "5d0c")
        #expect(edit.method == .put)
        #expect(Routes.Handoffs.update("h", HandoffEdit(title: "t", body: "b"), rev: "77aa").ifMatch == "77aa")
        #expect(Routes.Handoffs.update("h", HandoffEdit(title: "t", body: "b"), rev: nil).ifMatch == nil)
    }

    @Test("A launch is a POST made against the version shown, its empty choices left out")
    func launch() {
        let now = Routes.Handoffs.launch("h", HandoffLaunch(for: "mac", run: "now", scope: .push), rev: "77aa")
        #expect(now.routeDescription == "POST /handoffs/h/launch")
        #expect(now.ifMatch == "77aa")
        let object = bodyObject(now.body)
        #expect(object["for"] as? String == "mac" && object["run"] as? String == "now")
        #expect(object["scope"] as? String == "push")
        let stop = bodyObject(Routes.Handoffs.launch("h", HandoffLaunch(for: "mac"), rev: nil).body)
        #expect(stop["for"] as? String == "mac" && stop["run"] == nil && stop["scope"] == nil)
    }

    @Test("Another scope is a POST made against the version shown")
    func rescope() {
        let ops = Routes.Handoffs.rescope("h", HandoffRescope(scope: .ops, text: "Vas-y"), rev: "77aa")
        #expect(ops.routeDescription == "POST /handoffs/h/scope")
        #expect(ops.ifMatch == "77aa")
        let object = bodyObject(ops.body)
        #expect(object["scope"] as? String == "ops" && object["text"] as? String == "Vas-y")
        let bare = bodyObject(Routes.Handoffs.rescope("h", HandoffRescope(scope: .edit), rev: nil).body)
        #expect(bare["scope"] as? String == "edit" && bare["text"] == nil && bare["repo"] == nil)
        let moved = bodyObject(Routes.Handoffs.rescope("h", HandoffRescope(repo: "o/r", branch: "none"), rev: nil).body)
        #expect(moved["repo"] as? String == "o/r" && moved["branch"] as? String == "none" && moved["scope"] == nil)
    }

    @Test("A copy for another repo is a creating POST; the repos come from GET /repos")
    func copyAndRepos() {
        let copy = Routes.Handoffs.copy("h", HandoffCopy(repo: "o/db", scope: .push), idempotencyKey: "k")
        #expect(copy.routeDescription == "POST /handoffs/h/copy")
        let object = bodyObject(copy.body)
        #expect(object["repo"] as? String == "o/db" && object["scope"] as? String == "push" && object["branch"] == nil)
        #expect(Routes.Handoffs.repos().routeDescription == "GET /repos")
    }

    @Test("Bodies are snake_case JSON")
    func bodies() {
        let handoff = Routes.Handoffs.create(
            NewHandoff(title: "t", repo: "acme/widgets", goal: "g", whereItStands: "w", nextSteps: "n", for: "windows"))
        let object = bodyObject(handoff.body)
        #expect(object["where_it_stands"] as? String == "w")
        #expect(object["next_steps"] as? String == "n")
        #expect(object["for"] as? String == "windows")
        #expect(object["space"] == nil)

        let ack = bodyObject(Routes.Dev.ack(pr: "p", AckRequest(until: "2026-12-02", note: "", remindOn: "2026-12-01")).body)
        #expect((ack["remind"] as? [String: Any])?["on"] as? String == "2026-12-01")

        let push = bodyObject(
            Routes.Devices.registerPush(
                PushRegistration(
                    apnsToken: "ab", environment: .sandbox, categories: [.prAttention: true, .mealEstimated: false],
                    hideWorkTitles: true, badge: .pro)
            ).body)
        #expect(push["apns_token"] as? String == "ab")
        #expect(push["hide_work_titles"] as? Bool == true)
        #expect((push["categories"] as? [String: Bool])?["pr_attention"] == true)
        #expect((push["categories"] as? [String: Bool])?["meal_estimated"] == false)
    }

    @Test("A meal edit keeps, removes or replaces the photo")
    func mealPhoto() {
        let keep = bodyObject(Routes.Meals.update("m", MealIn(date: "2026-11-26", time: "12:00", moment: .lunch, text: "t", photo: .keep)).body)
        #expect(keep.keys.contains("photo") == false)
        let remove = bodyObject(Routes.Meals.update("m", MealIn(date: "2026-11-26", time: "12:00", moment: .lunch, text: "t", photo: .remove)).body)
        #expect(remove["photo"] is NSNull)
        let set = bodyObject(
            Routes.Meals.update("m", MealIn(date: "2026-11-26", time: "12:00", moment: .lunch, text: "t", photo: .jpeg(Data([0])))).body)
        #expect(set["photo"] as? String == "data:image/jpeg;base64,AA==")
    }

    @Test("Meal uploads get 60 seconds, everything else 20")
    func timeouts() {
        let meal = MealIn(date: "2026-11-26", time: "12:00", moment: .lunch, text: "t", photo: .keep)
        #expect(Routes.Meals.create(meal).timeout == .seconds(60))
        #expect(Routes.Meals.update("m", meal).timeout == .seconds(60))
        #expect(Routes.Meals.day("2026-11-26").timeout == .seconds(20))
        #expect(Routes.Meals.create(meal).descriptor.timeoutSeconds == 60)
    }

    @Test("Asking for the day's advice again is a POST with the date and no body")
    func mealAdvice() {
        let advise = Routes.Meals.advise("2026-11-26")
        #expect(advise.method == .post)
        #expect(advise.path == "/meals/advice")
        #expect(query(advise) == ["date": "2026-11-26"])
        #expect(advise.body == nil && advise.idempotencyKey == nil)
        #expect(advise.timeout == .seconds(20))
        #expect(advise.routeDescription == "POST /meals/advice")
    }

    @Test("Ids are percent-encoded as one path segment")
    func segments() {
        #expect(Routes.Reminders.get("2026-11-26-a.b").path == "/reminders/2026-11-26-a.b")
        #expect(Routes.Reminders.get("a/b c").path == "/reminders/a%2Fb%20c")
        #expect(Routes.Dev.checkJob(pr: "w-1", check: "lint / ruff").path == "/dev/prs/w-1/checks/lint%20%2F%20ruff")
        #expect(Routes.Images.guide("images/abc.jpg").path == "/images/abc.jpg")
        #expect(Routes.Images.mealPhoto("abc.jpg").path == "/meal-photos/abc.jpg")
        let media = Routes.Knowledge.media(sampleMedia, note: "lentil-curry")
        #expect(media.path == "/kb/notes/lentil-curry/media/2")
        #expect(query(media) == ["v": "ab12"] && media.accept == "*/*" && media.timeout == .seconds(300))
    }

    @Test("Pairing is the only route without the bearer token")
    func auth() {
        #expect(Routes.Devices.pair(PairRequest(code: "K7M4P9X2QF", name: "iPhone", platform: .ios)).requiresAuth == false)
        #expect(Routes.Devices.pairingCode(kind: .app).requiresAuth)
        #expect(Routes.overview().requiresAuth)
    }

    @Test("Limits are clamped to the API's bounds")
    func limits() {
        #expect(query(Routes.Sessions.list(limit: 1000))["limit"] == "200")
        #expect(query(Routes.Sessions.messages("s", anchor: .around(37), limit: 9000)) == [
            "stream": "main", "around": "37", "limit": "500",
        ])
        #expect(query(Routes.Knowledge.search("deploy", limit: 99))["limit"] == "30")
        let search = Routes.Knowledge.search("x", types: ["decision", "project"], includeExpired: true)
        #expect(search.query.filter { $0.name == "type" }.map(\.value) == ["decision", "project"])
        #expect(query(search)["expired"] == "1")
        let longQuery = String(repeating: "a", count: 300)
        #expect(query(Routes.Sessions.search(longQuery))["q"]?.count == 200)
    }

    @Test("A descriptor survives the outbox's disk round trip")
    func descriptorCodable() throws {
        let endpoint = Routes.Reminders.create(ReminderForm(title: "Appeler", on: "2026-11-27"), idempotencyKey: "k-9")
        let data = try JSONEncoder().encode(endpoint.descriptor)
        let back = try JSONDecoder().decode(RequestDescriptor.self, from: data)
        #expect(back == endpoint.descriptor)
        #expect(back.idempotencyKey == "k-9")
        #expect(back.method == .post)
    }

    @Test("Every route of the index the app calls has a function")
    func coverage() {
        let routes: [String] = [
            Routes.Devices.pairingCode(kind: .app).routeDescription,
            Routes.Devices.pair(PairRequest(code: "c", name: "n", platform: .ios)).routeDescription,
            Routes.Devices.list().routeDescription, Routes.Devices.me().routeDescription,
            Routes.Devices.updateMe(DeviceUpdate(name: "n")).routeDescription,
            Routes.Devices.delete(id: "d").routeDescription,
            Routes.Devices.registerPush(
                PushRegistration(apnsToken: "a", environment: .sandbox, categories: [:], hideWorkTitles: true, badge: .pro)
            ).routeDescription,
            Routes.Devices.unregisterPush().routeDescription,
            Routes.settings().routeDescription, Routes.updateSettings(SettingsUpdate(proGroups: ["work"])).routeDescription,
            Routes.overview().routeDescription, Routes.refresh([.notes]).routeDescription,
            Routes.Reminders.list().routeDescription, Routes.Reminders.create(ReminderForm(title: "t", on: "d")).routeDescription,
            Routes.Reminders.get("r").routeDescription,
            Routes.Reminders.update("r", ReminderForm(title: "t", on: "d"), rev: nil).routeDescription,
            Routes.Reminders.done("r").routeDescription, Routes.Reminders.snooze("r", until: "d").routeDescription,
            Routes.Reminders.restore("r").routeDescription, Routes.Reminders.delete("r").routeDescription,
            Routes.Handoffs.list().routeDescription,
            Routes.Handoffs.create(NewHandoff(title: "t", goal: "g", nextSteps: "n")).routeDescription,
            Routes.Handoffs.get("h").routeDescription,
            Routes.Handoffs.update("h", HandoffEdit(title: "t", body: "b"), rev: nil).routeDescription,
            Routes.Handoffs.done("h").routeDescription, Routes.Handoffs.cancel("h").routeDescription,
            Routes.Handoffs.restore("h").routeDescription, Routes.Handoffs.reply("h", text: "x").routeDescription,
            Routes.Handoffs.delete("h").routeDescription,
            Routes.Handoffs.launch("h", HandoffLaunch(for: "mac"), rev: nil).routeDescription,
            Routes.Handoffs.rescope("h", HandoffRescope(scope: .ops), rev: nil).routeDescription,
            Routes.Handoffs.copy("h", HandoffCopy(repo: "o/r")).routeDescription,
            Routes.Handoffs.repos().routeDescription,
            Routes.Handoffs.draft(HandoffDraftRequest(about: .init(kind: .pr, id: "p"), mode: .fix)).routeDescription,
            Routes.Tasks.list().routeDescription, Routes.Tasks.skip("t").routeDescription,
            Routes.Tasks.cancel("t").routeDescription, Routes.Tasks.setSpace("t", .pro).routeDescription,
            Routes.Dev.activity().routeDescription, Routes.Dev.build("b").routeDescription,
            Routes.Dev.markRead(pr: "p").routeDescription, Routes.Dev.ack(pr: "p").routeDescription,
            Routes.Dev.unack(pr: "p").routeDescription, Routes.Dev.ackAll(repo: "r").routeDescription,
            Routes.Dev.park(pr: "p").routeDescription, Routes.Dev.unpark(pr: "p").routeDescription,
            Routes.Dev.stopWatching(pr: "p").routeDescription, Routes.Dev.track(review: "r").routeDescription,
            Routes.Dev.ack(build: "b").routeDescription, Routes.Dev.unack(build: "b").routeDescription,
            Routes.Dev.markRead(issue: "i").routeDescription, Routes.Dev.dismiss(issue: "i").routeDescription,
            Routes.Dev.dismissIssues(repo: "o/r").routeDescription, Routes.Dev.approve(pr: "p").routeDescription,
            Routes.Dev.markNewsRead(NewsReadRequest(prs: ["p"])).routeDescription,
            Routes.Dev.merge(pr: "p").routeDescription, Routes.Dev.rerun(check: "c", pr: "p").routeDescription,
            Routes.Dev.rerun(build: "b").routeDescription, Routes.Dev.checkJob(pr: "p", check: "c").routeDescription,
            Routes.Sessions.list().routeDescription, Routes.Sessions.facets().routeDescription,
            Routes.Sessions.search("q").routeDescription, Routes.Sessions.get("s").routeDescription,
            Routes.Sessions.messages("s").routeDescription,
            Routes.Guides.list().routeDescription, Routes.Guides.get("g").routeDescription,
            Routes.Guides.addLog(guide: "g", sampleLog).routeDescription, Routes.Guides.logs(to: "d").routeDescription,
            Routes.Guides.log("l").routeDescription, Routes.Guides.updateLog("l", sampleLog).routeDescription,
            Routes.Guides.deleteLog("l").routeDescription, Routes.Guides.exerciseHistory(name: "n").routeDescription,
            Routes.Meals.day("d").routeDescription,
            Routes.Meals.create(MealIn(date: "2026-11-26", time: "12:00", moment: .lunch, text: "x", photo: .keep)).routeDescription,
            Routes.Meals.update("m", MealIn(date: "2026-11-26", time: "12:00", moment: .lunch, text: "x", photo: .keep)).routeDescription,
            Routes.Meals.delete("m").routeDescription, Routes.Meals.estimate("m").routeDescription,
            Routes.Meals.correctEstimate("m", EstimateCorrection(proteinG: 1, kcal: 1)).routeDescription,
            Routes.Meals.advise("d").routeDescription,
            Routes.Images.guide("n").routeDescription, Routes.Images.mealPhoto("n").routeDescription,
            Routes.notification("n").routeDescription,
            Routes.Knowledge.graph().routeDescription, Routes.Knowledge.note("n").routeDescription,
            Routes.Knowledge.search("q").routeDescription, Routes.Knowledge.media(sampleMedia, note: "n").routeDescription,
            Routes.Location.zones().routeDescription,
            Routes.Location.update(LocationFix(latitude: 47.2, longitude: -1.5, accuracyM: 50, recordedAt: .init(), source: .significant)).routeDescription,
            Routes.Location.transition(ZoneTransitionIn(zone: "home", kind: .enter, at: .init(), position: nil)).routeDescription,
            Routes.Location.forget().routeDescription,
            Routes.Location.history().routeDescription,
            Routes.Location.historySettings().routeDescription,
            Routes.Location.setHistorySettings(days: 7).routeDescription,
            Routes.Location.addZone(samplePlace).routeDescription,
            Routes.Location.updateZone("l", samplePlace).routeDescription,
            Routes.Location.deleteZone("l").routeDescription,
            Routes.Location.tasks().routeDescription,
            Routes.Location.addTask(sampleZoneTask).routeDescription,
            Routes.Location.updateTask("t", sampleZoneTask, rev: nil).routeDescription,
            Routes.Location.deleteTask("t", rev: nil).routeDescription,
            Routes.Location.runTask("t").routeDescription,
            Routes.Location.setTaskEnabled("t", false).routeDescription,
            Routes.FollowUps.list().routeDescription, Routes.FollowUps.settings().routeDescription,
            Routes.FollowUps.updateSettings(FollowUpSettingsUpdate(enabled: false)).routeDescription,
            Routes.FollowUps.change("f", .drop).routeDescription,
            Routes.Sentinel.overview().routeDescription, Routes.Sentinel.setRule("r", enabled: true).routeDescription,
            Routes.Sentinel.devices().routeDescription,
            Routes.Sentinel.updateDevice("m", NetworkDeviceUpdate(status: .known)).routeDescription,
            Routes.Sentinel.forgetDevice("m").routeDescription,
            Routes.Autonomy.overview().routeDescription, Routes.Autonomy.settings().routeDescription,
            Routes.Autonomy.updateSettings(AutonomySettingsUpdate(threshold: 4)).routeDescription,
            Routes.Autonomy.grant(GrantForm(tool: "flag_email", pattern: ["account": "iCloud"])).routeDescription,
            Routes.Autonomy.revoke("g").routeDescription,
            Routes.Portrait.page().routeDescription,
            Routes.Portrait.adopt(PortraitAdoption(rev: "r")).routeDescription,
            Routes.Portrait.drop(rev: "r").routeDescription,
            Routes.Portrait.forgetAdopted().routeDescription,
            Routes.Portrait.rewordLine("p", text: "x").routeDescription,
            Routes.Portrait.forgetLine("p").routeDescription,
            Routes.Portrait.rewordFact("f", text: "x").routeDescription,
            Routes.Portrait.forgetFact("f").routeDescription,
            Routes.Dreams.page().routeDescription,
            Routes.Dreams.answerDream(LocalDay(year: 2026, month: 11, day: 25), .kept).routeDescription,
            Routes.Dreams.answerFact(LocalDay(year: 2026, month: 11, day: 25), "f", .kept).routeDescription,
            Routes.Dreams.answerIdea(LocalDay(year: 2026, month: 11, day: 25), .dropped).routeDescription,
            Routes.NeedsYou.seen(SeenRequest(items: [])).routeDescription,
            Routes.NeedsYou.settings().routeDescription,
            Routes.NeedsYou.updateSettings(NeedsYouSettingsUpdate()).routeDescription,
        ]
        let shapes = Set(routes.map { $0.replacing(/\/(r|h|t|p|b|i|s|g|l|m|n|d|c|f)(?=\/|$)/, with: "/{id}") })
        // docs/hub-api.md §13 without the three machine routes (ingest, open, webhook), the
        // places, the follow-ups, sentinel and standing approvals of Réglages › Assistant, and
        // the portrait and the dreams (§21, §22).
        #expect(routes.count == 131)
        #expect(shapes.count == 131)
    }

    @Test("Today asks for \"Needs you\" only from a hub that serves it (§5.1)")
    func needsYou() throws {
        func body(_ data: Data?) throws -> String { String(decoding: try #require(data), as: UTF8.self) }
        #expect(query(Routes.overview(space: .pro)) == ["space": "pro"])
        #expect(query(Routes.overview(space: .pro, needsYou: true)) == ["space": "pro", "needs_you": "1"])
        #expect(query(Routes.overview(needsYou: true)) == ["space": "all", "needs_you": "1"])
        // Terminal sessions waiting (`live=1`) only with "Needs you", from a hub that lists both.
        #expect(query(Routes.overview(needsYou: true, live: true)) == ["space": "all", "needs_you": "1", "live": "1"])
        #expect(query(Routes.overview(space: .pro, live: true)) == ["space": "pro"])

        let row = AttentionItem(
            kind: .prompt, itemID: "rp_1", space: .pro, title: "Bash: npm test", reason: .prompt, tone: .attention,
            version: "prompt|2026-12-12T10:00:00Z", seen: false)
        let unversioned = AttentionItem(kind: .pr, itemID: "p", space: .pro, title: "t", reason: .ciFix, tone: .attention)
        let seen = Routes.NeedsYou.seen(SeenRequest([row, unversioned]))
        #expect(seen.routeDescription == "POST /overview/seen")
        #expect(try body(seen.body) == #"{"items":[{"id":"rp_1","kind":"prompt","version":"prompt|2026-12-12T10:00:00Z"}]}"#)

        #expect(Routes.NeedsYou.settings().routeDescription == "GET /needs-you/settings")
        let update = Routes.NeedsYou.updateSettings(NeedsYouSettingsUpdate(mutedRepos: ["widgets"]))
        #expect(update.routeDescription == "PUT /needs-you/settings")
        #expect(try body(update.body) == #"{"muted_repos":["widgets"]}"#)
    }

    @Test("\"Tout marquer lu\" sends only the kinds it names")
    func newsReadBody() throws {
        func body(_ request: NewsReadRequest) throws -> String {
            String(decoding: try #require(Routes.Dev.markNewsRead(request).body), as: UTF8.self)
        }
        #expect(Routes.Dev.markNewsRead(NewsReadRequest()).routeDescription == "POST /dev/news/read")
        #expect(try body(NewsReadRequest(prs: ["widgets-412-117f2240"], builds: ["b_1"])) == #"{"builds":["b_1"],"prs":["widgets-412-117f2240"]}"#)
        #expect(try body(NewsReadRequest(issues: ["i_9"])) == #"{"issues":["i_9"]}"#)
        #expect(NewsReadRequest().isEmpty)
        let many = NewsReadRequest.batches(prs: (0..<150).map { "p\($0)" }, issues: ["i"], builds: [])
        #expect(many.map(\.prs.count) == [100, 50])
        #expect(many.map(\.issues) == [["i"], []])
        #expect(NewsReadRequest.batches(prs: [], issues: [], builds: []).isEmpty)
    }

    @Test("Portrait and dreams: adopting carries the rev shown, the lines dropped and reworded; an answer is kept or dropped")
    func nightWrites() throws {
        func body(_ data: Data?) throws -> String { String(decoding: try #require(data), as: UTF8.self) }
        let adoption = PortraitAdoption(rev: "1b9e", drop: ["p_1"], edits: ["p_2": "Le soir"])
        #expect(try body(Routes.Portrait.adopt(adoption).body) == #"{"drop":["p_1"],"edits":{"p_2":"Le soir"},"rev":"1b9e"}"#)
        #expect(try body(Routes.Portrait.drop(rev: "1b9e").body) == #"{"rev":"1b9e"}"#)
        #expect(try body(Routes.Portrait.rewordFact("f_1", text: "A un chat").body) == #"{"text":"A un chat"}"#)
        #expect(Routes.Portrait.forgetAdopted().routeDescription == "DELETE /portrait/adopted")
        #expect(Routes.Portrait.forgetLine("p_4e2a").routeDescription == "DELETE /portrait/items/p_4e2a")
        let night = LocalDay(year: 2026, month: 11, day: 25)
        #expect(Routes.Dreams.answerFact(night, "k_7d0a", .kept).routeDescription == "POST /dreams/2026-11-25/facts/k_7d0a")
        #expect(try body(Routes.Dreams.answerIdea(night, .dropped).body) == #"{"answer":"dropped"}"#)
        #expect(Routes.Dreams.page(days: 90).query == [QueryItem("days", "90")])
        #expect(Routes.Portrait.adopt(adoption).idempotencyKey == nil)
    }

    @Test("Assistant's settings: one change per follow-up PATCH, a label cleared with \"\", a new grant idempotent")
    func assistantWrites() throws {
        func body(_ data: Data?) throws -> String { String(decoding: try #require(data), as: UTF8.self) }
        #expect(try body(Routes.FollowUps.change("8", .days(7)).body) == #"{"days":7}"#)
        #expect(try body(Routes.FollowUps.change("8", .due(LocalDay(year: 2026, month: 12, day: 1))).body) == #"{"due":"2026-12-01"}"#)
        #expect(try body(Routes.FollowUps.change("8", .drop).body) == #"{"status":"dropped"}"#)
        #expect(try body(Routes.FollowUps.updateSettings(FollowUpSettingsUpdate(defaultDays: 4)).body) == #"{"default_days":4}"#)
        #expect(try body(Routes.Sentinel.updateDevice("BB:00", NetworkDeviceUpdate(label: "")).body) == #"{"label":""}"#)
        #expect(Routes.Sentinel.updateDevice("BB:00:00:00:00:09", NetworkDeviceUpdate(status: .flagged)).path == "/sentinel/devices/BB:00:00:00:00:09")
        #expect(try body(Routes.Autonomy.updateSettings(AutonomySettingsUpdate(enabled: false)).body) == #"{"enabled":false}"#)
        let grant = GrantForm(tool: "complete_reminder", pattern: ["list": "Courses"])
        #expect(Routes.Autonomy.grant(grant).idempotencyKey != nil)
        #expect(Routes.Autonomy.grant(grant, idempotencyKey: "k").idempotencyKey == "k")
        #expect(Routes.Autonomy.revoke("g_1").idempotencyKey == nil)
        #expect(Routes.Sentinel.setRule("new_device", enabled: false).ifMatch == nil)
    }

    var sampleMedia: KBMedia { KBMedia(n: 2, kind: .video, mime: "video/mp4", bytes: 9, rev: "ab12", name: "clip.mp4") }
    var samplePlace: LocationPlaceForm { LocationPlaceForm(name: "Plage", latitude: 47.1, longitude: -2.2, radiusM: 300) }

    var sampleZoneTask: ZoneTaskForm { ZoneTaskForm(zones: ["home"], kind: .exit, title: "Arrosage", request: "Coupe l'arrosage.") }

    @Test("A zone task's change and delete carry the rev shown; a new place or task is idempotent")
    func locationWrites() {
        #expect(Routes.Location.updateTask("t", sampleZoneTask, rev: "abc").ifMatch == "abc")
        #expect(Routes.Location.deleteTask("t", rev: "abc").ifMatch == "abc")
        #expect(Routes.Location.addZone(samplePlace).idempotencyKey != nil)
        #expect(Routes.Location.addTask(sampleZoneTask, idempotencyKey: "k").idempotencyKey == "k")
        #expect(Routes.Location.updateZone("salle de sport", samplePlace).routeDescription == "PUT /location/zones/salle%20de%20sport")
        let page = Routes.Location.history(
            from: Date(timeIntervalSince1970: 1_795_000_000), to: Date(timeIntervalSince1970: 1_795_086_400), limit: 50)
        #expect(page.query == [
            QueryItem("from", "2026-11-18T11:06:40Z"), QueryItem("to", "2026-11-19T11:06:40Z"), QueryItem("limit", "50"),
        ])
        #expect(Routes.Location.history().query.isEmpty)
        #expect(Routes.Location.setHistorySettings(days: 0).body.map { String(decoding: $0, as: UTF8.self) } == #"{"history_days":0}"#)
        #expect(Routes.Location.setLostPhoneHours(6).body.map { String(decoding: $0, as: UTF8.self) } == #"{"lost_phone_hours":6}"#)
        #expect(Routes.Location.current().routeDescription == "GET /location")
    }

    @Test("A visit carries its arrival and departure, and a plain position stays as an older hub knows it")
    func locationReports() throws {
        let arrived = Date(timeIntervalSince1970: 1_795_000_000)
        let visit = LocationFix(
            latitude: 48.86, longitude: 2.34, accuracyM: 40, recordedAt: arrived, source: .visit, arrivedAt: arrived,
            tracking: .regular, battery: 0.5)
        let sent = try #require(Routes.Location.update(visit).body.map { String(decoding: $0, as: UTF8.self) })
        #expect(sent.contains(#""source":"visit""#) && sent.contains(#""arrived_at":"2026-11-18T11:06:40Z""#))
        #expect(sent.contains(#""tracking":"regular""#) && sent.contains(#""battery":0.5"#) && !sent.contains("departed_at"))
        let plain = LocationFix(latitude: 48.86, longitude: 2.34, accuracyM: nil, recordedAt: arrived, source: .significant)
        let old = try #require(Routes.Location.update(plain).body.map { String(decoding: $0, as: UTF8.self) })
        #expect(!old.contains("tracking") && !old.contains("battery") && !old.contains("arrived_at"))
    }

    @Test("A move and the lost-phone setting decode, and an older hub's answers still do")
    func locationAnswers() throws {
        let decoder = HubJSON.decoder()
        let move = try decoder.decode(LocationStay.self, from: Data(#"""
            {"start": "2026-11-26T12:56:00Z", "end": "2026-11-26T13:04:00Z", "latitude": 48.86, "longitude": 2.34,
             "accuracy_m": 65, "count": 14, "zone": null, "address": null, "moving": true, "distance_m": 2400,
             "path": [[48.86, 2.34], [48.855, 2.35]]}
            """#.utf8))
        #expect(move.isMove && move.place == nil && move.distanceM == 2400 && move.path?.count == 2)
        let stay = try decoder.decode(LocationStay.self, from: Data(#"""
            {"start": "2026-11-26T12:56:00Z", "end": "2026-11-26T13:04:00Z", "latitude": 48.86, "longitude": 2.34,
             "count": 1, "zone": {"id": "home", "name": "Maison"}}
            """#.utf8))
        #expect(!stay.isMove && stay.place == "Maison")
        let older = try decoder.decode(LocationHistorySettings.self, from: Data(#"{"history_days": 3, "default_days": 3, "max_days": 366}"#.utf8))
        #expect(older.lostPhoneHours == nil)
        let zones = try decoder.decode(LocationZonesResponse.self, from: Data(#"{"zones": []}"#.utf8))
        #expect(zones.sources == nil)
        let last = try decoder.decode(LocationResponse.self, from: Data(#"""
            {"location": {"last": {"latitude": 48.86, "longitude": 2.34, "accuracy_m": 30, "recorded_at": "2026-11-26T12:56:00Z",
             "received_at": "2026-11-26T12:56:02Z", "source": "continuous", "device": "d_1", "battery": 0.18}, "transitions": []}}
            """#.utf8))
        #expect(last.location.last?.battery == 0.18)
    }

    @Test("Spots decode from a newer hub, an older one's stay read-only, and a spot's form sends its settings")
    func locationSpots() throws {
        let decoder = HubJSON.decoder()
        let newer = try decoder.decode(LocationZonesResponse.self, from: Data(#"""
            {"zones": [{"id": "le-lac", "name": "Le Lac", "latitude": 45.9, "longitude": 6.13, "radius_m": 500,
              "home": false, "source": "spot", "editable": true,
              "spot": {"kind": "wind", "directions": ["W", "SW"], "min_knots": 12, "max_knots": null,
                       "active_from": null, "active_until": null, "ridexp_id": "42", "gusts": "new"}}],
             "spots": [{"id": "la-baie", "name": "La Baie", "latitude": 47, "longitude": -2, "radius_m": 500,
              "home": false, "source": "spot", "editable": true, "in_season": false,
              "spot": {"kind": "surf", "facing": "W", "min_wave_m": 0.5, "max_wave_m": 2.5,
                       "active_from": "2027-06-01", "active_until": 7}}]}
            """#.utf8))
        let lake = try #require(newer.zones.first)
        #expect(lake.editable && lake.spotKind == .wind && lake.spot?.directions == ["W", "SW"])
        let bay = try #require(newer.spots?.first)
        #expect(bay.inSeason == false && bay.spotKind == .surf && bay.spot?.facing == "W")
        #expect(bay.spot?.activeFrom == "2027-06-01" && bay.spot?.activeUntil == nil)  // a bad field alone is dropped

        let older = try decoder.decode(LocationZonesResponse.self, from: Data(#"""
            {"zones": [{"id": "le-lac", "name": "Le Lac", "latitude": 45.9, "longitude": 6.13, "radius_m": 500,
              "home": false, "source": "spot", "editable": false}]}
            """#.utf8))
        #expect(older.spots == nil && older.zones.first?.spotKind == nil && older.zones.first?.editable == false)

        let form = LocationPlaceForm(
            name: "Le Lac", latitude: 45.9, longitude: 6.13, radiusM: 500,
            spot: LocationSpot(kind: .wind, directions: ["SW"], minKnots: 14, maxKnots: nil))
        let sent = try #require(Routes.Location.updateZone("le-lac", form).body.map { String(decoding: $0, as: UTF8.self) })
        #expect(sent.contains(#""kind":"wind""#) && sent.contains(#""min_knots":14"#) && sent.contains(#""max_knots":null"#))
        #expect(sent.contains(#""active_from":null"#) && !sent.contains("facing"))
        let plain = try #require(Routes.Location.addZone(samplePlace).body.map { String(decoding: $0, as: UTF8.self) })
        #expect(!plain.contains("spot"))
    }

    var sampleLog: LogIn {
        LogIn(
            source: .timer, session: "Séance A", startedAt: Date(timeIntervalSince1970: 0),
            finishedAt: Date(timeIntervalSince1970: 1800), durationSeconds: 1800, completed: true, feeling: 4,
            notes: "", circuits: [])
    }
}
