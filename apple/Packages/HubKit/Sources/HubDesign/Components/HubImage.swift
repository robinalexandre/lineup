import ImageIO
import SwiftUI

/// Loads an image's bytes by name: `/images/<name>` or `/meal-photos/<name>` with the bearer
/// token. HubStore's `ImageStore` provides it; `AsyncImage` cannot send the header
/// (ARCHITECTURE §6).
public struct HubImageLoader: Sendable {
    public let load: @Sendable (String) async throws -> Data

    public init(load: @escaping @Sendable (String) async throws -> Data) {
        self.load = load
    }
}

extension EnvironmentValues {
    @Entry public var hubImageLoader: HubImageLoader? = nil
}

/// A server image: a calm placeholder while it loads, a fade in once decoded, a quiet
/// failure. Decoding and downsampling happen off the main actor.
public struct HubImage: View {
    let name: String?
    let contentMode: ContentMode
    let cornerRadius: CGFloat
    let maxPixelSize: CGFloat
    let label: String?
    let showsState: Bool
    @Environment(\.hubImageLoader) private var loader
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .loading

    enum Phase: Equatable {
        case loading
        case loaded(CGImage)
        case failed
    }

    /// `accessibilityLabel` names a picture that carries content ("Photo du repas"); without it
    /// the loaded image is decorative and hidden from VoiceOver. Without `showsState` nothing is
    /// drawn before the picture is there, nor when it fails: what stands behind it stays seen.
    public init(
        _ name: String?,
        contentMode: ContentMode = .fill,
        cornerRadius: CGFloat = Radius.card,
        maxPixelSize: CGFloat = 1600,
        accessibilityLabel: String? = nil,
        showsState: Bool = true
    ) {
        self.name = name
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.maxPixelSize = maxPixelSize
        label = accessibilityLabel
        self.showsState = showsState
        // A picture already decoded shows at once, without the placeholder or its fade.
        let cached = name.flatMap { HubImageCache.shared.image(for: $0, maxPixelSize: maxPixelSize) }
        _phase = State(initialValue: cached.map(Phase.loaded) ?? .loading)
    }

    /// Loads and decodes `name` into the in-memory cache ahead of display: a picture about to be
    /// shown, or a Mac snapshot, whose off-screen window gives the view's own task no time to
    /// finish. Returns whether the picture is now cached.
    @discardableResult
    public static func preload(_ name: String, using loader: HubImageLoader, maxPixelSize: CGFloat = 1600) async -> Bool {
        if HubImageCache.shared.image(for: name, maxPixelSize: maxPixelSize) != nil { return true }
        guard let data = try? await loader.load(name) else { return false }
        let image = await Task.detached(priority: .utility) { HubImageCache.decode(data, maxPixelSize: maxPixelSize) }.value
        guard let image else { return false }
        HubImageCache.shared.store(image, for: name, maxPixelSize: maxPixelSize)
        return true
    }

    public var body: some View {
        // The picture is an overlay of a flexible base, so the caller's frame sets the size and
        // an aspect-filled image never pushes it wider.
        Rectangle()
            .fill(showsState ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.clear))
            .overlay {
                switch phase {
                case .loading where !showsState, .failed where !showsState:
                    EmptyView()
                case .loading:
                    Rectangle().fill(.fill.tertiary).shimmering()
                case .failed:
                    VStack(spacing: Spacing.xs) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.tertiary)
                        Text(CommonCopy.imageUnavailable)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            // Secondary text on the grey placeholder stays near 3:1; this is
                            // the quiet chip's label, which keeps 4.5:1 on a grey fill.
                            .foregroundStyle(Chip.quietText)
                    }
                    .padding(Spacing.s)
                case .loaded(let image):
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: phase)
            .accessibilityElement()
            .accessibilityLabel(spokenLabel ?? "")
            .accessibilityAddTraits(phase == .failed ? [] : .isImage)
            .accessibilityHidden(spokenLabel == nil)
            .task(id: name) { await load() }
    }

    private var spokenLabel: String? {
        switch phase {
        case .failed: CommonCopy.imageUnavailable
        case .loading: label.map { _ in CommonCopy.imageLoading }
        case .loaded: label
        }
    }

    private func load() async {
        guard let name, let loader else {
            phase = .failed
            return
        }
        if let cached = HubImageCache.shared.image(for: name, maxPixelSize: maxPixelSize) {
            phase = .loaded(cached)
            return
        }
        phase = .loading
        do {
            let data = try await loader.load(name)
            let size = maxPixelSize
            let image = await Task.detached(priority: .userInitiated) { HubImageCache.decode(data, maxPixelSize: size) }.value
            guard !Task.isCancelled else { return }
            if let image {
                HubImageCache.shared.store(image, for: name, maxPixelSize: size)
                phase = .loaded(image)
            } else {
                phase = .failed
            }
        } catch {
            if !Task.isCancelled { phase = .failed }
        }
    }
}

/// Decoded images by name, in memory, each kept at the largest size decoded so far: a request
/// is served from the cache only when the cached decode is at least as large as it asks, so a
/// thumbnail never comes back blurred in a full-size view. The bytes on disk belong to `ImageStore`.
final class HubImageCache: @unchecked Sendable {
    static let shared = HubImageCache()
    private let cache = NSCache<NSString, Entry>()

    final class Entry {
        let image: CGImage
        let maxPixelSize: CGFloat

        init(image: CGImage, maxPixelSize: CGFloat) {
            self.image = image
            self.maxPixelSize = maxPixelSize
        }
    }

    init() {
        cache.countLimit = 120
    }

    func image(for name: String, maxPixelSize: CGFloat) -> CGImage? {
        guard let entry = cache.object(forKey: name as NSString) else { return nil }
        let largestSide = CGFloat(max(entry.image.width, entry.image.height))
        // A decode smaller than its own limit is the whole picture: no larger one exists.
        let isComplete = largestSide < entry.maxPixelSize
        return entry.maxPixelSize >= maxPixelSize || isComplete ? entry.image : nil
    }

    func store(_ image: CGImage, for name: String, maxPixelSize: CGFloat) {
        if let existing = cache.object(forKey: name as NSString), existing.maxPixelSize > maxPixelSize { return }
        cache.setObject(Entry(image: image, maxPixelSize: maxPixelSize), forKey: name as NSString)
    }

    static func decode(_ data: Data, maxPixelSize: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
