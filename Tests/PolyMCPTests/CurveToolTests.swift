import XCTest
import simd
import PolyCore
@testable import PolyMCP

final class CurveToolTests: XCTestCase {
    private var host: InMemoryMCPDocumentHost!
    private var registry: MCPToolRegistry!

    override func setUp() {
        host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    }

    private func vec(_ x: Double, _ y: Double, _ z: Double) -> JSONValue { .array([.double(x), .double(y), .double(z)]) }

    private func call(_ tool: String, _ args: [String: JSONValue], file: StaticString = #filePath, line: UInt = #line) async -> MCPToolCallResult {
        let result = await registry.callTool(name: tool, arguments: args)
        XCTAssertFalse(result.isError, "\(result.content)", file: file, line: line)
        return result
    }

    private func edit(_ action: String, _ args: [String: JSONValue] = [:], object: String = "Path", file: StaticString = #filePath, line: UInt = #line) async -> CurveSource? {
        _ = await call("curve_edit", args.merging(["object": .string(object), "action": .string(action)]) { a, _ in a }, file: file, line: line)
        return await curve(object)
    }

    private func curve(_ name: String) async -> CurveSource? {
        let scene = await host.readSnapshot()
        return scene.objects.values.first { $0.name == name }.flatMap { scene.curveSource(for: $0.id) }
    }

    private func draw() async {
        _ = await call("curve_draw", ["name": .string("Path"), "points": .array([vec(1, 0, 0), vec(2, 1, 0), vec(3, 0, 0), vec(4, 1, 0)]), "radius": .double(0.1)])
    }

    func testDrawPlacesFitsAndContinues() async throws {
        await draw()
        let scene = await host.readSnapshot()
        let object = try XCTUnwrap(scene.objects.values.first)
        XCTAssertEqual(object.transform.translation, [1, 0, 0])
        let first = await curve("Path"), path = try XCTUnwrap(first)
        XCTAssertEqual(path.points.map(\.position), [[0, 0, 0], [1, 1, 0], [2, 0, 0], [3, 1, 0]])
        XCTAssertTrue(path.points.allSatisfy { $0.outgoingKind == .smooth })
        _ = await call("curve_draw", ["continueObject": .string("Path"), "points": .array([vec(5, 0, 0)]), "shape": .string("hexagon")])
        let longer = await curve("Path")
        XCTAssertEqual(longer?.points.count, 5)
        XCTAssertEqual(longer?.profile, CurveProfile(.hexagon))
        XCTAssertEqual(longer?.points.last?.position, [4, 0, 0])
        XCTAssertEqual(longer?.points.last?.radius, 1)

        let stroke = (0...100).map { i in vec(cos(Double(i) * 0.03), 0, sin(Double(i) * 0.03)) }
        _ = await call("curve_draw", ["name": .string("Stroke"), "mode": .string("freehand"), "points": .array(stroke),
                                     "pressures": .array((0...100).map { .double(1 + Double($0) / 100) }), "shape": .string("square")])
        let fitted = await curve("Stroke")
        XCTAssertLessThan(try XCTUnwrap(fitted).points.count, 12)
        XCTAssertEqual(fitted?.points.last?.radius, 2)
        XCTAssertEqual(fitted?.profile, CurveProfile(.square))
    }

    func testEveryEditAction() async throws {
        await draw()
        var now = await edit("move", ["points": .array([.int(1)]), "offset": vec(0, 1, 0)])
        XCTAssertEqual(now?.points[1].position, [1, 2, 0])
        now = await edit("rotate", ["points": .array([.int(1), .int(3)]), "degrees": .int(180), "axis": vec(0, 1, 0)])
        XCTAssertEqual(try XCTUnwrap(now).points[1].position.x, 3, accuracy: 1e-9)
        now = await edit("scale", ["factor": .double(2), "pivot": vec(1, 0, 0)])
        XCTAssertEqual(try XCTUnwrap(now).points[2].position.x, 4, accuracy: 1e-9)
        now = await edit("set", ["points": .array([.int(2)]), "position": vec(6, 0, 1), "outgoing": vec(7, 0, 1), "thickness": .double(1.5), "tiltDegrees": .int(90)])
        XCTAssertEqual(now?.points[2].position, [5, 0, 1])
        XCTAssertEqual(now?.points[2].radius, 1.5)
        XCTAssertEqual(now?.points[2].outgoingKind, .aligned)
        now = await edit("extrude", ["points": .array([.int(3)]), "offset": vec(0, 0, 2)])
        XCTAssertEqual(now?.points.count, 5)
        now = await edit("insert", ["segment": .int(0), "at": .double(0.25)])
        XCTAssertEqual(now?.points.count, 6)
        now = await edit("delete", ["points": .array([.int(1)])])
        XCTAssertEqual(now?.points.count, 5)
        now = await edit("handles", ["points": .array([.int(1)]), "handle": .string("straight")])
        XCTAssertEqual(now?.points[1].incomingKind, .straight)
        now = await edit("radius", ["points": .array([.int(0)]), "factor": .double(0.5)])
        XCTAssertEqual(now?.points[0].radius, 0.5)
        now = await edit("tilt", ["points": .array([.int(0)]), "degrees": .int(180)])
        XCTAssertEqual(try XCTUnwrap(now).points[0].tilt, .pi, accuracy: 1e-12)
        now = await edit("close")
        XCTAssertEqual(now?.cyclic, true)
        now = await edit("open")
        XCTAssertEqual(now?.cyclic, false)
        now = await edit("reverse")
        XCTAssertEqual(now?.points.last?.radius, 0.5)
        now = await edit("taper", ["taperEnd": .double(0.25)])
        XCTAssertEqual(now?.taperEnd, 0.25)
        now = await edit("profile", ["profilePoints": .array([.array([.int(-1), .int(0)]), .array([.int(1), .int(0)])]), "profileOpen": .bool(true)])
        XCTAssertEqual(now?.profile?.cyclic, false)
        now = await edit("profile", ["shape": .string("round")])
        XCTAssertNil(now?.profile)
        now = await edit("split", ["points": .array([.int(2)])])
        XCTAssertEqual(now?.points.count, 3)
        now = await edit("join", ["otherObject": .string("Path Part 2")])
        XCTAssertEqual(now?.points.count, 5)
        now = await edit("type", ["basis": .string("poly")])
        XCTAssertEqual(now?.basis, .poly)
        let report = await call("curve_edit", ["object": .string("Path"), "action": .string("inspect")])
        XCTAssertTrue("\(report.content)".contains("tiltDegrees"))
    }

    func testLinkedProfileAndTextFollow() async throws {
        _ = await call("curve_draw", ["name": .string("Path"), "points": .array((0...6).map { vec(Double($0), 0, 0) })])
        _ = await call("curve_draw", ["name": .string("Shape"), "closed": .bool(true), "handles": .string("straight"),
                                     "points": .array([vec(0, 0, 0), vec(0.2, 0, 0), vec(0.2, 0, 0.2)])])
        var path = await edit("profile", ["profileObject": .string("Shape")])
        let before = try XCTUnwrap(path?.profile)
        _ = await edit("move", ["points": .array([.int(1)]), "offset": vec(0.1, 0, 0)], object: "Shape")
        path = await curve("Path")
        XCTAssertEqual(path?.profile?.link, before.link)
        XCTAssertNotEqual(path?.profile?.points, before.points)

        _ = await call("object_add_3d_text", ["name": .string("Label"), "text": .string("Hi"), "heightMeters": .double(0.5)])
        _ = await call("curve_edit", ["object": .string("Label"), "action": .string("follow"), "otherObject": .string("Path")])
        let old = await host.readSnapshot()
        _ = await edit("move", ["points": .array([.int(3)]), "offset": vec(0, 1, 0)])
        let new = await host.readSnapshot()
        let id = try XCTUnwrap(new.objects.values.first { $0.name == "Label" }?.kind.meshData?.meshID)
        XCTAssertNotEqual(old.meshes[id]?.contentHashHex, new.meshes[id]?.contentHashHex)
        _ = await call("curve_edit", ["object": .string("Label"), "action": .string("follow")])
        let after = await host.readSnapshot()
        guard case .text(let text) = after.geometrySources[id] else { return XCTFail("text") }
        XCTAssertNil(text.baselineLink)
        XCTAssertNotNil(text.baseline)
    }

    func testRefusalsChangeNothing() async throws {
        await draw()
        let start = await host.readSnapshot()
        let edits: [[String: JSONValue]] = [
            ["action": .string("fly")], ["action": .string("move")], ["action": .string("move"), "offset": .string("up")],
            ["action": .string("move"), "points": .array([.int(9)]), "offset": vec(1, 0, 0)], ["action": .string("move"), "points": .array([.string("a")]), "offset": vec(1, 0, 0)],
            ["action": .string("extrude"), "offset": vec(1, 0, 0)], ["action": .string("extrude"), "points": .array([.int(1)]), "offset": vec(1, 0, 0)],
            ["action": .string("insert"), "segment": .int(3)], ["action": .string("insert"), "segment": .int(0), "at": .double(2)],
            ["action": .string("delete"), "points": .array([.int(0), .int(1), .int(2)])], ["action": .string("open")], ["action": .string("split"), "points": .array([.int(0)])],
            ["action": .string("join"), "otherObject": .string("Nobody")], ["action": .string("handles"), "handle": .string("wobbly")],
            ["action": .string("radius"), "factor": .double(0)], ["action": .string("profile"), "shape": .string("blob")], ["action": .string("profile"), "profileObject": .string("Path")],
            ["action": .string("profile"), "profilePoints": .array([.array([.int(1)])])], ["action": .string("taper"), "taperStart": .double(-1)],
            ["action": .string("set"), "points": .array([.int(0)]), "thickness": .double(-1)], ["action": .string("set"), "points": .array([.int(0)]), "incoming": vec(0, 0, 0)],
            ["action": .string("follow"), "otherObject": .string("Path")], ["action": .string("type"), "basis": .string("clay")]
        ]
        for args in edits {
            let result = await registry.callTool(name: "curve_edit", arguments: args.merging(["object": .string("Path")]) { a, _ in a })
            XCTAssertTrue(result.isError, "\(args)")
        }
        let draws: [[String: JSONValue]] = [
            [:], ["points": .array([vec(0, 0, 0)])], ["points": .array([vec(0, 0, 0), .array([.int(1)])])],
            ["points": .array([vec(0, 0, 0), vec(1, 0, 0)]), "radius": .double(0)], ["points": .array([vec(0, 0, 0), vec(1, 0, 0)]), "resolution": .int(1 << 40)],
            ["points": .array([vec(0, 0, 0), vec(1, 0, 0)]), "pressures": .array([.int(1)])], ["points": .array([vec(0, 0, 0), vec(1, 0, 0)]), "closed": .bool(true)],
            ["points": .array([vec(0, 0, 0), vec(1, 0, 0)]), "mode": .string("freehand"), "tolerance": .double(-1)],
            ["points": .array([vec(0, 0, 0), vec(1, 0, 0)]), "material": .string("Unobtainium")], ["points": .array([vec(0, 0, 0)]), "continueObject": .string("Nobody")]
        ]
        for args in draws {
            let result = await registry.callTool(name: "curve_draw", arguments: args)
            XCTAssertTrue(result.isError, "\(args)")
        }
        let end = await host.readSnapshot()
        XCTAssertEqual(end.semanticHash(), start.semanticHash())
    }
}
