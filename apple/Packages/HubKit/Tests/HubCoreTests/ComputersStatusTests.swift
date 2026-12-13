import Foundation
import HubCore
import Testing

// Each computer's battery, CPU, memory, disk and uptime (docs/hub-api.md §8.9).

private let gib: Int64 = 1 << 30

@Test func aComputerReadsEveryFigureItsHubSent() throws {
    let body = """
        {"computers": [{"machine": "mac", "os": "macos", "observed_at": "2026-12-13T10:00:00Z",
                        "battery": {"percent": 87, "charging": false, "plugged": false},
                        "cpu": {"percent": 23.5, "cores": 8},
                        "memory": {"total": \(16 * gib), "available": \(6 * gib)},
                        "disk": {"total": \(500 * gib), "free": \(212 * gib)},
                        "uptime_seconds": 259200, "warnings": ["disk_low", "something_new"], "running": true}]}
        """
    let computer = try #require(try HubJSON.decode(ComputersStatus.self, from: Data(body.utf8)).computers.first)
    #expect(computer.battery == .init(percent: 87))
    #expect(computer.cpu == .init(percent: 23.5, cores: 8))
    #expect(computer.memory == .init(total: 16 * gib, free: 6 * gib), "memory's available is read as what is free")
    #expect(computer.disk == .init(total: 500 * gib, free: 212 * gib))
    #expect(computer.uptimeSeconds == 259_200)
    #expect(computer.running)
    #expect(computer.knownWarnings == [.diskLow], "a warning a newer hub adds has no words and is left out")
    #expect(computer.memoryUsedPercent == 62.5)
}

@Test func anUnknownFigureStaysNilNeverZero() throws {
    let body = #"{"computers": [{"machine": "tower", "battery": null, "cpu": null, "uptime_seconds": null}]}"#
    let computer = try #require(try HubJSON.decode(ComputersStatus.self, from: Data(body.utf8)).computers.first)
    #expect(computer.battery == nil && computer.cpu == nil && computer.memory == nil && computer.disk == nil)
    #expect(computer.uptimeSeconds == nil)
    #expect(computer.memoryUsedPercent == nil && computer.diskUsedPercent == nil)
    #expect(computer.warnings.isEmpty && !computer.running)
}

@Test func aMalformedFigureOrComputerIsDroppedNotTheAnswer() throws {
    let body = """
        {"computers": [{"machine": "mac", "battery": {"percent": "full"}, "cpu": {"percent": 5, "cores": 2},
                        "disk": {"total": 0}, "observed_at": "yesterday"},
                       {"os": "linux"}]}
        """
    let read = try HubJSON.decode(ComputersStatus.self, from: Data(body.utf8))
    #expect(read.computers.map(\.machine) == ["mac"])
    #expect(read.computers[0].battery == nil)
    #expect(read.computers[0].cpu?.cores == 2)
    #expect(read.computers[0].disk == nil)
    #expect(read.computers[0].observedAt == nil)
}

@Test func anOlderHubAnswersNothing() throws {
    #expect(try HubJSON.decode(ComputersStatus.self, from: Data("{}".utf8)).computers.isEmpty)
}

@Test func theShareOfADiskInUseNeverLeavesZeroToAHundred() {
    #expect(ComputerStatus(machine: "a", disk: .init(total: 100, free: 4)).diskUsedPercent == 96)
    #expect(ComputerStatus(machine: "a", disk: .init(total: 100, free: 500)).diskUsedPercent == 0)
    #expect(ComputerStatus(machine: "a", disk: .init(total: 0, free: 0)).diskUsedPercent == nil)
}

@Test func theComputersRouteBelongsToItsFeature() {
    #expect(HubFeature(rootPath: "/sessions/computers") == .computersStatus)
    #expect(HubFeature.computersStatus.rawValue == "computers_status")
}
