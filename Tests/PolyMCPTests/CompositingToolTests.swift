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
        for look in CompositeLook.allCases {
            await good(registry, "look", ["look": .string(look.rawValue), "distance": .double(4), "objects": .array([.string(name)])])
            let graph = await host.readSnapshot().compositeGraph
            XCTAssertNoThrow(try XCTUnwrap(graph).validateStructure())
            XCTAssertNil(graph?.isActive, "A look changes no renders before it is switched on.")
        }
        await good(registry, "activate")
        await good(registry, "look", ["look": .string("noir")])
        var active = await host.readSnapshot().compositeGraph?.isActive
        XCTAssertEqual(active, true)
        await good(registry, "activate", ["on": .bool(false)])
        active = await host.readSnapshot().compositeGraph?.isActive
        XCTAssertEqual(active, false)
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
        XCTAssertEqual(red[10], 0.4, accuracy: 0.01, "Twice as bright inside the mask")
        XCTAssertLessThan(red[50], 0.1)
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
