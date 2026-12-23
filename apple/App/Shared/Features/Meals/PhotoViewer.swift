import HubDesign
import SwiftUI

/// A photo full screen, always dark (DESIGN §7.10, §12.3): a meal's, or a picture of a fiche: pinch or double-tap to zoom,
/// drag to look around once zoomed, swipe down to close.
struct PhotoViewer: View {
    let name: String
    var title = MealsCopy.string("meals.viewer.title")
    var label = MealsCopy.string("meals.card.photo")
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var settledScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero
    @State private var dismissDrag: CGFloat = 0

    private let maxScale: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.hub.runnerBackground
                    .opacity(1 - min(abs(dismissDrag) / 400, 0.6))
                    .ignoresSafeArea()
                ViewerImage(name: name)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(scale)
                    .offset(x: offset.width, y: offset.height + dismissDrag)
                    .gesture(magnify)
                    .simultaneousGesture(drag(in: proxy.size))
                    .onTapGesture(count: 2) { toggleZoom() }
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityZoomAction { action in
                        switch action.direction {
                        case .zoomIn: setScale(min(scale * 1.5, maxScale))
                        case .zoomOut: setScale(max(scale / 1.5, 1))
                        }
                    }
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: close) { Label(CommonCopy.close, systemImage: "xmark") }
            }
        }
        #if os(iOS)
            .toolbarBackground(.hidden, for: .navigationBar)
            .statusBarHidden()
        #endif
        .navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(macOS)
            .frame(minWidth: 720, minHeight: 540)
        #endif
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(settledScale * value.magnification, 1), maxScale)
            }
            .onEnded { _ in
                settledScale = scale
                if scale <= 1.01 { setScale(1) }
            }
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if scale > 1 {
                    offset = CGSize(
                        width: settledOffset.width + value.translation.width,
                        height: settledOffset.height + value.translation.height)
                } else if value.translation.height > 0 {
                    dismissDrag = value.translation.height
                }
            }
            .onEnded { value in
                if scale > 1 {
                    settledOffset = clamped(offset, in: size)
                    withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) { offset = settledOffset }
                } else if value.predictedEndTranslation.height > 220 || value.translation.height > 140 {
                    close()
                } else {
                    withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) { dismissDrag = 0 }
                }
            }
    }

    private func toggleZoom() {
        setScale(scale > 1 ? 1 : 2.5)
    }

    private func setScale(_ value: CGFloat) {
        withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) {
            scale = value
            settledScale = value
            if value == 1 {
                offset = .zero
                settledOffset = .zero
            }
        }
    }

    /// Keeps the zoomed picture over the screen: it can be moved up to its overflow, no further.
    private func clamped(_ offset: CGSize, in size: CGSize) -> CGSize {
        let maxX = size.width * (scale - 1) / 2
        let maxY = size.height * (scale - 1) / 2
        return CGSize(width: min(max(offset.width, -maxX), maxX), height: min(max(offset.height, -maxY), maxY))
    }
}

/// The photo at full size on the dark background: a spinner while it loads, no grey frame.
private struct ViewerImage: View {
    let name: String
    @Environment(\.hubImageLoader) private var loader
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else if failed {
                Label(CommonCopy.imageUnavailable, systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .animation(HubMotion.reducedFade, value: image != nil)
        .task(id: name) {
            guard let loader, let data = try? await loader.load(name) else {
                failed = true
                return
            }
            image = await Task.detached(priority: .userInitiated) { PhotoProcessing.thumbnail(data, maxPixelSize: 2800) }.value
            failed = image == nil
        }
    }
}
