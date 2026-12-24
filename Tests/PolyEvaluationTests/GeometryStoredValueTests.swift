import PolyCore
import simd
import XCTest
@testable import PolyEvaluation

final class GeometryStoredValueTests: XCTestCase {
    /// A chain of nodes from a shape to the output.
    private struct Chain {
        var nodes: [GeometryNode] = []
        var links: [NodeLink] = []

        @discardableResult
        mutating func add(_ kind: GeometryNodeKind, _ parameters: [String: NodeValue] = [:], _ fields: GeometryFieldProgram? = nil,
                          from: [(NodeID, String, String)]? = nil) -> NodeID {
            var node = GeometryNode.fresh(kind)
            node.parameters.merge(parameters) { $1 }
            if let fields { node.fields = fields }
            let sources = from ?? nodes.last.map { [($0.id, "Geometry", "Geometry")] } ?? []
            for (id, output, input) in sources { links.append(NodeLink(fromNodeID: id, fromSocket: output, toNodeID: node.id, toSocket: input)) }
            nodes.append(node)
            return node.id
        }

        func run() throws -> GeometryGraphEvaluationResult {
            var copy = self
            copy.add(.groupOutput)
            let graph = GeometryNodeGraph(name: "Test", nodes: copy.nodes, links: copy.links, formatVersion: 2)
            try graph.validateForEvaluation()
            return try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: SIMD3(repeating: 1.0))).get()
        }
    }

    /// Stores the height of each face, so that a value tells where its face was.
    private let height = GeometryFieldProgram(nodes: [.init("p", .position), .init("y", .y, inputs: ["vector": "p"])], outputs: ["value": "y"])
    /// Chooses faces whose stored height is above a limit.
    private func above(_ limit: Double, _ name: String = "Height") -> GeometryFieldProgram {
        .init(nodes: [.stored("h", name, .float), .init("l", .constant, value: .float(limit)),
                      .init("s", .greaterThan, inputs: ["a": "h", "b": "l"])], outputs: ["selection": "s"])
    }

    func testAValueStaysWithItsFaceAfterMoving() throws {
        var chain = Chain()
        chain.add(.primitiveCube, ["size": .float(2)])
        chain.add(.storeValue, ["name": .string("Height")], height)
        chain.add(.transform, ["translation": .vec3(SIMD3(0, 100, 0))])
        chain.add(.deleteGeometry, ["domain": .string("face")], above(0.5))
        XCTAssertEqual(try chain.run().mesh.faceCount, 5, "Only the old top face goes, although all faces are high up now")
    }

    func testValuesFollowEveryShapeTool() throws {
        let tools: [(GeometryNodeKind, [String: NodeValue])] = [
            (.subdivide, ["levels": .int(1)]), (.triangulate, [:]), (.extrudeMesh, ["distance": .float(0.1), "individual": .bool(true)]),
            (.setPositionNoise, ["amplitude": .float(0.01)]), (.mergeByDistance, [:]), (.shadeSmooth, [:]), (.flipFaces, [:])
        ]
        for (tool, settings) in tools {
            var chain = Chain()
            chain.add(.primitiveCube, ["size": .float(2)])
            chain.add(.storeValue, ["name": .string("Height")], height)
            chain.add(tool, settings)
            let whole = try chain.run().mesh.faceCount
            chain.add(.deleteGeometry, ["domain": .string("face")], above(0.5))
            XCTAssertEqual(try chain.run().mesh.faceCount * 6, whole * 5, "\(tool.title) must keep the value of the top face on a sixth of the faces")
        }
    }

    func testCopiesGiveTheirValueToTheirFaces() throws {
        var chain = Chain()
        let grid = chain.add(.primitiveGrid)
        let points = chain.add(.distributePointsOnFaces, ["count": .int(5)], from: [(grid, "Geometry", "Geometry")])
        let cube = chain.add(.primitiveCube, ["size": .float(0.1)], from: [])
        chain.add(.instanceOnPoints, from: [(points, "Points", "Points"), (cube, "Geometry", "Instance")])
        chain.add(.storeValue, ["name": .string("Number"), "on": .string("instance")],
                  .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
        chain.add(.realizeInstances)
        chain.add(.deleteGeometry, ["domain": .string("face")], above(1.5, "Number"))
        XCTAssertEqual(try chain.run().mesh.faceCount, 12, "Copies 0 and 1 stay, with six faces each")
    }

    func testAStoredColorComesOutAsPointColors() throws {
        var chain = Chain()
        chain.add(.primitiveCube)
        let red = SIMD4(0.8, 0.1, 0.1, 1.0)
        chain.add(.storeValue, ["name": .string("Paint"), "pointColors": .bool(true)],
                  .init(nodes: [.init("c", .constant, value: .color(red))], outputs: ["value": "c"]))
        let mesh = try chain.run().mesh
        XCTAssertEqual(mesh.colorLayers.map(\.name), ["Paint"])
        XCTAssertEqual(mesh.renderColorLayerID, mesh.colorLayers.first?.id)
        let colors = try XCTUnwrap(mesh.cornerColors())
        XCTAssertEqual(colors.count, mesh.cornerCount)
        XCTAssertTrue(colors.allSatisfy { simd_distance(SIMD4<Double>($0), red) < 1e-6 })
    }

    func testAnUnknownNameSaysWhatIsStored() throws {
        var chain = Chain()
        chain.add(.primitiveCube)
        chain.add(.storeValue, ["name": .string("Height")], height)
        chain.add(.deleteGeometry, ["domain": .string("face")], above(0, "Hight"))
        XCTAssertThrowsError(try chain.run()) { error in
            XCTAssertTrue("\(error)".contains("Hight") && "\(error)".contains("Stored here: Height"), "\(error)")
        }
    }

    func testJoinedShapesKeepTheirOwnValues() throws {
        var chain = Chain()
        let a = chain.add(.primitiveCube), one = chain.add(.storeValue, ["name": .string("Kind"), "value": .float(1)])
        let b = chain.add(.primitiveCube, from: []), two = chain.add(.storeValue, ["name": .string("Kind"), "value": .float(2)], from: [(b, "Geometry", "Geometry")])
        XCTAssertNotEqual(a, b)
        chain.add(.joinGeometry, from: [(one, "Geometry", "GeometryA"), (two, "Geometry", "GeometryB")])
        chain.add(.deleteGeometry, ["domain": .string("face")], above(1.5, "Kind"))
        XCTAssertEqual(try chain.run().mesh.faceCount, 6)
    }
}
