import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyMetal

extension MCPToolRegistry {
    static var automationSchema: MCPToolSchema {
        .init(name: "automation_run", description: "Run one versioned document transaction or query. Send a JSON string with version 1 and an array of commands. Discover supported operations with the capabilities command. No file or network operations.",
              inputSchema: MCPSchemaBuilder.object(properties: ["request": MCPSchemaBuilder.string("JSON automation request, maximum 24 MiB.")], required: ["request"]))
    }

    func runAutomation(_ arguments: [String:JSONValue]) async throws -> MCPToolCallResult {
        guard arguments.count == 1, case .string(let text) = arguments["request"],
              text.utf8.count <= AutomationRegistry.maxBytes else {
            throw MCPToolError(code:"INVALID_AUTOMATION", message:"Expected one JSON request string up to 24 MiB.")
        }
        let scene = await host.readSnapshot(), selected = await host.readSelection()
        let plan: AutomationPlan
        do {
            plan = try AutomationRegistry.prepare(Data(text.utf8), snapshot: scene, selection: selected,
                                                   services: .traced(),
                                                   cancelled: { Task.isCancelled })
        } catch {
            throw MCPToolError(code:"INVALID_AUTOMATION", message:error.localizedDescription)
        }
        try Task.checkCancellation()
        let reply = try JSONDecoder().decode(JSONValue.self, from: plan.reply)
        if let command = plan.command {
            _ = try await host.applyCommand(command, label: command.undoLabel)
        } else if plan.selection != selected {
            let current = await host.readSnapshot()
            guard current.documentID == plan.documentID, current.revision == plan.revision else {
                throw MCPToolError(code:"STALE_AUTOMATION",message:"The current document changed. Retry the selection.")
            }
            await host.setSelection(plan.selection)
        }
        return .json(reply)
    }
}
