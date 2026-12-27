// Compare the editor action, MCP transaction, Python script and reopened package.
import Foundation
import PolyCore
import PolyStorage

#if EDITOR
    import MacPoly
#else
    @testable import PolyMCP
#endif

func read(_ root: String, _ file: String) throws -> DocumentSnapshot {
    try PackageReader().read(at: URL(fileURLWithPath: root).appending(path: file + ".macpoly")).snapshot
}

func check(_ actual: DocumentSnapshot, _ expected: DocumentSnapshot) {
    precondition(actual.objects == expected.objects)
    precondition(actual.environment == expected.environment)
    precondition(actual.renderSettings == expected.renderSettings)
    precondition(actual.calibratedLighting == expected.calibratedLighting)
    precondition(actual.grooms == expected.grooms)
}

for name in ["Lee", "Mira"] {
    let input = try read(CommandLine.arguments[1], name)
    let expected = try read(CommandLine.arguments[2], name + "-threeQuarter-Rim")
    let script = try read(CommandLine.arguments[3], name + "Script")
    check(script, expected)
    let head = input.objects.values.first { $0.name.hasPrefix("Infinite") }!.id
    let left = input.objects.values.first { $0.name == "Left iris" }!.id
    let right = input.objects.values.first { $0.name == "Right iris" }!.id
    #if EDITOR
        let editor = DocumentEditorState(initialSnapshot: input)
        precondition(
            !editor.applyPortraitStage(
                subject: head, leftEye: left, rightEye: left, view: .threeQuarter, rimLit: true,
                muteOtherLights: true))
        check(editor.snapshot, input)
        precondition(
            editor.applyPortraitStage(
                subject: head, leftEye: left, rightEye: right, view: .threeQuarter, rimLit: true,
                muteOtherLights: true))
        check(editor.snapshot, expected)
        check(try editor.performUndoThrowing().snapshot, input)
        check(try editor.performRedoThrowing().snapshot, expected)
        print(name, "editor, script and package agree")
    #else
        let host = InMemoryMCPDocumentHost(initialSnapshot: input)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        var args: [String: JSONValue] = [
            "style": .string("portraitRim"), "subject": .string(head.uuidString),
            "leftEye": .string(left.uuidString),
            "rightEye": .string(right.uuidString), "view": .string("threeQuarter"), "muteOtherLights": .bool(true),
        ]
        let result = await tools.callTool(name: "studio_stage_scene", arguments: args)
        precondition(!result.isError, String(describing: result))
        check(await host.readSnapshot(), expected)
        args["rightEye"] = args["leftEye"]
        let refused = await tools.callTool(name: "studio_stage_scene", arguments: args)
        precondition(refused.isError)
        check(await host.readSnapshot(), expected)
        check(try await host.undo().snapshot, input)
        check(try await host.redo().snapshot, expected)
        print(name, "MCP, script and package agree")
    #endif
}
