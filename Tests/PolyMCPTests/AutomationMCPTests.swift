import XCTest
import PolyCore
@testable import PolyMCP

final class AutomationMCPTests: XCTestCase {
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
}
