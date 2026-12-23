import Foundation
import HubFixtures
import Testing
@testable import HubCore

@Suite("Knowledge: orbit rig and projection")
struct OrbitRigTests {
    let viewport = Viewport(width: 400, height: 800)

    @Test("Pitch and distance stay inside their clamps")
    func clamps() {
        var rig = OrbitRig(distance: 3, mapRadius: 1)
        rig.orbit(by: Vec2(0, 10_000))
        #expect(abs(rig.pitch - OrbitRig.maxPitch) < 1e-9)
        rig.orbit(by: Vec2(0, -20_000))
        #expect(abs(rig.pitch + OrbitRig.maxPitch) < 1e-9)
        rig.zoom(by: 1_000, in: viewport)
        #expect(rig.distance == OrbitRig.minDistance)
        rig.zoom(by: 0.0001, in: viewport)
        #expect(rig.distance == 4)
    }

    @Test("The pivot projects to the centre of the screen")
    func pivotAtCentre() {
        let rig = OrbitRig(pivot: Vec3(0.3, -0.2, 0.1), distance: 2, yaw: 1.2, pitch: -0.4)
        let p = Projection(rig: rig, viewport: viewport).project(rig.pivot)
        #expect(abs(p.point.x - 200) < 1e-6 && abs(p.point.y - 400) < 1e-6)
        #expect(abs(p.depth - 2) < 1e-9)
    }

    @Test("Zooming toward a point keeps that point where it is on screen")
    func zoomTowardAnchor() {
        var rig = OrbitRig(distance: 3, yaw: 0.4, pitch: 0.2)
        let anchor = Vec2(320, 150)
        let world = rig.focusPlanePoint(under: anchor, in: viewport)
        rig.zoom(by: 2, toward: anchor, in: viewport)
        let after = Projection(rig: rig, viewport: viewport).project(world)
        #expect((after.point - anchor).length < 1e-6)
        #expect(abs(rig.distance - 1.5) < 1e-9)
    }

    @Test("Panning moves the focus plane with the fingers")
    func pan() {
        var rig = OrbitRig(distance: 2, yaw: 0.3, pitch: 0.1)
        let world = rig.focusPlanePoint(under: Vec2(200, 400), in: viewport)
        rig.pan(by: Vec2(40, -30), in: viewport)
        let after = Projection(rig: rig, viewport: viewport).project(world)
        #expect((after.point - Vec2(240, 370)).length < 1e-6)
    }

    @Test("Fitting frames every point inside the viewport")
    func fit() throws {
        let graph = KnowledgeGraph(try Fixtures.decode(KBGraphResponse.self, from: "kb-graph").graph)
        let rig = OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        let projection = Projection(rig: rig, viewport: viewport)
        for point in graph.positions {
            let p = projection.project(point)
            #expect(p.isInFront)
            #expect(p.point.x >= 0 && p.point.x <= viewport.width && p.point.y >= 0 && p.point.y <= viewport.height)
        }
    }

    @Test("Fitting fills the narrow side of a tall screen instead of a sphere around the cloud")
    func fitFillsWidth() throws {
        let graph = KnowledgeGraph(try Fixtures.decode(KBGraphResponse.self, from: "kb-graph").graph)
        let rig = OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        let projection = Projection(rig: rig, viewport: viewport)
        let xs = graph.positions.map { projection.project($0).point.x }
        let ys = graph.positions.map { projection.project($0).point.y }
        let width = (xs.max() ?? 0) - (xs.min() ?? 0)
        let height = (ys.max() ?? 0) - (ys.min() ?? 0)
        #expect(max(width / viewport.width, height / viewport.height) > 0.85)
    }

    @Test("Labels planned on one pose follow their nodes and halos to the next")
    func labelsFollow() throws {
        let graph = KnowledgeGraph(try Fixtures.decode(KBGraphResponse.self, from: "kb-graph").graph)
        let state = MapState(matching: Set(graph.nodes.indices), selected: 0, hits: nil, hovered: nil, linkMode: .links, proLocked: false)
        let rig = OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        let planner = LabelPlanner { text, _ in Vec2(Double(text.count) * 7 + 16, 22) }
        let fog = FogRamp(mapRadius: graph.mapRadius)
        let first = MapScene(graph: graph, state: state, rig: rig, viewport: viewport, fog: fog)
        let labels = planner.plan(scene: first, graph: graph, state: state, tier: rig.tier)
        var moved = rig
        moved.orbit(yaw: 0.05, pitch: 0)
        let next = MapScene(graph: graph, state: state, rig: moved, viewport: viewport, fog: fog)
        let followed = LabelPlanner.follow(labels, scene: next)
        let selected = try #require(followed.first { $0.isSelected })
        let node = try #require(next.sceneNode(for: 0))
        #expect(selected.frame == LabelPlanner.labelFrame(node: node, size: Vec2(selected.frame.width, selected.frame.height), viewportWidth: viewport.width))
    }

    @Test("Fly-to interpolation starts and ends on its poses and eases in and out")
    func flyTo() {
        let start = OrbitRig(pivot: .zero, distance: 3, yaw: 3.0, pitch: 0.2)
        let end = start.flying(to: Vec3(0.5, 0.1, -0.2))
        #expect(end.distance == LabelTier.flyToDistance)
        #expect(end.tier == .near)
        let a = start.interpolated(to: end, progress: 0)
        let b = start.interpolated(to: end, progress: 1)
        #expect((a.pivot - start.pivot).length < 1e-9 && abs(a.distance - start.distance) < 1e-9)
        #expect((b.pivot - end.pivot).length < 1e-9 && abs(b.distance - end.distance) < 1e-9)
        #expect(OrbitRig.easeInOut(0.1) < 0.1 && OrbitRig.easeInOut(0.9) > 0.9)
        #expect(abs(OrbitRig.easeInOut(0.5) - 0.5) < 1e-9)
    }

    @Test("Yaw takes the short way round")
    func shortYaw() {
        let a = OrbitRig(yaw: 3.0)
        var b = a
        b.yaw = -3.0
        let mid = a.interpolated(to: b, progress: 0.5)
        #expect(abs(abs(mid.yaw) - .pi) < 0.01)
    }

    @Test("Label tiers follow distance over map radius", arguments: [(3.0, LabelTier.far), (1.0, .mid), (0.5, .near), (2.2, .mid), (0.7, .mid)])
    func tiers(distance: Double, tier: LabelTier) {
        #expect(LabelTier(distanceInRadii: distance) == tier)
    }
}

@Suite("Knowledge: fog, filters, graph")
struct KnowledgeLogicTests {
    @Test("Fog runs from full strength to 28% and 40% saturation; 60% with Increase Contrast")
    func fog() {
        let fog = FogRamp()
        #expect(fog.tier(depth: 1, focusDepth: 2) == 0)
        #expect(fog.tier(depth: 2, focusDepth: 2) == 0)
        #expect(fog.tier(depth: 10, focusDepth: 2) == 5)
        #expect(fog.opacity(tier: 0) == 1)
        #expect(abs(fog.opacity(tier: 5) - 0.28) < 1e-9)
        #expect(abs(fog.saturation(tier: 5) - 0.4) < 1e-9)
        #expect(abs(FogRamp(increasedContrast: true).opacity(tier: 5) - 0.6) < 1e-9)
        let tiers = stride(from: 2.0, through: 5, by: 0.1).map { fog.tier(depth: $0, focusDepth: 2) }
        #expect(tiers == tiers.sorted())
    }

    @Test("Text match ignores accents and case, every word must match")
    func textMatch() throws {
        let graph = try fixtureGraph()
        let node = try #require(graph.node("acme-deploy-window"))
        #expect(KBTextMatch("TUESDAYS").matches(node))
        #expect(KBTextMatch("acme  déploys").matches(node))
        #expect(KBTextMatch("acme rollback").matches(node) == false)
        #expect(KBTextMatch("deploy window").matches(node))
        #expect(KBTextMatch("widgets release").matches(node))
        #expect(KBTextMatch("").matches(node))
        #expect(KBTextMatch.fold("Évènement Été") == "evenement ete")
    }

    @Test("Filters combine space, type, folder, topic and validity")
    func filters() throws {
        let graph = try fixtureGraph()
        let all = graph.matching(KBFilter())
        #expect(all.count == graph.nodes.filter { !$0.expired }.count)
        #expect(graph.matching(KBFilter(showExpired: true)).count == graph.count)
        let perso = graph.matching(KBFilter(scope: .perso))
        #expect(!perso.isEmpty && perso.allSatisfy { graph.nodes[$0].space == .perso })
        let decisions = graph.matching(KBFilter(categories: [.decision]))
        #expect(!decisions.isEmpty && decisions.allSatisfy { graph.nodes[$0].type == "decision" })
        let widgets = KBFolderKey(root: .memoryRepos, project: "widgets")
        #expect(graph.matching(KBFilter(folders: [widgets])).allSatisfy { graph.nodes[$0].project == "widgets" })
        let release = graph.matching(KBFilter(topics: ["release"]))
        #expect(release.allSatisfy { graph.nodes[$0].topics.contains("release") })
        let filter = KBFilter(scope: .pro, categories: [.decision], topics: ["release"], showExpired: true)
        #expect(filter.activeCount == 3)
        let pictured = KBFilter(withMedia: true)
        #expect(graph.matching(pictured).map { graph.nodes[$0].id } == ["lentil-curry"] && pictured.activeCount == 1)
        #expect(KBFilter().isActive == false)
        #expect(KBFilter(scope: .pro).isActive && KBFilter(scope: .pro).activeCount == 0)
    }

    @Test("Filters saved before pictures existed are kept, and an unknown kind of media is no picture")
    func olderFiltersAndUnknownMedia() throws {
        let saved = Data(#"{"scope": "pro", "categories": ["fact"], "folders": [], "topics": ["ci"], "showExpired": true}"#.utf8)
        let filter = try JSONDecoder().decode(KBFilter.self, from: saved)
        #expect(filter == KBFilter(scope: .pro, categories: [.fact], topics: ["ci"], showExpired: true))
        #expect(try JSONDecoder().decode([KBMediaKind].self, from: Data(#"["image", "hologram"]"#.utf8)) == [.image, .unknown])
    }

    @Test("Assistant's root is one folder, after the global memory and before the repositories")
    func assistantRoot() {
        #expect(KBRoot(rawValue: "assistant") == .assistant)
        #expect(KBRoot.assistant.isFlat && KBRoot.knowledge.isFlat && !KBRoot.memoryRepos.isFlat)
        #expect(KBRoot.memory.order < KBRoot.assistant.order && KBRoot.assistant.order < KBRoot.memoryRepos.order)
        let folders = [KBFolderKey(root: .memoryRepos, project: "a"), KBFolderKey(root: .assistant, project: ""), KBFolderKey(root: .memory, project: "")]
        #expect(folders.sorted().map(\.root) == [.memory, .assistant, .memoryRepos])
    }

    @Test("Nine types fold into six categories")
    func categories() {
        #expect(KBCategory(type: "project") == .project)
        #expect(KBCategory(type: "howto") == .other)
        #expect(KBCategory(type: "user") == .other)
        #expect(KBCategory(type: "something-new") == .other)
    }

    @Test("The fixture is the synthetic graph of 262 fiches in 11 groups")
    func fixtureShape() throws {
        let graph = try fixtureGraph()
        #expect(graph.count == 262)
        #expect(graph.groups.count == 11)
        #expect(graph.hasLayout)
        #expect(graph.mapRadius > 0.5 && graph.mapRadius < 1.5)
        #expect(graph.groups.map(\.members.count).reduce(0, +) == 262)
    }

    @Test("Neighbours: links first, then proches by score")
    func neighbours() throws {
        let graph = try fixtureGraph()
        let i = try #require(graph.index(of: "acme-deploy-window"))
        let list = graph.neighbours(of: i)
        let firstSimilar = list.firstIndex { !$0.isLink } ?? list.count
        #expect(list[..<firstSimilar].allSatisfy { $0.isLink })
        #expect(list[firstSimilar...].allSatisfy { !$0.isLink })
        let rollback = try #require(list.first { graph.nodes[$0.index].id == "acme-rollback" })
        #expect(rollback.relation == .cites)
        let notes = try #require(list.first { graph.nodes[$0.index].id == "release-notes-from-prs" })
        #expect(notes.relation == .citedBy)
        let scores = list.compactMap(\.score)
        #expect(scores == scores.sorted(by: >))
        #expect(graph.prefetchIDs(for: "acme-deploy-window").count <= 8)
        #expect(KBCloseness(score: 0.8) == .veryClose && KBCloseness(score: 0.7) == .close && KBCloseness(score: 0.6) == .near)
    }

    @Test("Liste sections follow the sort")
    func sections() throws {
        let graph = try fixtureGraph()
        let indices = graph.matching(KBFilter())
        let byGroup = graph.sections(indices, sort: .byGroup)
        #expect(byGroup.map(\.nodes.count).reduce(0, +) == indices.count)
        let sizes = byGroup.map(\.nodes.count)
        #expect(sizes.first == sizes.max())
        let newest = try #require(graph.sections(indices, sort: .newest).first)
        let dates = newest.nodes.map { graph.nodes[$0].created ?? "" }
        #expect(dates == dates.sorted(by: >))
        let linked = try #require(graph.sections(indices, sort: .mostLinked).first)
        #expect(graph.linkCount(linked.nodes[0]) >= graph.linkCount(linked.nodes.last!))
        let types = graph.sections(indices, sort: .byType)
        #expect(Set(types.map(\.id)).count == types.count)
        #expect(graph.sections([], sort: .newest).isEmpty)
    }

    @Test("A layout still building keeps Liste and stops the map")
    func building() throws {
        var raw = try Fixtures.decode(KBGraphResponse.self, from: "kb-graph").graph
        raw.layout.status = .building
        for i in raw.nodes.indices { raw.nodes[i].pos = nil }
        let graph = KnowledgeGraph(raw)
        #expect(!graph.hasLayout)
        #expect(graph.sections(graph.matching(KBFilter()), sort: .byGroup).isEmpty == false)
    }

    @Test("New fiches since the last graph")
    func newIDs() throws {
        var raw = try Fixtures.decode(KBGraphResponse.self, from: "kb-graph").graph
        let older = KnowledgeGraph(raw)
        raw.nodes.append(raw.nodes[0])
        raw.nodes[raw.nodes.count - 1].id = "brand-new"
        #expect(KnowledgeGraph(raw).newIDs(since: older) == ["brand-new"])
        #expect(KnowledgeGraph(raw).newIDs(since: nil).isEmpty)
    }

    @Test("The visited trail goes back and forward and forgets what was ahead")
    func trail() {
        var trail = VisitTrail()
        trail.visit("a")
        trail.visit("b")
        trail.visit("b")
        trail.visit("c")
        #expect(trail.items == ["a", "b", "c"])
        #expect(trail.back() == "b")
        #expect(trail.canGoForward)
        trail.visit("d")
        #expect(trail.items == ["a", "b", "d"])
        #expect(!trail.canGoForward)
        trail.remove("b")
        #expect(trail.items == ["a", "d"] && trail.current == "d")
        #expect(trail.back() == "a" && trail.back() == nil)
    }
}

@Suite("Knowledge: scene, picking and labels")
struct MapSceneTests {
    let viewport = Viewport(width: 390, height: 760)

    func scene(_ graph: KnowledgeGraph, state: MapState, rig: OrbitRig? = nil) -> MapScene {
        let pose = rig ?? OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        return MapScene(graph: graph, state: state, rig: pose, viewport: viewport, fog: FogRamp(mapRadius: graph.mapRadius))
    }

    @Test("Nodes are sorted far to near, sized between 4 and 22 pt")
    func order() throws {
        let graph = try fixtureGraph()
        let s = scene(graph, state: MapState(matching: Set(graph.nodes.indices)))
        #expect(s.nodes.count == graph.count)
        #expect(zip(s.nodes, s.nodes.dropFirst()).allSatisfy { $0.depth >= $1.depth })
        #expect(s.nodes.allSatisfy { $0.radius >= 4 && $0.radius <= 22 })
        #expect(s.halos.count == graph.groups.count)
        #expect(s.edges.filter { $0.kind == .similar }.isEmpty)
        #expect(s.edges.count == graph.graph.links.count)
    }

    @Test("Selection lights its neighbours, dims the rest and shows its proches")
    func selection() throws {
        let graph = try fixtureGraph()
        let i = try #require(graph.index(of: "acme-deploy-window"))
        let s = scene(graph, state: MapState(matching: Set(graph.nodes.indices), selected: i))
        #expect(s.sceneNode(for: i)?.emphasis == .selected)
        let neighbours = Set(graph.neighbours(of: i).map(\.index))
        for node in s.nodes where node.index != i {
            #expect(node.emphasis == (neighbours.contains(node.index) ? .lit : .dimmed))
        }
        #expect(s.edges.contains { $0.kind == .similar && $0.isSelectionEdge })
        #expect(s.edges.filter(\.isSelectionEdge).allSatisfy { $0.strength == 0.7 })
    }

    @Test("Filtered-out and non-hit nodes are ghosts and cannot be picked")
    func ghosts() throws {
        let graph = try fixtureGraph()
        let perso = Set(graph.matching(KBFilter(scope: .perso)))
        let s = scene(graph, state: MapState(matching: perso))
        for node in s.nodes { #expect((node.emphasis == .ghost) == !perso.contains(node.index)) }
        let ghost = try #require(s.nodes.first { $0.emphasis == .ghost })
        #expect(s.pick(at: ghost.point, slop: 0) != ghost.index)
        let hit = try #require(perso.first)
        let searched = scene(graph, state: MapState(matching: Set(graph.nodes.indices), hits: [hit]))
        #expect(searched.nodes.filter { $0.emphasis == .lit }.map(\.index) == [hit])
    }

    @Test("A tap picks the nearest node within 22 pt of its edge")
    func picking() throws {
        let graph = try fixtureGraph()
        let s = scene(graph, state: MapState(matching: Set(graph.nodes.indices)))
        let front = try #require(s.nodes.last)
        #expect(s.pick(at: front.point) == front.index)
        let far = Vec2(front.point.x + front.radius + 40, front.point.y)
        let picked = s.pick(at: far)
        if let picked, let node = s.sceneNode(for: picked) {
            #expect((node.point - far).length - node.radius <= 22)
        }
        #expect(s.pick(at: Vec2(-500, -500)) == nil)
    }

    @Test("Vue d'ensemble frames the hits, else what matches")
    func framing() throws {
        let graph = try fixtureGraph()
        #expect(MapScene.framingPoints(graph: graph, state: MapState(matching: [1, 2], hits: [5])).count == 1)
        #expect(MapScene.framingPoints(graph: graph, state: MapState(matching: [1, 2])).count == 2)
        #expect(MapScene.framingPoints(graph: graph, state: MapState(matching: [])).count == graph.count)
    }

    func planner(cap: Int = LabelPlanner.defaultCap) -> LabelPlanner {
        LabelPlanner(cap: cap) { text, isGroup in Vec2(Double(text.count) * (isGroup ? 7.5 : 6.5) + 16, isGroup ? 22 : 20) }
    }

    @Test("Far: group labels only, plus the selected fiche")
    func farLabels() throws {
        let graph = try fixtureGraph()
        let i = try #require(graph.index(of: "acme-deploy-window"))
        let state = MapState(matching: Set(graph.nodes.indices), selected: i)
        let rig = OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        #expect(rig.tier == .far)
        let s = scene(graph, state: state, rig: rig)
        let labels = planner().plan(scene: s, graph: graph, state: state, tier: .far)
        let nodes = labels.filter { if case .node = $0.kind { return true } else { return false } }
        #expect(nodes.map(\.id) == ["n\(i)"])
        #expect(labels.contains { if case .group = $0.kind { return true } else { return false } })
        #expect(labels.first { $0.isSelected } != nil)
    }

    @Test("Labels never overlap and never pass the cap")
    func noOverlap() throws {
        let graph = try fixtureGraph()
        let state = MapState(matching: Set(graph.nodes.indices))
        var rig = OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        rig.distance = 0.5 * graph.mapRadius
        let s = scene(graph, state: state, rig: rig)
        for cap in [40, 20] {
            let labels = planner(cap: cap).plan(scene: s, graph: graph, state: state, tier: .near)
            #expect(labels.count <= cap)
            for (a, b) in labels.pairs() { #expect(!a.frame.intersects(b.frame)) }
        }
        let mid = planner().plan(scene: s, graph: graph, state: state, tier: .mid)
        #expect(mid.filter { if case .node = $0.kind { return true } else { return false } }.count <= LabelPlanner.midTierFiches)
    }

    @Test("Locked Pro fiches keep their nodes but lose their labels")
    func proLock() throws {
        let graph = try fixtureGraph()
        let state = MapState(matching: Set(graph.nodes.indices), proLocked: true)
        var rig = OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        rig.distance = 0.5 * graph.mapRadius
        let s = scene(graph, state: state, rig: rig)
        let labels = planner().plan(scene: s, graph: graph, state: state, tier: .near)
        for label in labels {
            if case .node(let i) = label.kind { #expect(graph.nodes[i].space == .perso) }
        }
    }

    @Test("Titles are cut at 28 characters")
    func truncation() {
        #expect(LabelPlanner.truncate("Short") == "Short")
        let long = LabelPlanner.truncate("Release train needs a review first before anything")
        #expect(long.count <= 28 && long.hasSuffix("…"))
    }

    @Test("A label near the trailing side flips to the left of its node, else goes under it, always on the map")
    func labelStaysOnMap() {
        func node(x: Double) -> SceneNode {
            SceneNode(index: 0, point: Vec2(x, 100), radius: 10, depth: 1, fogTier: 0, emphasis: .normal, isExpired: false)
        }
        let size = Vec2(120, 20)
        #expect(LabelPlanner.labelFrame(node: node(x: 50), size: size, viewportWidth: 400).x == 66)
        #expect(LabelPlanner.labelFrame(node: node(x: 350), size: size, viewportWidth: 400).x == 350 - 10 - 6 - 120)
        let squeezed = LabelPlanner.labelFrame(node: node(x: 100), size: Vec2(300, 20), viewportWidth: 320)
        #expect(squeezed.x >= LabelPlanner.edgeMargin && squeezed.maxX <= 320 - LabelPlanner.edgeMargin + 0.001)
        #expect(squeezed.y == 100 + 10 + LabelPlanner.nodeGap)
    }

    @Test("2,000 fiches and 6,000 edges: scene and labels well inside a frame")
    func performance() {
        let graph = KnowledgeGraph(SyntheticGraph.make(nodes: 2_000, links: 3_000, similar: 3_000))
        #expect(graph.count == 2_000)
        let state = MapState(matching: Set(graph.nodes.indices), selected: 10)
        let rig = OrbitRig(mapRadius: graph.mapRadius).fitting(graph.positions, in: viewport)
        let clock = ContinuousClock()
        let planner = planner()
        let elapsed = clock.measure {
            for step in 0..<10 {
                var pose = rig
                pose.orbit(by: Vec2(Double(step) * 8, 0))
                let s = MapScene(graph: graph, state: state, rig: pose, viewport: viewport, fog: FogRamp())
                _ = planner.plan(scene: s, graph: graph, state: state, tier: pose.tier)
            }
        }
        // Ten frames; a debug build on the CI Mac. The budget is a frame at 60 Hz each, with room.
        #expect(elapsed < .milliseconds(10 * 40))
    }
}

func fixtureGraph() throws -> KnowledgeGraph {
    KnowledgeGraph(try Fixtures.decode(KBGraphResponse.self, from: "kb-graph").graph)
}

extension Array {
    func pairs() -> [(Element, Element)] {
        var result: [(Element, Element)] = []
        for i in indices {
            for j in index(after: i)..<endIndex { result.append((self[i], self[j])) }
        }
        return result
    }
}

/// A large invented graph for the performance check of DESIGN §7.12.4: deterministic, groups of
/// points on a sphere, links inside groups.
enum SyntheticGraph {
    static func make(nodes count: Int, links: Int, similar: Int) -> KBGraph {
        var generator = SplitMix(seed: 7)
        let groupCount = 16
        let centres = (0..<groupCount).map { g -> KBPoint in
            let t = Double(g) / Double(groupCount) * 2 * .pi
            return KBPoint(x: cos(t) * 0.7, y: sin(t * 2) * 0.4, z: sin(t) * 0.7)
        }
        var nodes: [KBNode] = []
        for i in 0..<count {
            let g = i % groupCount
            let c = centres[g]
            let pos = KBPoint(x: c.x + generator.gauss() * 0.15, y: c.y + generator.gauss() * 0.15, z: c.z + generator.gauss() * 0.15)
            nodes.append(KBNode(
                id: "note-\(i)", title: "Synthetic fiche number \(i)", type: ["project", "feedback", "fact", "decision"][i % 4],
                space: i % 9 == 0 ? .perso : .pro, trust: .user, root: .knowledge, folder: "", project: "knowledge",
                topics: ["topic-\(g)"], created: "2026-01-01", validUntil: nil, expired: false, chars: 400,
                rev: "r\(i)", degree: 2, weight: generator.next(), cluster: "g\(g)", pos: pos))
        }
        let linkList = (0..<links).map { k -> KBLink in
            let a = (k * 7919) % count
            return KBLink(from: a, to: (a + groupCount * (1 + k % 5)) % count)
        }
        let similarList = (0..<similar).map { k -> KBSimilarity in
            let a = (k * 104_729) % count
            return KBSimilarity(a: a, b: (a + groupCount) % count, score: 0.6)
        }
        let clusters = (0..<groupCount).map { g in
            KBCluster(id: "g\(g)", label: "topic-\(g) · more", topics: ["topic-\(g)"], size: count / groupCount, centroid: centres[g], radius: 0.2, spaces: nil)
        }
        return KBGraph(
            rev: "synthetic", layout: KBLayout(method: "synthetic", version: 1, status: .ready, computedAt: nil),
            nodes: nodes, links: linkList, similar: similarList, clusters: clusters,
            facets: KBFacets(types: [:], spaces: [:], folders: [], topics: []),
            counts: KBCounts(notes: count, links: links, similar: similar, dangling: 0, skipped: 0))
    }

    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }

        mutating func nextBits() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func next() -> Double { Double(nextBits() >> 11) / Double(1 << 53) }

        mutating func gauss() -> Double {
            let u = max(next(), 1e-12), v = next()
            return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
        }
    }
}
