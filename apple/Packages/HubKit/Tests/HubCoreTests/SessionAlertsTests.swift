import Foundation
import Testing
@testable import HubCore

@Suite("A device's rules for the pushes of sessions (hub-api.md §11.3)")
struct SessionAlertsTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    @Test("A row of the hub gives the device and its five switches")
    func decoding() throws {
        let list = try decode(
            SessionAlertsList.self,
            #"""
            {"devices": [{"id": "d_1", "name": "iPhone", "platform": "ios", "machine": null, "is_me": true,
              "needs_you": true, "done": false, "failed": true, "only_away": true, "skip_viewed": false}]}
            """#)
        let device = try #require(list.devices.first)
        #expect(device.isMe && device.name == "iPhone" && device.machine == nil)
        #expect(device.rules == SessionAlertRules(needsYou: true, done: false, failed: true, onlyAway: true, skipViewed: false))
    }

    @Test("A missing or odd switch keeps the hub's default, an unreadable device is left out")
    func lenient() throws {
        let list = try decode(
            SessionAlertsList.self,
            #"""
            {"devices": [{"id": "d_1", "name": "Mac", "done": "no", "future_rule": 3},
                         {"name": "no id"},
                         {"id": "d_2", "name": "iPad", "only_away": true}]}
            """#)
        #expect(list.devices.map(\.id) == ["d_1", "d_2"])
        #expect(list.devices[0].rules == .standard)
        #expect(list.devices[1].rules.onlyAway && list.devices[1].rules.done)
    }

    @Test("The defaults are the hub's: everything on, only when away off")
    func defaults() {
        let rules = SessionAlertRules.standard
        #expect(rules.needsYou && rules.done && rules.failed && rules.skipViewed && !rules.onlyAway)
    }

    @Test("An update sends the switches changed and no other")
    func update() throws {
        let data = try JSONEncoder().encode(SessionAlertsUpdate(done: false, onlyAway: true))
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Bool])
        #expect(body == ["done": false, "only_away": true])
    }

    @Test("The feature is named sessions_alerts")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_alerts") == .sessionsAlerts)
    }

    @Test("The three pushes of an ended turn are known kinds that open the session")
    func kinds() {
        for (name, kind) in [("session.done", PushKind.sessionDone), ("session.failed", .sessionFailed), ("session.stopped", .sessionStopped)] {
            #expect(PushKind(rawValue: name) == kind)
            #expect(kind.attentionKind == .unknown)
        }
        #expect(PushKind(rawValue: "session.later") == nil)
    }
}
