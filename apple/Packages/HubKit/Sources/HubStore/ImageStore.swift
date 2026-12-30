import CryptoKit
import Foundation
import HubAPI
import HubCore

/// Guide images, meal photos, the assistant's face and the pictures of fiches (ARCHITECTURE §6):
/// fetched once with the bearer token, kept in the cache by their content-hash name, served from
/// there afterwards. `AsyncImage` cannot send the header, so `HubImage` asks this store.
public actor ImageStore {
    public enum Kind: Sendable, Hashable {
        case guide
        case mealPhoto
        /// A picture of the chat, `<sha256>.<ext>` (`ChatFile.imageCacheName`), read from
        /// `/chat/files/<sha256>`.
        case chatFile
        /// A picture of the assistant's face, `<sha256>.jpg` (`FaceVersion.image`).
        case assistantFace
    }

    private let cache: CacheStore
    private let client: any HubClientProtocol
    private var inFlight: [String: Task<Data, any Error>] = [:]

    public init(cache: CacheStore, client: any HubClientProtocol) {
        self.cache = cache
        self.client = client
    }

    /// `name` as the API holds it: `images/<sha256>.<ext>` for a guide, `<sha256>.jpg` for a meal.
    public func data(for name: String, kind: Kind) async throws -> Data {
        let file = name.hasPrefix("images/") ? String(name.dropFirst("images/".count)) : name
        guard CacheStore.isImageName(file) else { throw CacheError.badImageName }
        let endpoint: Endpoint<Data> =
            switch kind {
            case .guide: Routes.Images.guide(file)
            case .mealPhoto: Routes.Images.mealPhoto(file)
            case .chatFile: Routes.Chat.file(String(file.prefix { $0 != "." }))
            case .assistantFace: Routes.Identity.face(file)
            }
        return try await stored(file, from: endpoint)
    }

    /// A picture of a fiche (`docs/hub-api.md` §14.7), kept under a name made from the fiche,
    /// its number and its revision: a changed picture has another name.
    public func data(for media: KBMedia, note: String) async throws -> Data {
        try await stored(Self.cacheName(for: media, note: note), from: Routes.Knowledge.media(media, note: note))
    }

    /// `<sha256>.<ext>` as `CacheStore` takes it. The ending only names the file: a picture is
    /// decoded from its bytes, so a GIF may be kept as `.png`.
    public static func cacheName(for media: KBMedia, note: String) -> String {
        let digest = SHA256.hash(data: Data("kb/\(note)/\(media.n)/\(media.rev)".utf8))
        let ending =
            switch media.mime {
            case "image/jpeg": "jpg"
            case "image/webp": "webp"
            default: "png"
            }
        return digest.map { String(format: "%02x", $0) }.joined() + ".\(ending)"
    }

    private func stored(_ file: String, from endpoint: Endpoint<Data>) async throws -> Data {
        if let cached = await cache.image(file) { return cached }
        if let running = inFlight[file] { return try await running.value }
        let client = self.client
        let cache = self.cache
        let task = Task<Data, any Error> {
            let data = try await client.send(endpoint)
            try await cache.writeImage(file, data: data)
            return data
        }
        inFlight[file] = task
        defer { inFlight[file] = nil }
        return try await task.value
    }

    /// The cached copy only, for a list that must not start downloads while scrolling fast.
    public func cached(_ name: String) async -> Data? {
        let file = name.hasPrefix("images/") ? String(name.dropFirst("images/".count)) : name
        return await cache.image(file)
    }

    /// Downloads what is not cached yet, a few at a time, so a guide opened once shows its
    /// pictures offline (DESIGN §10, "Offline scope"). Failures are left for the next time.
    /// Returns how many images are now on the device.
    @discardableResult
    public func prefetch(_ names: [String], kind: Kind, concurrency: Int = 3) async -> Int {
        let unique = Array(Set(names))
        return await withTaskGroup(of: Bool.self) { group in
            var started = 0
            var stored = 0
            for name in unique {
                if started >= concurrency, let done = await group.next() { stored += done ? 1 : 0 }
                group.addTask { (try? await self.data(for: name, kind: kind)) != nil }
                started += 1
            }
            for await done in group { stored += done ? 1 : 0 }
            return stored
        }
    }
}
