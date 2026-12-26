import ImageIO
import PolyCore
import PolyEvaluation
import SwiftUI
import XCTest

/// Stands in for the editor of the app, which this bundle does not have. It holds the part that `MaterialNodeSession`
/// uses, on the real history, so edits, undo and closing can be tested without a window.
@MainActor @Observable final class DocumentEditorState {
    enum Shading { case solid, wireframe, materialPreview }
    let history: TransactionHistory
    let materialNodes = MaterialNodeSession()
    var preview = false
    var shadingMode = Shading.solid
    var errors: [String] = []
    var scenes = 0
    var statusBannerMessage: String?
    var activePaintStroke: Int?
    var activeNodeShaderMaterialID: MaterialID?
    init(_ s: DocumentSnapshot) { history = TransactionHistory(initialSnapshot: s); materialNodes.editor = self }
    var hasActivePreview: Bool { preview }
    var committedSnapshot: DocumentSnapshot { history.committedSnapshot }
    /// Tells its readers about a change when the scene is made again, as in the app.
    var snapshot: DocumentSnapshot { _ = scenes; return history.committedSnapshot }
    func reportTransientError(_ t: String) { errors.append(t) }
    func reevaluateScene() { scenes += 1 }
    func setShaderGraph(_ g: ShaderNodeGraph?, for id: MaterialID) { _ = commit(.setShaderGraph(materialID: id, graph: g)) }
    @discardableResult func commit(_ c: DocumentCommand) -> Bool {
        if case .failed(let e) = history.commit(command: c) { errors.append(e.localizedDescription); return false }
        return true
    }
    func undo() { if !materialNodes.stepBack() { _ = history.undo() } }
}

final class MaterialNodeEditTests: XCTestCase {
    func id(_ n: ShaderNode, _ s: String, _ o: Bool) -> NodeSocketID { .init(node: n.id, socket: s, output: o) }

    func testDroppingAColorImagePreservesThePreviousCardsAndFinish() throws {
        var graph = MaterialNodeStarter.marble.graph()
        let previous = Set(graph.nodes.map(\.id))
        let finish = graph.links.filter { $0.toSocket != "BaseColor" }
        let picture = ImageID()
        try graph.addColorImage(picture)
        try graph.validateNodes()
        XCTAssertTrue(previous.isSubset(of: Set(graph.nodes.map(\.id))))
        XCTAssertEqual(graph.links.filter { $0.toSocket != "BaseColor" }, finish)
        let color = try XCTUnwrap(graph.links.first { $0.toSocket == "BaseColor" })
        XCTAssertEqual(graph.node(color.fromNodeID)?.texture?.imageID, picture)
    }

    func testReadyMaterialsSurviveTidyWithoutOverlap() throws {
        for starter in MaterialNodeStarter.allCases {
            for pictures in [true, false] {
                var g = starter.graph()
                if g.hasOverlaps(pictures: pictures) { print("PRINT authored overlap \(starter) pictures \(pictures)") }
                let before = g.recipe
                g.tidy(pictures: pictures)
                XCTAssertFalse(g.hasOverlaps(pictures: pictures), "\(starter)")
                XCTAssertEqual(g.recipe, before)
                for l in g.links { XCTAssertLessThan(g.node(l.fromNodeID)!.canvasPosition.x, g.node(l.toNodeID)!.canvasPosition.x) }
            }
        }
    }
    func testNewCardsNeverCoverOthersAndGraphStaysValid() throws {
        for starter in MaterialNodeStarter.allCases {
            var g = starter.graph()
            g.tidy(pictures: true)
            for kind in ShaderNodeKind.allCases where kind != .principledOutput {
                var n = kind.fresh()
                n.canvasPosition = g.freeSpot(near: .zero, for: MaterialNodeLayout(n, linked: [], picture: true).size, pictures: true)
                g.nodes.append(n)
                let links = g.links
                g.connectObviously(n.id)
                XCTAssertTrue(Set(links).isSubset(of: Set(g.links)), "\(starter) \(kind) lost a wire")
                try g.validateNodes()
            }
            XCTAssertFalse(g.hasOverlaps(pictures: true))
        }
    }
    func testObviousWiresOnABlankSurface() throws {
        for (kind, input) in [(ShaderNodeKind.noiseTexture, "BaseColor"), (.brickTexture, "BaseColor"), (.colorRamp, "BaseColor"), (.bump, "Normal")] {
            var g = ShaderNodeGraph.beginning(with: MaterialResource(name: "A"))
            let n = kind.fresh(); g.nodes.append(n); g.connectObviously(n.id)
            XCTAssertEqual(g.links.map(\.toSocket), [input], "\(kind)")
            try g.validateNodes()
        }
        var g = ShaderNodeGraph.beginning(with: MaterialResource(name: "A"))
        let bump = ShaderNodeKind.bump.fresh(), noise = ShaderNodeKind.noiseTexture.fresh()
        g.nodes.append(bump); g.connectObviously(bump.id); g.nodes.append(noise); g.connectObviously(noise.id)
        XCTAssertTrue(g.links.contains { $0.fromNodeID == noise.id && $0.toNodeID == bump.id && $0.toSocket == "Height" })
    }
    func testConnectReplacesAndRefusesLoops() throws {
        var g = ShaderNodeGraph.beginning(with: MaterialResource(name: "A"))
        let a = ShaderNodeKind.mixColor.fresh(), b = ShaderNodeKind.mixColor.fresh(); g.nodes += [a, b]
        try g.connect(id(a, "Color", true), to: id(b, "ColorA", false))
        try g.connect(id(a, "Color", true), to: id(b, "ColorA", false))
        XCTAssertEqual(g.links.count, 1)
        let before = g
        XCTAssertThrowsError(try g.connect(id(b, "Color", true), to: id(a, "ColorA", false)))
        XCTAssertEqual(g, before)
    }
    func testANewCurvePointIsTheChosenOne() throws {
        let line: [SIMD2<Double>] = [[0, 0], [0.4, 0.2], [1, 1]]
        for x in [0.2, 0.6, 0.98] {
            let (points, index) = try XCTUnwrap(line.adding([x, 0.5]))
            var curves = ShaderColorCurves()
            curves[.red] = points
            XCTAssertEqual(curves[.red][index], [x, 0.5])
            XCTAssertEqual(curves[.red].count, 4)
        }
        XCTAssertNil(line.adding([0.41, 0.5]), "Too close to another point.")
    }
    func testMenuKeys() {
        let rows: [ShaderNodeKind] = [.rgb, .noiseTexture, .colorRamp, .mixColor]
        XCTAssertNil(rows.best(for: " ")); XCTAssertEqual(rows.best(for: "col"), .rgb); XCTAssertEqual(rows.best(for: "soft"), .rgb)
        XCTAssertEqual(rows.step(from: .rgb, by: 1), .noiseTexture); XCTAssertEqual(rows.step(from: .mixColor, by: 1), .mixColor)
        XCTAssertEqual(rows.step(from: .rgb, by: -1), .rgb); XCTAssertEqual(rows.step(from: nil, by: 1), .rgb)
        XCTAssertNil([ShaderNodeKind]().step(from: nil, by: 1))
    }
    func testRebaseKeepsBothEdits() throws {
        let base = MaterialNodeStarter.marble.graph()
        var mine = base, theirs = base
        mine.nodes[0].parameters["scale"] = .float(9)
        let extra = ShaderNodeKind.math.fresh(); theirs.nodes.append(extra)
        let both = mine.rebased(from: base, onto: theirs)
        XCTAssertEqual(both.nodes[0].parameters["scale"], .float(9)); XCTAssertNotNil(both.node(extra.id)); XCTAssertEqual(both.links, base.links)
        var cut = base; cut.links.removeFirst()
        XCTAssertEqual(cut.rebased(from: base, onto: theirs).links.count, base.links.count - 1)
    }
    func testBlankSurfaceBakesAndKeepsFactors() throws {
        var m = MaterialResource(name: "A"); m.baseColorFactor = [0.2, 0.4, 0.6, 1]; m.roughnessFactor = 0.3; m.metallicFactor = 0.7
        var s = DocumentSnapshot.makeEmpty(name: "S"); s.materials[m.id] = m
        let r = try MaterialNodeBaker.bake(.beginning(with: m), for: m.id, in: s, resolution: 64)
        XCTAssertEqual(r.material.baseColorFactor.x, 0.2, accuracy: 1e-4); XCTAssertEqual(r.material.roughnessFactor, 0.3, accuracy: 1e-4)
        XCTAssertEqual(r.material.metallicFactor, 0.7, accuracy: 1e-4)
    }
}

@MainActor final class MaterialNodeSessionTests: XCTestCase {
    var material = MaterialResource(name: "M")
    func editor(live: Bool = true) async -> DocumentEditorState {
        var s = DocumentSnapshot.makeEmpty(name: "S"); s.materials[material.id] = material
        let e = DocumentEditorState(s)
        if live {
            var g = MaterialNodeStarter.marble.graph(); g.maps = ShaderNodeMaps(resolution: 256)
            e.materialNodes.apply(g, to: material.id); await e.materialNodes.settled()
            XCTAssertNotNil(e.snapshot.materials[material.id]?.shaderGraph?.maps); XCTAssertEqual(e.history.undoCount, 1)
        }
        return e
    }
    func scale(_ e: DocumentEditorState) -> NodeValue? { e.snapshot.materials[material.id]?.shaderGraph?.nodes.first { $0.kind == .waveTexture }?.parameters["scale"] }
    func set(_ e: DocumentEditorState, _ v: Double, _ p: MaterialNodeSession.Phase = .done) {
        e.materialNodes.edit(material.id, phase: p) { g in let i = g.nodes.firstIndex { $0.kind == .waveTexture }!; g.nodes[i].parameters["scale"] = .float(v) }
    }
    func testEditsDuringABakeKeepTheLastValueInOneStep() async {
        let e = await editor()
        for i in 2...12 { set(e, Double(i)); try? await Task.sleep(for: .milliseconds(3)) }
        await e.materialNodes.settled()
        XCTAssertEqual(scale(e), .float(12)); XCTAssertEqual(e.history.undoCount, 2); XCTAssertFalse(e.materialNodes.isBusy)
    }
    func testWaitingForAnEditBringsItIntoTheDocument() async {
        let e = await editor(); set(e, 7); set(e, 9, .moving)
        XCTAssertTrue(e.materialNodes.hasUnfinished); XCTAssertNotEqual(scale(e), .float(9))
        await e.materialNodes.settled(within: .seconds(60))
        XCTAssertFalse(e.materialNodes.hasUnfinished); XCTAssertEqual(scale(e), .float(9))
        set(e, 3); e.materialNodes.discardAll()
        XCTAssertFalse(e.materialNodes.hasUnfinished); XCTAssertEqual(scale(e), .float(9))
    }
    func testSliderShowsQuickLooksAndCommitsOnce() async {
        let e = await editor(), before = e.snapshot.revision, scenes = e.scenes
        for i in 2...30 { set(e, Double(i) / 2, .moving); XCTAssertEqual(e.snapshot.revision, before); try? await Task.sleep(for: .milliseconds(15)) }
        XCTAssertGreaterThan(e.scenes, scenes)
        set(e, 15.5); await e.materialNodes.settled()
        XCTAssertEqual(scale(e), .float(15.5)); XCTAssertEqual(e.history.undoCount, 2)
        XCTAssertEqual(e.snapshot.materials[material.id]?.shaderGraph?.maps?.resolution, 256)
        var shown = e.snapshot; e.materialNodes.show(in: &shown); XCTAssertEqual(shown.materials, e.snapshot.materials)
    }
    func testLostSliderEndStillCommits() async {
        let e = await editor(); set(e, 7, .moving); await e.materialNodes.settled(); XCTAssertEqual(scale(e), .float(7))
        set(e, 8, .streaming); try? await Task.sleep(for: .milliseconds(600)); await e.materialNodes.settled(); XCTAssertEqual(scale(e), .float(8))
    }
    func testUndoDuringABakeDropsOnlyThatEdit() async {
        let e = await editor(), old = e.snapshot
        set(e, 9); XCTAssertTrue(e.materialNodes.hasDrafts); e.undo()
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(e.snapshot, old); XCTAssertFalse(e.materialNodes.isBusy)
        set(e, 9); e.commit(.createMaterial(material: MaterialResource(name: "Later"))); e.undo()
        await e.materialNodes.settled()
        XCTAssertEqual(e.snapshot.materials.count, 1); XCTAssertEqual(scale(e), .float(9))
    }
    func testOtherChangesSurvive() async {
        let e = await editor(); set(e, 5)
        var m = e.snapshot.materials[material.id]!; m.name = "Renamed"; e.commit(.updateMaterial(material: m))
        await e.materialNodes.settled()
        XCTAssertEqual(e.snapshot.materials[material.id]?.name, "Renamed"); XCTAssertEqual(scale(e), .float(5))
    }
    func testDeletedMaterial() async {
        let e = await editor(); set(e, 5); e.commit(.deleteMaterial(materialID: material.id)); await e.materialNodes.settled()
        XCTAssertNil(e.snapshot.materials[material.id]); XCTAssertTrue(e.materialNodes.drafts.isEmpty); XCTAssertEqual(e.errors, [])
    }
    func testClosedDocument() async {
        let e = await editor(), old = e.snapshot; set(e, 5); e.materialNodes.close(); set(e, 6)
        try? await Task.sleep(for: .milliseconds(500)); XCTAssertEqual(e.snapshot, old); XCTAssertFalse(e.materialNodes.isBusy)
        weak var gone: DocumentEditorState?
        do { let f = await editor(); set(f, 5); f.materialNodes.close(); gone = f }
        try? await Task.sleep(for: .milliseconds(500)); XCTAssertNil(gone)
    }
    func testAnOpenPreviewHoldsTheEditAndCloseGivesUp() async {
        let e = await editor(), old = e.snapshot; e.preview = true; set(e, 5)
        let start = ContinuousClock.now; await e.materialNodes.settled(within: .milliseconds(700))
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5)); XCTAssertEqual(e.snapshot, old)
        e.preview = false; await e.materialNodes.settled(); XCTAssertEqual(scale(e), .float(5))
    }
    func testMovingACardMakesNoImages() async {
        let e = await editor(), images = e.snapshot.images
        e.materialNodes.edit(material.id) { $0.nodes[0].canvasPosition = [900, 3] }
        XCTAssertFalse(e.materialNodes.isBusy); XCTAssertEqual(e.snapshot.images, images)
        XCTAssertEqual(e.snapshot.materials[material.id]?.shaderGraph?.nodes[0].canvasPosition, [900, 3])
        set(e, 4); e.materialNodes.edit(material.id) { $0.nodes[0].canvasPosition = [50, 60] }; await e.materialNodes.settled()
        XCTAssertEqual(e.snapshot.materials[material.id]?.shaderGraph?.nodes[0].canvasPosition, [50, 60]); XCTAssertEqual(scale(e), .float(4))
    }
    func testFailureKeepsTheDraft() async {
        let e = await editor(), old = e.snapshot
        e.materialNodes.edit(material.id) { $0.remove($0.nodes.first { $0.kind == .principledOutput }!.id) }
        await e.materialNodes.settled()
        XCTAssertNotNil(e.materialNodes.drafts[material.id]?.problem); XCTAssertEqual(e.snapshot, old)
        e.undo(); XCTAssertTrue(e.materialNodes.drafts.isEmpty); XCTAssertEqual(e.materialNodes.graph(for: material.id), old.materials[material.id]?.shaderGraph)
    }
    func testUnwrapIsOfferedAndIsOneStep() async {
        let e = await editor(live: false)
        let mesh = MeshHandle.cube()
        let bare = mesh
        let o = SceneObject(name: "Ball", collectionID: e.snapshot.rootCollectionID, kind: .mesh(.init(meshID: bare.meshID, materialSlots: [material.id])))
        XCTAssertTrue(e.commit(.addObject(object: o, mesh: bare)))
        var g = MaterialNodeStarter.marble.graph(); g.maps = ShaderNodeMaps(resolution: 256, surface: .init(objectID: o.id))
        e.materialNodes.apply(g, to: material.id); await e.materialNodes.settled()
        XCTAssertEqual(e.materialNodes.drafts[material.id]?.needsUnwrap, true, e.materialNodes.drafts[material.id]?.problem ?? "no problem")
        let steps = e.history.undoCount
        e.materialNodes.retry(material.id, unwrap: true); await e.materialNodes.settled()
        XCTAssertNil(e.materialNodes.drafts[material.id]?.problem); XCTAssertEqual(e.history.undoCount, steps + 1)
        await e.materialNodes.checkSurface(of: material.id); XCTAssertEqual(e.materialNodes.surfaces[material.id], .current)
    }
    func testRemoveNodesKeepsTheLook() async {
        let e = await editor(), old = e.snapshot.materials[material.id]!
        e.materialNodes.removeNodes(from: material.id)
        for _ in 0..<200 where e.snapshot.materials[material.id]?.shaderGraph != nil { try? await Task.sleep(for: .milliseconds(20)) }
        let new = e.snapshot.materials[material.id]!
        XCTAssertNil(new.shaderGraph); XCTAssertEqual(new.baseColorTexture?.imageID, old.baseColorTexture?.imageID); XCTAssertNotNil(new.baseColorTexture)
    }
}

final class MaterialNodeBeginningTests: XCTestCase {
    func pixel(_ i: PolyCore.ImageResource) -> [Int] {
        let s = CGImageSourceCreateWithData(i.encodedBytes as CFData, nil)!, c = CGImageSourceCreateImageAtIndex(s, 0, nil)!
        let d = c.dataProvider!.data! as Data, n = c.bitsPerPixel / 8, at = (c.height / 2) * c.bytesPerRow + (c.width / 2) * n
        return (0..<n).map { Int(d[at + $0]) }
    }
    func image(_ v: [UInt8]) throws -> PolyCore.ImageResource {
        .init(name: "I", format: .png, width: 4, height: 4, encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data((0..<16).flatMap { _ in v }), width: 4, height: 4).get())
    }
    func testTintFinishAndOpacitySurvive() throws {
        let color = try image([255, 255, 255, 128]), finish = try image([255, 200, 100, 255])
        var m = MaterialResource(name: "A")
        m.baseColorTexture = .init(imageID: color.id); m.metallicRoughnessTexture = .init(imageID: finish.id)
        m.baseColorFactor = [1, 0.5, 0, 0.5]; m.roughnessFactor = 0.5; m.metallicFactor = 0.25; m.alphaMode = .blend
        var s = DocumentSnapshot.makeEmpty(name: "S"); s.materials[m.id] = m; s.images = [color.id: color, finish.id: finish]
        var g = ShaderNodeGraph.beginning(with: m, images: s.images)
        try g.validateNodes(); XCTAssertFalse(g.hasOverlaps(pictures: true)); XCTAssertEqual(ShaderNodeGraph.leftOut(of: m), [])
        g.maps = .init(resolution: 256)
        let r = try MaterialNodeBaker.bake(g, for: m.id, in: s)
        func made(_ b: TextureBinding?) throws -> [Int] { pixel(try XCTUnwrap(r.images.first { $0.id == b?.imageID })) }
        let c = try made(r.material.baseColorTexture), f = try made(r.material.metallicRoughnessTexture)
        for (a, b) in zip(c, [255, 188, 0, 64]) { XCTAssertEqual(a, b, accuracy: 2, "\(c)") }
        XCTAssertEqual(f[1], 100, accuracy: 2, "\(f)"); XCTAssertEqual(f[2], 25, accuracy: 2, "\(f)")
        XCTAssertEqual(r.material.alphaMode, .blend)
        // An opaque material ignores the opacity of its picture and must stay opaque.
        m.alphaMode = .opaque; s.materials[m.id] = m
        XCTAssertEqual(try MaterialNodeBaker.bake(.beginning(with: m), for: m.id, in: s, resolution: 64).material.alphaMode, .opaque)
    }
    func testWhatCannotBeKeptIsSaid() throws {
        var m = MaterialResource(name: "A"); let id = ImageID()
        m.baseColorTexture = .init(imageID: id, udimTiles: [1002: id]); m.normalTexture = .init(imageID: id, uvLayerID: 3)
        let notes = ShaderNodeGraph.leftOut(of: m); XCTAssertEqual(notes.count, 2); XCTAssertTrue(notes[0].contains("color") && notes[1].contains("bumps"))
        XCTAssertFalse(ShaderNodeGraph.beginning(with: m).nodes.contains { $0.name == "Color Image" })
    }
}

extension MaterialNodeSessionTests {
    func testLinkedSliderPreviewAndWireDropChangeBothMaterials() async throws {
        let e = await editor(), nodes = e.materialNodes
        var graph = MaterialNodeStarter.marble.graph()
        graph.maps = .init(resolution: 256)
        let peer = MaterialResource(name: "Peer", shaderGraph: graph)
        XCTAssertTrue(e.commit(.createMaterial(material: peer)))
        nodes.linkColor(from: material.id, to: peer.id)
        await nodes.settled()
        let before = e.snapshot, count = e.history.undoCount
        XCTAssertNotNil(before.materials[peer.id]?.shaderGraph?.colorGroup)
        set(e, 8.5, .moving)
        let end = ContinuousClock.now + .seconds(15)
        while nodes.working.contains(material.id), ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        var preview = e.snapshot
        nodes.show(in: &preview)
        for id in [material.id, peer.id] {
            XCTAssertNotEqual(preview.materials[id]?.baseColorTexture, before.materials[id]?.baseColorTexture)
            let wave = preview.materials[id]?.shaderGraph?.nodes.first { $0.kind == .waveTexture }
            XCTAssertEqual(wave?.parameters["scale"], .float(8.5))
        }
        XCTAssertEqual(e.snapshot.revision, before.revision)
        set(e, 8.5)
        await nodes.settled()
        XCTAssertEqual(e.history.undoCount, count + 1)
        let after = e.snapshot
        var edit = try XCTUnwrap(after.materials[peer.id]?.shaderGraph)
        let surface = try XCTUnwrap(edit.nodes.first { $0.kind == .principledOutput })
        var color = ShaderNodeKind.rgb.fresh()
        color.parameters["color"] = .color([0.4, 0.3, 0.2, 1])
        edit.nodes.append(color)
        let board = NodeBoardState()
        let from = NodeSocketID(node: color.id, socket: "Color", output: true)
        let dot = CGPoint(x: 0, y: 40)
        let card = NodeBoardCard(id: surface.id, position: [300,0], size: CGSize(width: 200, height: 120),
                                 inputs: [.init(name: "BaseColor", color: .red, point: dot, row: 30..<50)], outputs: [])
        let request = board.pull(from, to: board.onScreen(card, dot), ended: true, cards: [card], links: edit.links,
                                 start: { .init(source: $0, color: .red, name: "") }, main: { _, _ in nil })
        guard case .connect(let a, let b, _)? = request else { return XCTFail("Missed the Color socket") }
        try edit.connect(a, to: b)
        nodes.apply(edit, to: peer.id, label: "Connect Nodes")
        await nodes.settled()
        XCTAssertTrue(e.errors.isEmpty, e.errors.joined())
        for id in [material.id, peer.id] {
            XCTAssertEqual(e.snapshot.materials[id]?.baseColorFactor.x ?? 0, 0.4, accuracy: 0.001)
            XCTAssertNil(e.snapshot.materials[id]?.baseColorTexture)
        }
        e.undo()
        XCTAssertEqual(e.snapshot.semanticHash(), after.semanticHash())
        nodes.unlinkColor(peer.id)
        XCTAssertNil(e.snapshot.materials[peer.id]?.shaderGraph?.colorGroup)
    }
}
