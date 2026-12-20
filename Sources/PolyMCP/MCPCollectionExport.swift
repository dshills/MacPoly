import Foundation
import PolyCore
import PolyExchange

extension MCPToolRegistry {
    static var collectionExportSchema: MCPToolSchema {
        typealias S = MCPSchemaBuilder
        let job = S.object(properties: [
            "collection": S.string("Collection UUID or unique exact name."),
            "stem": S.string("Unique output stem, using letters A-Z, digits, hyphens and underscores."),
            "format": S.string("Output format.", enumValues: CollectionExportRecipe.formats.map(\.rawValue)),
            "descendants": S.boolean("Include child collections recursively."),
            "frame": S.integer("Freeze a frame. Omit to use the profile's animation behavior."),
            "sidecars": S.boolean("OBJ only. Include MTL and eligible diffuse textures."),
            "only": S.array(items: S.string("Object UUID."), description: "Restrict to these renderable members.")
        ], required: ["collection", "stem", "format", "descendants"])
        return .init(name: "collection_export_all",
            description: "Preflight a version 1 collection batch or publish all jobs to one fresh directory. Omit outputDirectory to review without writing.",
            inputSchema: S.object(properties: [
                "recipe": S.object(properties: [
                    "version": S.integer("Use 1."),
                    "jobs": S.array(items: job, description: "1–128 collection jobs.")
                ], required: ["version", "jobs"]),
                "outputDirectory": S.string("New directory under an existing parent. Never overwrites."),
                "allowLoss": S.array(items: S.string("Code.", enumValues: ExchangeLossCode.allCases.map(\.rawValue)),
                                     description: "Explicit approvals for this publish only.")
            ], required: ["recipe"]))
    }

    func exportCollections(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard args.keys.allSatisfy({ ["recipe", "outputDirectory", "allowLoss"].contains($0) }),
              let source = args["recipe"], args["allowLoss"] == nil || args["outputDirectory"] != nil else {
            throw MCPToolError(code: "INVALID_BATCH", message: "Provide a recipe. Approvals apply only to a publish.")
        }
        let recipe = try CollectionExportRecipe.decode(JSONEncoder().encode(source))
        let plan = try CollectionExportPlan(snapshot: await host.readSnapshot(), recipe: recipe)
        let report = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(plan.report))
        var reply: [String: JSONValue] = ["batch": report, "published": .bool(false)]
        if args["outputDirectory"] != nil {
            let path = try requireString("outputDirectory", in: args)
            guard !path.isEmpty, !path.utf8.contains(0), let codes = (args["allowLoss"] ?? .array([])).arrayValue else {
                throw MCPToolError(code: "INVALID_BATCH", message: "Use a directory path and an array of loss codes.")
            }
            var approved = Set<ExchangeLossCode>()
            for code in codes {
                guard let value = code.stringValue.flatMap(ExchangeLossCode.init(rawValue:)), approved.insert(value).inserted else {
                    throw MCPToolError(code: "INVALID_BATCH", message: "Name each approved conversion loss code once.")
                }
            }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            do { try plan.publish(to: url, approved: approved) }
            catch ExchangeError.unapprovedLosses(let codes, _) {
                return .error(code: "UNAPPROVED_EXCHANGE_LOSS",
                    message: "Review and explicitly approve " + codes.map(\.rawValue).sorted().joined(separator: ", ") + ".")
            }
            reply["published"] = .bool(true)
            reply["outputDirectory"] = .string(url.path)
        }
        return .json(.object(reply))
    }
}
