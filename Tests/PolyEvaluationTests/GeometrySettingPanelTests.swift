import PolyCore
import XCTest

final class GeometrySettingPanelTests: XCTestCase {
    func testHeadingsFollowTheGroupAndStayWhenItIsTakenApart() throws {
        let doc = DocumentSnapshot.makeDefault(), object = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        var graph = try doc.addingGeometryGroup(GeometryReadyGroup.roof.groupID, to: object)
        XCTAssertEqual(graph.settingPanels().map(\.title), [nil, "Size and Place", "Material"])
        let node = try XCTUnwrap(graph.nodes.first { $0.kind == .group })
        XCTAssertEqual(graph.settingPanels(of: node).map { $0.items.map(\.label) }, graph.settingPanels().map { $0.items.map(\.name) })

        // Its own heading wins.
        let height = try XCTUnwrap(graph.inputs.firstIndex { $0.name == "Height" })
        graph.inputs[height].panel = "Mine"
        XCTAssertEqual(graph.heading(of: graph.inputs[height]), "Mine")

        let before = graph.settingPanels().map { $0.items.map(\.name) }
        try graph.ungroup(node.id)
        XCTAssertEqual(graph.settingPanels().map { $0.items.map(\.name) }, before)

        graph.inputs[height].panel = " Mine"
        XCTAssertThrowsError(try graph.validateInputs())
    }
}
