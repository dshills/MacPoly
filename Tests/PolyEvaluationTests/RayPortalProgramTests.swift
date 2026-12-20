import PolyCore
import PolyEvaluation
import XCTest

final class RayPortalProgramTests: XCTestCase {
    func testWorldMappingAndUnsupportedPrograms() throws {
        let portal = try RayPortal(scale: [2,0,-1], offset: [0,3,9], direction: [0,1e-280,0])
        let ray = portal.exit(hit: [1,2,3], incoming: [0,0,-1])
        XCTAssertEqual(ray.origin, [2,3,6])
        XCTAssertEqual(ray.direction, [0,1,0])
        XCTAssertEqual(try RayPortal().exit(hit: .zero, incoming: [0,0,-1]).direction, [0,0,-1])
        XCTAssertThrowsError(try RayPortal(tint: [0,-1,0]))
        XCTAssertThrowsError(try RayPortal(scale: [65,0,0]))
        XCTAssertThrowsError(try RayPortal(offset: [.infinity,0,0]))
        XCTAssertThrowsError(try RayPortal(direction: [0,.nan,0]))
        let graph = RayPortal.graph()
        var program = try XCTUnwrap(graph.program)
        let material = MaterialResource(shaderGraph: graph)
        XCTAssertThrowsError(try ShaderGraphCompiler.bakeMaterial(material,images:[:],width:4,height:4))
        let index = try XCTUnwrap(program.nodes.firstIndex { $0.id == "portal" })
        program.nodes[index].inputs["position"] = "offset"
        XCTAssertEqual(try program.rayPortal()?.scale,.zero)
        program.nodes[index].inputs["position"] = "hit"
        XCTAssertEqual(try program.rayPortal()?.scale,.one)
        program.nodes[index].inputs["direction"] = "hit"
        XCTAssertThrowsError(try program.lower())
        program.nodes[index].inputs["direction"] = "direction"
        program.nodes.append(.init("amount", .constant, value: .float(0.5)))
        program.nodes.append(.init("blend", .layer, inputs:["a":"portal","b":"portal","factor":"amount"]))
        program.output = "blend"
        XCTAssertThrowsError(try program.lower())
    }
}
