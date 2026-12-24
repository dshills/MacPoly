import PolyCore
import XCTest

final class GeometryEachPartEditTests: XCTestCase {
    func testForEachPartIsAddedBeforeTheResult() throws {
        var graph = GeometryStarter.fence.graph(path: .line)
        let end = try XCTUnwrap(graph.nodes.first { $0.kind == .groupOutput }), before = try XCTUnwrap(graph.links.first { $0.toNodeID == end.id })
        let id = try graph.addForEachPart(at: .zero)
        XCTAssertTrue(graph.links.contains { $0.fromNodeID == before.fromNodeID && $0.toNodeID == id })
        XCTAssertTrue(graph.links.contains { $0.fromNodeID == id && $0.toNodeID == end.id })
        XCTAssertEqual(graph.links.filter { $0.toNodeID == end.id }.count, 1)
        try graph.validateForEvaluation()
        XCTAssertNotEqual(try graph.addForEachPart(at: .zero), id)
        XCTAssertEqual(Set(graph.groups.map(\.name)).count, graph.groups.count, "Each has a name of its own")
        // Turning it off keeps the nodes inside.
        try graph.setParts(nil, of: id)
        XCTAssertNil(graph.nodes.first { $0.id == id }?.each)
        try graph.resolvedForEvaluation().validateForEvaluation()
    }

    func testAPartOfAGroupWithoutInputLosesItsLinkWithTheChoice() throws {
        var graph = GeometryStarter.building.graph()
        let node = try XCTUnwrap(graph.nodes.first { $0.kind == .group })
        XCTAssertEqual(graph.inputPorts(of: node).map(\.name), ["Parts"])
        try graph.setParts(nil, of: node.id)
        XCTAssertFalse(graph.links.contains { $0.toNodeID == node.id })
        try graph.validateForEvaluation()
        XCTAssertFalse(try graph.resolvedForEvaluation().nodes.contains { $0.kind == .group })
    }

    func testTakingApartIsRefusedWhileItRunsForParts() throws {
        var graph = GeometryStarter.building.graph()
        let node = try XCTUnwrap(graph.nodes.first { $0.kind == .group })
        XCTAssertThrowsError(try graph.ungroup(node.id)) { XCTAssertTrue("\($0)".contains("once for each part"), "\($0)") }
    }

    func testANewerGroupDropsSourcesItNoLongerTakes() throws {
        let graph = GeometryStarter.building.graph()
        var group = graph.groups[0]
        group.inputs.removeAll { $0.id == "balcony" }
        let next = graph.replacing([group])
        XCTAssertNil(next.nodes.first { $0.kind == .group }?.each?.settings["balcony"])
        XCTAssertNotNil(next.nodes.first { $0.kind == .group }?.each?.settings["door"])
        try next.validateForEvaluation()
    }

    func testTheBuildingIsTheSameEveryTime() {
        XCTAssertEqual(GeometryStarter.building.graph().groups, GeometryStarter.building.graph().groups)
        XCTAssertEqual(GeometryStarter.building.graph().nodes, GeometryStarter.building.graph().nodes)
        XCTAssertEqual(GeometryStarter.building.graph().settingPanels().compactMap(\.title), ["Size", "Windows", "Variety", "Colors"])
    }
}
