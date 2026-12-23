import Combine
import HubCore
import HubDesign
import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The map of Savoir (DESIGN §7.12.4, §7.12.5): the scene of `HubCore.MapScene` drawn in a
/// SwiftUI `Canvas`, the labels as SwiftUI text above it, and the gestures of §7.12.6. The
/// renderer only reads a `MapScene`, so another one (RealityKit, Metal) can replace it.
struct GraphMapView<Menu: View>: View {
    let graph: KnowledgeGraph
    let camera: MapCamera
    let state: MapState
    let colorMode: KBColorMode
    let focusedNeighbour: Int?
    let morph: (from: [String: Vec3], start: Date)?
    var select: (Int?) -> Void
    var open: (Int) -> Void
    var flyTo: (Int) -> Void
    var overview: () -> Void
    var hover: (Int?) -> Void
    @ViewBuilder var menu: (Int) -> Menu

    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    @State private var pressed: Int?
    @State private var pressedPoint: CGPoint = .zero
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var frameCache = FrameCache()

    static var morphDuration: TimeInterval { 0.6 }
    /// Labels are chosen again at most this often while the camera moves (DESIGN §7.12.4).
    static var labelPlanInterval: TimeInterval { 1.0 / 30 }

    var body: some View {
        GeometryReader { proxy in
            let drawingSize = Self.drawingSize(proxy)
            TimelineView(.animation(minimumInterval: isLowPower ? 1.0 / 30 : nil, paused: !isAnimating)) { timeline in
                let date = timeline.date
                let rig = camera.pose(at: date)
                let scene = makeScene(rig: rig, date: date)
                let palette = palette
                ZStack(alignment: .topLeading) {
                    Canvas(rendersAsynchronously: false) { context, _ in
                        draw(scene, in: &context, palette: palette)
                    }
                    .frame(width: drawingSize.width, height: drawingSize.height)
                    if camera.fade != nil, let from = camera.fade?.from {
                        let old = makeScene(rig: from, date: date)
                        Canvas { context, _ in
                            draw(old, in: &context, palette: palette)
                        }
                        .frame(width: drawingSize.width, height: drawingSize.height)
                        .opacity(camera.fadeOpacity(at: date))
                        .allowsHitTesting(false)
                    }
                    labels(scene: scene, tier: rig.tier, date: date)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .contentShape(.rect)
            .gesture(taps)
            .modifier(MapGestures(camera: camera, inertia: !reduceMotion && !isLowPower, longPress: longPress))
            .modifier(PointerSupport(camera: camera, hover: { point in
                let hit = point.flatMap { pick(at: $0) }
                hover(hit)
                pressed = hit
            }))
            #if os(macOS)
            .contextMenu {
                if let pressed { menu(pressed) }
            }
            #else
            .popover(item: popoverItem, attachmentAnchor: .rect(.rect(CGRect(origin: pressedPoint, size: .init(width: 1, height: 1))))) { item in
                VStack(alignment: .leading, spacing: 0) { menu(item.index) }
                    .buttonStyle(MenuRowStyle())
                    .padding(.vertical, Spacing.xs)
                    .frame(minWidth: 240)
                    .presentationCompactAdaptation(.popover)
            }
            #endif
            .onAppear { camera.viewport = Viewport(width: proxy.size.width, height: proxy.size.height) }
            .onChange(of: proxy.size) { _, size in camera.viewport = Viewport(width: size.width, height: size.height) }
        }
        #if os(iOS)
        .background(Color.hub.mapBackground.ignoresSafeArea(edges: .trailing))
        #else
        .background(Color.hub.mapBackground)
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    /// On iPhone the map runs on under the folded Duo's side strip; labels, buttons and the
    /// camera's centre stay in the content column. Not on the Mac, where the trailing inset is
    /// the inspector.
    private static func drawingSize(_ proxy: GeometryProxy) -> CGSize {
        #if os(iOS)
        CGSize(width: proxy.size.width + proxy.safeAreaInsets.trailing, height: proxy.size.height)
        #else
        proxy.size
        #endif
    }

    /// The store ends the 600 ms move after a graph change, so this turns false on its own.
    private var isAnimating: Bool {
        camera.isMoving || morph != nil
    }

    private func makeScene(rig: OrbitRig, date: Date) -> MapScene {
        MapScene(
            graph: graph, state: state, rig: rig, viewport: camera.viewport,
            fog: FogRamp(increasedContrast: contrast == .increased, mapRadius: graph.mapRadius),
            positions: morphedPositions(at: date))
    }

    /// Nodes glide from their old places to the new ones over 600 ms after a graph change; the
    /// move is cut under Reduce Motion.
    private func morphedPositions(at date: Date) -> [Vec3]? {
        guard let morph, !reduceMotion else { return nil }
        let t = date.timeIntervalSince(morph.start) / Self.morphDuration
        guard t < 1 else { return nil }
        let e = OrbitRig.easeInOut(max(0, t))
        return graph.nodes.indices.map { i in
            let target = graph.positions[i]
            guard let from = morph.from[graph.nodes[i].id] else { return target }
            return from + (target - from) * e
        }
    }

    /// Picks on the scene last drawn when it is still the camera's pose, so a pointer moving over
    /// a still map does not project the whole graph again.
    func pick(at point: CGPoint) -> Int? {
        let scene: MapScene
        if let last = frameCache.scene, last.projection.rig == camera.rig, last.projection.viewport == camera.viewport, !camera.isMoving {
            scene = last
        } else {
            scene = makeScene(rig: camera.rig, date: .now)
        }
        return scene.pick(at: Vec2(point.x, point.y))
    }

    // MARK: Taps

    private var taps: some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { value in
                if let hit = pick(at: value.location) { flyTo(hit) } else { overview() }
            }
            .exclusively(before: SpatialTapGesture(count: 1).onEnded { value in
                let hit = pick(at: value.location)
                if let hit, hit == state.selected {
                    open(hit)
                } else {
                    select(hit)
                }
            })
    }

    private func longPress(_ point: CGPoint) {
        guard let hit = pick(at: point) else { return }
        pressedPoint = point
        pressed = hit
        popoverIndex = hit
    }

    @State private var popoverIndex: Int?

    private var popoverItem: Binding<PressedNode?> {
        Binding { popoverIndex.map(PressedNode.init) } set: { popoverIndex = $0?.index }
    }

    // MARK: Drawing

    struct Palette {
        var background: Color.Resolved
        var categories: [KBCategory: Color.Resolved]
        var pro: Color.Resolved
        var perso: Color.Resolved
        var tint: Color.Resolved
        var edge: Color.Resolved
        var similar: Color.Resolved
        var halo: Color.Resolved
        var label: Color.Resolved
    }

    private var palette: Palette {
        let hub = Color.hub
        func resolved(_ color: Color) -> Color.Resolved { color.resolvedForDrawing(in: environment) }
        var categories: [KBCategory: Color.Resolved] = [:]
        for category in KBCategory.allCases { categories[category] = resolved(hub.kb(category)) }
        return Palette(
            background: resolved(hub.mapBackground), categories: categories,
            pro: resolved(hub.tint), perso: resolved(hub.mapPerso),
            tint: resolved(hub.tint), edge: resolved(hub.mapEdge),
            similar: resolved(hub.mapEdgeSimilar), halo: resolved(hub.mapHalo),
            label: resolved(Color.primary))
    }

    private func draw(_ scene: MapScene, in context: inout GraphicsContext, palette: Palette) {
        let fog = FogRamp(increasedContrast: contrast == .increased, mapRadius: graph.mapRadius)

        let ringHalos = contrast == .increased || reduceTransparency
        for halo in scene.halos {
            let rect = CGRect(x: halo.center.x - halo.radius, y: halo.center.y - halo.radius, width: halo.radius * 2, height: halo.radius * 2)
            let opacity = fog.opacity(tier: halo.fogTier)
            let color = Color(palette.halo)
            if ringHalos {
                context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(opacity)), lineWidth: 1)
            } else {
                // A soft disc: full in the middle, fading to nothing at the rim.
                let gradient = Gradient(stops: [
                    .init(color: color.opacity(opacity * 1.4), location: 0),
                    .init(color: color.opacity(opacity), location: 0.55),
                    .init(color: color.opacity(0), location: 1),
                ])
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(gradient, center: CGPoint(x: halo.center.x, y: halo.center.y), startRadius: 0, endRadius: halo.radius))
            }
        }

        var batches: [EdgeKey: Path] = [:]
        for edge in scene.edges {
            let key = EdgeKey(kind: edge.kind, tier: edge.fogTier, strength: Int((edge.strength * 10).rounded()), selection: edge.isSelectionEdge)
            batches[key, default: Path()].move(to: CGPoint(x: edge.from.x, y: edge.from.y))
            batches[key]?.addLine(to: CGPoint(x: edge.to.x, y: edge.to.y))
        }
        let hairline = max(1 / displayScale, 0.5)
        for (key, path) in batches.sorted(by: { ($0.key.selection ? 1 : 0) < ($1.key.selection ? 1 : 0) }) {
            let fogOpacity = fog.opacity(tier: key.tier)
            let base = key.kind == .link ? palette.edge : palette.similar
            let color: Color
            let width: CGFloat
            if key.selection {
                color = Color(palette.label).opacity((key.kind == .link ? 0.55 : 0.38) * fogOpacity)
                width = key.kind == .link ? 1.25 : 1
            } else {
                color = Color(base).opacity(Double(key.strength) / 10 * fogOpacity)
                width = (key.kind == .link ? 1.5 : 1) * hairline * (contrast == .increased ? 2 : 1)
            }
            let style = StrokeStyle(lineWidth: width, lineCap: .round, dash: key.kind == .similar ? [3, 3] : [])
            context.stroke(path, with: .color(color), style: style)
        }

        let squares = differentiateWithoutColor && colorMode == .space
        for node in scene.nodes {
            let fiche = graph.nodes[node.index]
            let tier = node.fogTier
            let alpha = node.emphasis.opacity * fog.opacity(tier: tier)
            let saturation = node.emphasis == .selected ? 1 : fog.saturation(tier: tier)
            let base: Color.Resolved = colorMode == .type
                ? palette.categories[KBCategory(type: fiche.type)] ?? palette.label
                : (fiche.space == .pro ? palette.pro : palette.perso)
            let fill = Color(Self.desaturate(base, by: saturation)).opacity(alpha)
            let r = node.radius
            let rect = CGRect(x: node.point.x - r, y: node.point.y - r, width: r * 2, height: r * 2)
            let shape = squares && fiche.space == .pro
                ? Path(roundedRect: rect.insetBy(dx: r * 0.12, dy: r * 0.12), cornerRadius: r * 0.25)
                : Path(ellipseIn: rect)
            if node.isExpired {
                context.stroke(shape, with: .color(fill), lineWidth: max(1.5, r * 0.28))
            } else {
                context.fill(shape, with: .color(fill))
                let rim = contrast == .increased ? Color(palette.label).opacity(0.5 * alpha) : Color(palette.background).opacity(0.9 * alpha)
                context.stroke(shape, with: .color(rim), lineWidth: contrast == .increased ? 1 : 0.75)
            }
            // A small picture frame at the lower trailing edge, once the node is large enough.
            if fiche.hasMedia, r >= 5 {
                let side = max(6, r * 0.8)
                let frame = Path(
                    roundedRect: CGRect(x: node.point.x + r * 0.35, y: node.point.y + r * 0.35, width: side * 1.3, height: side),
                    cornerRadius: 1.5)
                context.fill(frame, with: .color(Color(palette.background).opacity(alpha)))
                context.stroke(frame, with: .color(Color(palette.label).opacity(alpha)), lineWidth: 1)
            }
            if node.emphasis == .selected {
                let ring = rect.insetBy(dx: -3.5, dy: -3.5)
                context.stroke(Path(ellipseIn: ring), with: .color(Color(palette.tint)), lineWidth: MapMetrics.selectionRing)
            } else if node.index == focusedNeighbour {
                let ring = rect.insetBy(dx: -3, dy: -3)
                context.stroke(Path(ellipseIn: ring), with: .color(Color(palette.tint)), style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
            } else if node.index == state.hovered {
                let ring = rect.insetBy(dx: -2.5, dy: -2.5)
                context.stroke(Path(ellipseIn: ring), with: .color(Color(palette.tint).opacity(0.7)), lineWidth: 1)
            }
        }
    }

    static func desaturate(_ color: Color.Resolved, by saturation: Double) -> Color.Resolved {
        guard saturation < 0.999 else { return color }
        let s = Float(saturation)
        let grey = 0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
        var out = color
        out.red = grey + (color.red - grey) * s
        out.green = grey + (color.green - grey) * s
        out.blue = grey + (color.blue - grey) * s
        return out
    }

    // MARK: Labels

    /// Map labels stop growing at the first accessibility size (DESIGN §7.12.13).
    private var labelTypeSize: DynamicTypeSize { min(typeSize, .accessibility1) }

    private func labels(scene: MapScene, tier: LabelTier, date: Date) -> some View {
        let planned = plannedLabels(scene: scene, tier: tier, date: date)
        return ZStack(alignment: .topLeading) {
            ForEach(planned) { label in
                labelView(label)
                    .position(x: label.frame.x + label.frame.width / 2, y: label.frame.y + label.frame.height / 2)
            }
        }
        .frame(width: scene.projection.viewport.width, height: scene.projection.viewport.height, alignment: .topLeading)
        .clipped()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHidden(true)
    }

    /// While the camera moves, the set of labels is chosen at most 30 times a second and only
    /// moved with the scene in between; a still map plans on every change.
    private func plannedLabels(scene: MapScene, tier: LabelTier, date: Date) -> [PlannedLabel] {
        let cache = frameCache
        cache.scene = scene
        let key = FrameCache.PlanKey(state: state, tier: tier, viewport: scene.projection.viewport, typeSize: labelTypeSize)
        if camera.isMoving, cache.key == key, date.timeIntervalSince(cache.plannedAt) < Self.labelPlanInterval, date >= cache.plannedAt {
            return LabelPlanner.follow(cache.labels, scene: scene)
        }
        let measurer = cache.measurer(for: labelTypeSize)
        let planner = LabelPlanner(cap: typeSize.isAccessibilitySize ? LabelPlanner.defaultCap / 2 : LabelPlanner.defaultCap) { text, isGroup in
            measurer.size(text, isGroup: isGroup)
        }
        let planned = planner.plan(scene: scene, graph: graph, state: state, tier: tier)
        cache.labels = planned
        cache.plannedAt = date
        cache.key = key
        return planned
    }

    @ViewBuilder
    private func labelView(_ label: PlannedLabel) -> some View {
        switch label.kind {
        case .node(let index):
            MapLabel(label.text, style: .fiche(selected: label.isSelected))
                .onTapGesture { index == state.selected ? open(index) : select(index) }
        case .group:
            MapLabel(label.text, style: .group(count: label.count ?? 0))
                .allowsHitTesting(false)
        }
    }
}

/// What the map keeps between frames without redrawing for it: the last scene (for picking),
/// the last label plan and the label sizes.
@MainActor
final class FrameCache {
    struct PlanKey: Hashable {
        var state: MapState
        var tier: LabelTier
        var viewport: Viewport
        var typeSize: DynamicTypeSize
    }

    var scene: MapScene?
    var labels: [PlannedLabel] = []
    var plannedAt = Date.distantPast
    var key: PlanKey?
    private var measurers: [DynamicTypeSize: LabelMeasurer] = [:]

    func measurer(for typeSize: DynamicTypeSize) -> LabelMeasurer {
        if let measurer = measurers[typeSize] { return measurer }
        let measurer = LabelMeasurer(typeSize: typeSize)
        measurers[typeSize] = measurer
        return measurer
    }
}

/// Measures map labels in the fonts `MapLabel` draws them with (the semibold of a selected
/// fiche for every fiche, so a selected label never outgrows its place).
final class LabelMeasurer: @unchecked Sendable {
    private let lock = NSLock()
    private var sizes: [String: Vec2] = [:]
    private let fiche: (font: PlatformFont, lineHeight: Double)
    private let group: (font: PlatformFont, lineHeight: Double)

    init(typeSize: DynamicTypeSize) {
        fiche = Self.font(.caption1, typeSize: typeSize)
        group = Self.font(.footnote, typeSize: typeSize)
    }

    func size(_ text: String, isGroup: Bool) -> Vec2 {
        lock.lock()
        defer { lock.unlock() }
        let key = (isGroup ? "g:" : "n:") + text
        if let size = sizes[key] { return size }
        let (font, lineHeight) = isGroup ? group : fiche
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        // Padding on both sides, the selected stroke, and the gap between a group's name and count.
        let size = Vec2(
            (width + 2 * MapMetrics.labelHorizontalPadding + (isGroup ? Spacing.xs : 2)).rounded(.up),
            (lineHeight + 2 * MapMetrics.labelVerticalPadding).rounded(.up))
        sizes[key] = size
        return size
    }

    #if os(iOS)
    typealias PlatformFont = UIFont

    private static func font(_ style: UIFont.TextStyle, typeSize: DynamicTypeSize) -> (PlatformFont, Double) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let base = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        return (font, Double(font.lineHeight))
    }
    #else
    typealias PlatformFont = NSFont

    private static func font(_ style: NSFont.TextStyle, typeSize: DynamicTypeSize) -> (PlatformFont, Double) {
        let base = NSFont.preferredFont(forTextStyle: style)
        let font = NSFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        return (font, Double(font.ascender - font.descender + font.leading))
    }
    #endif
}

/// Edges sharing a look are stroked as one path.
private struct EdgeKey: Hashable {
    var kind: SceneEdge.Kind
    var tier: Int
    var strength: Int
    var selection: Bool
}

struct PressedNode: Identifiable {
    var index: Int
    var id: Int { index }
}

/// The rows of the long-press menu on iPhone, shown in a popover at the node.
struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.l)
            .frame(minHeight: HubSize.touchTarget)
            .contentShape(.rect)
            .background(configuration.isPressed ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear))
    }
}
