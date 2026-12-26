import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import simd

/// Detail levels, collision and files for game engines: the Game Asset section of the app, for many objects at once.
extension MCPToolRegistry {
    static let gameAssetSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let engine = S.string("The engine that will read the file. gltf keeps to the open glTF extensions.", enumValues: GameAssetConvention.allCases.map(\.rawValue))
        let format = S.string("File format. By default fbx for unreal and unity, glb for godot and gltf.", enumValues: ["fbx", "glb", "gltf"])
        let clips = S.array(items: S.string("Clip name or UUID."),
                            description: "Animation clips to include, such as [\"Idle\", \"Walk\"]. The first one becomes the main clip. By default all clips, and [] includes none.")
        func names(_ text: String) -> JSONValue { S.array(items: S.string("Object name or UUID."), description: text) }
        let level = S.object(properties: [
            "triangles": S.number("Share of the full triangles to keep, 0.02 to 0.99. Give this or object."),
            "object": S.string("Another mesh object, modelled as the simpler version. It shares the pivot and its place is ignored."),
            "below": S.number("Shown when the object covers less than this share of the screen height, 0 to 1. By default half of the level before."),
            "keepBorders": S.boolean("Keep open edges in place while reducing. Default true.")
        ])
        let shape = S.object(properties: [
            "shape": S.string("Box, sphere and capsule are fitted to the object unless you give sizes. convex wraps it. mesh is exact, for things that never move.",
                              enumValues: CollisionShape.Fit.allCases.map(\.rawValue)),
            "object": S.string("convex or mesh: another mesh object that supplies the shape, modelled in place."),
            "size": S.vec3("Box: full edge lengths in meters."),
            "radius": S.number("Sphere or capsule: meters."),
            "height": S.number("Capsule: meters along its own Y, caps included."),
            "center": S.vec3("Box, sphere or capsule: middle, measured from the object's pivot."),
            "rotationDegrees": S.vec3("Box or capsule: turn about X, Y and Z.")
        ], required: ["shape"])
        return [
            MCPToolSchema(name: "game_asset_set",
                description: "Set up detail levels (LODs) and collision shapes (colliders) of mesh objects for a game engine such as Unreal, Unity or Godot. Changes only what you pass, for all named objects in one undo step. The scene looks the same. Replies with the triangles of every level.",
                inputSchema: S.object(properties: [
                    "objects": names("Mesh objects to set up alike."),
                    "levels": S.array(items: level, description: "LOD1 onwards, most detailed first, up to 7. LOD0 is the object itself. Replaces the present levels, and [] removes them. A good start is [{\"triangles\":0.5},{\"triangles\":0.25},{\"triangles\":0.125}]."),
                    "hideBelow": S.number("Share of the screen height below which nothing is drawn. 0 never hides. Needs a level."),
                    "screenPixels": S.integer("How many pixels the longest side of the object covers on screen when it is closest, \(GameAssetSpec.screenPixelRange.lowerBound) to \(GameAssetSpec.screenPixelRange.upperBound). Decides how large its images need to be, see game_asset_textures. 0 goes back to the default of \(GameAssetSpec.usualScreenPixels)."),
                    "collision": S.array(items: shape, description: "Collision shapes, up to 64. A box, sphere or capsule without any sizes fits the mesh and follows it when the mesh changes later. With a size, center or turn it stays as given. Replaces the present shapes, and [] removes them. For an arch, a hut or a chair use game_asset_hollow.")
                ], required: ["objects"])),
            MCPToolSchema(name: "game_asset_textures",
                description: "Bring down images (textures) that are too big for the size of a game asset on screen. Halves them until they have just enough points for screenPixels of game_asset_set, so the asset looks the same at its closest and takes less graphics memory. "
                    + "Looks at every object that shows an image and keeps it as large as the one that needs most. Leaves painted layers, shader nodes, baked light, linked libraries and images in several tiles alone. game_asset_check lists what is too big first. One undo step.",
                inputSchema: S.object(properties: ["objects": names("Mesh objects whose images to bring down, each with everything below it.")], required: ["objects"])),
            MCPToolSchema(name: "game_asset_check",
                description: "Check game assets before export: triangles of every detail level (LOD), collision shapes, what the chosen engine will not read, what the file format would lose, whether collision, baked textures or baked light are older than the mesh (outOfDate, with the call that renews them in warnings), how much graphics memory the images take and which are too big for the size on screen (tooBig), and with an engine or format how many materials joinColors would save. Changes and writes nothing.",
                inputSchema: S.object(properties: [
                    "objects": names("Objects to check, each with everything below it. By default all objects with detail levels, collision, or textures or light that were baked."),
                    "engine": engine, "format": format, "clips": clips
                ])),
            MCPToolSchema(name: "game_asset_export",
                description: "Export props and characters for a game engine such as Unreal, Unity or Godot, with materials, detail levels (LODs), collision, bones and clips, as FBX, GLB or glTF. Give outputDirectory for one file per object, named after it, which engines like best, or outputPath for everything in one file. An object that cannot be exported is listed in 'refused' with its reason, and the others are still written. Lights and cameras stay out unless they are below a named object.",
                inputSchema: S.object(properties: [
                    "objects": names("Objects to export, each with everything below it. An empty that holds the parts makes one asset."),
                    "engine": engine, "format": format,
                    "outputDirectory": S.string("Folder for one file per object. Made when it is not there."),
                    "outputPath": S.string("One file for all objects, ending in the format's own extension."),
                    "atOrigin": S.boolean("Put each object's pivot at the origin of its file, wherever it stands in the scene. Needs outputDirectory. Default false."),
                    "clips": clips,
                    "frame": S.integer("Freeze this frame instead of including the clips."),
                    "joinColors": S.boolean("Put all plain colors into one small picture, so that they share one material and a game draws an object with fewer calls. The scene stays as it is. Glass, glow, textures and painted parts keep their own material, and FBX only joins equal roughness and metal. Objects stay separate. Default false."),
                    "unlit": S.boolean("Give objects with light in their points (light_bake) unlit materials, so that lamps in the engine do not light them twice. GLB and glTF only. Glowing and glass materials stay as they are. Default false."),
                    "eightBones": S.boolean("Write up to eight bones for each point instead of the four strongest. For GLB, glTF and FBX, and only for engines that read eight. An engine that reads four bends those points differently. Default false."),
                    "blinking": S.boolean("Write the automatic blinking of characters into the clips. Use false when the game blinks the eyes itself. Default true."),
                    "allowLoss": S.array(items: S.string("Code.", enumValues: ExchangeLossCode.allCases.map(\.rawValue)),
                                         description: "Losses you accept, by the codes that game_asset_check reports."),
                    "overwrite": S.boolean("Replace files that are already there. Default false."),
                    "allOrNothing": S.boolean("Write no file when one object is refused. Default false.")
                ], required: ["objects", "engine"]))
        ]
    }()

    private static func invalid(_ message: String, _ action: String? = nil) -> MCPToolError {
        MCPToolError(code: "INVALID_GAME_ASSET", message: message, suggestedAction: action)
    }

    // MARK: Set up

    func handleGameAssetSet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot(), ids = try assetObjects(args, in: scene) ?? []
        guard !ids.isEmpty else { throw Self.invalid("Name at least one mesh object in 'objects'.") }
        guard args["levels"] != nil || args["collision"] != nil || args["hideBelow"] != nil || args["screenPixels"] != nil else {
            throw Self.invalid("Give levels, collision, hideBelow or screenPixels.", "To look at the present settings, use game_asset_check.")
        }
        let evaluator = SceneEvaluator()
        var commands = [DocumentCommand]()
        for id in ids {
            let object = try resolveMeshObject(id.uuidString, in: scene).0
            var spec = object.gameAsset ?? GameAssetSpec()
            if let given = args["levels"] {
                let known = spec.levels
                spec.levels = try assetLevels(given, in: scene)
                // Naming the same cards again keeps what is known about them.
                for i in spec.levels.indices { spec.levels[i].picture = known.first { $0.picture != nil && $0.source == spec.levels[i].source }?.picture }
                if spec.levels.isEmpty { spec.cullCoverage = 0 }
            }
            if let given = args["hideBelow"] {
                guard let value = given.doubleValue else { throw Self.invalid("'hideBelow' must be a number from 0 to below 1.") }
                spec.cullCoverage = value
            }
            if let given = args["collision"] {
                spec.collisions = try assetShapes(given, in: scene) { try GameAssetRealization.restPoints(of: id, in: scene, evaluator: evaluator) }
            }
            if let given = args["screenPixels"] {
                guard let value = given.intValue, value == 0 || GameAssetSpec.screenPixelRange.contains(value) else {
                    throw Self.invalid("'screenPixels' must be a whole number from \(GameAssetSpec.screenPixelRange.lowerBound) to \(GameAssetSpec.screenPixelRange.upperBound), or 0 for the default.")
                }
                spec.screenPixels = value == 0 ? nil : value
            }
            guard !spec.levels.isEmpty || spec.cullCoverage == 0 else { throw Self.invalid("Add a detail level before setting hideBelow.") }
            let next = spec.isEmpty ? nil : spec
            if next != object.gameAsset { commands.append(.setGameAsset(objectID: id, spec: next)) }
        }
        guard !commands.isEmpty else { return .json(.object(["assets": .array(try assetReport(ids, in: scene).assets), "changed": .bool(false)])) }
        let command = DocumentCommand.batch(commands: commands, label: "Set Up Game Assets")
        // Build every level once, so that a problem shows now and not at export.
        let trial = try DocumentReducer.apply(command: command, to: scene, selection: await host.readSelection()).get().snapshot
        let report = try assetReport(ids, in: trial)
        if let problem = report.errors.first { throw Self.invalid(problem) }
        _ = try await host.applyCommand(command, label: nil)
        return .json(.object(["assets": .array(report.assets), "warnings": .array(report.warnings.map { .string($0) }), "changed": .bool(true)]))
    }

    private func assetLevels(_ given: JSONValue, in scene: DocumentSnapshot) throws -> [DetailLevel] {
        guard let list = given.arrayValue else { throw Self.invalid("'levels' must be a list.") }
        var before = 1.0
        return try list.enumerated().map { index, item in
            let level = item.objectValue ?? [:], source: DetailLevel.Source
            switch (level["triangles"]?.doubleValue, level["object"]?.stringValue) {
            case (let ratio?, nil): source = .reduced(ratio: ratio, preserveBoundaries: level["keepBorders"]?.boolValue ?? true)
            case (nil, let name?): source = .authored(try resolveMeshObject(name, in: scene).0.id)
            default: throw Self.invalid("Level \(index + 1) needs either 'triangles', such as 0.5, or 'object'.")
            }
            before = level["below"]?.doubleValue ?? before / 2
            return DetailLevel(source: source, screenCoverage: before)
        }
    }

    private func assetShapes(_ given: JSONValue, in scene: DocumentSnapshot, points: () throws -> [SIMD3<Double>]) throws -> [CollisionShape] {
        guard let list = given.arrayValue else { throw Self.invalid("'collision' must be a list.") }
        var cloud: [SIMD3<Double>]?
        return try list.enumerated().map { index, item in
            let given = item.objectValue ?? [:], place = "Collision shape \(index + 1)"
            guard let fit = given["shape"]?.stringValue.flatMap(CollisionShape.Fit.init(rawValue:)) else {
                throw Self.invalid("\(place) needs a 'shape': \(CollisionShape.Fit.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            let fields: [CollisionShape.Fit: Set<String>] = [
                .box: ["size", "center", "rotationDegrees"], .sphere: ["radius", "center"], .capsule: ["radius", "height", "center", "rotationDegrees"],
                .convexHull: ["object"], .mesh: ["object"]
            ]
            if let stray = given.keys.sorted().first(where: { $0 != "shape" && !fields[fit]!.contains($0) }) {
                throw Self.invalid("\(place) is a \(fit.rawValue), which has no '\(stray)'. It can have \(fields[fit]!.sorted().joined(separator: ", ")).")
            }
            if fit == .convexHull || fit == .mesh {
                let source = try given["object"]?.stringValue.map { try resolveMeshObject($0, in: scene).0.id }
                return CollisionShape(geometry: fit == .mesh ? .mesh(source: source) : .convexHull(source: source))
            }
            if cloud == nil { cloud = try points() }
            var shape = try CollisionShape.fitting(fit, to: cloud!)
            // Any number given by hand stays as it is.
            shape.followsMesh = given.count == 1
            switch shape.geometry {
            case .box: if let size = given["size"]?.vec3Value { shape.geometry = .box(size: size) }
            case .sphere(let radius): shape.geometry = .sphere(radius: given["radius"]?.doubleValue ?? radius)
            case .capsule(let radius, let height):
                shape.geometry = .capsule(radius: given["radius"]?.doubleValue ?? radius, height: given["height"]?.doubleValue ?? height)
            default: break
            }
            if let center = given["center"]?.vec3Value { shape.transform.translation = center }
            if let turn = given["rotationDegrees"]?.vec3Value {
                shape.transform.rotation = Quatd(axis: [0, 0, 1], angleDegrees: turn.z) * Quatd(axis: [0, 1, 0], angleDegrees: turn.y) * Quatd(axis: [1, 0, 0], angleDegrees: turn.x)
            }
            return shape
        }
    }

    // MARK: Check

    func handleGameAssetCheck(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot()
        let ids = try assetObjects(args, in: scene) ?? scene.objectOrder.filter { scene.objects[$0]?.gameAsset != nil || Self.isBaked($0, in: scene) }
        guard !ids.isEmpty else {
            throw Self.invalid("No object has detail levels, collision or a bake yet.", "Set them up with game_asset_set, or name the objects to check.")
        }
        let owners = ids.flatMap { Self.family(of: $0, in: scene) }.filter { scene.objects[$0]?.kind.meshData != nil }
        let found = try assetReport(owners, in: scene, textures: true)
        var reply: [String: JSONValue] = ["assets": .array(found.assets)]
        var warnings = found.warnings, errors = found.errors, levelNotes = [String]()
        if args["engine"] != nil || args["format"] != nil {
            let (engine, format) = try target(args), scene = Self.levels(for: engine, in: Self.asset(for: engine, in: try assetClips(args, in: scene)), notes: &levelNotes)
            var losses = [ExchangeLossItem](), notes = levelNotes, materials = [JSONValue]()
            // As single files, the way that engines like it.
            for id in ids {
                let scene = Self.prop(id, in: scene, notes: &notes)
                let report = ExchangeRegistry.preflight(format, snapshot: scene, selection: SelectionState(selectedObjectIDs: [id]), gameAssets: engine)
                warnings += report.warnings.map(Self.sentence)
                errors += report.errors.map(Self.sentence)
                if let join = report.materialJoin { materials.append(Self.describe(join, name: scene.objects[id]?.name ?? "")) }
                losses += report.losses.filter { !$0.isSampledMotion }
                notes += Self.held(report)
                if report.losses.contains(where: \.isSampledMotion) { notes.append(Self.sampledNote) }
                if let step = report.engineStep { notes.append(step) }
                if let object = scene.objects[id], object.parentID == nil, simd_length(object.transform.translation) > 1e-6 {
                    warnings.append("‘\(object.name)’ stands away from the origin and arrives off center. Export with outputDirectory and atOrigin to center it.")
                }
            }
            reply["materials"] = .array(materials)
            if !notes.isEmpty { reply["notes"] = .array(Self.unique(notes).map { .string($0) }) }
            reply["engine"] = .string(engine.rawValue)
            reply["format"] = .string(format.rawValue)
            reply["losses"] = .array(Self.unique(losses).map { .object(["code": .string($0.code.rawValue), "message": .string($0.message),
                                                                       "objects": .array($0.affectedEntities.prefix(20).map { .string($0) })]) })
        }
        reply["warnings"] = .array(Self.unique(warnings).map { .string($0) })
        reply["problems"] = .array(Self.unique(errors).map { .string($0) })
        reply["ready"] = .bool(errors.isEmpty && !found.assets.contains { $0.objectValue?["outOfDate"] != nil })
        return .json(.object(reply))
    }

    // MARK: Textures

    func handleGameAssetTextures(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot()
        let named = try assetObjects(args, in: scene) ?? []
        let ids = named.flatMap { Self.family(of: $0, in: scene) }.filter { scene.objects[$0]?.kind.meshData != nil }
        guard !ids.isEmpty else { throw Self.invalid("Name at least one mesh object in 'objects'.") }
        let evaluator = renderEngine.evaluator, before = TextureBudget.find(ids, in: scene, evaluator: evaluator)
        let tooBig = Self.unique(ids.flatMap { before[$0]?.oversized ?? [] })
        guard let command = try TextureBudget.fitting(ids, in: scene, evaluator: evaluator) else {
            return .json(.object(["changed": .bool(false), "images": .array([]), "note": .string("No image can be brought down without a loss at the size on screen.")]))
        }
        _ = try await host.applyCommand(command, label: nil)
        return .json(.object(["changed": .bool(true), "images": .array(tooBig.map(Self.describe)), "savedMB": Self.megabytes(tooBig.reduce(0) { $0 + $1.saving })]))
    }

    private static func describe(_ image: TextureBudget.Oversized) -> JSONValue {
        .object(["image": .string(image.name), "id": .string(image.id.uuidString), "size": .array([.int(Int64(image.width)), .int(Int64(image.height))]),
                 "enough": .array([.int(Int64(image.enoughWidth)), .int(Int64(image.enoughHeight))])])
    }

    private static func megabytes(_ bytes: Int) -> JSONValue { .double((Double(bytes) / 1_048_576 * 100).rounded() / 100) }

    private func assetReport(_ ids: [ObjectID], in scene: DocumentSnapshot, textures: Bool = false) throws -> (assets: [JSONValue], warnings: [String], errors: [String]) {
        let budgets = textures ? TextureBudget.find(ids, in: scene, evaluator: renderEngine.evaluator) : [:]
        let made = GameAssetRealization(scene, owners: Set(ids)), old = OldBake.find(ids, in: scene, evaluator: renderEngine.evaluator)
        func triangles(_ id: ObjectID) -> JSONValue {
            guard let mesh = made.snapshot.objects[id]?.kind.meshData.flatMap({ made.snapshot.meshes[$0.meshID] }) else { return .null }
            return .int(Int64(mesh.cornerCount - 2 * mesh.faceCount))
        }
        let assets: [JSONValue] = ids.compactMap { id in
            guard let object = scene.objects[id] else { return nil }
            let spec = object.gameAsset ?? GameAssetSpec(), built = made.assets[id]
            var item: [String: JSONValue] = [
                "object": .string(object.name), "id": .string(id.uuidString),
                "levels": .array(spec.levels.enumerated().map { index, level in
                    var entry: [String: JSONValue] = ["name": .string("LOD\(index + 1)"), "below": .double(level.screenCoverage)]
                    switch level.source {
                    case .reduced(let ratio, _): entry["share"] = .double(ratio)
                    case .authored(let id): entry["object"] = .string(scene.objects[id]?.name ?? "")
                    }
                    if let picture = level.picture {
                        entry["farPicture"] = .object(["cards": .int(Int64(picture.cards)), "fromAbove": .bool(picture.fromAbove), "pixels": .int(Int64(picture.pixels))])
                    }
                    if let levels = built?.levels, levels.indices.contains(index) { entry["triangles"] = triangles(levels[index].objectID) }
                    return .object(entry)
                }),
                "collision": .array(spec.collisions.map { shape in
                    Self.describe(built?.collisions.first { $0.shape.id == shape.id }?.shape ?? shape, in: scene)
                })
            ]
            item["triangles"] = triangles(id)
            let bakes = old.filter { $0.objectIDs.contains(id) }
            let late = (made.outdated.contains(id) ? ["collision"] : []) + (made.outdatedPictures.contains(id) ? ["farPicture"] : []) + (bakes.contains { !$0.isLight } ? ["textures"] : []) + (bakes.contains(where: \.isLight) ? ["light"] : [])
            if !late.isEmpty { item["outOfDate"] = .array(late.map { .string($0) }) }
            if spec.cullCoverage > 0 { item["hideBelow"] = .double(spec.cullCoverage) }
            if let pixels = spec.screenPixels { item["screenPixels"] = .int(Int64(pixels)) }
            if let budget = budgets[id], !budget.images.isEmpty {
                item["textureMB"] = Self.megabytes(budget.memory)
                if !budget.oversized.isEmpty { item["tooBig"] = .array(budget.oversized.map(Self.describe)) }
            }
            return .object(item)
        }
        let bakes = old.map { bake -> String in
            let names = bake.objectIDs.prefix(8).map { "‘\(scene.objects[$0]?.name ?? "")’" }.joined(separator: ", ") + (bake.objectIDs.count > 8 ? " and \(bake.objectIDs.count - 8) more" : "")
            guard bake.again != nil, let first = bake.objectIDs.first, let name = scene.objects[first]?.name else { return "\(names): \(bake.message)" }
            return "\(names): \(bake.message) Bake again with \(bake.isLight ? "light_bake, objects [\"\(name)\"] and again true" : "detail_bake and again \"\(name)\""), which uses the same settings."
        }
        let heavy = ids.compactMap { id -> String? in
            guard let budget = budgets[id], let name = scene.objects[id]?.name, !budget.oversized.isEmpty else { return nil }
            let count = budget.oversized.count
            return "‘\(name)’: \(count) image\(count == 1 ? " is" : "s are") too big for its size on screen. game_asset_textures with objects [\"\(name)\"] brings \(count == 1 ? "it" : "them") down."
        }
        let turned = Self.insideOutNotes(for: Self.unique(ids + ids.flatMap { InsideOutCheck.levels(of: $0, in: scene) }), in: scene)
        return (assets, turned + made.warnings.map(Self.sentence) + bakes + heavy, made.errors.map(Self.sentence))
    }

    private static func isBaked(_ id: ObjectID, in scene: DocumentSnapshot) -> Bool {
        if scene.objects[id]?.kind.meshData.flatMap({ scene.meshes[$0.meshID] })?.pointLightMarks.isEmpty == false { return true }
        return scene.objects[id]?.kind.meshData?.materialSlots.contains { slot in
            slot.flatMap { scene.materials[$0] }.map { material in
                [material.detailBake, material.bakedLight?.record].contains { $0?.parts.contains { $0.low.object == id } == true }
            } == true
        } == true
    }

    private static func describe(_ shape: CollisionShape, in scene: DocumentSnapshot) -> JSONValue {
        var item = [String: JSONValue]()
        switch shape.geometry {
        case .box(let size): (item["shape"], item["size"]) = (.string("box"), .from(size))
        case .sphere(let radius): (item["shape"], item["radius"]) = (.string("sphere"), .double(radius))
        case .capsule(let radius, let height): (item["shape"], item["radius"], item["height"]) = (.string("capsule"), .double(radius), .double(height))
        case .convexHull(let id): (item["shape"], item["object"]) = (.string("convex"), id.flatMap { scene.objects[$0] }.map { .string($0.name) })
        case .fittedHull(let points): (item["shape"], item["corners"]) = (.string("hull"), .int(Int64(points.count)))
        case .mesh(let id): (item["shape"], item["object"]) = (.string("mesh"), id.flatMap { scene.objects[$0] }.map { .string($0.name) })
        }
        if shape.followsMesh { item["followsMesh"] = .bool(true) }
        if shape.transform != .identity { item["center"] = .from(shape.transform.translation) }
        return .object(item)
    }

    // MARK: Export

    func handleGameAssetExport(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard args["clips"] == nil || args["frame"] == nil else { throw Self.invalid("Use clips or frame, not both.") }
        let (engine, format) = try target(args)
        var notes = [String]()
        let scene = Self.levels(for: engine, in: Self.asset(for: engine, in: try assetClips(args, in: args["blinking"]?.boolValue == false ? await host.readSnapshot().withoutBlinking() : await host.readSnapshot())), notes: &notes)
        let ids = try assetObjects(args, in: scene) ?? []
        guard !ids.isEmpty else { throw Self.invalid("Name at least one object in 'objects'.") }
        let approved = try Set((args["allowLoss"]?.arrayValue ?? []).map { code in
            guard let known = code.stringValue.flatMap(ExchangeLossCode.init(rawValue:)) else { throw Self.invalid("Unknown code in 'allowLoss'. Use \(ExchangeLossCode.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return known
        })
        let frame = args["frame"]?.intValue, overwrite = args["overwrite"]?.boolValue ?? false, atOrigin = args["atOrigin"]?.boolValue ?? false, joins = args["joinColors"]?.boolValue ?? false, unlit = args["unlit"]?.boolValue ?? false, eightBones = args["eightBones"]?.boolValue ?? false

        var jobs = [(url: URL, scene: DocumentSnapshot, ids: [ObjectID])](), refused = [ExportRefusal]()
        func refuse(_ ids: [ObjectID], _ error: MCPToolError, codes: Set<String> = []) {
            refused.append(ExportRefusal(names: ids.compactMap { scene.objects[$0]?.name }, error: error, codes: codes))
        }
        switch (args["outputDirectory"]?.stringValue, args["outputPath"]?.stringValue) {
        case (let folder?, nil):
            let folder = resolvePathURL(folder)
            let names = Dictionary(grouping: ids) { Self.fileName(scene.objects[$0]?.name ?? "").lowercased() }
            if let twice = names.first(where: { $0.value.count > 1 }) {
                throw Self.invalid("Several objects would become \(Self.fileName(scene.objects[twice.value[0]]?.name ?? "")).\(format.rawValue).", "Give each object its own name first.")
            }
            for id in ids {
                let scene = Self.prop(id, in: scene, notes: &notes)
                let url = folder.appendingPathComponent(Self.fileName(scene.objects[id]?.name ?? "") + "." + format.rawValue)
                do { jobs.append((url, atOrigin ? try Self.centering(id, in: scene) : scene, [id])) } catch let error as MCPToolError { refuse([id], error) }
            }
        case (nil, let path?):
            guard !atOrigin else { throw Self.invalid("atOrigin works with outputDirectory, where every object has its own file.") }
            let url = resolvePathURL(path)
            guard url.pathExtension.lowercased() == format.rawValue else { throw Self.invalid("'outputPath' has to end in .\(format.rawValue) for this format.") }
            jobs = [(url, scene, ids)]
        default: throw Self.invalid("Give either outputDirectory or outputPath.")
        }

        // Look at everything first, so that allOrNothing leaves no half set of files behind.
        var lost = [String](), ready = [(job: (url: URL, scene: DocumentSnapshot, ids: [ObjectID]), warnings: [String], isSampled: Bool)]()
        for job in jobs {
            guard overwrite || !FileManager.default.fileExists(atPath: job.url.path) else {
                refuse(job.ids, MCPToolError(code: "FILE_EXISTS", message: "\(job.url.path) is already there.", suggestedAction: "Pass overwrite, or choose another place."))
                continue
            }
            let report = ExchangeRegistry.preflight(format, snapshot: job.scene, selection: SelectionState(selectedObjectIDs: job.ids), frame: frame, gameAssets: engine, joinsColors: joins, unlit: unlit, eightBones: eightBones)
            if report.isBlocked {
                refuse(job.ids, MCPToolError(code: "EXPORT_BLOCKED", message: "\(job.url.lastPathComponent): " + report.errors.map(Self.sentence).joined(separator: " ")))
                continue
            }
            let losses = report.losses.filter { !approved.contains($0.code) && !$0.isSampledMotion }
            guard losses.isEmpty else {
                let codes = Set(losses.map(\.code.rawValue))
                refuse(job.ids, MCPToolError(code: "UNAPPROVED_EXCHANGE_LOSS",
                    message: Self.unique(losses.map { "[\($0.code.rawValue)] \($0.message)" }).prefix(12).joined(separator: " "), suggestedAction: Self.allowing(codes)), codes: codes)
                continue
            }
            notes += Self.held(report)
            lost += report.losses.filter { !$0.isSampledMotion }.map(\.message)
            ready.append((job, report.warnings.map(Self.sentence), report.losses.contains(where: \.isSampledMotion)))
        }
        if ready.isEmpty || args["allOrNothing"]?.boolValue == true, !refused.isEmpty { throw Self.nothingExported(refused) }

        var files = [JSONValue](), warnings = [String](), isSampled = false
        for (job, found, sampled) in ready {
            var join: MaterialJoinReport?, beside = [String]()
            do {
                try FileManager.default.createDirectory(at: job.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let report = try ExchangeRegistry.write(format, snapshot: job.scene, to: job.url, selection: SelectionState(selectedObjectIDs: job.ids), frame: frame,
                                               approved: sampled ? approved.union([.animation]) : approved, overwrite: overwrite, gameAssets: engine, joinsColors: joins, unlit: unlit, eightBones: eightBones)
                if joins { join = report.materialJoin }
                beside = report.filesBeside ?? []
                if let light = job.scene.pointLightNote(job.scene.objectSubtrees(rootedAt: Set(job.ids)), unlit: unlit), !notes.contains(light) { notes.append(light) }
                if let step = report.engineStep, !notes.contains(step) { notes.append(step) }
            } catch {
                // A full disk or a closed folder stops the other files, too.
                throw MCPToolError(code: "EXPORT_FAILED", message: "\(job.url.lastPathComponent): \(error.localizedDescription) \(files.count) of \(jobs.count) files were written.")
            }
            warnings += found
            isSampled = isSampled || sampled
            let size = (try? FileManager.default.attributesOfItem(atPath: job.url.path)[.size] as? NSNumber)?.int64Value ?? 0
            var file: [String: JSONValue] = ["path": .string(job.url.path), "bytes": .int(size), "objects": .array(job.ids.compactMap { scene.objects[$0].map { .string($0.name) } })]
            if let join { file["materials"] = Self.describe(join) }
            if !beside.isEmpty { file["pictures"] = .array(beside.map { .string(job.url.deletingLastPathComponent().appendingPathComponent($0).path) }) }
            files.append(.object(file))
        }
        let clips = frame == nil ? scene.clips.values.map(\.name).sorted() : []
        let loops = frame == nil ? scene.clips.values.filter { $0.terminalKeyFrame != nil }.map(\.name).sorted() : []
        if !loops.isEmpty {
            notes.append(engine == .godot
                ? "Looping clips end in -loop, which tells Godot to loop them. Godot takes the ending off, so Walk-loop arrives as Walk."
                : "The file cannot say that a clip loops. Turn on looping for \(loops.joined(separator: ", ")) in the engine.")
        }
        if !refused.isEmpty { notes.insert("\(refused.count) of \(ids.count) objects were not exported. See 'refused'.", at: 0) }
        // Every other loss of motion was refused above, so this is the only one left.
        return .json(.object(["files": .array(files), "refused": .array(refused.map(\.jsonValue)), "notes": .array(Self.unique(notes + (isSampled ? [Self.sampledNote] : [])).map { .string($0) }), "clips": .array(clips.map { .string($0) }), "loopingClips": .array(loops.map { .string($0) }), "engine": .string(engine.rawValue), "format": .string(format.rawValue),
                              "lost": .array(Self.unique(lost).prefix(12).map { .string($0) }), "warnings": .array(Self.unique(warnings).map { .string($0) })]))
    }

    private static func describe(_ join: MaterialJoinReport, name: String? = nil) -> JSONValue {
        var item: [String: JSONValue] = ["materials": .int(Int64(join.materials)), "drawCalls": .int(Int64(join.draws))]
        if let name { item["object"] = .string(name) }
        if join.isJoined { (item["joinedMaterials"], item["joinedDrawCalls"]) = (.int(Int64(join.joinedMaterials)), .int(Int64(join.joinedDraws))) }
        else if join.saves { item["withJoinColors"] = .object(["materials": .int(Int64(join.joinedMaterials)), "drawCalls": .int(Int64(join.joinedDraws))]) }
        if !join.kept.isEmpty { item["keptApart"] = .array(join.kept.map { .string($0) }) }
        return .object(item)
    }

    /// Objects that have no file, and why.
    private struct ExportRefusal {
        let names: [String], error: MCPToolError, codes: Set<String>

        var jsonValue: JSONValue {
            var item: [String: JSONValue] = ["objects": .array(names.map { .string($0) }), "code": .string(error.code), "reason": .string(error.message)]
            if let action = error.suggestedAction { item["suggestedAction"] = .string(action) }
            return .object(item)
        }
    }

    private static func allowing(_ codes: Set<String>) -> String {
        "If that is fine, pass allowLoss [\(codes.sorted().map { "\"\($0)\"" }.joined(separator: ", "))]. Otherwise change the scene first."
    }

    /// One answer for all refused objects, so that a single next call can deal with every one of them.
    private static func nothingExported(_ refused: [ExportRefusal]) -> MCPToolError {
        let reasons = refused.count == 1 ? [refused[0].error.message]
            : refused.prefix(12).map { "\($0.names.joined(separator: ", ")): \($0.error.message)" } + (refused.count > 12 ? ["\(refused.count - 12) more were refused."] : [])
        let codes = refused.reduce(into: Set<String>()) { $0.formUnion($1.codes) }
        let others = refused.filter(\.codes.isEmpty).compactMap(\.error.suggestedAction)
        let actions = unique(others + (codes.isEmpty ? [] : [allowing(codes)]))
        return MCPToolError(code: Set(refused.map(\.error.code)).count == 1 ? refused[0].error.code : "EXPORT_BLOCKED",
                            message: reasons.joined(separator: " ") + " Nothing was exported.", suggestedAction: actions.isEmpty ? nil : actions.joined(separator: " "))
    }

    /// The scene with one object's pivot at the origin.
    private static func centering(_ id: ObjectID, in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        guard let object = scene.objects[id] else { return scene }
        guard object.parentID == nil else {
            throw invalid("‘\(object.name)’ belongs to another object, so atOrigin cannot move it.", "Export the object at the top, or leave atOrigin out.")
        }
        // A figure that carries its bones takes them along. Bones made for a place in the world stay there.
        let family = Set(family(of: id, in: scene)), rigs = family.compactMap { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID }.compactMap { scene.skeletons[$0] }
        guard rigs.allSatisfy({ rig in rig.carrier.map { family.contains($0.objectID) } ?? false && family.isSuperset(of: rig.ikConstraints.flatMap(\.objectIDs)) }) else {
            throw invalid("‘\(object.name)’ follows bones that stay in the world, so atOrigin cannot move it.", "Build the character at the origin, or leave atOrigin out.")
        }
        var result = scene
        result.objects[id]?.transform.translation = .zero
        return result
    }

    /// The scene as the engine should get it. Godot loops a clip whose name ends in "loop" or "cycle", or starts with either. No format has a setting for it.
    static func asset(for engine: GameAssetConvention, in scene: DocumentSnapshot) -> DocumentSnapshot {
        var result = scene
        // The light around the scene is no part of an asset, so leaving it out is no loss to ask about.
        result.environment.studioPreviewOverride = false
        result.environment.preset = .transparent
        result.environment.sunSky = nil
        result.environment.exposureStops = 0
        guard engine == .godot else { return result }
        for (id, clip) in scene.clips where clip.terminalKeyFrame != nil {
            let name = clip.name.lowercased()
            if !["loop", "cycle"].contains(where: { name.hasPrefix($0) || name.hasSuffix($0) }) { result.clips[id]?.name += "-loop" }
        }
        return result
    }

    /// Godot makes its own reduced levels and ignores those in a file, so only levels made by hand are worth sending.
    private static func levels(for engine: GameAssetConvention, in scene: DocumentSnapshot, notes: inout [String]) -> DocumentSnapshot {
        guard engine == .godot else { return scene }
        var result = scene, names = [String]()
        for (id, object) in scene.objects {
            guard var spec = object.gameAsset, !spec.levels.isEmpty, spec.levels.allSatisfy({ if case .reduced = $0.source { true } else { false } }) else { continue }
            spec.levels = []
            result.objects[id]?.gameAsset = spec
            names.append(object.name)
        }
        if !names.isEmpty { notes.append("Godot makes its own detail levels on import, so the generated ones were left out. Keep Generate LODs on in its import settings.") }
        return result
    }

    /// A held object that gets a file of its own is written as a prop, because its character is not in that file.
    private static func prop(_ id: ObjectID, in scene: DocumentSnapshot, notes: inout [String]) -> DocumentSnapshot {
        guard let object = scene.objects[id], let holder = scene.holderName(of: id) else { return scene }
        notes.append("“\(object.name)” is held by “\(holder)”. A file of its own shows it as a prop, still and upright at the origin. To get it in the hand, with every move, export “\(holder)”, which takes it along.")
        return scene.asProp(id)
    }

    /// What came along in the hands of a character.
    private static func held(_ report: ExchangeConversionReport) -> [String] { report.informationalNotes.filter { $0.contains(" along, because a character ") } }

    private static let sampledNote = "IK, constraints and drivers are written frame by frame as bone motion, which is what a game engine plays. The project keeps the controls."

    // MARK: Shared

    /// The scene with only the clips that the caller names. A clip that is layered from others keeps its motion.
    private func assetClips(_ args: [String: JSONValue], in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        guard let given = args["clips"] else { return scene }
        guard let list = given.arrayValue else { throw Self.invalid("'clips' must be a list of names.") }
        let chosen = try list.map { item in
            guard let name = item.stringValue, !name.isEmpty else { throw Self.invalid("'clips' must be a list of names.") }
            return try resolveClip(name, in: scene)
        }
        var result = scene
        result.clips = [:]
        for clip in chosen {
            let sources = Set(clip.action?.layers.flatMap(\.strips).map(\.clipID) ?? []).subtracting([clip.id])
            guard !sources.isSubset(of: chosen.map(\.id)) else { result.clips[clip.id] = clip; continue }
            var baked = try AnimationEvaluator.bakedAction(snapshot: scene, clipID: clip.id)
            baked.name = clip.name
            result.clips[baked.id] = baked
            if clip.id == chosen.first?.id { result.renderSettings.activeClipID = baked.id }
        }
        if let first = chosen.first { if result.clips[first.id] != nil { result.renderSettings.activeClipID = first.id } }
        else { result.renderSettings.activeClipID = nil }
        // The solved clip may be one that stays out.
        if let solved = result.physics?.result, result.clips[solved.clipID] == nil { result.physics?.result = nil }
        return result
    }

    /// Nil when no objects are given.
    private func assetObjects(_ args: [String: JSONValue], in scene: DocumentSnapshot) throws -> [ObjectID]? {
        guard let given = args["objects"] else { return nil }
        guard let list = given.arrayValue else { throw Self.invalid("'objects' must be a list of names.") }
        var ids = [ObjectID]()
        for item in list {
            guard let name = item.stringValue else { throw Self.invalid("'objects' must be a list of names.") }
            let id = try resolveObject(name, in: scene).id
            if !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    private func target(_ args: [String: JSONValue]) throws -> (engine: GameAssetConvention, format: ExchangeFormat) {
        func known<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            try args[key].map { value in
                guard let found = value.stringValue.flatMap(T.init(rawValue:)) else { throw Self.invalid("'\(key)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
                return found
            }
        }
        let wanted = try known("format", ExchangeFormat.self)
        let engine = try known("engine", GameAssetConvention.self) ?? wanted.flatMap(GameAssetConvention.standard) ?? .gltf
        let format = wanted ?? (engine == .unreal || engine == .unity ? .fbx : .glb)
        guard GameAssetConvention.supported(by: format).contains(engine) else {
            throw Self.invalid("\(engine.displayName) assets cannot go into \(format.rawValue.uppercased()).", "Leave 'format' out to use the best one for the engine.")
        }
        return (engine, format)
    }

    /// The object and everything below it.
    private static func family(of id: ObjectID, in scene: DocumentSnapshot) -> [ObjectID] {
        var found = [id], next = 0
        while next < found.count {
            let parent = found[next]
            found += scene.objectOrder.filter { scene.objects[$0]?.parentID == parent && !found.contains($0) }
            next += 1
        }
        return found
    }

    /// Engines name the asset after the file, so only letters, digits, hyphens and underscores stay.
    static func fileName(_ name: String) -> String {
        let kept = String(name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }.prefix(100))
        return kept.isEmpty ? "Asset" : kept
    }

    private static func sentence(_ item: DiagnosticItem) -> String { [item.message, item.suggestedAction].compactMap(\.self).joined(separator: " ") }
    private static func unique<T: Hashable>(_ list: [T]) -> [T] {
        var seen = Set<T>()
        return list.filter { seen.insert($0).inserted }
    }
}
