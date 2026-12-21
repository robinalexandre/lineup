import AVFoundation
import HubAPI
import HubCore
import HubDesign
import SwiftUI
import XCTest

@testable import Lineup

/// Traduction animale on Mac (hub-api.md §40): the screen in the shell, the sheet that adds sounds,
/// where the row shows, and the conversion of a picked file.
@MainActor
final class AnimalTranslationSnapshots: XCTestCase {
    override func setUp() async throws {
        if case .fixed(let now) = MockOptions.fixed.clock { HubClock.pin(at: now) }
    }

    override func tearDown() async throws {
        HubClock.reset()
    }

    func testTheScreenInTheShell() throws {
        try snapshotScreen(.animalTranslation, named: "animal")
    }

    func testTheSheets() throws {
        for mode in [AnimalSoundSheet.Mode.add, .interpret] {
            try snapshotView(
                AnimalSoundSheet(mode: mode).lineupEnvironment(.preview()), named: "animal-\(mode.rawValue)",
                size: CGSize(width: 520, height: 600))
        }
    }

    func testTheRowShowsOnlyWhereTheHubListsTheFeature() {
        XCTAssertEqual(Place.parent(of: .animalTranslation), .animalTranslation)
        XCTAssertTrue(Place.persoHub.contains(.animalTranslation) && Place.persoSidebar.contains(.animalTranslation))
        XCTAssertEqual(LaunchOptions.from(arguments: ["-HubTab", "animal"]).link, .route(.animalTranslation))
        XCTAssertNil(DeepLink.url(for: .animalTranslation))

        let capabilities = HubCapabilities(defaults: nil)
        XCTAssertFalse(capabilities.offers(Place.animalTranslation), "a hub that said nothing yet")
        capabilities.update(HubAbout())
        XCTAssertFalse(capabilities.offers(Place.animalTranslation), "a hub that lists no features")
        capabilities.update(HubAbout(features: ["guides"]))
        XCTAssertFalse(capabilities.offers(Place.animalTranslation))
        capabilities.update(HubAbout(features: ["guides", "animal_translation"]))
        XCTAssertTrue(capabilities.offers(Place.animalTranslation))
    }

    func testAFileIsSentAsMonoWAVOfAtMostAMinute() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "animal-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.writeTone(to: url, seconds: 70)

        let sound = try await AnimalAudio.sound(at: url, name: "tone.m4a")
        XCTAssertEqual(sound.mimetype, "audio/wav")
        XCTAssertEqual(sound.name, "tone.m4a")
        let seconds = Double(sound.data.count - 44) / Double(AnimalAudio.rate * 2)
        XCTAssertEqual(seconds, 60, accuracy: 0.2)
        let player = try AVAudioPlayer(data: sound.data)
        XCTAssertEqual(player.format.sampleRate, 16_000)
        XCTAssertEqual(player.format.channelCount, 1)
    }

    func testAFileThatIsNoSoundIsRefused() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "animal-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not a sound".utf8).write(to: url)
        do {
            _ = try await AnimalAudio.sound(at: url, name: "note.txt")
            XCTFail("a text file was read as a sound")
        } catch {
            XCTAssertEqual(error, .unreadable)
        }
    }

    /// Stereo at 44.1 kHz, as a phone's video has it.
    private static func writeTone(to url: URL, seconds: Int) throws {
        let rate = 44_100.0
        let file = try AVAudioFile(
            forWriting: url,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(rate)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            let samples = try XCTUnwrap(buffer.floatChannelData)[channel]
            for frame in 0..<Int(buffer.frameLength) { samples[frame] = Float(sin(Double(frame) * 2 * .pi * 600 / rate)) * 0.4 }
        }
        for _ in 0..<seconds { try file.write(from: buffer) }
    }
}
