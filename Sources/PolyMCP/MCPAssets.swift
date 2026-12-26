import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

/// The asset library for agents. An asset arrives through the same edit as one dragged onto the canvas.
extension MCPToolRegistry {
    static let assetSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "asset_library",
            description: "Find and place assets. Search SimReady, Poly Haven and more with discover. Preview with planScene and apply a reviewed layout with buildScene in one edit.",
            inputSchema: S.object(properties: [
                "action": S.string("list and use local assets, mark or unmark project assets, onlineSearch catalogs, onlineUse downloaded assets, credits for imported models, discover across providers, planScene and buildScene.", enumValues: ["list", "use", "mark", "unmark", "onlineSearch", "onlineUse", "credits", "discover", "planScene", "buildScene"]),
                "library": S.string("Project or folder on disk to look in. Leave it out for this project and the artist's own libraries."),
                "search": S.string("list or onlineSearch: match words. discover: semantic query. planScene and buildScene: same scene description in English."),
                "catalog": S.string("list: only this catalog and those inside it. mark: where to file it, such as Furniture/Chairs."),
                "asset": S.string("use: name or ID from list. onlineUse: exact asset ID from onlineSearch."),
                "method": S.string("use: reuse shares what is already here, append copies everything, link keeps it connected to its project. Default reuse.", enumValues: AssetMethod.allCases.map(\.rawValue)),
                "position": S.vec3("use or onlineUse: point in world meters that a model stands on. Default is the middle of the ground."),
                "normal": S.vec3("use or onlineUse: direction the surface there faces. Default is up."),
                "object": S.string("use or onlineUse: mesh object that gets a material, geometry nodes, a node group or a pose. mark and unmark: the object."),
                "slot": S.integer("use or onlineUse: material slot of the object, from 0. Default 0."),
                "collection": S.string("mark and unmark: name or ID of a collection."),
                "material": S.string("mark and unmark: name or ID of a material."),
                "pose": S.string("mark and unmark: name or ID of a saved pose of an armature."),
                "nodes": S.string("mark and unmark: object whose geometry nodes are meant."),
                "group": S.string("mark and unmark: name or ID of a node group, from geo_group_list. It then stays in the project when no object uses it."),
                "skeleton": S.string("onlineUse: retarget an animation to this armature. use: armature that gets a pose, by name or ID. Otherwise the one that moves object."),
                "world": S.boolean("mark and unmark: true for the sky, light and finish of the scene."),
                "tags": S.array(items: S.string("Tag"), description: "mark: words to find it by."),
                "author": S.string("mark: who made it."),
                "summary": S.string("mark: a short description."),
                "picture": S.boolean("mark: true draws the picture again, also over one that the artist chose. The first mark always draws one.")
            ].merging(MCPOnlineAssets.settings) { existing, _ in existing }, required: ["action"]))]
    }()

    func handleAssetLibrary(_ args: [String: JSONValue], online: MCPOnlineAssets = .init()) async throws -> MCPToolCallResult {
        func fail(_ message: String, _ next: String) -> MCPToolError { MCPToolError(code: "ASSET_LIBRARY", message: message, suggestedAction: next) }
        let known = Self.assetSchemas[0].inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        if let stray = args.keys.sorted().first(where: { known[$0] == nil }) {
            throw fail("asset_library has no setting '\(stray)'. Nothing was changed.", "Use \(known.keys.sorted().joined(separator: ", ")).")
        }
        let action = try requireString("action", in: args)
        if ["onlineSearch", "onlineUse", "credits", "discover", "planScene", "buildScene"].contains(action) {
            return try await online.run(action, settings: args, host: host, registry: self)
        }
        if let extra = args.keys.sorted().first(where: { MCPOnlineAssets.settings[$0] != nil && args[$0] != .null }) {
            throw fail("'\(extra)' belongs to the online library.", "Use onlineSearch or onlineUse.")
        }
        func text(_ key: String) throws -> String? {
            guard let raw = args[key], !raw.isNull else { return nil }
            guard let value = raw.stringValue else { throw fail("'\(key)' is not text.", "Give '\(key)' as text.") }
            return value.isEmpty ? nil : value
        }
        func vector(_ key: String) throws -> SIMD3<Double>? {
            guard let raw = args[key], !raw.isNull else { return nil }
            guard let value = raw.vec3Value, value.isFinite else { throw fail("'\(key)' is not a point.", "Give '\(key)' as [x, y, z].") }
            return value
        }
        let snapshot = await host.readSnapshot(), file = await host.readFileURL()

        func find() async throws -> (entries: [AssetEntry], unreadable: [URL]) {
            let place = try text("library").map(resolvePathURL)
            if let place, !FileManager.default.fileExists(atPath: place.path) {
                throw fail("There is nothing at \(place.path).", "Give the path of a .macpoly project or a folder with projects.")
            }
            let own = place == nil ? AssetCatalog.assets(in: snapshot, url: file) : []
            return await Task.detached {
                var libraries = AssetLibraries()
                if let place { libraries.add(place) } else { libraries = .load(from: AssetLibraries.artistFile) }
                let found = await AssetIndex().entries(in: libraries.allProjects(shipped: place == nil ? AssetLibraries.shippedFolder : nil))
                return (own + found.entries.filter { place != nil || $0.projectID != snapshot.documentID }, found.unreadable)
            }.value
        }

        switch action {
        case "list":
            let found = try await find(), search = try text("search") ?? "", catalog = try text("catalog").map(AssetMark.catalog(from:))
            let shown = found.entries.filter { $0.matches(search) && (catalog.map($0.isIn(catalog:)) ?? true) }
            return .json(.object([
                "revision": .int(Int64(snapshot.revision)), "count": .int(Int64(shown.count)),
                // A large library would flood the reply.
                "assets": .array(shown.prefix(200).map(Self.assetReport)),
                "catalogs": .array(AssetCatalog.catalogs(of: found.entries).map { .string($0) }),
                "unreadable": .array(found.unreadable.map { .string($0.path) })
            ]))
        case "use":
            let key = try requireString("asset", in: args)
            guard let method = try text("method").map(AssetMethod.init(rawValue:)) ?? .reuse else {
                throw fail("There is no such method.", "Use reuse, append or link.")
            }
            let entries = try await find().entries
            let matches = entries.filter { $0.target.id.uuidString.caseInsensitiveCompare(key) == .orderedSame || $0.name.caseInsensitiveCompare(key) == .orderedSame }
            guard let entry = matches.first else { throw fail("No asset is called '\(key)'.", "Use action list to see what there is, or give 'library'.") }
            guard matches.count == 1 else {
                throw fail("\(matches.count) assets are called '\(key)'.", "Give the ID from list as 'asset'. If the ID is the same too, give the project as 'library'.")
            }
            var slot: AssetImport.Slot?, skeleton: SkeletonID?
            if entry.target.kind == .pose {
                if let name = try text("skeleton") { skeleton = try resolveSkeleton(name, in: snapshot).id } else if let name = try text("object") {
                    let object = try resolveMeshObject(name, in: snapshot).0
                    skeleton = object.kind.meshData?.skinBinding?.skeletonID
                    guard skeleton != nil else { throw fail("“\(object.name)” has no armature.", "Give a character that is bound to one, or the armature as 'skeleton'.") }
                } else { throw fail("“\(entry.name)” is a pose and needs an armature.", "Give 'skeleton', or the character as 'object'.") }
            }
            if entry.target.kind == .nodes || entry.target.kind == .group {
                guard let name = try text("object") else { throw fail("“\(entry.name)” \(entry.target.kind == .group ? "is a group of nodes" : "is a set of geometry nodes") and needs an object.", "Give the mesh object that gets it as 'object'.") }
                slot = .init(objectID: try resolveMeshObject(name, in: snapshot).0.id, index: 0)
            }
            if entry.target.kind == .material {
                guard let name = try text("object") else { throw fail("“\(entry.name)” is a material and needs an object.", "Give the mesh object that gets it as 'object'.") }
                let object = try resolveMeshObject(name, in: snapshot).0
                let index = args["slot"].map(\.intValue) ?? 0
                guard let index, index >= 0, index < max(1, object.kind.meshData?.materialSlots.count ?? 0) else {
                    throw fail("“\(object.name)” has no such material slot.", "Use a slot from 0 to \(max(1, object.kind.meshData?.materialSlots.count ?? 0) - 1).")
                }
                slot = .init(objectID: object.id, index: Int(index))
            }
            let chosen = skeleton, onto = slot
            let point = try vector("position") ?? .zero, normal = try vector("normal") ?? SIMD3(0, 1, 0)
            guard simd_length(normal) > 1e-9 else { throw fail("'normal' has no length.", "Give a direction such as [0, 1, 0].") }
            let isHome = entry.projectID == snapshot.documentID, target = entry.target, name = entry.name
            guard isHome || entry.url != nil else { throw fail("The project with “\(name)” was never saved.", "Save it with project_save first.") }
            let made = try await Task.detached {
                let source = isHome ? snapshot : try LibraryArchive.read(entry.url!)
                let extract = try AssetExtract(target, from: source)
                let placement = extract.root == nil ? matrix_identity_double4x4 : AssetPlacement.matrix(
                    bounds: SceneEvaluator().evaluate(snapshot: extract.snapshot, frame: 0).sceneBounds, point: point, normal: simd_normalize(normal))
                var onto = onto
                if target.kind == .material, let place = onto, source.materials[MaterialID(target.id)]?.tintDepth ?? 0 > 0 {
                    onto = .init(objectID: place.objectID, index: place.index, depth: ColorDepthFit.depth(of: place.objectID, slot: place.index, in: snapshot))
                }
                return try AssetImport(target, from: source, path: entry.url.map { LibraryArchive.reference(to: $0, from: file) } ?? source.name,
                                       method: method, into: snapshot, placement: placement, slot: onto, skeleton: chosen)
            }.value
            let after = try await host.applyCommand(made.command, label: nil).snapshot
            var result: [String: JSONValue] = ["revision": .int(Int64(after.revision)), "asset": Self.assetReport(entry), "notes": .array(made.notes.map { .string($0) })]
            if entry.target.kind == .nodes || entry.target.kind == .group, let id = slot?.objectID {
                result["objectID"] = .string(id.uuidString); result["objectName"] = .string(after.objects[id]?.name ?? "")
            } else if let id = made.objectID { result["objectID"] = .string(id.uuidString); result["objectName"] = .string(after.objects[id]?.name ?? "") }
            if let chosen { result["skeletonID"] = .string(chosen.uuidString); result["skeletonName"] = .string(after.skeletons[chosen]?.name ?? "") }
            if let id = made.materialID { result["materialID"] = .string(id.uuidString); result["materialName"] = .string(after.materials[id]?.name ?? "") }
            return .json(.object(result))
        case let action where action == "mark" || action == "unmark":
            var targets = [AssetTarget]()
            if let name = try text("object") { targets.append(.object(try resolveObject(name, in: snapshot).id)) }
            if let name = try text("material") { targets.append(.material(try resolveMaterial(name, in: snapshot).id)) }
            if let name = try text("collection") {
                let matches = snapshot.collections.values.filter { $0.id != snapshot.rootCollectionID && ($0.name == name || $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame) }
                guard matches.count == 1 else {
                    throw fail(matches.isEmpty ? "No collection is called '\(name)'." : "More than one collection is called '\(name)'.", "Give the ID of a collection.")
                }
                targets.append(.collection(matches[0].id))
            }
            if let name = try text("nodes") {
                let object = try resolveMeshObject(name, in: snapshot).0
                guard let graph = object.kind.meshData?.geometryGraph else { throw fail("“\(object.name)” has no geometry nodes.", "Give an object that has some.") }
                targets.append(.nodes(graph.id))
            }
            if let name = try text("group") { targets.append(.group(try geometryGroup(name, among: snapshot.geometryGroupSource()).id)) }
            if let name = try text("pose") {
                let poses = snapshot.skeletons.values.flatMap { $0.rigAuthoring?.poses ?? [] }
                let matches = Set(poses.filter { $0.name == name || $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame }.map(\.id))
                guard matches.count == 1, let id = matches.first else {
                    throw fail(matches.isEmpty ? "No saved pose is called '\(name)'." : "More than one pose is called '\(name)'.", "Give the ID of a saved pose.")
                }
                targets.append(.pose(id))
            }
            if args["world"]?.boolValue == true { targets.append(.world) }
            guard targets.count == 1, let target = targets.first else {
                throw fail("\(action) needs exactly one thing.", "Give one of object, collection, material, pose, nodes, group or world.")
            }
            if action == "unmark" {
                guard snapshot.asset(target) != nil else { throw fail("“\(snapshot.assetName(target) ?? "")” is not an asset.", "Use action list to see what is.") }
                let after = try await host.applyCommand(AssetMark.remove([target], in: snapshot), label: nil).snapshot
                return .json(.object(["revision": .int(Int64(after.revision)), "assetID": .string(target.id.uuidString), "name": .string(snapshot.assetName(target) ?? "")]))
            }
            if let raw = args["picture"], !raw.isNull, raw.boolValue == nil { throw fail("'picture' is not true or false.", "Give 'picture' as true or false.") }
            var picture: ImageResource?, trouble: String?
            if snapshot.asset(target) == nil || args["picture"]?.boolValue == true {
                // An asset without a picture is still useful, so a failure here is only reported.
                do { picture = try await renderEngine.pictures.assetPicture(target, in: snapshot) } catch { trouble = error.localizedDescription }
                try Task.checkCancellation()
            }
            // Drawing takes a moment, and the artist may have changed the project meanwhile.
            let current = await host.readSnapshot()
            guard current.assetName(target) != nil else { throw fail("It was deleted while its picture was drawn.", "Use action list to see what is there.") }
            var mark = current.asset(target) ?? AssetMark(target: target)
            if args["catalog"] != nil { mark.catalog = try text("catalog") ?? "" }
            if args["author"] != nil { mark.author = try text("author") ?? "" }
            if args["summary"] != nil { mark.summary = try text("summary") ?? "" }
            if let raw = args["tags"], !raw.isNull {
                guard let list = raw.arrayValue, case let tags = list.compactMap(\.stringValue), tags.count == list.count else {
                    throw fail("'tags' is not a list of words.", "Give tags as [\"wood\", \"chair\"].")
                }
                mark.tags = tags
            }
            let after = try await host.applyCommand(AssetMark.set(mark, preview: picture, in: current), label: nil).snapshot
            guard let entry = AssetCatalog.assets(in: after, url: file).first(where: { $0.target == target }) else { throw fail("The asset is gone.", "Try again.") }
            var result: [String: JSONValue] = ["revision": .int(Int64(after.revision)), "asset": Self.assetReport(entry),
                                               "next": .string("Save the project. Other projects can use the asset from then on.")]
            if let trouble { result["notes"] = .array([.string("The asset is kept, but its picture could not be drawn: \(trouble) Use mark with picture true to try again.")]) }
            return .json(.object(result))
        default: throw fail("There is no such action.", "Use list, use, mark or unmark for local assets, or onlineSearch and onlineUse for provider assets.")
        }
    }

    private static func assetReport(_ entry: AssetEntry) -> JSONValue {
        .object([
            "assetID": .string(entry.target.id.uuidString), "name": .string(entry.name), "kind": .string(entry.target.kind.rawValue),
            "catalog": .string(entry.catalog), "tags": .array(entry.tags.map { .string($0) }), "author": .string(entry.author),
            "summary": .string(entry.summary), "project": .string(entry.projectName), "path": entry.url.map { .string($0.path) } ?? .null,
            "hasPicture": .bool(entry.picture != nil)
        ])
    }
}
