import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Adding a computer with one code and one command (§8.11)")
struct ComputerSetupTests {
    @Test("The answer reads the code, its expiry and the hub's line; a later field is skipped")
    func decoding() throws {
        let json = #"""
            {"code": "ABCDE-FGHJK", "expires_at": "2026-12-14T10:10:00Z", "machine": "laptop", "drive": true,
             "folder": "~/dev", "command": "curl -fsSL https://hub.example.com/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK",
             "update_command": "curl -fsSL https://hub.example.com/hub/v1/computers/install.sh | sh", "later": 1}
            """#
        let setup = try HubJSON.decode(ComputerSetupCode.self, from: Data(json.utf8))
        #expect(setup.code == "ABCDE-FGHJK" && setup.machine == "laptop" && setup.drive && setup.folder == "~/dev")
        #expect(setup.command.hasSuffix("| sh -s -- ABCDE-FGHJK"))
        #expect(setup.updateCommand?.hasSuffix("| sh") == true)
        let bare = #"{"code": "A", "expires_at": "2026-12-14T10:10:00Z", "machine": "mac", "drive": false, "command": "x"}"#
        let minimal = try HubJSON.decode(ComputerSetupCode.self, from: Data(bare.utf8))
        #expect(minimal.folder == nil && minimal.updateCommand == nil)
    }

    @Test("The route is a POST with the name, whether the app drives it, and the folder")
    func route() {
        let endpoint = Routes.Computers.setup(ComputerSetupBody(machine: "laptop", drive: true, folder: "~/dev"))
        #expect(endpoint.routeDescription == "POST /computers/setup")
        #expect(endpoint.requiresAuth)
        let body = bodyObject(endpoint.body)
        #expect(body["machine"] as? String == "laptop" && body["drive"] as? Bool == true && body["folder"] as? String == "~/dev")
    }

    @Test("A new code lets Lineup drive the sessions by default, with the folder typed there")
    func drivesByDefault() {
        #expect(ComputerSetup.drivesByDefault)
        #expect(ComputerSetup.folder("  ~/dev \n", drive: ComputerSetup.drivesByDefault) == "~/dev")
        #expect(ComputerSetup.folder("   ", drive: true) == nil)
        #expect(ComputerSetup.folder("~/dev", drive: false) == nil)
    }

    @Test("A computer's name follows the hub's rule; one is made from a Mac's name")
    func names() {
        #expect(ComputerSetup.isValidMachine("mac") && ComputerSetup.isValidMachine("work-laptop.2"))
        #expect(!ComputerSetup.isValidMachine("") && !ComputerSetup.isValidMachine("Mac"))
        #expect(!ComputerSetup.isValidMachine("-mac") && !ComputerSetup.isValidMachine(String(repeating: "a", count: 41)))
        #expect(ComputerSetup.machineName(from: "Jo’s MacBook Air") == "jos-macbook-air")
        #expect(ComputerSetup.machineName(from: "Mac de Léa") == "mac-de-lea")
        #expect(ComputerSetup.machineName(from: "  ") == nil)
        #expect(ComputerSetup.machineName(from: String(repeating: "x", count: 60))?.count == 40)
    }

    @Test("Only a hub that lists computers_setup offers Add a computer")
    func feature() {
        #expect(HubAbout(features: ["sessions", "computers_status", "computers_setup"]).setsUpComputers)
        #expect(!HubAbout(features: ["sessions", "computers_status", "computers_power"]).setsUpComputers)
        #expect(!HubAbout().setsUpComputers)
    }

    @Test("A computer shows once, from its status and its paired devices together")
    func entries() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        func device(_ id: String, _ kind: DeviceKind, _ machine: String?, name: String = "x", revoked: Bool = false) -> Device {
            Device(
                id: id, name: name, kind: kind, platform: .macos, machine: machine, createdAt: at, lastSeenAt: at,
                revokedAt: revoked ? at : nil)
        }
        let devices = [
            device("a", .app, "mac"), device("u1", .uploader, "mac"), device("r1", .runner, "mac"),
            device("u2", .uploader, "pc"), device("r2", .runner, "old", revoked: true), device("u3", .uploader, nil, name: "box"),
        ]
        let statuses = [ComputerStatus(machine: "work", os: "linux", runnerVersion: "1.0"), ComputerStatus(machine: "mac", os: "macos")]
        let entries = ComputerEntry.entries(statuses: statuses, devices: devices)
        #expect(entries.map(\.machine) == ["work", "mac", "box", "pc"])
        let mac = entries[1]
        #expect(mac.sends && mac.driven && mac.uploaders.map(\.id) == ["u1"] && mac.runners.map(\.id) == ["r1"])
        #expect(!entries[0].sends && entries[0].driven)
        #expect(entries[3].sends && !entries[3].driven)
        #expect(mac.arrived(since: at, drive: true) && !mac.arrived(since: at.addingTimeInterval(120), drive: false))
        #expect(!entries[3].arrived(since: at, drive: true) && entries[3].arrived(since: at, drive: false))
    }

    @Test("The demo hub answers with a line and the computer shows up")
    func demo() async throws {
        let mock = fixedMock()
        let setup = try await mock.send(Routes.Computers.setup(ComputerSetupBody(machine: "laptop", drive: true, folder: "~/dev")))
        #expect(setup.command.contains("install.sh | sh -s -- ") && setup.drive)
        let devices = try await mock.send(Routes.Devices.list()).devices.filter { $0.machine == "laptop" }
        #expect(Set(devices.map(\.kind)) == [.uploader, .runner])
        await #expect(throws: APIError.self) {
            try await mock.send(Routes.Computers.setup(ComputerSetupBody(machine: "Not valid", drive: false)))
        }
    }

    @Test("Setting up this device's computer gives the app the computer's name; a plain setup does not")
    func linksThisDevice() async throws {
        let mock = fixedMock()
        _ = try await mock.send(Routes.Computers.setup(ComputerSetupBody(machine: "laptop", drive: false)))
        var me = try await mock.send(Routes.Devices.list()).devices.first(where: \.isMe)
        #expect(me?.machine == nil)
        _ = try await mock.send(Routes.Computers.setup(ComputerSetupBody(machine: "laptop", drive: false, thisDevice: true)))
        me = try await mock.send(Routes.Devices.list()).devices.first(where: \.isMe)
        #expect(me?.machine == "laptop")
    }
}
