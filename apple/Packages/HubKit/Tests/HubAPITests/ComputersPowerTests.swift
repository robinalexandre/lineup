import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Computers in Réglages › Appareils: state, wake and sleep (§8.9)")
struct ComputersPowerTests {
    @Test("A computer reads its state, last seen, wake and sleep; an older hub's has none of them")
    func computerFields() throws {
        let json = #"""
            {"computers": [
              {"machine": "mac", "os": "macos", "observed_at": "2026-12-13T10:00:00Z", "warnings": [], "running": false,
               "state": "asleep", "last_seen_at": "2026-12-13T10:01:00Z", "runner_online": false, "wake": true, "sleep": "on"},
              {"machine": "pc", "os": "windows", "warnings": [], "running": false, "wake": "yes", "sleep": "later"},
              {"machine": "old", "os": "linux", "warnings": [], "running": true}]}
            """#
        let computers = try HubJSON.decode(ComputersStatus.self, from: Data(json.utf8)).computers
        #expect(computers.map(\.machine) == ["mac", "pc", "old"])
        let mac = computers[0]
        #expect(mac.state == "asleep" && mac.runnerOnline == false && mac.wake && mac.sleep == "on")
        #expect(mac.lastSeenAt != nil)
        #expect(!computers[1].wake && computers[1].sleep == nil)
        let old = computers[2]
        #expect(old.state == nil && old.lastSeenAt == nil && old.runnerOnline == nil && !old.wake && old.sleep == nil)
    }

    @Test("A computer says whether it stays awake while a session runs; no runner, an odd word or an older hub says nothing")
    func awakeSwitch() throws {
        let json = #"""
            {"computers": [
              {"machine": "mac", "os": "macos", "warnings": [], "running": false, "awake": "on"},
              {"machine": "pc", "os": "windows", "warnings": [], "running": false, "awake": "off"},
              {"machine": "odd", "os": "linux", "warnings": [], "running": false, "awake": "maybe"},
              {"machine": "old", "os": "linux", "warnings": [], "running": true}]}
            """#
        let computers = try HubJSON.decode(ComputersStatus.self, from: Data(json.utf8)).computers
        #expect(computers.map(\.awake) == ["on", "off", nil, nil])
    }

    @Test("A sleep request reads its state and why; a later state stays as named")
    func sleepRequest() throws {
        let json = #"""
            {"sleep": {"id": "sl_0123456789abcdef", "machine": "mac", "confirmed": true, "state": "refused",
                       "detail": "Sleep is off on mac: run session_remote.py sleep allow there.",
                       "created_at": "2026-12-13T10:00:00Z", "ended_at": "2026-12-13T10:00:01Z"}}
            """#
        let request = try #require(try HubJSON.decode(SleepAnswer.self, from: Data(json.utf8)).sleep)
        #expect(request.id == "sl_0123456789abcdef" && request.confirmed && request.state == "refused")
        #expect(request.detail?.contains("sleep allow") == true && request.endedAt != nil)
        #expect(try HubJSON.decode(SleepAnswer.self, from: Data(#"{"sleep": null}"#.utf8)).sleep == nil)
        let later = try HubJSON.decode(SleepAnswer.self, from: Data(#"{"sleep": {"id": "sl_1", "state": "dozing"}}"#.utf8))
        #expect(later.sleep?.state == "dozing")
    }

    @Test("A wake says whether the computer answered")
    func wakeResult() throws {
        let result = try HubJSON.decode(WakeResult.self, from: Data(#"{"machine": "mac", "outcome": "silent", "minutes": 15}"#.utf8))
        #expect(result == WakeResult(machine: "mac", outcome: "silent", minutes: 15))
    }

    @Test("The routes: one computer, wake with a long wait, sleep with the user's confirmation, the latest sleep")
    func routes() {
        #expect(Routes.Sessions.computer("mac").routeDescription == "GET /sessions/computers/mac")
        let wake = Routes.Sessions.wake("mac", minutes: 5)
        #expect(wake.routeDescription == "POST /sessions/computers/mac/wake")
        #expect(wake.timeout >= .seconds(90))
        #expect(bodyObject(wake.body)["minutes"] as? Int == 5)
        let sleep = Routes.Sessions.sleep("mac", confirmed: true)
        #expect(sleep.routeDescription == "POST /sessions/computers/mac/sleep")
        #expect(bodyObject(sleep.body) as NSDictionary == ["confirmed": true] as NSDictionary)
        #expect(Routes.Sessions.lastSleep("mac").routeDescription == "GET /sessions/computers/mac/sleep")
    }

    @Test("Only a hub that lists computers_power offers wake and sleep")
    func feature() {
        #expect(HubAbout(features: ["sessions", "computers_status", "computers_power"]).powersComputers)
        #expect(!HubAbout(features: ["sessions", "computers_status"]).powersComputers)
        #expect(!HubAbout().powersComputers)
    }
}
