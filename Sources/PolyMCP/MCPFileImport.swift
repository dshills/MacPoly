import Foundation
import PolyCore
import PolyExchange

/// FBX and USD files, read the same way as in the app and on the command line.
extension MCPToolRegistry {
    static var fbxImportSchema: MCPToolSchema {
        typealias S = MCPSchemaBuilder
        return .init(name: "import_fbx",
            description: "Import a binary FBX file, versions 7.3 to 7.7: hierarchy, meshes, materials, textures, skeletons, skin weights, shape keys and clips. " +
                "Adds to the scene in one undo step unless replaceScene is true. Warnings name everything left out.",
            inputSchema: S.object(properties: [
                "path": S.string("Path to an .fbx file on disk."),
                "root": S.string("Directory that linked images may be read from. Without it only embedded images are used."),
                "staticOnly": S.boolean("Leave out skeletons, shape keys and clips (default false)."),
                "replaceScene": S.boolean("Replace the current document instead of adding to it (default false).")
            ], required: ["path"]))
    }

    static var usdImportSchema: MCPToolSchema {
        typealias S = MCPSchemaBuilder
        return .init(name: "import_usdz",
            description: "Import a USD scene (.usdz, .usda, .usdc or .usd, text or binary): hierarchy, meshes, normals, texture maps, preview materials with textures, cameras, lights, skeletons, blend shapes and animation. " +
                "Warnings name everything left out.",
            inputSchema: S.object(properties: [
                "path": S.string("Path to a .usdz, .usda, .usdc or .usd file on disk."),
                "root": S.string("Directory that linked layers and images may be read from. A .usdz file does not need it."),
                "staticOnly": S.boolean("Leave out skeletons, blend shapes and all motion (default false)."),
                "replaceScene": S.boolean("If true, replaces the current document (default true). If false, adds to the scene in one undo step.")
            ], required: ["path"]))
    }

    func importFile(_ args: [String: JSONValue], formats: [ExchangeFormat], replaces: Bool) async throws -> MCPToolCallResult {
        func location(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        let url = location(try requireString("path", in: args))
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MCPToolError(code: "FILE_NOT_FOUND", message: "No file at '\(url.path)'.")
        }
        guard let format = ExchangeFormat(rawValue: url.pathExtension.lowercased()), formats.contains(format) else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Use a file that ends in " + formats.map { "." + $0.rawValue }.joined(separator: ", ") + ".")
        }
        let imported = try ExchangeRegistry.read(format, from: url, authorizedRoot: args["root"]?.stringValue.map(location),
                                                 options: .init(staticOnly: args["staticOnly"]?.boolValue ?? false)).remembering(url)
        let snapshot = imported.snapshot, replace = args["replaceScene"]?.boolValue ?? replaces
        var reply: [String: JSONValue] = [
            "path": .string(url.path), "replacedScene": .bool(replace),
            "importedObjectCount": .int(Int64(snapshot.objects.count)),
            "importedMeshCount": .int(Int64(snapshot.objects.values.count { $0.kind.meshData != nil })),
            "importedMaterialCount": .int(Int64(snapshot.materials.count)),
            "importedImageCount": .int(Int64(snapshot.images.count)),
            "importedSkeletonCount": .int(Int64(snapshot.skeletons.count)),
            "importedClipCount": .int(Int64(snapshot.clips.count)),
            "warnings": .array(imported.report.warnings.map { .string($0.message) })
        ]
        if replace {
            try await host.replaceDocument(snapshot: snapshot, selection: snapshot.defaultInitialSelection, fileURL: nil)
        } else {
            let command = try imported.appendCommand(to: await host.readSnapshot())
            let (updated, _, _) = try await host.applyCommand(command, label: "Import \(url.lastPathComponent)")
            reply["revision"] = .int(Int64(updated.revision))
            reply["history"] = historySummaryJSON(await host.readHistorySummary())
        }
        return .json(.object(reply))
    }
}
