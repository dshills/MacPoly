import XCTest
import PolyCore
import PolyAutomation
@testable import PolyMCP

final class AutomationMCPTests: XCTestCase {
    func testSkinProfileParityAndAtomicRefusal() async throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Portrait")
        var face = MaterialResource(name: "Cheek", subsurfaceFactor: 0.45)
        scene.materials[face.id] = face
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let request = """
        {"version":1,"commands":[{"op":"material.set","materialID":"\(face.id.uuidString)",
        "settings":{"skinRadiusMM":[3,1,0.5],"skinMask":true,"skinDetail":0.8}}]}
        """
        try face.setSkin(radiusMM: [3, 1, 0.5], mask: true, detail: 0.8)
        let native = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(native.commit(command: .updateMaterial(material: face)).isCommitted)
        let script = TransactionHistory(initialSnapshot: scene)
        let edits = try AutomationRegistry.prepare(Data(request.utf8), snapshot: scene)
        XCTAssertTrue(script.commit(command: try XCTUnwrap(edits.command)).isCommitted)
        XCTAssertEqual(script.currentSnapshot.semanticHash(), native.currentSnapshot.semanticHash())
        XCTAssertNotEqual(scene.semanticHash(), native.currentSnapshot.semanticHash())
        let result = await tools.callTool(name: "automation_run", arguments: ["request": .string(request)])
        XCTAssertFalse(result.isError)
        let edited = await host.readSnapshot()
        XCTAssertEqual(edited.semanticHash(), native.currentSnapshot.semanticHash())
        XCTAssertEqual(edited.materials[face.id]?.skinProfile, face.skinProfile)
        let bad = request.replacingOccurrences(of: "[3,1,0.5]", with: "[0,1,0.5]")
        XCTAssertThrowsError(try AutomationRegistry.prepare(Data(bad.utf8), snapshot: edited))
        let refused = await tools.callTool(name: "automation_run", arguments: ["request": .string(bad)])
        XCTAssertTrue(refused.isError)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.semanticHash(), edited.semanticHash())
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), scene.semanticHash())
        let redone = try await host.redo()
        XCTAssertEqual(redone.snapshot.semanticHash(), edited.semanticHash())
        let reset = """
        {"version":1,"commands":[{"op":"material.set","materialID":"\(face.id.uuidString)",
        "settings":{"skinRadiusMM":[0,0,0]}}]}
        """
        let restored = await tools.callTool(name: "automation_run", arguments: ["request": .string(reset)])
        XCTAssertFalse(restored.isError)
        let legacy = await host.readSnapshot()
        XCTAssertEqual(legacy.materials[face.id], scene.materials[face.id])
        let badCreate = await tools.callTool(name: "material_create", arguments: ["skinDetail": .double(3)])
        XCTAssertTrue(badCreate.isError)
        let created = await tools.callTool(name: "material_create", arguments: [
            "name": .string("Ear"), "skinRadiusMM": .from(SIMD3<Double>(3, 1, 0.5)),
            "skinDetail": .double(0.8), "skinMask": .bool(true), "subsurface": .double(0.45)])
        XCTAssertFalse(created.isError)
        let final = await host.readSnapshot()
        XCTAssertEqual(final.materials.count, 2)
        XCTAssertEqual(final.materials.values.first { $0.name == "Ear" }?.skinProfile, face.skinProfile)
    }

    func testTransactionAndUndoMatchReducer() async throws {
        let initial = DocumentSnapshot.makeDefault()
        let target = initial.objectOrder[0].uuidString
        let request = """
        {"version":1,"label":"Style","commands":[
          {"op":"object.rename","id":"\(target)","name":"Amber"},
          {"op":"property.set","id":"\(target)","property":"translation.x","value":1.5},
          {"op":"selection.set","ids":["\(target)"]}]}
        """
        let host = InMemoryMCPDocumentHost(initialSnapshot: initial)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let expected = try AutomationRegistry.prepare(Data(request.utf8), snapshot: initial)
        let history = TransactionHistory(initialSnapshot: initial)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(expected.command)).isCommitted)
        let result = await tools.callTool(name:"automation_run",arguments:["request":.string(request)])
        XCTAssertFalse(result.isError)
        let actual = await host.readSnapshot(), selection = await host.readSelection(), info = await host.readHistorySummary()
        XCTAssertEqual(actual.semanticHash(), history.currentSnapshot.semanticHash())
        XCTAssertEqual(selection, history.effectiveSelection)
        XCTAssertEqual(info.undoCount, 1)
        XCTAssertEqual(info.undoActionName, "Style")
        let denied = await tools.callTool(name:"automation_run",arguments:[
            "request": .string(#"{"version":1,"commands":[{"op":"network.connect"}]}"#)])
        XCTAssertTrue(denied.isError)
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), initial.semanticHash())
        let redone = try await host.redo()
        XCTAssertEqual(redone.snapshot.semanticHash(), actual.semanticHash())
    }

    func testAppliesModifiersLikeTheOtherClients() async throws {
        let initial = DocumentSnapshot.makeDefault()
        let target = initial.objectOrder[0], modifier = UUID().uuidString
        let host = InMemoryMCPDocumentHost(initialSnapshot: initial)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let result = await tools.callTool(name: "automation_run", arguments: ["request": .string("""
        {"version":1,"commands":[
          {"op":"modifier.add","id":"\(target)","modifierID":"\(modifier)","kind":"array","settings":{"count":3}},
          {"op":"modifier.apply","id":"\(target)","modifierID":"\(modifier)"}]}
        """)])
        XCTAssertFalse(result.isError)
        let scene = await host.readSnapshot(), info = await host.readHistorySummary()
        let data = try XCTUnwrap(scene.objects[target]?.kind.meshData)
        XCTAssertEqual(scene.meshes[data.meshID]?.faceCount, 18)
        XCTAssertTrue(data.modifiers.isEmpty)
        XCTAssertEqual(info.undoCount, 1)
    }
}
