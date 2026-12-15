import Foundation
import Testing

@testable import HubCore

@Suite("Settings › Devices, one list")
struct DeviceRowTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func device(
        _ id: String, _ kind: DeviceKind, _ machine: String? = nil, platform: DevicePlatform = .macos, name: String? = nil,
        seen minutes: Double = 5, me: Bool = false, revoked: Bool = false
    ) -> Device {
        Device(
            id: id, name: name ?? id, kind: kind, platform: platform, machine: machine, createdAt: now.addingTimeInterval(-86_400),
            lastSeenAt: now.addingTimeInterval(-minutes * 60), revokedAt: revoked ? now : nil, isMe: me)
    }

    private func status(_ machine: String, os: String = "macos", seen minutes: Double = 3, awake: String? = nil) -> ComputerStatus {
        ComputerStatus(
            machine: machine, os: os, observedAt: now.addingTimeInterval(-minutes * 60), lastSeenAt: now.addingTimeInterval(-minutes * 60),
            awake: awake)
    }

    @Test("A computer and the app whose machine is its name are one row with all they do")
    func linked() {
        let rows = DeviceRow.rows(
            statuses: [status("mac", awake: "on")],
            devices: [device("app", .app, "mac", name: "Sam’s Mac"), device("u", .uploader, "mac"), device("r", .runner, "mac")])
        #expect(rows.count == 1)
        #expect(rows[0].id == "computer:mac" && rows[0].name == "mac" && rows[0].kind == .laptop)
        #expect(rows[0].capabilities == [.app, .runs, .uploads, .awake])
        #expect(rows[0].app?.id == "app")
    }

    @Test("A name alone never links: an app called like a computer, with no machine, stays apart")
    func neverByName() {
        let rows = DeviceRow.rows(statuses: [status("mac")], devices: [device("a", .app, nil, name: "mac")])
        #expect(Set(rows.map(\.id)) == ["computer:mac", "app:a"])
        #expect(rows.first { $0.id == "computer:mac" }?.capabilities == [])
        #expect(rows.first { $0.id == "app:a" }?.capabilities == [.app])
    }

    @Test("Another computer's app, a phone and a Windows computer keep their own rows and icons")
    func apart() {
        let rows = DeviceRow.rows(
            statuses: [status("mac"), status("tower", os: "windows")],
            devices: [device("phone", .app, platform: .ios), device("other", .app, "elsewhere"), device("u", .uploader, "tower", platform: .windows)])
        #expect(Set(rows.map(\.id)) == ["computer:mac", "computer:tower", "app:phone", "app:other"])
        #expect(rows.first { $0.id == "app:phone" }?.kind == .phone)
        #expect(rows.first { $0.id == "computer:tower" }?.kind == .desktop)
        #expect(rows.first { $0.id == "computer:tower" }?.capabilities == [.uploads])
    }

    @Test("Two apps claiming one computer: the one seen last is linked, the other stays a row")
    func twoClaims() {
        let rows = DeviceRow.rows(
            statuses: [status("mac")],
            devices: [device("old", .app, "mac", seen: 90), device("new", .app, "mac", seen: 2)])
        #expect(rows.first { $0.id == "computer:mac" }?.app?.id == "new")
        #expect(rows.contains { $0.id == "app:old" })
    }

    @Test("This device first, then the last seen; a merged row counts its newest sign of life")
    func order() {
        let rows = DeviceRow.rows(
            statuses: [status("mac", seen: 120), status("tower", seen: 30)],
            devices: [
                device("me", .app, platform: .ios, seen: 300, me: true), device("phone", .app, platform: .ios, seen: 1),
                device("macapp", .app, "mac", seen: 10),
            ])
        #expect(rows.map(\.id) == ["app:me", "app:phone", "computer:mac", "computer:tower"])
        #expect(rows[2].lastSeen == now.addingTimeInterval(-600))
        #expect(rows[0].isMe)
    }

    @Test("Without a status (an older hub) the paired devices still make the rows; the revoked make none")
    func withoutStatus() {
        let rows = DeviceRow.rows(
            statuses: [],
            devices: [device("u", .uploader, "mac"), device("gone", .app, "mac", revoked: true), device("p", .app, platform: .ios)])
        #expect(Set(rows.map(\.id)) == ["computer:mac", "app:p"])
        #expect(rows.first { $0.id == "computer:mac" }?.capabilities == [.uploads])
    }

    @Test("Revoking the linked app can take the apps it paired, never this device")
    func cascade() {
        let mac = device("mac", .app, "mac")
        var child = device("child", .app, platform: .ios)
        child.pairedBy = "mac"
        var mine = device("mine", .app, platform: .ios, me: true)
        mine.pairedBy = "mac"
        var other = device("other", .app, platform: .ios)
        other.pairedBy = "agent"
        #expect(DeviceRow.paired(by: mac, among: [mac, child, mine, other]).map(\.id) == ["child"])
        #expect(DeviceRow.paired(by: child, among: [mac, child, mine, other]).isEmpty)
    }

    @Test("Kept awake shows only when the computer says on")
    func awake() {
        let off = DeviceRow.rows(statuses: [status("mac", awake: "off"), status("pc", awake: nil)], devices: [])
        #expect(off.allSatisfy { !$0.capabilities.contains(.awake) })
    }

    @Test("Setting up this Mac sends this_device, and nothing else sends it")
    func setupBody() throws {
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ComputerSetupBody(machine: "mac", drive: false))) as? [String: Any]
        #expect(plain?["this_device"] == nil)
        let here = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ComputerSetupBody(machine: "mac", drive: true, folder: "~/dev", thisDevice: true))) as? [String: Any]
        #expect(here?["this_device"] as? Bool == true && here?["machine"] as? String == "mac" && here?["folder"] as? String == "~/dev")
        let back = try JSONDecoder().decode(ComputerSetupBody.self, from: Data(#"{"machine":"mac","drive":false}"#.utf8))
        #expect(!back.thisDevice)
    }
}
