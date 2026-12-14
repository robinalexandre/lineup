import Foundation
import HubCore
import Testing
@testable import HubAPI

@Suite("The mock keeps each device's rules for the pushes of sessions (hub-api.md §11.3)")
struct MockSessionAlertsTests {
    @Test("The devices that get pushes are listed, this one marked")
    func list() async throws {
        let mock = MockHubClient(options: MockOptions())
        let list = try await mock.send(Routes.Sessions.alerts())
        #expect(list.devices.count == 2)
        let me = try #require(list.devices.first { $0.isMe })
        #expect(me.rules == .standard)
    }

    @Test("A change sets the switches named and keeps the others")
    func update() async throws {
        let mock = MockHubClient(options: MockOptions())
        let me = try #require(try await mock.send(Routes.Sessions.alerts()).devices.first { $0.isMe })
        let answer = try await mock.send(Routes.Sessions.updateAlerts(me.id, SessionAlertsUpdate(done: false, onlyAway: true)))
        #expect(!answer.device.rules.done && answer.device.rules.onlyAway)
        #expect(answer.device.rules.failed && answer.device.rules.skipViewed)
        let after = try await mock.send(Routes.Sessions.alerts())
        #expect(after.devices.first { $0.id == me.id }?.rules == answer.device.rules)
        #expect(after.devices.first { !$0.isMe }?.rules == .standard)
    }

    @Test("A device without pushes is not found")
    func unknown() async throws {
        let mock = MockHubClient(options: MockOptions())
        await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.Sessions.updateAlerts("d_nobody", SessionAlertsUpdate(done: false)))
        }
    }
}
