import Foundation
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyStorage
import simd

/// Only registered catalog IDs can reach a provider. A search and a cache-only placement never start a download.
struct MCPOnlineAssets: Sendable {
    var providers: [any OnlineAssetProvider] = OnlineAssets.providers
    var store: OnlineAssetStore = .shared

    static let settings: [String: JSONValue] = {
        typealias S = MCPSchemaBuilder
        return [
            "provider": S.string("Provider ID. Defaults to the first provider. onlineSearch lists all providers."),
            "license": S.string("Filter or restrict use by license. Commercial includes CC0 and CC BY.", enumValues: OnlineLicenseFilter.allCases.map(\.rawValue)),
            "live": S.boolean("onlineSearch: send search and category to Sketchfab. Default false searches local metadata only."),
            "cursor": S.string("onlineSearch: nextCursor from the previous live Sketchfab page."),
            "pack": S.string("onlineSearch: exact game pack name from the packs list."),
            "assetType": S.string("onlineSearch: filter by the asset type reported by the catalog.", enumValues: OnlineAssetKind.allCases.map(\.rawValue)),
            "resolutionK": S.integer("Online texture resolution in K. Omit to use the recommended size. Only applies to assets with resolution choices."),
            "category": S.string("onlineSearch: exact category from the catalog."),
            "maxSize": S.number("onlineSearch: maximum length in meters of the model’s longest side."),
            "downloadedOnly": S.boolean("onlineSearch: list only models already on this Mac."),
            "limit": S.integer("onlineSearch: 1 to 50 results, default 20."),
            "offset": S.integer("onlineSearch: skip this many matches, default 0."),
            "download": S.boolean("onlineUse: allow downloading missing assets after checking size and license. Default false."),
            "placements": S.array(items: S.object(properties: [
                "asset": S.string("Exact asset ID from onlineSearch."),
                "position": S.vec3("World point in meters for the base of the model. Default [0, 0, 0]."),
                "normal": S.vec3("Direction the model stands along. Default [0, 1, 0].")
            ], required: ["asset"]), description: "onlineUse: place 1–16 models together instead of giving a single asset. At most 512 MiB of distinct source assets.")
        ].merging(discoverySettings) { existing, _ in existing }
    }()

    private func fail(_ message: String) -> MCPToolError {
        MCPToolError(code: "ONLINE_ASSET", message: message, suggestedAction: "Use onlineSearch for provider and asset IDs, sizes and licenses.")
    }

    func run(_ action: String, settings: [String: JSONValue], host: any MCPDocumentHost, registry: MCPToolRegistry) async throws -> MCPToolCallResult {
        var input = settings.filter { !$0.value.isNull }
        input["action"] = nil
        if action == "credits" {
            guard input.isEmpty else { throw fail("Use credits without other settings.") }
            let credits = ModelCredits.inScene(await host.readSnapshot())
            return .json(.object(["credits": .array(credits.map(JSONValue.string)), "count": .int(Int64(credits.count))]))
        }
        let filter = input.removeValue(forKey: "license") ?? .string("all")
        guard let license = filter.stringValue.flatMap(OnlineLicenseFilter.init(rawValue:)) else {
            throw fail("Choose all, commercial, cc0 or attribution for license.")
        }
        if ["discover", "planScene", "buildScene"].contains(action) {
            return try await discover(action, input: input, license: license, host: host)
        }
        let id = input.removeValue(forKey: "provider") ?? .string(providers.first?.id ?? "")
        guard var provider = providers.first(where: { $0.id == id.stringValue }) else { throw fail("Unknown provider. Choose from \(providers.map(\.id).joined(separator: ", ")).") }
        let size = input.removeValue(forKey: "resolutionK")
        let resolution = size?.intValue
        guard size == nil || (1...32).contains(resolution ?? 0) else { throw fail("Use a resolution listed by onlineSearch, in K.") }
        if action == "onlineSearch" { return try await search(input, provider, resolution: resolution, license: license) }
        let download = input.removeValue(forKey: "download") ?? .bool(false)
        guard let allowed = download.boolValue else { throw fail("Give download as true or false.") }
        let initial = await host.readSnapshot()
        guard !initial.isReadOnly else { throw fail("The project is read-only.") }
        if provider is SketchfabProvider, allowed, resolution == nil, let key = input["asset"]?.stringValue,
           input.keys.allSatisfy({ ["asset", "position", "normal"].contains($0) }),
           !provider.catalog.contains(where: { $0.id == key }) {
            provider = try await SketchfabProvider.resolve(id: key)
        }
        if let key = input["asset"]?.stringValue, let asset = provider.catalog.first(where: { $0.id == key }), !license.allows(asset) {
            throw fail("This asset does not meet the chosen license filter.")
        }
        let made: Batch
        if let target = input["skeleton"]?.stringValue, let key = input["asset"]?.stringValue,
           let asset = provider.catalog.first(where: { $0.id == key }), asset.kind == .animation {
            guard input.count == 2 else { throw fail("To transfer a motion, give only the asset and target skeleton.") }
            let rig = try registry.resolveSkeleton(target, in: initial)
            let prepared = try await load(asset, provider, resolution: resolution, download: allowed)
            let move = try OnlineAnimation.transfer(prepared.entry, to: rig.id, in: initial)
            let report: JSONValue = .object(["asset": .string(key), "assetType": .string("animation"),
                                             "skeleton": .string(rig.id.uuidString), "clip": .string(move.clip.name),
                                             "clipID": .string(move.clip.clipID.uuidString), "credit": .string(asset.credit)])
            made = Batch(commands: [move.command], reports: [report], notes: prepared.warnings + move.notes)
        } else if let key = input["asset"]?.stringValue, let asset = provider.catalog.first(where: { $0.id == key }),
           asset.kind == .material || asset.kind == .environment {
            let valid = asset.kind == .material ? ["asset", "object", "slot"] : ["asset"]
            guard input.keys.allSatisfy(valid.contains) else { throw fail("Unexpected setting for this asset. Use \(valid.joined(separator: ", ")).") }
            var slot: AssetImport.Slot?
            if asset.kind == .material {
                guard let name = input["object"]?.stringValue else { throw fail("Give the target mesh as object.") }
                let object = try registry.resolveMeshObject(name, in: initial).0
                guard let index = (input["slot"] ?? .int(0)).intValue, index >= 0,
                      index < max(1, object.kind.meshData?.materialSlots.count ?? 0), !initial.effectiveLocked(objectID: object.id) else {
                    throw fail("Choose an unlocked mesh and a valid material slot.")
                }
                slot = .init(objectID: object.id, index: index)
            }
            let prepared = try await load(asset, provider, resolution: resolution, download: allowed)
            guard let url = prepared.entry.url else { throw fail("The downloaded project is missing.") }
            let source = try LibraryArchive.read(url)
            let edit = try AssetImport(prepared.entry.target, from: source, path: source.name, method: .reuse, into: initial, slot: slot, skyOnly: asset.kind == .environment)
            var detail: [String: JSONValue] = ["asset": .string(key), "assetType": .string(asset.kind.rawValue), "credit": .string(asset.credit)]
            if let slot { detail["objectID"] = .string(slot.objectID.uuidString) }
            if let material = edit.materialID { detail["materialID"] = .string(material.uuidString) }
            made = Batch(commands: [edit.command], reports: [.object(detail)], notes: prepared.warnings + edit.notes)
        } else {
            let plans = try placements(input, provider, resolution: resolution)
            guard plans.allSatisfy({ license.allows($0.asset) }) else { throw fail("A model does not meet the chosen license filter.") }
            made = try await prepare(plans, provider, resolution: resolution, download: allowed, into: initial)
        }
        try Task.checkCancellation()
        guard await host.sceneMark() == SceneMark(initial) else {
            throw MCPToolError(code: "PROJECT_CHANGED", message: "The project changed while preparing the assets. Nothing was applied.",
                               suggestedAction: "Review the current scene, then try again. Completed downloads remain cached.")
        }
        // Each library transition checks the exact snapshot again inside the reducer.
        let after = try await host.applyCommand(.batch(commands: made.commands, label: "Use \(provider.name) Assets"), label: nil).snapshot
        return .json(.object(["provider": id, "revision": .int(Int64(after.revision)), "placements": .array(made.reports),
                             "notes": .array(made.notes.map(JSONValue.string))]))
    }

    private func load(_ asset: OnlineAsset, _ provider: any OnlineAssetProvider, resolution: Int?, download: Bool) async throws -> PreparedOnlineAsset {
        if let resolution, !asset.resolutions.contains(resolution) { throw fail("Choose a resolution listed by onlineSearch.") }
        if let cached = await store.cachedResult(asset, from: provider, resolution: resolution) { return cached }
        guard download else { throw fail("“\(asset.name)” isn’t cached at this size. To fetch it, set download to true.") }
        return try await store.prepare(asset, from: provider, resolution: resolution)
    }

    private func search(_ input: [String: JSONValue], _ source: any OnlineAssetProvider, resolution: Int?, license: OnlineLicenseFilter) async throws -> MCPToolCallResult {
        let allowed = ["live", "cursor", "search", "assetType", "pack", "category", "maxSize", "downloadedOnly", "limit", "offset"]
        if let extra = input.keys.sorted().first(where: { !allowed.contains($0) }) { throw fail("onlineSearch has no setting '\(extra)'.") }
        guard let words = (input["search"] ?? .string("")).stringValue, words.count <= 256,
              input["pack"] == nil || input["pack"]?.stringValue != nil,
              input["category"] == nil || input["category"]?.stringValue != nil,
              input["maxSize"] == nil || (input["maxSize"]?.doubleValue ?? 0) > 0,
              let local = (input["downloadedOnly"] ?? .bool(false)).boolValue,
              let limit = (input["limit"] ?? .int(20)).intValue, (1...50).contains(limit),
              let offset = (input["offset"] ?? .int(0)).intValue, offset >= 0 else {
            throw fail("Use up to 256 characters of search text, a category name, positive maxSize, true or false for downloadedOnly, limit 1–50 and offset 0 or higher.")
        }
        let kind = input["assetType"]?.stringValue.flatMap(OnlineAssetKind.init(rawValue:))
        guard input["assetType"] == nil || kind != nil else { throw fail("Choose a valid assetType.") }
        guard let live = (input["live"] ?? .bool(false)).boolValue, input["cursor"] == nil || (live && input["cursor"]?.stringValue != nil) else {
            throw fail("A cursor requires live Sketchfab search.")
        }
        let provider: any OnlineAssetProvider
        if live {
            guard source is SketchfabProvider, !local, input["pack"] == nil, resolution == nil else {
                throw fail("Use live only with Sketchfab, without downloadedOnly, pack or resolution.")
            }
            provider = try await SketchfabProvider.search(query: words, category: input["category"]?.stringValue, cursor: input["cursor"]?.stringValue)
        } else {
            provider = source
        }
        let cache = await store.cachedEntries(from: provider, resolution: resolution)
        let matches = OnlineAssets.search(provider, query: live ? "" : words, category: live ? nil : input["category"]?.stringValue, maxSize: input["maxSize"]?.doubleValue, kind: kind)
            .filter { asset in license.allows(asset) && (input["pack"] == nil || asset.pack == input["pack"]?.stringValue) && (!local || cache[asset.id] != nil) && (resolution.map { asset.resolutions.contains($0) } ?? true) }
        let shown: [JSONValue] = matches.dropFirst(min(offset, matches.count)).prefix(limit).map { asset in
            let bytes = asset.byteCount(at: resolution)
            return .object(["asset": .string(asset.id), "name": .string(asset.name), "category": .string(asset.category),
                     "widthHeightDepthMeters": .array(asset.dimensions.map(JSONValue.double)), "bytes": bytes > 0 ? .int(bytes) : .null,
                     "assetType": .string(asset.kind.rawValue), "pack": asset.pack.map(JSONValue.string) ?? .null, "tileSizeMeters": .array(asset.tileSize.map(JSONValue.double)),
                     "resolutionsK": .array(asset.resolutions.map { .int(Int64($0)) }),
                     "resolutionK": (resolution ?? asset.defaultResolution).map { .int(Int64($0)) } ?? .null,
                     "source": .string(asset.source.absoluteString), "author": .string(asset.author), "licenseURL": .string(asset.licenseURL.absoluteString),
                     "commercial": .bool(OnlineLicenseFilter.commercial.allows(asset)), "requiresAttribution": .bool(OnlineLicenseFilter.attribution.allows(asset)),
                     "downloaded": .bool(cache[asset.id] != nil), "license": .string(asset.license), "credit": .string(asset.credit)])
        }
        let next = min(offset, matches.count) + shown.count
        return .json(.object([
            "provider": .string(provider.id), "providers": .array(providers.map { .string($0.id) }),
            "packs": .array(Set(provider.catalog.compactMap(\.pack)).sorted().map(JSONValue.string)),
            "categories": .array(Set(provider.catalog.map(\.category)).sorted().map(JSONValue.string)),
            "count": .int(Int64(matches.count)), "assets": .array(shown),
            "nextCursor": (provider as? SketchfabProvider)?.nextCursor.map(JSONValue.string) ?? .null,
            "nextOffset": next < matches.count ? .int(Int64(next)) : .null
        ]))
    }

    private struct Placement {
        let asset: OnlineAsset
        let position, normal: SIMD3<Double>
    }

    /// Validate the entire request, including the transfer budget, before fetching the first model.
    private func placements(_ input: [String: JSONValue], _ provider: any OnlineAssetProvider, resolution: Int?) throws -> [Placement] {
        let rows: [JSONValue]
        if let group = input["placements"] {
            guard input.count == 1, let items = group.arrayValue, (1...16).contains(items.count) else {
                throw fail("Give one asset or a placements list of 1–16 items, with position and normal inside each item.")
            }
            rows = items
        } else { rows = [.object(input)] }
        var remaining: Int64 = 512 << 20
        var seen = Set<String>()
        return try rows.map { raw in
            guard let row = raw.objectValue?.filter({ !$0.value.isNull }),
                  row.keys.allSatisfy({ ["asset", "position", "normal"].contains($0) }),
                  let key = row["asset"]?.stringValue, let asset = provider.catalog.first(where: { $0.id == key }) else {
                throw fail("Each placement needs an exact asset ID from \(provider.name) and accepts only position and normal alongside it.")
            }
            let up = JSONValue.array([.int(0), .int(1), .int(0)])
            let origin = JSONValue.array([.int(0), .int(0), .int(0)])
            guard let point = (row["position"] ?? origin).vec3Value, simd_length(point) <= 1e9,
                  let normal = (row["normal"] ?? up).vec3Value, simd_length(normal).isFinite, simd_length(normal) > 1e-9 else {
                throw fail("Give [x, y, z] coordinates within a billion meters of the origin and a nonzero normal.")
            }
            guard asset.kind != .material && asset.kind != .environment else {
                throw fail("Apply a material or environment as a single asset outside placements.")
            }
            if let resolution, !asset.resolutions.contains(resolution) { throw fail("Use an available resolution.") }
            if seen.insert(key).inserted {
                let bytes = asset.byteCount(at: resolution)
                // Providers with on-demand file lists enforce a 256 MiB limit per request.
                let reserved: Int64 = bytes == 0 ? 256 << 20 : bytes
                guard reserved > 0, reserved <= remaining else { throw fail("Choose assets totaling at most 512 MiB. An unknown size reserves 256 MiB.") }
                remaining -= reserved
            }
            return Placement(asset: asset, position: point, normal: simd_normalize(normal))
        }
    }

    private struct Batch {
        var commands = [DocumentCommand]()
        var reports = [JSONValue]()
        var notes = [String]()
    }

    private struct Budget {
        var objects: Int
        var vertices = 4_000_000, corners = 16_000_000

        mutating func consume(_ source: DocumentSnapshot) throws {
            objects -= source.objects.count
            for object in source.objects.values {
                guard let id = object.kind.meshData?.meshID, let mesh = source.meshes[id] else { continue }
                vertices -= mesh.vertexCount
                corners -= mesh.cornerCount
            }
            guard objects >= 0, vertices >= 0, corners >= 0 else {
                throw MCPToolError(code: "ONLINE_ASSET_LIMIT", message: "A call can add up to 4,096 objects, 4 million vertices and 16 million face corners within the project limit.",
                                   suggestedAction: "Use fewer or simpler models.")
            }
        }
    }

    /// Plan in an isolated snapshot. Nothing on the canvas changes if a later model is unavailable.
    private func prepare(_ plans: [Placement], _ provider: any OnlineAssetProvider, resolution: Int?, download: Bool,
                         into initial: DocumentSnapshot) async throws -> Batch {
        var scene = initial, batch = Batch()
        var sources = [String: (AssetEntry, DocumentSnapshot, BoundingBox3d)]()
        var budget = Budget(objects: min(4096, StorageLimits.default.maxObjects - scene.objects.count))
        for plan in plans {
            try Task.checkCancellation()
            let asset = plan.asset
            let entry: AssetEntry, source: DocumentSnapshot, bounds: BoundingBox3d
            if let known = sources[asset.id] {
                (entry, source, bounds) = known
                try budget.consume(source)
            } else {
                let prepared = try await load(asset, provider, resolution: resolution, download: download)
                guard let url = prepared.entry.url else { throw fail("The downloaded project is missing.") }
                entry = prepared.entry
                source = try LibraryArchive.read(url)
                try budget.consume(source)
                let extract = try AssetExtract(prepared.entry.target, from: source)
                guard extract.root != nil else { throw fail("“\(asset.name)” has no placeable model.") }
                bounds = SceneEvaluator().evaluate(snapshot: extract.snapshot, frame: 0).sceneBounds
                guard bounds.isValid else { throw fail("“\(asset.name)” has no visible geometry.") }
                sources[asset.id] = (prepared.entry, source, bounds)
                batch.notes += prepared.warnings.map { "\(asset.name) — \($0)" }
            }
            let matrix = AssetPlacement.matrix(bounds: bounds, point: plan.position, normal: plan.normal)
            let made = try AssetImport(entry.target, from: source, path: source.name, method: .reuse, into: scene, placement: matrix)
            guard let root = made.objectID else { throw fail("“\(asset.name)” could not be placed.") }
            // A batch leaves the revision alone between its child edits.
            let outcome = try DocumentReducer.apply(command: made.command, to: scene, selection: .init(), nextRevision: scene.revision).get()
            scene = outcome.snapshot
            let bodies = outcome.createdObjectIDs.filter { scene.objects[$0]?.physics != nil }
            batch.commands.append(made.command)
            batch.notes += made.notes
            batch.reports.append(.object([
                "asset": .string(asset.id), "objectID": .string(root.uuidString), "objectName": .string(scene.objects[root]?.name ?? asset.name),
                "credit": .string(asset.credit), "physicsCount": .int(Int64(bodies.count)),
                "physicsObjectIDs": .array(bodies.prefix(32).map { .string($0.uuidString) })
            ]))
        }
        return batch
    }
}
