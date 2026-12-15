import Foundation
import Testing
@testable import HubCore

@Suite("Needs you: one inbox, read on every device, mutes and sounds (hub-api.md §5.1)")
struct NeedsYouTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try HubJSON.decoder().decode(type, from: Data(json.utf8))
    }

    @Test func aPromptRowCarriesItsSessionAndReadState() throws {
        let row = try decode(
            AttentionItem.self,
            #"""
            {"kind": "prompt", "id": "rp_1", "space": "pro", "title": "Bash: npm test", "ref": "widgets · mac",
             "reason": "plan", "severity": 1, "tone": "attention", "at": "2026-12-12T10:00:00Z", "unread": true,
             "repo": "widgets", "machine": "mac", "needs_answer": true, "version": "plan|2026-12-12T10:00:00Z",
             "seen": false, "muted": true, "session_id": "s_9", "expires_at": "2026-12-12T10:30:00Z",
             "risk": {"level": "normal", "reasons": []}}
            """#)
        #expect(row.kind == .prompt)
        #expect(row.reason == .plan)
        #expect(row.repo == "widgets")
        #expect(row.machine == "mac")
        #expect(row.needsAnswer)
        #expect(row.version == "plan|2026-12-12T10:00:00Z")
        #expect(row.seen == false)
        #expect(row.muted)
        #expect(row.sessionID == "s_9")
        #expect(row.workStatus == .needsYou)
    }

    @Test func aDeploymentRowKeepsItsLink() throws {
        let row = try decode(
            AttentionItem.self,
            #"""
            {"kind": "deployment", "id": "d_4", "space": "pro", "title": "production", "reason": "deploy_waiting",
             "severity": 3, "tone": "attention", "host": "github", "unread": false, "url": "https://github.com/o/r/actions/runs/4",
             "needs_answer": true, "version": "deploy_waiting|", "seen": true, "muted": false}
            """#)
        #expect(row.kind == .deployment)
        #expect(row.reason == .deployWaiting)
        #expect(row.url?.absoluteString == "https://github.com/o/r/actions/runs/4")
        #expect(row.seen == true)
    }

    @Test func anOlderHubsRowsDecodeAsBefore() throws {
        let row = try decode(
            AttentionItem.self,
            #"{"kind": "pr", "id": "p", "space": "pro", "title": "t", "reason": "ci_fix", "severity": 5, "tone": "attention", "unread": true}"#)
        #expect(row.repo == nil)
        #expect(row.needsAnswer == false)
        #expect(row.version == nil)
        #expect(row.seen == nil)
        #expect(row.muted == false)
        #expect(row.sessionID == nil)
        // No read state from the hub: the dot stays "something new on the item".
        #expect(row.isUnread(readSynced: true))
        #expect(row.isUnread(readSynced: false))

        let counts = try decode(OverviewCounts.self, #"{"attention": 3, "pro_attention": 2, "perso_attention": 1}"#)
        #expect(counts.attention == 3)
        #expect(counts.unseen == 0)
        #expect(counts.proUnseen == 0)
        #expect(counts.persoUnseen == 0)
    }

    @Test func anUnknownKindOrReasonFromANewerHubStaysQuiet() throws {
        let row = try decode(
            AttentionItem.self,
            #"{"kind": "hologram", "id": "x", "space": "pro", "title": "t", "reason": "beam_me", "severity": 1, "tone": "attention", "unread": false}"#)
        #expect(row.kind == .unknown)
        #expect(row.reason == .unknown)
    }

    @Test func theDotFollowsWhatWasOpenedOnceTheHubSharesIt() {
        var row = AttentionItem(kind: .pr, itemID: "p", space: .pro, title: "t", reason: .ciFix, tone: .attention, unread: true)
        row.version = "ci_fix|2026-12-12T10:00:00Z"
        row.seen = true
        #expect(row.isUnread(readSynced: true) == false)
        #expect(row.isUnread(readSynced: false))
        row.seen = false
        row.unread = false
        #expect(row.isUnread(readSynced: true))
    }

    @Test func theIconBadgeCountsTheUnreadRowsInItsScope() {
        let counts = OverviewCounts(attention: 5, proAttention: 3, persoAttention: 2, unseen: 3, proUnseen: 2, persoUnseen: 1)
        #expect(counts.iconBadge(.pro, unread: true) == 2)
        #expect(counts.iconBadge(.all, unread: true) == 3)
        #expect(counts.iconBadge(.none, unread: true) == 0)
        // An older hub: every row of "À traiter", as before.
        #expect(counts.iconBadge(.pro, unread: false) == 3)
        #expect(counts.iconBadge(.all, unread: false) == 5)
    }

    @Test func aRegistrationSaysItsBadgeCountsTheUnreadRowsOnlyWhenItDoes() throws {
        let encoder = JSONEncoder()
        let older = try JSONSerialization.jsonObject(
            with: encoder.encode(PushRegistration(apnsToken: "ab12", environment: .sandbox))) as? [String: Any]
        #expect(older?["badge_unread"] == nil)
        let newer = try JSONSerialization.jsonObject(
            with: encoder.encode(PushRegistration(apnsToken: "ab12", environment: .sandbox, badgeUnread: true))) as? [String: Any]
        #expect(newer?["badge_unread"] as? Bool == true)
    }

    @Test func countsCarryTheUnseenRowsPerSpace() throws {
        let counts = try decode(
            OverviewCounts.self,
            #"{"attention": 3, "pro_attention": 2, "perso_attention": 1, "unseen": 2, "pro_unseen": 1, "perso_unseen": 1}"#)
        #expect(counts.unseen == 2)
        #expect(counts.proUnseen == 1)
        #expect(counts.persoUnseen == 1)

        var overview = Overview()
        overview.attention = [
            AttentionItem(kind: .prompt, itemID: "a", space: .pro, title: "a", reason: .prompt, tone: .attention, seen: false),
            AttentionItem(kind: .reminder, itemID: "b", space: .perso, title: "b", reason: .due, tone: .attention, seen: false),
            AttentionItem(kind: .pr, itemID: "c", space: .pro, title: "c", reason: .ciFix, tone: .attention, seen: true),
            AttentionItem(kind: .pr, itemID: "d", space: .pro, title: "d", reason: .ciFix, tone: .attention),
        ]
        #expect(overview.unseen(in: .all) == 2)
        #expect(overview.unseen(in: .pro) == 1)
        #expect(overview.unseen(in: .perso) == 1)
    }

    @Test func seenSendsOnlyVersionedRowsAndAtMostAHundred() {
        let versioned = (0..<120).map {
            AttentionItem(kind: .pr, itemID: "p\($0)", space: .pro, title: "t", reason: .ciFix, tone: .attention, version: "v")
        }
        #expect(SeenRequest(versioned).items.count == 100)
        let old = AttentionItem(kind: .pr, itemID: "p", space: .pro, title: "t", reason: .ciFix, tone: .attention)
        #expect(SeenRequest([old]).items.isEmpty)
        #expect(SeenRequest([versioned[0]]).items == [SeenRequest.Item(kind: "pr", id: "p0", version: "v")])
    }

    @Test func handledIsSentOnlyWhenSetSoAnOlderHubNeverSeesIt() throws {
        let row = AttentionItem(kind: .pr, itemID: "p", space: .pro, title: "t", reason: .reviewRequested, tone: .attention, version: "v")
        let plain = String(decoding: try JSONEncoder().encode(SeenRequest([row])), as: UTF8.self)
        #expect(!plain.contains("handled"))
        let handled = String(decoding: try JSONEncoder().encode(SeenRequest([row], handled: true)), as: UTF8.self)
        #expect(handled.contains("\"handled\":true"))
    }

    @Test func theHubListsHandledOnlyWithNeedsYou() throws {
        let both = try decode(HubAbout.self, #"{"version": "1", "features": ["needs_you", "needs_you_handled"]}"#)
        #expect(both.listsNeedsYouHandled)
        let older = try decode(HubAbout.self, #"{"version": "1", "features": ["needs_you"]}"#)
        #expect(!older.listsNeedsYouHandled)
    }

    @Test func settingsDecodeLeniently() throws {
        let settings = try decode(
            NeedsYouSettings.self,
            #"""
            {"muted_repos": ["widgets"], "muted_machines": ["PC"], "sounds": {"pr_attention": "none", "session_prompt": "default"},
             "sound_choices": ["default", "none"]}
            """#)
        #expect(settings.mutes(repo: "Widgets"))
        #expect(settings.mutes(machine: "pc"))
        #expect(!settings.mutes(repo: nil))
        #expect(settings.sound(for: .prAttention) == .none)
        #expect(settings.sound(for: .sessionPrompt) == .default)
        #expect(settings.sound(for: .runFailed) == .default)
        #expect(settings.soundChoices == [.default, .none])

        let empty = try decode(NeedsYouSettings.self, "{}")
        #expect(empty.mutedRepos.isEmpty)
        #expect(empty.soundChoices == NotificationSound.allCases)
        // A sound a newer hub adds reads as the system's.
        #expect(try decode([String: NotificationSound].self, #"{"x": "chime"}"#)["x"] == .default)
    }

    @Test func mutingAddsOnceAndUnmutingRemovesWhateverTheCase() {
        let settings = NeedsYouSettings(mutedRepos: ["lineup"])
        let muted = settings.muting(repo: "widgets", true).muting(repo: "Widgets", true)
        #expect(muted.mutedRepos == ["lineup", "Widgets"])
        #expect(muted.muting(repo: "WIDGETS", false).mutedRepos == ["lineup"])
        #expect(settings.muting(machine: "mac", true).mutedMachines == ["mac"])
    }

    @Test func eachNewReasonHasItsWords() {
        for reason in [AttentionReason.prompt, .question, .plan, .deployWaiting] {
            let item = AttentionItem(kind: .prompt, itemID: "x", space: .pro, title: "t", reason: reason, tone: .attention)
            #expect(!item.phrases.isEmpty, "\(reason)")
            #expect(item.phrases.allSatisfy { !$0.hasPrefix("today.") }, "\(reason)")
        }
        #expect(!AttentionKind.prompt.noun.hasPrefix("today."))
        #expect(!AttentionKind.deployment.noun.hasPrefix("today."))
    }

    @Test func aChatThatNeedsTheUserIsARowOfItsOwn() throws {
        let row = try decode(
            AttentionItem.self,
            #"""
            {"kind": "channel", "id": "whatsapp", "space": "perso", "title": "WhatsApp", "ref": null,
             "reason": "channel_stuck", "severity": 3, "tone": "attention", "at": "2026-12-14T09:00:00Z",
             "unread": false, "needs_answer": false, "version": "channel_stuck|2026-12-14T09:00:00Z",
             "seen": false, "muted": false, "channel": "whatsapp", "restarts": 4}
            """#)
        #expect(row.kind == .channel)
        #expect(row.reason == .channelStuck)
        #expect(row.workStatus == .needsYou)
        #expect(!row.needsAnswer)
        // Every hub that sends it shows it: no feature to check.
        #expect(HubFeature(attention: row) == nil)
        for reason in [AttentionReason.channelStuck, .channelRelink, .channelFailed] {
            let item = AttentionItem(kind: .channel, itemID: "whatsapp", space: .perso, title: "WhatsApp", reason: reason, tone: .attention)
            #expect(!item.phrases.isEmpty, "\(reason)")
            #expect(item.phrases.allSatisfy { !$0.hasPrefix("today.") }, "\(reason)")
        }
        #expect(!AttentionKind.channel.noun.hasPrefix("today."))
    }

    @Test func promptsBelongToTalkingToSessions() {
        let prompt = AttentionItem(kind: .prompt, itemID: "x", space: .pro, title: "t", reason: .prompt, tone: .attention)
        let deployment = AttentionItem(kind: .deployment, itemID: "d", space: .pro, title: "t", reason: .deployWaiting, tone: .attention)
        #expect(HubFeature(attention: prompt) == .sessionsRemote)
        #expect(HubFeature(attention: deployment) == .devDeployments)
        #expect(HubAbout(features: ["needs_you"]).listsNeedsYou)
        #expect(!HubAbout(features: ["dev"]).listsNeedsYou)
        #expect(!HubAbout().listsNeedsYou)
    }
}
