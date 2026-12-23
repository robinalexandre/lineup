import AVKit
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// The pictures and videos of a fiche, above its text (DESIGN §7.12.7). A picture opens full
/// screen; a video is fetched only when it is played.
struct NoteMediaView: View {
    let note: String
    let media: [KBMedia]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(media) { item in
                switch item.kind {
                case .image: NotePicture(note: note, media: item)
                case .video: NoteVideo(note: note, media: item)
                case .unknown: EmptyView()
                }
            }
        }
    }
}

private struct NotePicture: View {
    let note: String
    let media: KBMedia
    @Environment(AppModel.self) private var model
    @State private var isOpen = false

    private var cacheName: String { ImageStore.cacheName(for: media, note: note) }

    var body: some View {
        Button {
            isOpen = true
        } label: {
            HubImage(cacheName, contentMode: .fit, maxPixelSize: 1200, accessibilityLabel: media.name)
                .frame(maxWidth: .infinity)
                .frame(height: 220)
        }
        .buttonStyle(.plain)
        .accessibilityHint(KnowledgeCopy.key("knowledge.media.open_hint"))
        #if os(iOS)
        .fullScreenCover(isPresented: $isOpen) { viewer }
        #else
        .sheet(isPresented: $isOpen) { viewer }
        #endif
        // Outside the cover, so that the viewer loads the picture the same way.
        .environment(\.hubImageLoader, HubImageLoader { [images = model.images, media, note] _ in
            try await images.data(for: media, note: note)
        })
    }

    private var viewer: some View {
        NavigationStack {
            PhotoViewer(name: cacheName, title: media.name, label: media.name) { isOpen = false }
        }
    }
}

private struct NoteVideo: View {
    let note: String
    let media: KBMedia
    @Environment(KnowledgeStore.self) private var store
    @State private var phase: Phase = .idle
    @State private var player: AVPlayer?
    @State private var loading: Task<Void, Never>?

    private enum Phase: Equatable {
        case idle, loading, playing, failed
        /// Fetched, but not a film the system plays (WebM).
        case unreadable(URL)
    }

    var body: some View {
        Group {
            if phase == .playing, let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipShape(.rect(cornerRadius: Radius.card, style: .continuous))
                    .accessibilityLabel(media.name)
            } else if case .unreadable(let url) = phase {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(KnowledgeCopy.key("knowledge.media.video_unreadable"))
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                    ShareLink(item: url) {
                        Label(media.name, systemImage: "square.and.arrow.up")
                    }
                }
            } else {
                start
            }
        }
        .onDisappear {
            loading?.cancel()
            player?.pause()
            if phase == .loading { phase = .idle }
        }
    }

    private var start: some View {
        Button(action: load) {
            HStack(spacing: Spacing.m) {
                if phase == .loading {
                    ProgressView()
                } else {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.hub.tint)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: media.name)
                        .font(.hub.rowTitle)
                        .lineLimit(2)
                    Text(phase == .failed ? KnowledgeCopy.key("knowledge.media.video_failed") : size)
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(Spacing.m)
            .background(.fill.quaternary, in: .rect(cornerRadius: Radius.card, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(phase == .loading)
        .accessibilityHint(KnowledgeCopy.key("knowledge.media.play_hint"))
    }

    private var size: String {
        Int64(media.bytes).formatted(.byteCount(style: .file).locale(.hub))
    }

    private func load() {
        phase = .loading
        loading = Task {
            do {
                let url = try await store.savedVideo(media, note: note)
                guard !Task.isCancelled else { return }
                let playable = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
                guard !Task.isCancelled else { return }
                guard playable else {
                    phase = .unreadable(url)
                    return
                }
                let player = AVPlayer(url: url)
                self.player = player
                phase = .playing
                player.play()
            } catch {
                if !Task.isCancelled { phase = .failed }
            }
        }
    }
}
