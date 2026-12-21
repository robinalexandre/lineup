import AVFoundation
import CoreTransferable
import Foundation
import HubCore
import UniformTypeIdentifiers

/// A picked file or video as the hub takes it. The sound is converted here to 16-bit mono WAV, the
/// one format every hub reads by itself, and a video's pictures never leave the device.
enum AnimalAudio {
    enum Problem: Error {
        case unreadable
        case tooLarge
    }

    /// The hub's own rate and the most it listens to (`animal_translation.py`).
    static let rate = 16_000
    static let maxSeconds: TimeInterval = 60

    @concurrent static func sound(at url: URL, name: String?) async throws(Problem) -> AnimalSound {
        if let pcm = await pcm(of: url) {
            return AnimalSound(data: AnimalSound.wav(pcm: pcm, rate: rate), mimetype: "audio/wav", name: name)
        }
        // A format Apple does not read (Ogg): sent as it is, for a hub that has a decoder.
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .audio) else { throw .unreadable }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= AnimalSound.maxBytes else { throw .tooLarge }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { throw .unreadable }
        return AnimalSound(data: data, mimetype: type.preferredMIMEType ?? "application/octet-stream", name: name)
    }

    @concurrent private static func pcm(of url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        guard reader.startReading() else { return nil }
        var pcm = Data()
        while let sample = output.copyNextSampleBuffer() {
            if let bytes = try? sample.dataBuffer?.dataBytes() { pcm.append(bytes) }
        }
        return reader.status == .completed && !pcm.isEmpty ? pcm : nil
    }
}

/// A video of the photo library, copied where the app can read its sound; the caller removes it.
struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let ending = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appending(path: "lineup-animal-\(UUID().uuidString).\(ending)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}
