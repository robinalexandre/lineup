import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A session's dev servers (hub-api.md §8.15)")
struct DevServersTests {
    @Test("The routes name the session and the port; a stop carries the confirmation")
    func routes() throws {
        #expect(Routes.Sessions.devServers("s 1").routeDescription == "GET /sessions/s%201/dev-servers")
        let stop = Routes.Sessions.stopDevServer("s1", port: 3000)
        #expect(stop.routeDescription == "POST /sessions/s1/dev-servers/3000/stop")
        let body = try #require(stop.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["confirmed"] as? Bool == true)
    }

    @Test("The answer reads, a server of another shape is skipped, and only a web address opens")
    func answer() throws {
        let json = #"""
            {"machine": "mac", "host": "mac.local", "something_new": 1, "servers": [
              {"port": 3000, "process": "node", "bind": "all", "url": "http://mac.local:3000/docs",
               "open_blocked": null, "stop": {"state": "sent", "code": null}},
              {"port": 4000, "bind": "local", "url": null, "open_blocked": "local_only"},
              {"port": 5000, "url": "file:///etc/passwd"},
              {"title": "no port"}
            ]}
            """#
        let found = try HubJSON.decode(SessionDevServers.self, from: Data(json.utf8))
        #expect(found.servers.map(\.port) == [3000, 4000, 5000])
        #expect(found.servers[0].url?.absoluteString == "http://mac.local:3000/docs")
        #expect(found.servers[0].process == "node")
        #expect(found.servers[0].isStopping && !found.servers[1].isStopping)
        #expect(found.servers[1].url == nil && found.servers[1].openBlocked == "local_only")
        #expect(found.servers[2].url == nil)
        #expect(try HubJSON.decode(SessionDevServers.self, from: Data("{}".utf8)).servers.isEmpty)
    }

    @Test("A hub that lists the feature is told apart from one that does not")
    func feature() throws {
        #expect(HubFeature(rawValue: "sessions_dev_servers") == .sessionsDevServers)
    }
}
