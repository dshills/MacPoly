@testable import PolyCore
import PolyEvaluation
@testable import PolyMCP
@testable import PolyMetal
import XCTest

final class CompositingToolTests: XCTestCase {
    /// An even gray shot with a distance, so that the test needs no path tracing.
    private struct Films: FrameFilmSource {
        func film(_ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm {
            let count = request.width * request.height
            var film = CompositeIO.film(width: request.width, height: request.height, pixels: .init(repeating: [0.2, 0.2, 0.2, 1], count: count))
            film.channels["ViewLayer.Depth.Z"] = .float(.init(repeating: 5, count: count))
            for mask in request.masks { film.channels["ViewLayer.\(mask.pass).X"] = .float((0..<count).map { $0 % request.width < request.width / 2 ? 1 : 0 }) }
            return film
        }
    }

    private func start() -> (InMemoryMCPDocumentHost, MCPToolRegistry) {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeDefault())
        return (host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine(compositeFilms: Films())))
    }
    private func call(_ registry: MCPToolRegistry, _ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
        await registry.callTool(name: "composite_graph", arguments: more.merging(["action": .string(action)]) { a, _ in a })
    }
    private func good(_ registry: MCPToolRegistry, _ action: String, _ more: [String: JSONValue] = [:], line: UInt = #line) async {
        let result = await call(registry, action, more)
        XCTAssertFalse(result.isError, "\(action): \(result)", line: line)
    }
    private func node(_ name: String, _ operation: String, _ more: [String: JSONValue] = [:]) -> JSONValue {
        .object(more.merging(["name": .string(name), "operation": .string(operation)]) { a, _ in a })
    }

    func testOperationsAndLooks() async throws {
        let (host, registry) = start()
        let list = await call(registry, "operations")
        let canvas = CompositeCanvas(width: 960, height: 540)
        for operation in CompositeOperation.menu(canvas: canvas) { XCTAssertTrue("\(list)".contains(operation.typeName), operation.typeName) }
        let name = await host.readSnapshot().objects.values.first { if case .mesh = $0.kind { true } else { false } }!.name
        await good(registry, "look", ["look": .string("noir"), "on": .bool(false)])
        let off = await host.readSnapshot().compositeGraph?.isActive
        XCTAssertEqual(off, false)
        await good(registry, "clear")
        for look in CompositeLook.allCases {
            // Whoever chooses a look wants to see it: one call sets it, uses it and shows it.
            let result = await call(registry, "look", ["look": .string(look.rawValue), "distance": .double(4), "objects": .array([.string(name)])])
            XCTAssertFalse(result.isError, "\(look): \(result)")
            XCTAssertEqual(result.content.filter { if case .image = $0 { true } else { false } }.count, 1, look.rawValue)
            let graph = await host.readSnapshot().compositeGraph
            XCTAssertNoThrow(try XCTUnwrap(graph).validateStructure())
            XCTAssertEqual(graph?.isActive, true)
        }
        await good(registry, "activate", ["on": .bool(false)])
        let quiet = await call(registry, "look", ["look": .string("noir"), "includeImage": .bool(false)])
        XCTAssertFalse(quiet.content.contains { if case .image = $0 { true } else { false } })
        let active = await host.readSnapshot().compositeGraph?.isActive
        XCTAssertEqual(active, false, "Somebody switched the compositing off.")
        let shown = await call(registry, "render", ["width": .int(64), "height": .int(36)])
        XCTAssertTrue(shown.content.contains { if case .image = $0 { true } else { false } }, "\(shown)")
        await good(registry, "clear")
        let gone = await host.readSnapshot().compositeGraph
        XCTAssertNil(gone)
    }

    func testBuildEditAndRender() async throws {
        let (host, registry) = start()
        let name = await host.readSnapshot().objects.values.first { if case .mesh = $0.kind { true } else { false } }!.name
        await good(registry, "build", ["nodes": .array([
            node("Shot", "input"),
            node("Tint", "colorRamp", ["settings": .object(["ramp": .array([.object(["at": .double(0), "color": .array([.double(1), .double(0), .double(0)])]), .object(["at": .double(1), "color": .array([.double(0), .double(0), .double(1), .double(1)])])])])]),
            node("Curve", "curves", ["inputs": .object(["Image": .string("Shot")]), "settings": .object(["curves": .object(["all": .array([.array([.double(0), .double(0)]), .array([.double(1), .double(0.5)])])])])]),
            node("Thing", "objectMask", ["objects": .array([.string(name)])]),
            node("Mixed", "blend", ["inputs": .object(["Image": .string("Curve"), "Blend": .string("Bright"), "Mask": .string("Thing")])]),
            node("Bright", "brightnessContrast", ["inputs": .object(["Image": .string("Shot")]), "settings": .object(["brightness": .int(1)])])
        ]), "node": .string("Mixed")])
        var graph = try unwrap(await host.readSnapshot().compositeGraph)
        XCTAssertEqual(graph.nodes.count, 6)
        XCTAssertEqual(graph.layout?.count, 6)
        XCTAssertEqual(graph.nodes.first { $0.id == graph.outputs[0].node }?.name, "Mixed")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: path) }
        await good(registry, "render", ["path": .string(path.path), "width": .int(64), "height": .int(36)])
        let film = try CompositeIO.read(from: path)
        XCTAssertEqual(film.width, 64)
        guard case .float(let red)? = film.channels["ViewLayer.Combined.R"] else { return XCTFail("No picture") }
        // The project's exposure and tone mapping come last, as in every render.
        func shown(_ value: Float) async throws -> Float {
            var even = CompositeIO.film(width: 64, height: 36, pixels: .init(repeating: [value, value, value, 1], count: 64 * 36))
            even.carryDisplayInformation(from: nil, engine: .pathTracer)
            let packet = SceneEvaluator().evaluate(snapshot: await host.readSnapshot(), tick: 0, aspectRatio: 64.0 / 36)
            guard case .float(let red)? = try CompositeIO.image(SceneFilmSource().png(even, packet: packet, transparent: false, region: nil)).channels["ViewLayer.Combined.R"] else { throw CompositeError("No picture") }
            return red[10]
        }
        let bright = try await shown(0.4), dark = try await shown(0.1)
        XCTAssertEqual(red[10], bright, accuracy: 0.01, "Twice as bright inside the mask")
        XCTAssertLessThan(red[50], dark)
        await good(registry, "render", ["path": .string(path.path), "node": .string("Thing"), "width": .int(64)])

        await good(registry, "add", ["operation": .string("vignette"), "name": .string("Edges"), "inputs": .object(["Image": .string("Mixed")]), "settings": .object(["strength": .double(0.9)])])
        await good(registry, "set", ["node": .string("Edges"), "settings": .object(["size": .double(1.5)]), "x": .double(10), "y": .double(20)])
        await good(registry, "output", ["node": .string("Edges")])
        await good(registry, "mute", ["names": .array([.string("Edges"), .string("Curve")])])
        graph = try unwrap(await host.readSnapshot().compositeGraph)
        let edges = try XCTUnwrap(graph.nodes.first { $0.name == "Edges" })
        XCTAssertEqual(edges.operation.value("size"), .float(1.5))
        XCTAssertEqual(edges.operation.value("strength"), .float(0.9))
        XCTAssertEqual(graph.layout?[edges.id], [10, 20])
        XCTAssertEqual(graph.muted?.count, 2)
        await good(registry, "disconnect", ["node": .string("Mixed"), "input": .string("Mask")])
        await good(registry, "connect", ["from": .string("Tint"), "node": .string("Mixed"), "input": .string("Blend")])
        await good(registry, "remove", ["names": .array([.string("Bright"), .string("Thing")])])
        await good(registry, "duplicate", ["node": .string("Curve")])
        await good(registry, "tidy")
        let camera = await host.readSnapshot().objects.values.first { $0.kind.cameraData != nil }
        await good(registry, "source", ["name": .string("Later"), "camera": .string(try XCTUnwrap(camera).name)])
        let report = await call(registry, "inspect")
        for word in ["Edges", "colorRamp", "Later"] { XCTAssertTrue("\(report)".contains(word), word) }
    }

    private func refused(_ registry: MCPToolRegistry, _ action: String, _ more: [String: JSONValue] = [:], line: UInt = #line) async {
        let result = await call(registry, action, more)
        XCTAssertTrue(result.isError, "\(action) should be refused", line: line)
    }

    /// The gestures of the canvas: adding into the chain, clicking the picture, choosing what a card reads, and taking all wires away. Each is one undo step.
    func testCanvasGestures() async throws {
        let (host, registry) = start()
        func graph() async throws -> CompositeGraph { try unwrap(await host.readSnapshot().compositeGraph) }
        func step(_ action: String, _ more: [String: JSONValue], line: UInt = #line) async {
            let before = await host.readSnapshot()
            await good(registry, action, more, line: line)
            let undone = await registry.callTool(name: "scene_undo", arguments: [:])
            XCTAssertFalse(undone.isError, "\(undone)", line: line)
            let back = await host.readSnapshot()
            XCTAssertEqual(back.compositeGraph, before.compositeGraph, "\(action) is one undo step", line: line)
            await good(registry, action, more, line: line)
        }
        await good(registry, "build", ["nodes": .array([node("Shot", "input"), node("Edges", "vignette", ["inputs": .object(["Image": .string("Shot")])])])])
        await step("insert", ["operation": .string("defocus"), "node": .string("Shot"), "name": .string("Blur")])
        var now = try await graph()
        func id(_ name: String) throws -> NodeID { try XCTUnwrap(now.nodes.first { $0.name == name }?.id, name) }
        let shot = try id("Shot"), blur = try id("Blur"), edges = try id("Edges")
        XCTAssertTrue(now.links.contains { $0.fromNodeID == shot && $0.toNodeID == blur })
        XCTAssertTrue(now.links.contains { $0.fromNodeID == blur && $0.toNodeID == edges }, "What followed the node now reads the new one.")
        XCTAssertTrue(now.links.contains { $0.toNodeID == blur && now.node($0.fromNodeID)?.operation.socket == .depth }, "Blur by distance gets the distance.")
        await step("insert", ["operation": .string("exposure")])
        now = try await graph()
        XCTAssertEqual(now.node(now.outputs[0].node)?.operation.typeName, "exposure", "Without a node it goes to the end.")

        await step("insert", ["operation": .string("objectMask"), "node": .string("Edges"), "name": .string("Thing")])
        await step("pick", ["node": .string("Thing"), "x": .double(0.5), "y": .double(0.5)])
        now = try await graph()
        guard case .effect(let mask)? = now.node(try id("Thing"))?.operation else { return XCTFail("No mask") }
        XCTAssertEqual(mask.targets.count, 1)
        XCTAssertTrue(now.links.contains { $0.toNodeID == edges && $0.toSocket == "Mask" }, "A new mask limits the chosen effect.")
        await good(registry, "pick", ["node": .string("Thing"), "x": .double(0.5), "y": .double(0.5)])
        now = try await graph()
        guard case .effect(let empty)? = now.node(try id("Thing"))?.operation else { return XCTFail("No mask") }
        XCTAssertEqual(empty.targets.count, 0, "A second click takes it out again.")

        await step("connect", ["from": .string("Shot"), "node": .string("Blur"), "input": .string("Mask")])
        await step("set", ["node": .string("Shot"), "settings": .object(["pass": .string("Depth")])])
        now = try await graph()
        XCTAssertEqual(now.node(shot)?.operation.socket, .depth)
        XCTAssertFalse(now.links.contains { $0.fromNodeID == shot && $0.toNodeID == blur && $0.toSocket == "Mask" }, "A wire that cannot carry a distance goes.")
        XCTAssertTrue(now.links.contains { $0.fromNodeID == shot && $0.toNodeID == blur && $0.toSocket == "Image" }, "A distance can be shown as a picture, so this wire stays.")
        let present = await host.readSnapshot()
        let camera = try XCTUnwrap(present.objects.values.first { $0.kind.cameraData != nil }).name
        await step("source", ["node": .string("Shot"), "camera": .string(camera), "name": .string("Other View")])
        now = try await graph()
        guard case .input(let read)? = now.node(shot)?.operation else { return XCTFail("No source") }
        XCTAssertEqual(read.source, "Other View")
        await step("disconnect", ["node": .string("Edges")])
        now = try await graph()
        XCTAssertTrue(now.linkedInputs(of: edges).isEmpty)

        let revision = await host.readSnapshot().revision
        await refused(registry, "disconnect", ["node": .string("Edges")])
        await refused(registry, "pick", ["node": .string("Edges"), "x": .double(0.5), "y": .double(0.5)])
        await refused(registry, "pick", ["node": .string("Thing"), "x": .double(0), "y": .double(0)])
        await refused(registry, "pick", ["node": .string("Thing"), "x": .double(2), "y": .double(0.5)])
        await refused(registry, "insert", ["operation": .string("vignette"), "node": .string("Nobody")])
        await refused(registry, "insert", ["operation": .string("vignette"), "x": .double(1e300), "y": .double(0)])
        let same = await host.readSnapshot().revision
        XCTAssertEqual(same, revision)
    }

    func testRenderOptions() async throws {
        let (_, registry) = start()
        await good(registry, "build", ["nodes": .array([node("Shot", "input")])])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: path) }
        let base: [String: JSONValue] = ["path": .string(path.path), "width": .int(64), "height": .int(36), "engine": .string("raster")]
        func with(_ more: [String: JSONValue]) -> [String: JSONValue] { base.merging(more) { $1 } }
        await good(registry, "render", with(["draft": .bool(true), "transparent": .bool(true), "samples": .int(1)]))
        await good(registry, "render", with(["region": .array([.double(0.25), .double(0.25), .double(0.5), .double(0.5)])]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
        await good(registry, "render", with(["engine": .string("pathtracer"), "shutter": .double(0.5), "samples": .int(2)]))
        for wrong: [String: JSONValue] in [["shutter": .double(0.5)], ["engine": .string("pathtracer"), "shutter": .double(0.05)], ["samples": .int(3)], ["engine": .string("other")],
                                           ["region": .array([.double(0.5)])], ["region": .array([.double(0.5), .double(0), .double(0.6), .double(1)])],
                                           ["region": .array([.string("a"), .int(0), .int(1), .int(1)])]] {
            await refused(registry, "render", with(wrong))
        }
    }

    /// Quick only, so nothing is path traced.
    func testFrameRegionAndDelivery() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeDefault()), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func frame(_ more: [String: JSONValue]) async -> MCPToolCallResult {
            await registry.callTool(name: "render_frame", arguments: more.merging(["width": .int(64), "height": .int(48), "includeBase64Image": .bool(false)]) { a, _ in a })
        }
        let part = folder.appendingPathComponent("part.png")
        let region: JSONValue = .array([.double(0.25), .double(0.25), .double(0.5), .double(0.5)])
        let made = await frame(["region": region, "outputPath": .string(part.path)])
        XCTAssertFalse(made.isError, "\(made)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: part.path))
        for wrong: [String: JSONValue] in [["shutter": .double(0.5)], ["region": .array([])], ["region": region, "shadingMode": .string("wireframe")]] {
            let result = await frame(wrong)
            XCTAssertTrue(result.isError, "\(wrong)")
        }

        func deliver(_ more: [String: JSONValue]) async -> MCPToolCallResult { await registry.callTool(name: "deliver_shots", arguments: more) }
        let before = await host.readSnapshot().revision
        let list: [String: JSONValue] = ["action": .string("create"), "outputDirectory": .string(folder.path), "width": .int(64), "height": .int(48), "samples": .int(1), "version": .string("Test"),
                                         "shots": .array([.object(["name": .string("One"), "start": .int(0), "end": .int(1)])])]
        func pictures(compositing: Bool?) async throws -> Data {
            let name = compositing == nil ? "Graph" : "Plain"
            let created = await deliver(list.merging(["version": .string(name)].merging(compositing.map { ["compositing": .bool($0)] } ?? [:]) { $1 }) { $1 })
            XCTAssertFalse(created.isError, "\(created)")
            let made = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix(name) })
            let run = await deliver(["action": .string("run"), "path": .string(made.appendingPathComponent("job.json").path)])
            XCTAssertFalse(run.isError, "\(run)")
            let again = await deliver(["action": .string("run"), "path": .string(made.appendingPathComponent("job.json").path), "resume": .bool(true)])
            XCTAssertFalse(again.isError, "\(again)")
            let files = FileManager.default.enumerator(at: made, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            return try Data(contentsOf: XCTUnwrap(files.first { $0.lastPathComponent == "One-0001.png" }))
        }
        await good(registry, "look", ["look": .string("noir")])
        await good(registry, "activate")
        let finished = try await pictures(compositing: nil), plain = try await pictures(compositing: false)
        XCTAssertNotEqual(finished, plain, "The delivery uses the graph unless it is left out.")
        for wrong: [String: JSONValue] in [["shutter": .double(0.5)], ["shots": .array([])], ["version": .string("../out")], ["fps": .int(0)], ["samples": .int(3)],
                                           ["shots": .array([.object(["start": .int(4), "end": .int(1)])])], ["shots": .array([.object(["start": .int(0), "end": .int(1), "camera": .string("Nobody")])])]] {
            let result = await deliver(list.merging(wrong) { $1 })
            XCTAssertTrue(result.isError, "\(wrong)")
        }
        let folders = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("Test") || $0.hasPrefix("..") }
        XCTAssertEqual(folders, [], "A refused list leaves nothing behind.")
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, before + 2, "Only the look and the switch changed the project.")
    }

    /// Real renders through both tools give the picture that an ordinary render gives.
    func testPicturesMatchOrdinaryRenders() async throws { try await checkPictures(.makeDefault()) }

    func testPicturesOfAGlowingSceneMatchOrdinaryRenders() async throws {
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.postProcess = PostProcessSettings(bloomEnabled: true, bloomThreshold: 0.3, bloomIntensity: 1, bloomSpread: 0.1)
        try await checkPictures(scene)
    }

    private func checkPictures(_ scene: DocumentSnapshot) async throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let size: [String: JSONValue] = ["width": .int(96), "height": .int(64)]
        func file(_ name: String) -> (value: JSONValue, url: URL) { (.string(folder.appendingPathComponent(name).path), folder.appendingPathComponent(name)) }
        func frame(_ name: String, _ more: [String: JSONValue]) async throws -> Data {
            let target = file(name)
            let result = await registry.callTool(name: "render_frame", arguments: size.merging(more) { $1 }.merging(["outputPath": target.value, "includeBase64Image": .bool(false)]) { $1 })
            XCTAssertFalse(result.isError, "\(result)")
            return try Data(contentsOf: target.url)
        }
        let traced: [String: JSONValue] = ["engine": .string("pathtracer"), "spp": .int(4), "bounces": .int(6)]
        let plain = try await frame("plain.png", [:]), plainTraced = try await frame("plainTraced.png", traced)
        let name = await host.readSnapshot().objects.values.first { if case .mesh = $0.kind { true } else { false } }!.name
        await good(registry, "look", ["look": .string("objectInColor"), "objects": .array([.string(name)]), "on": .bool(false)])
        let off = try await frame("off.png", [:])
        XCTAssertEqual(off, plain, "A graph that is not used in renders changes nothing.")
        await good(registry, "activate")
        for (pair, more, untouched) in [("quick", [:], plain), ("traced", traced, plainTraced)] {
            let shown = try await frame("\(pair).png", more)
            XCTAssertNotEqual(shown, untouched)
            let snapshot = await host.readSnapshot()
            var request = FrameFilmRequest(snapshot: snapshot, camera: snapshot.renderSettings.activeCameraID, width: 96, height: 64, engine: pair == "quick" ? .raster : .pathTracer,
                                           tracing: .init(samplesPerPixel: 4, maxBounces: 6))
            request.samplesPerPixel = 1
            XCTAssertEqual(shown, try CompositeRenderer().png(XCTUnwrap(snapshot.compositeGraph), of: request))
        }
        let own = file("own.png")
        await good(registry, "render", size.merging(["path": own.value, "samples": .int(4)]) { $1 })
        let same = try Data(contentsOf: folder.appendingPathComponent("traced.png"))
        XCTAssertEqual(try Data(contentsOf: own.url), same)
        // A mask is shown plainly.
        await good(registry, "add", ["operation": .string("objectMask"), "name": .string("Thing"), "objects": .array([.string(name)])])
        await good(registry, "render", size.merging(["path": own.value, "samples": .int(4), "node": .string("Thing")]) { $1 })
        guard case .float(let gray)? = try CompositeIO.read(from: own.url).channels["ViewLayer.Combined.R"] else { return XCTFail("No mask") }
        XCTAssertEqual(gray[32 * 96 + 48], 1, accuracy: 0.01)
        XCTAssertEqual(gray[0], 0)
        // Wireframes and other working views stay as they are.
        let wire = try await frame("wire.png", ["shadingMode": .string("wireframe")])
        await good(registry, "activate", ["on": .bool(false)])
        let wireOff = try await frame("wireOff.png", ["shadingMode": .string("wireframe")])
        XCTAssertEqual(wire, wireOff)
    }

    func testRefusalsChangeNothing() async throws {
        let (host, registry) = start()
        await good(registry, "look", ["look": .string("cinema")])
        let before = await host.readSnapshot()
        let wrong: [(String, [String: JSONValue])] = [
            ("dance", [:]), ("look", ["look": .string("sepia")]), ("look", ["look": .string("depthHaze"), "distance": .double(-1)]), ("add", ["operation": .string("tracker")]),
            ("add", ["operation": .string("glare"), "settings": .object(["size": .double(9999)])]), ("add", ["operation": .string("glare"), "settings": .object(["size": .string("big")])]),
            ("add", ["operation": .string("glare"), "settings": .object(["radius": .double(3)])]), ("add", ["operation": .string("glare"), "objects": .array([.string("Cube")])]),
            ("add", ["operation": .string("objectMask"), "objects": .array([.string("Nobody")])]), ("add", ["operation": .string("glare"), "inputs": .object(["Depth": .string("Vignette")])]),
            ("add", ["operation": .string("colorRamp"), "settings": .object(["ramp": .array([])])]), ("add", ["operation": .string("curves"), "settings": .object(["curves": .int(1)])]),
            ("add", ["operation": .int(3)]), ("set", ["node": .string("Nothing")]), ("connect", ["from": .string("Vignette"), "node": .string("Color Balance")]),
            ("disconnect", ["node": .string("Vignette"), "input": .string("Mask")]), ("remove", ["names": .array([])]), ("output", ["node": .string("Nope")]),
            ("source", ["name": .string("Sky"), "picture": .string("missing.png")]), ("source", ["name": .string("Sky"), "camera": .string("Cube")]), ("source", ["name": .string("Sky"), "scene": .string("Other")]),
            ("build", ["nodes": .array([])]), ("build", ["nodes": .array([node("A", "glare"), node("A", "lens")])]),
            ("build", ["nodes": .array([node("A", "glare", ["inputs": .object(["Image": .string("B")])]), node("B", "lens", ["inputs": .object(["Image": .string("A")])])])]),
            ("render", ["path": .string("/tmp/picture.jpg")]), ("render", ["path": .string("/tmp/p.png"), "width": .int(0)]), ("render", ["path": .string("/tmp/p.png"), "samples": .int(0)]),
            ("render", ["path": .string("/tmp/p.png"), "node": .string("Nope")]), ("tidy", ["speed": .int(2)])
        ]
        for (action, more) in wrong {
            let refused = await call(registry, action, more)
            XCTAssertTrue(refused.isError, "\(action) \(more)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }

    private func unwrap<T>(_ value: T?) throws -> T { try XCTUnwrap(value) }
}
