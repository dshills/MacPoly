import Foundation
import PolyCore
import PolyJobs

extension MCPOnlineAssets {
    static let discoverySettings: [String: JSONValue] = [
        "planID": MCPSchemaBuilder.string("buildScene: reviewed plan ID from planScene with the same text and license."),
        "frameScene": MCPSchemaBuilder.boolean("buildScene: frame placed models with a new active camera. Default true.")
    ]

    func discover(_ action: String, input: [String: JSONValue], license: OnlineLicenseFilter,
                  host: any MCPDocumentHost) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError {
            MCPToolError(code: "ASSET_DISCOVERY", message: message,
                         suggestedAction: "Use discover for matches. Use planScene with search text to preview a layout before buildScene.")
        }
        guard let text = input["search"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.count <= 1600 else { throw fail("Describe the assets or scene in up to 1,600 characters.") }
        let allowed: [String]
        switch action {
        case "discover": allowed = ["search", "assetType", "provider", "limit"]
        case "planScene": allowed = ["search"]
        default: allowed = ["search", "planID", "download", "frameScene"]
        }
        if let key = input.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw fail("Unexpected setting “\(key)” for \(action).")
        }
        let index = AssetDiscovery(providers: providers)
        func item(_ match: AssetDiscovery.Match) -> JSONValue {
            let asset = match.asset
            let size = AssetSceneAssembly.resolution(asset)
            let bytes = asset.byteCount(at: size)
            return .object([
                "provider": .string(match.providerID), "asset": .string(asset.id), "name": .string(asset.name),
                "assetType": .string(asset.kind.rawValue), "reason": .string(match.reason), "score": .double(match.score),
                "license": .string(asset.license), "credit": .string(asset.credit), "source": .string(asset.source.absoluteString),
                "resolutionK": size.map { .int(Int64($0)) } ?? .null, "bytes": bytes > 0 ? .int(bytes) : .null
            ])
        }
        if action == "discover" {
            let kind = input["assetType"]?.stringValue.flatMap(OnlineAssetKind.init(rawValue:))
            let provider = input["provider"]?.stringValue
            guard input["assetType"] == nil || kind != nil,
                  input["provider"] == nil || providers.contains(where: { $0.id == provider }),
                  let limit = (input["limit"] ?? .int(20)).intValue, (1...50).contains(limit) else {
                throw fail("Choose a known provider, valid assetType and limit of 1–50.")
            }
            let found = index.search(text, kind: kind, providerID: provider, license: license, limit: limit)
            return .json(.object(["assets": .array(found.map(item)), "usesEmbeddings": .bool(index.usesEmbeddings)]))
        }
        let plan = index.plan(text, license: license)
        let locations: [JSONValue] = plan.placements.map { part in
            let p = part.position
            return .object(["model": item(part.match), "request": .string(part.request),
                            "position": .array([.double(p.x), .double(p.y), .double(p.z)]), "yawDegrees": .double(part.yawDegrees)])
        }
        var reply: [String: JSONValue] = [
            "planID": .string(plan.identifier), "placements": .array(locations), "floor": plan.floor.map(item) ?? .null,
            "floorSizeMeters": .array([.double(plan.floorSize.x), .double(plan.floorSize.y)]),
            "environment": plan.environment.map(item) ?? .null, "omissions": .array(plan.omissions.map(JSONValue.string)),
            "notes": .array(plan.notes.map(JSONValue.string)), "usesEmbeddings": .bool(index.usesEmbeddings)
        ]
        if action == "planScene" { return .json(.object(reply)) }
        guard input["planID"]?.stringValue == plan.identifier else { throw fail("Review the current plan before building.") }
        guard let download = (input["download"] ?? .bool(false)).boolValue,
              let frame = (input["frameScene"] ?? .bool(true)).boolValue else { throw fail("Use true or false for download and frameScene.") }
        let initial = await host.readSnapshot()
        let edit = try await AssetSceneAssembly.prepare(plan, into: initial, providers: providers, store: store, download: download, frame: frame)
        try Task.checkCancellation()
        guard await host.sceneMark() == SceneMark(initial) else { throw fail("The project changed while building. Nothing was applied.") }
        let scene = try await host.applyCommand(edit.command, label: nil).snapshot
        reply["revision"] = .int(Int64(scene.revision))
        reply["objectIDs"] = .array(edit.objects.map { .string($0.uuidString) })
        reply["cameraID"] = edit.camera.map { .string($0.uuidString) } ?? .null
        reply["notes"] = .array((plan.notes + edit.notes).map(JSONValue.string))
        return .json(.object(reply))
    }
}
