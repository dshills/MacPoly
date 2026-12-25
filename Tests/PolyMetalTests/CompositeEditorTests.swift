import CoreGraphics
import ImageIO
import PolyCore
import PolyEvaluation
import PolyMetal
import XCTest

@MainActor private final class Host: CompositeHost {
    var scene: DocumentSnapshot
    private(set) var stored = 0
    private(set) var errors: [String] = []
    var width = 320, height = 180
    var engine = RenderEngineKind.pathTracer

    init() {
        var scene = DocumentSnapshot.makeEmpty(name: "Test")
        for name in ["Red", "Blue", "Gold"] {
            let mesh = MeshHandle.cube(), material = MaterialResource(name: "\(name) Paint")
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            (scene.meshes[mesh.meshID], scene.materials[material.id], scene.objects[object.id]) = (mesh, material, object)
            scene.objectOrder.append(object.id)
        }
        self.scene = scene
    }

    var compositeGraph: CompositeGraph? { scene.compositeGraph }
    var hasShot = true
    var compositeShot: CompositeShot? { hasShot ? CompositeShot(snapshot: scene, width: width, height: height, engine: engine) : nil }
    func store(_ graph: CompositeGraph?) -> Bool {
        stored += 1
        scene.compositeGraph = graph
        scene.revision += 1
        return true
    }
    func reportTransientError(_ message: String) { errors.append(message) }
    var isAgentBuilding = false
    func personMayEdit() -> Bool {
        if isAgentBuilding { errors.append("An agent is building.") }
        return !isAgentBuilding
    }
}

/// The compositing canvas without a screen.
@MainActor final class CompositeEditorTests: XCTestCase {
    private var host = Host()
    private var films = FixtureFilms()
    private var session = CompositeSession()

    override func setUp() async throws {
        (host, films) = (Host(), FixtureFilms())
        session = CompositeSession(films: films, usesMetal: false)
        session.host = host
        session.rest = .milliseconds(60)
    }

    override func tearDown() async throws { session.close() }

    private func wait(_ what: String, _ isReady: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(90)
        while !isReady() {
            guard ContinuousClock.now < limit else { throw CompositeError("Waited too long for \(what). Problem: \(session.problem?.message ?? "none")") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func settled() async throws { try await wait("the full picture") { session.isSharp && !session.isWorking } }

    private func operation(_ name: String) throws -> CompositeOperation {
        try XCTUnwrap(CompositeOperation.menu(canvas: .init(width: 320, height: 180)).first { $0.typeName == name }, name)
    }

    @discardableResult private func add(_ name: String, after: NodeID? = nil) throws -> NodeID {
        let operation = try operation(name)
        var id: NodeID?
        XCTAssertTrue(session.edit(.done) { id = try $0.insert(operation, near: .zero, after: after, pictures: true) }, host.errors.last ?? "")
        return try XCTUnwrap(id)
    }

    private func bytes(_ made: CompositeMade?) throws -> Data { try XCTUnwrap(made?.image.dataProvider?.data as Data?) }

    // MARK: - Editing (COMP-02, COMP-03)

    func testNothingMovesWhileAnAgentBuilds() throws {
        session.open()
        session.begin()
        let glow = try add("glare"), before = host.scene.compositeGraph, stored = host.stored
        host.isAgentBuilding = true
        for phase in [NodeEditPhase.moving, .streaming, .done] {
            XCTAssertFalse(session.edit(phase) { try $0.change(glow) { try $0.set("strength", .float(3)) } })
            XCTAssertFalse(session.hasDraft, "A drag may not even begin.")
        }
        XCTAssertEqual(host.errors.count, 3)
        XCTAssertEqual(session.graph, before)
        XCTAssertEqual(host.stored, stored)
        host.isAgentBuilding = false
        XCTAssertTrue(session.edit { try $0.change(glow) { try $0.set("strength", .float(3)) } })
        XCTAssertEqual(host.stored, stored + 1)
    }

    func testEveryOperationCanBeAddedShownAndUndoneInOneStep() async throws {
        session.open()
        session.begin()
        XCTAssertEqual(host.stored, 1)
        XCTAssertEqual(host.scene.compositeGraph?.isActive, true)
        for item in CompositeOperation.menu(canvas: .init(width: 320, height: 180)) {
            let before = host.stored, id = try add(item.typeName)
            XCTAssertEqual(host.stored, before + 1, item.typeName)
            let graph = try XCTUnwrap(session.graph)
            try graph.validateStructure()
            XCTAssertNotNil(graph.layout?[id])
            // Every card has a way to change what the operation needs.
            let layout = graph.cardLayout(try XCTUnwrap(graph.node(id)), pictures: true)
            for port in item.ports { XCTAssertNotNil(layout.card(id, at: .zero).socket(port.name, output: false), "\(item.typeName) \(port.name)") }
        }
        XCTAssertEqual(host.errors, [])
    }

    func testCardsNeverOverlap() throws {
        session.begin()
        for name in ["glare", "vignette", "colorBalance", "defocus", "depthMask", "objectMask", "curves", "colorRamp"] { try add(name) }
        func check(_ graph: CompositeGraph, _ name: String) {
            let places = graph.places(pictures: true)
            let frames = graph.nodes.map { CGRect(origin: CGPoint(x: places[$0.id]!.x, y: places[$0.id]!.y), size: graph.cardLayout($0, pictures: true).size) }
            for i in frames.indices { for j in frames.indices where j > i { XCTAssertFalse(frames[i].intersects(frames[j]), "\(name): \(graph.nodes[i].name) and \(graph.nodes[j].name)") } }
        }
        check(try XCTUnwrap(session.graph), "added")
        for look in CompositeLook.allCases {
            var graph = try look.graph(canvas: .init(width: 320, height: 180), options: .init(distance: 5, objects: []))
            graph.tidy(pictures: true)
            check(graph, look.title)
        }
    }

    func testNoWireOfALookRunsBehindACard() throws {
        for look in CompositeLook.allCases {
            for pictures in [true, false] {
                let graph = try look.graph(canvas: .init(width: 1920, height: 1080), options: .init(objects: [host.scene.objectOrder[0]])), places = graph.places(pictures: pictures)
                for wire in graph.links {
                    let from = try XCTUnwrap(places[wire.fromNodeID]), to = try XCTUnwrap(places[wire.toNodeID])
                    let source = graph.cardLayout(try XCTUnwrap(graph.node(wire.fromNodeID)), pictures: pictures), target = graph.cardLayout(try XCTUnwrap(graph.node(wire.toNodeID)), pictures: pictures)
                    let line = CompositeCardLayout.wire(from: from + [Double(CompositeCardLayout.width), Double(source.resultY)], to: to + [0, Double(target.inputY(wire.toSocket))])
                    for node in graph.nodes where node.id != wire.fromNodeID && node.id != wire.toNodeID {
                        let place = places[node.id]!, card = CGRect(origin: CGPoint(x: place.x, y: place.y), size: graph.cardLayout(node, pictures: pictures).size)
                        XCTAssertFalse(line.contains { card.contains(CGPoint(x: $0.x, y: $0.y)) }, "\(look.title): the wire to \(wire.toSocket) runs behind \(graph.title(of: node.id))")
                    }
                }
            }
        }
    }

    func testOnlyMacPolysOwnPlacesMakeRoomForWires() throws {
        var graph = try CompositeLook.objectInColor.graph(canvas: .init(width: 1920, height: 1080), options: .init(objects: [host.scene.objectOrder[0]]))
        let automatic = graph.places(pictures: true)
        // Placed by a person, all in one row, so the wire from Render to Above runs behind a card.
        graph.layout = Dictionary(uniqueKeysWithValues: graph.nodes.enumerated().map { ($0.element.id, [Double($0.offset) * 320, 40]) })
        let own = try XCTUnwrap(graph.layout)
        func check(_ graph: CompositeGraph, _ what: String) {
            for pictures in [true, false] { XCTAssertEqual(graph.places(pictures: pictures).filter { $0.key != CompositeGraph.outputCard }, own, what) }
        }
        check(graph, "Placed by a person")
        check(try JSONDecoder().decode(CompositeGraph.self, from: JSONEncoder().encode(graph)), "Saved and opened")
        // Another setting or wire moves nothing either.
        let color = try XCTUnwrap(graph.nodes.first { $0.operation.typeName == "hueSaturation" }?.id)
        try graph.change(color) { try $0.set("saturation", .float(0.5)) }
        graph.disconnectAll(color)
        check(graph, "Changed")
        // Asked for, the cards are arranged.
        graph = try CompositeLook.objectInColor.graph(canvas: graph.canvas, options: .init(objects: [host.scene.objectOrder[0]]))
        graph.layout = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, [0, 0]) })
        graph.tidy(pictures: true)
        XCTAssertEqual(Set(graph.layout!.values), Set(automatic.filter { $0.key != CompositeGraph.outputCard }.values))
    }

    func testAMaskIsMadeOnceWhileSlidersMove() async throws {
        session.open()
        let objects = host.scene.objectOrder
        func choose(_ object: ObjectID) throws { let look = try CompositeLook.objectInColor.graph(canvas: .init(width: 320, height: 180), options: .init(objects: [object])); session.edit { $0 = look } }
        session.begin()
        try choose(objects[0])
        try await settled()
        try await wait("the cards") { session.pictures.count == session.graph?.nodes.count }
        XCTAssertTrue(films.requests.contains { !$0.masks.isEmpty })
        let asked = films.requests.count
        let color = try XCTUnwrap(session.graph?.nodes.first { $0.operation.typeName == "hueSaturation" }?.id)
        for step in 1...10 { session.edit(step == 10 ? .done : .moving) { try $0.change(color) { try $0.set("saturation", .float(Double(step) / 10)) } } }
        try await settled()
        XCTAssertEqual(films.requests.count, asked, "A slider must not trace the mask again.")
        // Another object needs its mask, and no new picture.
        try choose(objects[1])
        try await settled()
        XCTAssertTrue(films.requests.dropFirst(asked).allSatisfy { !$0.masks.isEmpty })
        XCTAssertGreaterThan(films.requests.count, asked)
    }

    func testAnAddedEffectWorksAtOnce() throws {
        session.begin()
        let end = try XCTUnwrap(session.graph?.outputs[0].node), glow = try add("glare")
        XCTAssertEqual(session.graph?.outputs[0].node, glow)
        XCTAssertTrue(session.graph?.links.contains { $0.fromNodeID == end && $0.toNodeID == glow } == true)
        // Added after a card in the middle it goes between that card and the next.
        let color = try add("colorBalance", after: end)
        XCTAssertEqual(session.graph?.outputs[0].node, glow)
        XCTAssertTrue(session.graph?.links.contains { $0.fromNodeID == color && $0.toNodeID == glow } == true)
        // Focus needs distances, which come along.
        let focus = try add("defocus")
        let linked = try XCTUnwrap(session.graph?.linkedInputs(of: focus)), ports = try operation("defocus").ports.map(\.name)
        XCTAssertEqual(linked, Set(ports.filter { $0 != "Mask" }))
    }

    func testAnAddedMaskLimitsTheChosenEffect() throws {
        session.begin()
        let start = try XCTUnwrap(session.graph?.original), color = try add("colorBalance"), key = try add("separateChannel", after: color)
        let links = try XCTUnwrap(session.graph?.links)
        XCTAssertTrue(links.contains { $0.fromNodeID == start && $0.toNodeID == key })
        XCTAssertTrue(links.contains { $0.fromNodeID == key && $0.toNodeID == color && $0.toSocket == "Mask" })
        XCTAssertEqual(session.graph?.outputs[0].node, color)
    }

    func testASliderIsOneStepAndUndoDropsOnlyTheDraft() async throws {
        session.open()
        session.begin()
        let id = try add("exposure"), key = try XCTUnwrap(operation("exposure").info.settings.first?.key), before = host.stored, stored = host.scene.compositeGraph
        for step in 1...20 { session.edit(.moving) { try $0.change(id) { try $0.set(key, .float(Double(step) / 20)) } } }
        XCTAssertEqual(host.stored, before)
        XCTAssertTrue(session.hasDraft)
        XCTAssertTrue(session.stepBack())
        XCTAssertEqual(session.graph, stored)
        XCTAssertFalse(session.stepBack())
        session.edit(.moving) { try $0.change(id) { try $0.set(key, .float(0.5)) } }
        session.edit { try $0.change(id) { try $0.set(key, .float(0.75)) } }
        XCTAssertEqual(host.stored, before + 1)
        XCTAssertEqual(host.scene.compositeGraph?.node(id)?.operation.value(key), .float(0.75))
        // Color panels never say that they are done.
        session.edit(.streaming) { try $0.change(id) { try $0.set(key, .float(0.25)) } }
        XCTAssertEqual(host.stored, before + 1)
        try await wait("the stream to end") { host.stored == before + 2 }
        // A save in the middle of a drag takes the draft along.
        session.edit(.moving) { try $0.change(id) { try $0.set(key, .float(1)) } }
        XCTAssertTrue(session.finish())
        XCTAssertEqual(host.stored, before + 3)
    }

    func testARefusedEditSaysWhyAndChangesNothing() throws {
        session.begin()
        let id = try add("glare"), graph = session.graph, stored = host.stored
        XCTAssertFalse(session.edit { try $0.connect(id, to: id, port: "Image") })
        XCTAssertEqual(session.graph, graph)
        XCTAssertEqual(host.stored, stored)
        XCTAssertEqual(host.errors.count, 1)
        let wire = try XCTUnwrap(graph?.wires().last)
        XCTAssertFalse(session.edit { try $0.cut(wire) })
        XCTAssertEqual(host.errors.count, 2)
    }

    // MARK: - Live result (COMP-04)

    func testNothingIsRenderedAgainWhileSlidersCardsAndSwitchesMove() async throws {
        session.open()
        session.begin()
        let id = try add("exposure"), key = try XCTUnwrap(operation("exposure").info.settings.first?.key)
        try await settled()
        try await wait("the cards") { session.pictures.count == 2 }
        let asked = films.requests.count, dark = try bytes(session.picture)
        for step in 1...10 { session.edit(step == 10 ? .done : .moving) { try $0.change(id) { try $0.set(key, .float(Double(step) / 5)) } } }
        try await wait("a brighter picture") { (try? bytes(session.picture)) != dark }
        try await settled()
        XCTAssertEqual(films.requests.count, asked)
        // Moving a card and switching the graph on or off do not even make a new picture.
        let shows = session.shows
        session.edit { $0.layout = [id: [900, 40]] }
        session.setActive(false)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(session.shows, shows)
        XCTAssertFalse(session.isWorking)
        // Another scene does.
        host.scene.objects[host.scene.objectOrder[0]]?.transform.translation = [1, 0, 0]
        session.refresh()
        try await wait("a new render") { films.requests.count > asked }
    }

    func testTheSameShotIsAlwaysRecognized() async throws {
        let shot = try XCTUnwrap(host.compositeShot), graph = CompositeGraph.starter(canvas: shot.canvas), shelf = CompositeFilmShelf(films: films)
        let needs = try graph.resolution(for: shot.canvas, showing: graph.outputs[0].node).requirements
        var kept: [[Int: Int]] = []
        for i in 0..<400 {
            _ = try await shelf.films(needs, shot: shot, canvas: shot.canvas, tracing: shot.tracing, isDraft: true)
            // Dictionaries order their keys by where they lie in memory, which this moves about.
            kept.append(Dictionary(uniqueKeysWithValues: (0...i % 40).map { ($0, $0) }))
        }
        let made = await shelf.made
        XCTAssertEqual(made, 1, "A render that is at hand must not be made again.")
    }

    func testAnyCardCanBeShownIncludingDistancesAndMasks() async throws {
        session.open()
        session.begin()
        let mask = try add("depthMask")
        try await settled()
        let finished = try bytes(session.picture)
        session.show(mask)
        try await settled()
        XCTAssertNotEqual(try bytes(session.picture), finished)
        let distance = try XCTUnwrap(session.graph?.nodes.first { if case .input(let read) = $0.operation { read.pass == "Depth" } else { false } }?.id)
        session.show(distance)
        try await settled()
        XCTAssertNil(session.problem)
        // A card that is gone gives way to the finished picture.
        session.edit { try $0.remove([distance]) }
        XCTAssertNil(session.shown)
    }

    func testThePlainShotIsShownBeforeThereAreCards() async throws {
        session.open()
        try await settled()
        XCTAssertNil(session.graph)
        XCTAssertEqual(host.stored, 0)
        let shows = session.shows
        session.refresh()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(session.shows, shows)
    }

    func testTheFullPictureFollowsTheQuickOne() async throws {
        (host.width, host.height) = (1200, 675)
        session.open()
        session.begin()
        try await wait("the quick picture") { session.picture != nil }
        XCTAssertEqual(session.picture?.canvas.width, 960)
        try await settled()
        XCTAssertEqual(session.picture?.canvas.width, 1200)
        XCTAssertEqual(session.picture?.canvas.height, 675)
    }

    func testAFailureSaysWhatHelpsAndTryingAgainWorks() async throws {
        host.engine = .raster
        films.refusal = "This needs Realistic."
        session.open()
        session.begin()
        try await wait("the problem") { session.problem != nil }
        XCTAssertEqual(session.problem, .init(message: "This needs Realistic.", needsRealistic: true))
        XCTAssertFalse(session.isWorking)
        films.refusal = nil
        session.refresh(again: true)
        try await settled()
        XCTAssertNil(session.problem)
    }

    // MARK: - Sources and masks (COMP-05)

    func testClickingThePictureFillsAMask() async throws {
        session.open()
        session.begin()
        let mask = try add("objectMask"), red = host.scene.objectOrder[0]
        host.scene.objects[red]?.transform.translation = [0, 0, 0]
        session.picking = mask
        session.edit { try $0.toggleTarget(red.rawValue, on: mask) }
        guard case .effect(let effect)? = session.graph?.node(mask)?.operation else { return XCTFail() }
        XCTAssertEqual(effect.targets, [red.rawValue])
        session.show(mask)
        try await settled()
        XCTAssertTrue(films.requests.contains { $0.masks.contains { $0.objects == [red] } })
        // The name of the object does not matter, only the object.
        let asked = films.requests.count
        host.scene.objects[red]?.name = "Renamed"
        session.edit { try $0.toggleTarget(red.rawValue, on: mask) }
        guard case .effect(let empty)? = session.graph?.node(mask)?.operation else { return XCTFail() }
        XCTAssertEqual(empty.targets, [])
        XCTAssertGreaterThanOrEqual(films.requests.count, asked)
    }

    func testSourcesAreNamedOnceAndUnusedNamesAreForgotten() throws {
        session.begin()
        let id = try XCTUnwrap(session.graph?.original), camera = ObjectID(), other = CompositeSource.render(scene: nil, layer: nil, camera: camera)
        XCTAssertTrue(session.edit { try $0.use(other, named: "Side Camera", on: id) })
        XCTAssertEqual(session.graph?.sources, ["Side Camera": other])
        XCTAssertTrue(session.edit { try $0.use(.shot, named: "This Shot", on: id) })
        XCTAssertEqual(session.graph?.sources, ["Render": .shot])
        // Nine cameras are one too many, and the ninth changes nothing.
        for i in 0..<CompositeGraph.maximumRenderSources {
            var added: NodeID?
            let shot = try operation("input")
            session.edit { added = try $0.insert(shot, near: .zero, after: nil, pictures: true) }
            let source = CompositeSource.render(scene: nil, layer: nil, camera: ObjectID())
            XCTAssertEqual(session.edit { try $0.use(source, named: "Camera", on: XCTUnwrap(added)) }, i < CompositeGraph.maximumRenderSources - 1)
        }
    }

    func testAnotherPassTakesAwayWiresThatCannotCarryIt() throws {
        session.begin()
        let focus = try add("defocus")
        let id = try XCTUnwrap(session.graph?.nodes.first { if case .input(let read) = $0.operation { read.pass == "Depth" } else { false } }?.id)
        XCTAssertTrue(session.graph?.links.contains { $0.fromNodeID == id && $0.toNodeID == focus } == true)
        let picture = try XCTUnwrap(CompositeRenderPass.all(custom: []).first { $0.pass == "Combined" })
        session.edit { try $0.read(picture, on: id) }
        XCTAssertFalse(session.graph?.links.contains { $0.fromNodeID == id && $0.toNodeID == focus } == true)
        try XCTUnwrap(session.graph).validateStructure()
    }

    // MARK: - Looks (COMP-07)

    func testEveryLookIsDrawnOnTheShotAndIsAnOrdinaryGraph() async throws {
        (host.width, host.height) = (160, 90)
        session.open()
        session.drawLooks(objects: [host.scene.objectOrder[0]])
        try await wait("the looks") { session.looks.count == CompositeLook.allCases.count }
        var seen = Set<Data>()
        for look in CompositeLook.allCases {
            let made = try XCTUnwrap(session.looks[look]).get()
            seen.insert(try bytes(made))
            session.use(look, objects: [host.scene.objectOrder[0]])
            XCTAssertEqual(session.graph?.isActive, true)
            try await settled()
            XCTAssertNil(session.problem, look.title)
        }
        XCTAssertEqual(seen.count, CompositeLook.allCases.count)
        XCTAssertEqual(host.errors, [])
    }

    func testClosingStopsTheWork() async throws {
        session.open()
        session.begin()
        session.close()
        let shows = session.shows
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(session.shows, shows)
        XCTAssertNil(session.picture)
    }

    func testAPictureInTheWorksDoesNotReturnAfterItsShotIsGone() async throws {
        session.open()
        session.begin()
        // Let the quick picture start.
        try await wait("the first render") { !films.requests.isEmpty }
        host.hasShot = false
        session.refresh()
        let shows = session.shows
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(session.shows, shows)
        XCTAssertNil(session.picture)
        XCTAssertFalse(session.isWorking)
        host.hasShot = true
        session.refresh()
        try await settled()
        XCTAssertNotNil(session.picture)
    }

    func testSearchFindsStepsByWhatTheyDo() {
        let menu = CompositeOperation.menu(canvas: .init(width: 320, height: 180))
        XCTAssertEqual(menu.matching("").flatMap(\.operations).count, menu.count)
        XCTAssertEqual(menu.matching("vign").flatMap(\.operations).first?.typeName, "vignette")
        XCTAssertTrue(menu.matching("zzzz").isEmpty)
    }

    func testDisplayKeepsTheOrderOfBrightness() throws {
        let canvas = CompositeCanvas(width: 64, height: 1)
        var pixels = (0..<64).map { SIMD4<Float>(repeating: Float($0) / 32) }
        for i in pixels.indices { pixels[i].w = 1 }
        let tile = CompositeTile(region: .init(x: 0, y: 0, width: 64, height: 1), pixels: pixels)
        let image = try XCTUnwrap(CompositeDisplay.image(tile, look: .init(host.scene)))
        XCTAssertEqual(image.width, canvas.width)
        let data = try XCTUnwrap(image.dataProvider?.data as Data?), step = image.bitsPerPixel / 8
        let reds = (0..<64).map { data[$0 * step + 1] }
        XCTAssertEqual(reds, reds.sorted())
        XCTAssertGreaterThan(reds.last!, 200)
    }

    // MARK: - With the real renderer, small and Quick

    func testTheFullPictureIsTheOneThatRendersMake() async throws {
        host.scene = .makeDefault()
        host.engine = .raster
        session = CompositeSession(films: SceneFilmSource())
        session.host = host
        session.rest = .milliseconds(60)
        session.open()
        session.begin()
        let id = try add("exposure"), key = try XCTUnwrap(operation("exposure").info.settings.first?.key)
        session.edit { try $0.change(id) { try $0.set(key, .float(-0.8)) } }
        try await settled()
        let shot = try XCTUnwrap(host.compositeShot), graph = try XCTUnwrap(session.graph)
        let png = try CompositeRenderer().png(graph, of: shot.request(shot.canvas, engine: .raster, tracing: shot.tracing, isDraft: false))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil)), image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(try bytes(session.picture), try XCTUnwrap(image.dataProvider?.data as Data?))
    }

    func testAClickInThePictureChoosesWhatIsThere() async throws {
        host.scene = .makeDefault()
        session.open()
        session.begin()
        let mask = try add("objectMask"), cube = try XCTUnwrap(host.scene.objectOrder.first { host.scene.objects[$0]?.kind.meshData != nil })
        session.picking = mask
        func targets() -> [UUID] { if case .effect(let effect)? = session.graph?.node(mask)?.operation { effect.targets } else { [] } }
        await session.pick(at: [0.5, 0.5])
        XCTAssertEqual(targets(), [cube.rawValue], host.errors.last ?? "")
        await session.pick(at: [0.5, 0.5])
        XCTAssertEqual(targets(), [])
        await session.pick(at: [0.001, 0.001])
        XCTAssertEqual(host.errors.count, 1)
    }

    func testDraftsAreQuickAndFullPicturesAreNot() async throws {
        session.open()
        try await settled()
        XCTAssertTrue(films.requests.contains { $0.quality == .viewport })
        XCTAssertTrue(films.requests.contains { $0.quality == .full })
    }

    // MARK: - Render region (COMP-09)

    func testARegionIsWholePixelsInsideThePicture() {
        XCTAssertNil(FilmRegion(part: nil, width: 100, height: 50))
        XCTAssertNil(FilmRegion(part: CGRect(x: 0, y: 0, width: 1, height: 1), width: 100, height: 50))
        XCTAssertEqual(FilmRegion(part: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.5), width: 100, height: 50), FilmRegion(x: 25, y: 25, width: 50, height: 25))
        for (a, b) in [(CGPoint(x: 0.9, y: 0.8), CGPoint(x: -4, y: 0.1)), (CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 1)), (CGPoint(x: 7, y: -3), CGPoint(x: 8, y: -2))] {
            for size in [(16, 16), (1920, 1080), (4097, 33)] {
                XCTAssertTrue(FilmRegion(part: .part(from: a, to: b), width: size.0, height: size.1)?.fits(size.0, size.1) ?? true)
            }
        }
        XCTAssertEqual(CGRect.part(from: CGPoint(x: 0.75, y: 0.5), to: CGPoint(x: 0.25, y: 0.25)), CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.25))
    }
}
