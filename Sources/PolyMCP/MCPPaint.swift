import Foundation
import PolyCore
import PolyEvaluation
import simd

extension MCPToolRegistry {
    private static let paintActions = ["inspect", "setup", "stroke", "fill", "gradient", "add_layer", "change_layer", "duplicate_layer", "move_layer",
                                       "merge_down", "remove_layer", "clear_layer", "mask", "bump", "flatten", "remove"]
    private static let paintViews = ["front", "back", "left", "right", "top", "bottom", "camera"]

    static let paintSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "object_paint", description: "Paint a mesh object in layers above its original material. Strokes follow the surface across UV seams. The flattened result is ordinary image maps. inspect reports layers and what is in the way. setup unwraps or turns nodes into images. stroke, fill and gradient paint on a layer and make one when there is none. flatten keeps the look and drops the layers. remove restores the original material exactly.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("Operation", enumValues: paintActions),
                    "slot": S.integer("Material slot. Default 0."),
                    "layer": S.string("Layer name or UUID. Default is the top layer."),
                    "name": S.string("New layer name, for add_layer and change_layer."),
                    "visible": S.boolean("For change_layer."),
                    "opacity": S.number("Layer opacity, 0 to 1."),
                    "blend": S.string("Layer blending", enumValues: PaintBlend.allCases.map(\.rawValue)),
                    "position": S.integer("Place for move_layer, counted from 0 at the bottom."),
                    "mask": S.string("Mask change for the mask action", enumValues: PaintMaskEdit.allCases.map(\.rawValue)),
                    "bump": S.number("How strongly painted height shows, 0 to 0.2."),
                    "size": S.integer("Side of new maps: 256, 512, 1024, 2048 or 4096. Materials with images keep their size. Fixed once there are paint layers."),
                    "unwrap": S.boolean("For setup: give the object a new UV layout first."),
                    "separateTiles": S.boolean("For setup: one image for each UV square (UDIM). Fixed once there are paint layers."),
                    "color": S.vec3("sRGB color, each 0 to 1."),
                    "roughness": S.number("0 to 1."),
                    "metalness": S.number("0 to 1."),
                    "height": S.number("0 to 1. 0.5 is level."),
                    "maskValue": S.number("Paint the layer's mask with this value instead of the channels. 0 hides, 1 shows."),
                    "strength": S.number("0 to 1. Default 1."),
                    "tool": S.string("For stroke. Default paint.", enumValues: PaintBrush.Tool.allCases.map(\.rawValue)),
                    "view": S.string("Direction the canvas looks from. Default front. camera uses the active camera.", enumValues: paintViews),
                    "points": S.array(items: S.array(items: S.number("Coordinate"), description: "x, y and optional pressure"), description: "Places on the canvas from 0 at the left and top to 1 at the right and bottom. A stroke takes 1 to 4096, a gradient takes 2, and island or similar fills take 1."),
                    "radius": S.number("Brush radius in meters. Default is a twentieth of the object's size."),
                    "hardness": S.number("0 to 1."),
                    "spacing": S.number("Distance between dabs as a share of the brush width."),
                    "scatter": S.number("How far dabs stray as a share of the brush width."),
                    "angle": S.number("Tip angle in degrees."),
                    "randomAngle": S.boolean("Turn every dab at random."),
                    "buildUp": S.boolean("Passing a place again in the same stroke adds paint. Default false."),
                    "pressureSize": S.boolean("Light pressure paints narrower. Default true."),
                    "pressureStrength": S.boolean("Light pressure paints fainter. Default false."),
                    "followStroke": S.boolean("Turn the tip along the stroke."),
                    "mirror": S.boolean("Also paint the other side across the object's X axis."),
                    "seed": S.integer("Variation of scatter and random turns."),
                    "tip": S.string("round, square, chalk, bristle, sponge, speckle, splatter, scratches, or a project image by name or UUID."),
                    "picture": S.string("Project image to use as color."),
                    "stencil": S.string("Project image placed over the canvas and painted through."),
                    "stencilCenter": S.array(items: S.number("Coordinate"), description: "Center of the stencil on the canvas. Default 0.5, 0.5."),
                    "stencilWidth": S.number("Width of the stencil as a share of the canvas. Default 1."),
                    "stencilAngle": S.number("Degrees."),
                    "cloneFrom": S.array(items: S.number("Coordinate"), description: "Canvas place that clone copies from."),
                    "region": S.string("Part for fill and gradient. Default object, or faces when faces are given.", enumValues: ["object", "faces", "island", "similar"]),
                    "faces": S.array(items: S.integer("Face ID"), description: "Faces for region faces, named on the shape as it is edited. Everything that sculpt levels and modifiers make of them is painted."),
                    "tolerance": S.number("Color difference for region similar, 0 to 1. Default 0.1."),
                    "radial": S.boolean("Round gradient."),
                    "endColor": S.vec3("sRGB color at the end of a gradient. Without it the gradient fades out.")
                ], required: ["object", "action"]))
        ]
    }()

    private func paintError(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_PAINT", message: message) }

    /// Refuses values of another type than the schema has, which reading them would pass over.
    private func checkPaintTypes(_ args: [String: JSONValue]) throws {
        let fields = Self.paintSchemas[0].inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        for (key, value) in args.sorted(by: { $0.key < $1.key }) {
            guard let field = fields[key]?.objectValue else { continue }
            switch field["type"]?.stringValue {
            case "string": guard value.stringValue != nil else { throw paintError("Provide text for \(key).") }
            case "boolean": guard value.boolValue != nil else { throw paintError("Provide true or false for \(key).") }
            case "number": guard value.doubleValue != nil else { throw paintError("Provide a number for \(key).") }
            case "integer": guard value.intValue != nil else { throw paintError("Provide a whole number for \(key).") }
            case "array" where field["minItems"] != nil: guard value.vec3Value != nil else { throw paintError("Provide three numbers for \(key).") }
            case "array": guard value.arrayValue != nil else { throw paintError("Provide a list for \(key).") }
            default: break
            }
        }
    }

    /// What a finished stroke left out.
    static func paintWarnings(isFull: Bool, missedUVs: Bool) -> [String] {
        (isFull ? ["The stroke reached its memory limit and stopped early. Paint the rest with another stroke."] : [])
            + (missedUVs ? ["Some faces have no place in the UV map and stayed unpainted."] : [])
    }

    func handlePaint(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let action = try requireString("action", in: args), id = object.id
        guard Self.paintActions.contains(action) else { throw paintError("Actions are \(Self.paintActions.joined(separator: ", ")).") }
        try checkPaintTypes(args)
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, value.isFinite else { throw paintError("Provide a number for \(key).") }
            return value
        }
        func whole(_ key: String) throws -> Int? {
            guard let value = try number(key) else { return nil }
            guard let exact = Int(exactly: value) else { throw paintError("Provide a whole number for \(key).") }
            return exact
        }
        func color(_ key: String) throws -> SIMD3<Double>? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.vec3Value else { throw paintError("Provide three numbers for \(key).") }
            return value
        }
        func choice<T: RawRepresentable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            guard let raw = args[key] else { return nil }
            guard let value = raw.stringValue.flatMap(T.init(rawValue:)) else { throw paintError("‘\(raw.stringValue ?? "")’ is not a known \(key).") }
            return value
        }
        func picture(_ key: String) throws -> PaintPicture? {
            guard let raw = args[key] else { return nil }
            guard let name = raw.stringValue,
                  let image = try ImageID(uuidString: name).flatMap({ snapshot.images[$0] }) ?? oneNamed(name, "images", in: Array(snapshot.images.values), name: \.name, id: \.id.uuidString) else {
                throw paintError("The project has no image for \(key). Import it first.")
            }
            return try PaintPicture(image)
        }
        let slot = try whole("slot") ?? 0
        guard (0..<1024).contains(slot) else { throw paintError("There is no such material slot.") }
        let evaluator = renderEngine.evaluator
        if action == "inspect" { return try paintReport(id, slot, in: snapshot) }

        let command: DocumentCommand
        var warnings: [String] = []
        if action == "flatten" || action == "remove" {
            guard let material = snapshot.unwornMaterialID(objectID: id, slot: slot), let stack = snapshot.paintStacks[material] else {
                throw paintError("‘\(object.name)’ has no paint layers in slot \(slot).")
            }
            command = .setPaintLayers(.remove(stack, from: material, keepingMaps: action == "flatten", objectID: id))
        } else {
            let setsUp = action == "setup"
            if !setsUp, args["unwrap"]?.boolValue == true || args["separateTiles"]?.boolValue == true { throw paintError("unwrap and separateTiles belong to setup.") }
            let target = try PaintTarget(objectID: id, slot: slot, in: snapshot, size: try whole("size"), unwrap: args["unwrap"]?.boolValue ?? false,
                                         separateTiles: args["separateTiles"]?.boolValue == true ? true : nil, evaluator: evaluator)
            let compositor = PaintCompositor(images: target.images)
            var stack = target.stack
            if let size = try whole("size"), stack.width != size || stack.height != size {
                throw paintError("The paint layers in slot \(slot) have maps of \(stack.width) × \(stack.height). Flatten or remove them to choose another size.")
            }
            if let separate = args["separateTiles"]?.boolValue, separate != stack.isTiled {
                throw paintError(stack.isTiled ? "This material has an image for each UV square and keeps them."
                                 : "The paint layers in slot \(slot) use one image. Flatten or remove them to separate the UV squares.")
            }
            func layer() throws -> UUID {
                guard let raw = args["layer"] else {
                    guard let top = stack.layers.last else { throw paintError("There is no paint layer yet.") }
                    return top.id
                }
                guard let name = raw.stringValue, let found = try stack.layers.first(where: { $0.id == UUID(uuidString: name) })
                    ?? oneNamed(name, "paint layers", in: stack.layers, name: \.name, id: \.id.uuidString) else {
                    throw paintError("There is no such paint layer.")
                }
                return found.id
            }
            func changed(_ edit: PaintLayerEdit) throws -> String {
                stack = try stack.applying(edit)
                return edit.label
            }
            func newLayer() throws -> PaintLayer {
                PaintLayer(name: freeName(args["name"]?.stringValue ?? "Layer \(stack.layers.count + 1)", among: stack.layers.lazy.map(\.name)), opacity: try number("opacity") ?? 1, blend: try choice("blend", PaintBlend.self) ?? .normal)
            }
            let label: String
            switch action {
            case "setup":
                if stack.layers.isEmpty { _ = try changed(.add(newLayer())) }
                else if let key = ["name", "opacity", "blend"].first(where: { args[$0] != nil }) {
                    throw paintError("There are paint layers already, so setup cannot use \(key). Use add_layer or change_layer.")
                }
                label = "Set Up Paint"
            case "add_layer": label = try changed(.add(newLayer(), above: args["layer"] == nil ? nil : layer()))
            case "change_layer":
                label = try changed(.change(layer(), name: args["name"]?.stringValue, isVisible: args["visible"]?.boolValue, opacity: number("opacity"), blend: choice("blend", PaintBlend.self)))
            case "duplicate_layer": label = try changed(.duplicate(layer()))
            case "move_layer":
                guard let position = try whole("position") else { throw paintError("Provide a position.") }
                label = try changed(.move(layer(), to: position))
            case "merge_down": label = try changed(.mergeDown(layer()))
            case "remove_layer": label = try changed(.remove(layer()))
            case "clear_layer": label = try changed(.clear(layer()))
            case "mask":
                guard let edit = try choice("mask", PaintMaskEdit.self) else { throw paintError("Provide a mask change.") }
                label = try changed(.mask(layer(), edit))
            case "bump":
                guard let value = try number("bump") else { throw paintError("Provide a bump height.") }
                label = try changed(.bump(value))
            default:
                if stack.layers.isEmpty { _ = try changed(.add(newLayer())) }
                let layer = try layer(), surface = try target.surface(in: snapshot, evaluator: evaluator)
                let values = PaintValues(color: try color("color"), roughness: try number("roughness"), metalness: try number("metalness"), height: try number("height"))
                let mask = try number("maskValue"), strength = try number("strength") ?? 1
                let (view, extent) = try paintView(args["view"]?.stringValue ?? "front", of: id, surface: target, in: snapshot, evaluator: evaluator)
                func place(_ raw: JSONValue?, _ key: String) throws -> (place: SIMD2<Double>, pressure: Double) {
                    guard let list = raw?.arrayValue?.map(\.doubleValue), (2...3).contains(list.count), let x = list[0], let y = list[1], x.isFinite, y.isFinite, abs(x) <= 10, abs(y) <= 10 else {
                        throw paintError("Provide x and y from 0 to 1 for \(key).")
                    }
                    guard list.count == 2 || list[2] != nil else { throw paintError("Provide a number for the pressure in \(key).") }
                    return (SIMD2(x, y) * view.size, list.count == 3 ? list[2]! : 1)
                }
                func hit(_ place: SIMD2<Double>) throws -> PaintSurface.Hit {
                    guard let ray = view.ray(at: place), let hit = surface.hit(origin: ray.origin, direction: ray.direction), hit.slot == slot else {
                        throw paintError("This place on the canvas does not show slot \(slot) of ‘\(object.name)’.")
                    }
                    return hit
                }
                let points = try (args["points"]?.arrayValue ?? []).map { try place($0, "points") }
                guard points.count <= 4096 else { throw paintError("A stroke takes up to 4096 points.") }
                if action == "stroke" {
                    guard !points.isEmpty else { throw paintError("Provide the points of the stroke.") }
                    var brush = PaintBrush()
                    brush.tool = try choice("tool", PaintBrush.Tool.self) ?? .paint
                    brush.sizing = .scene
                    brush.radius = try number("radius") ?? extent * 0.05
                    brush.strength = strength
                    brush.hardness = try number("hardness") ?? brush.hardness
                    brush.spacing = try number("spacing") ?? brush.spacing
                    brush.scatter = try number("scatter") ?? 0
                    brush.angle = try number("angle") ?? 0
                    brush.mirrors = args["mirror"]?.boolValue ?? false
                    brush.randomAngle = args["randomAngle"]?.boolValue ?? brush.randomAngle
                    brush.buildsUp = args["buildUp"]?.boolValue ?? brush.buildsUp
                    brush.pressureSizes = args["pressureSize"]?.boolValue ?? brush.pressureSizes
                    brush.pressureStrengthens = args["pressureStrength"]?.boolValue ?? brush.pressureStrengthens
                    if let seed = try whole("seed") {
                        guard let seed = UInt32(exactly: seed) else { throw paintError("Use a seed from 0 to 4294967295.") }
                        brush.seed = seed
                    }
                    if let tip = args["tip"]?.stringValue.flatMap(PaintTip.init) {
                        brush.tip = tip.picture
                        brush.followsStroke = tip.followsStroke
                    } else { brush.tip = try picture("tip") }
                    brush.followsStroke = args["followStroke"]?.boolValue ?? brush.followsStroke
                    brush.picture = try picture("picture")
                    brush.values = values
                    brush.mask = mask
                    var stencil: PaintStencil?
                    if let over = try picture("stencil") {
                        let width = (try number("stencilWidth") ?? 1) * view.size.x
                        let center = try args["stencilCenter"].map { try place($0, "stencilCenter").place } ?? view.size / 2
                        stencil = PaintStencil(picture: over, center: center, size: [width, width * Double(over.height) / Double(over.width)], angle: try number("stencilAngle") ?? 0)
                    }
                    let source = try args["cloneFrom"].map { try hit(try place($0, "cloneFrom").place) }
                    let stroke = try PaintStroke(stack: stack, layer: layer, surface: surface, slot: slot, compositor: compositor, brush: brush, view: view,
                                                 stencil: stencil, cloneSource: source)
                    var parts = 0
                    for (n, point) in points.enumerated() {
                        if n % 16 == 0 { try Task.checkCancellation() }
                        while try !stroke.move(to: point.place, pressure: point.pressure) {
                            try Task.checkCancellation()
                            parts += 1
                            guard parts < 32 else { throw paintError("This stroke is too long for such a fine brush. Use a larger radius or spacing, or paint it in parts.") }
                        }
                    }
                    try stroke.end()
                    warnings = Self.paintWarnings(isFull: stroke.isFull, missedUVs: stroke.missedUVs)
                    guard stroke.hasChanges || !stroke.missedUVs else { throw paintError("The faces under the stroke have no place in the UV map. Unwrap the object first.") }
                    guard stroke.hasChanges else { throw paintError("The stroke does not touch slot \(slot) of ‘\(object.name)’ from this view.") }
                    stack = try stroke.result()
                    label = "Paint"
                } else {
                    var gradient: PaintGradient?
                    if action == "gradient" {
                        guard points.count == 2 else { throw paintError("A gradient takes two points.") }
                        gradient = PaintGradient(isRadial: args["radial"]?.boolValue ?? false, start: points[0].place, end: points[1].place, endColor: try color("endColor"))
                    }
                    func start() throws -> PaintSurface.Hit {
                        guard let first = points.first else { throw paintError("Provide a point on the part to fill.") }
                        return try hit(first.place)
                    }
                    let region: PaintRegion, part = args["region"]?.stringValue ?? (args["faces"] == nil ? "object" : "faces")
                    // Input for a part must not end in paint over everything.
                    if args["faces"] != nil, part != "faces" { throw paintError("faces belong to region faces, not to region \(part).") }
                    if args["tolerance"] != nil, part != "similar" { throw paintError("tolerance belongs to region similar, not to region \(part).") }
                    if !points.isEmpty, action == "fill", part == "object" || part == "faces" { throw paintError("points belong to region island or similar, not to region \(part).") }
                    switch part {
                    case "object": region = .object
                    case "island": region = .island(try start())
                    case "similar": region = .similar(try start(), tolerance: try number("tolerance") ?? 0.1)
                    case "faces":
                        let faces = try (args["faces"]?.arrayValue ?? []).map { raw -> UInt64 in
                            guard let face = raw.intValue.flatMap({ UInt64(exactly: $0) }) else { throw paintError("Face IDs are whole numbers.") }
                            return face
                        }
                        region = .faces(try PaintTarget.faces(Set(faces), of: id, in: snapshot, evaluator: evaluator))
                    default: throw paintError("Regions are object, faces, island and similar.")
                    }
                    stack = try stack.filling(region, layer: layer, values: values, mask: mask, strength: strength, gradient: gradient, view: view, surface: surface, slot: slot,
                                              compositor: compositor, isCancelled: { Task.isCancelled })
                    label = gradient == nil ? "Fill" : "Gradient"
                }
            }
            command = try target.command(label, to: stack, compositor: compositor, isCancelled: { Task.isCancelled })
        }
        // Painting takes a while. A command made from an older document must not overwrite newer work.
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
        let output = try await host.applyCommand(command, label: command.undoLabel).snapshot
        return try paintReport(id, slot, in: output, warnings: warnings)
    }

    /// A canvas that holds the whole object, or the picture of the active camera.
    private func paintView(_ name: String, of id: ObjectID, surface target: PaintTarget, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator) throws -> (view: PaintView, extent: Double) {
        let bounds = try target.worldBounds(in: snapshot, evaluator: evaluator)
        let size = bounds.max - bounds.min, extent = max(1e-9, size.max())
        if name == "camera" {
            let settings = snapshot.renderSettings
            guard let camera = snapshot.shotCamera(clipID: settings.activeClipID, frame: 0), snapshot.objects[camera]?.kind.cameraData != nil else { throw paintError("The scene has no active camera.") }
            let packet = evaluator.evaluate(snapshot: snapshot, frame: 0, cameraObjectID: camera, aspectRatio: settings.aspectRatio)
            guard let view = PaintView(viewProjection: packet.activeCamera.viewProjMatrix, size: [Double(settings.width), Double(settings.height)]) else { throw paintError("The active camera cannot be used.") }
            return (view, extent)
        }
        let axes: [String: (right: SIMD3<Double>, up: SIMD3<Double>, back: SIMD3<Double>)] = [
            "front": ([1, 0, 0], [0, 1, 0], [0, 0, 1]), "back": ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), "right": ([0, 0, -1], [0, 1, 0], [1, 0, 0]),
            "left": ([0, 0, 1], [0, 1, 0], [-1, 0, 0]), "top": ([1, 0, 0], [0, 0, -1], [0, 1, 0]), "bottom": ([1, 0, 0], [0, 0, 1], [0, -1, 0])]
        guard let (right, up, back) = axes[name] else { throw paintError("Views are \(Self.paintViews.joined(separator: ", ")).") }
        let center = (bounds.max + bounds.min) / 2, half = extent * 0.55, deep = extent * 4
        func row(_ v: SIMD3<Double>, _ scale: Double, _ offset: Double) -> SIMD4<Double> { SIMD4(v * scale, offset - simd_dot(v, center) * scale) }
        let matrix = simd_double4x4(rows: [row(right, 1 / half, 0), row(up, 1 / half, 0), row(back, -1 / deep, 0.5), [0, 0, 0, 1]])
        guard let view = PaintView(viewProjection: matrix, size: [1000, 1000]) else { throw paintError("The object has no size.") }
        return (view, extent)
    }

    private func paintReport(_ id: ObjectID, _ slot: Int, in snapshot: DocumentSnapshot, warnings: [String] = []) throws -> MCPToolCallResult {
        let look = try PaintTarget.inspect(objectID: id, slot: slot, in: snapshot, evaluator: renderEngine.evaluator)
        let material = snapshot.unwornMaterialID(objectID: id, slot: slot), stack = material.flatMap { snapshot.paintStacks[$0] }
        var result: [String: JSONValue] = ["objectID": .string(id.uuidString), "slot": .int(Int64(slot)), "material": material.map { .string($0.uuidString) } ?? .null,
                                           "sharing": .array(look.sharing.map { .string($0.uuidString) }), "uvTiles": .array(look.tiles.map { .int(Int64($0)) })]
        switch look.layout {
        case .good: result["layout"] = .string("good")
        case .shared(let reason): result["layout"] = .string("shared"); result["reason"] = .string(reason)
        case .needsUnwrap(let reason): result["layout"] = .string("needsUnwrap"); result["reason"] = .string(reason)
        case .blocked(let reason): result["layout"] = .string("blocked"); result["reason"] = .string(reason)
        }
        if !warnings.isEmpty { result["warnings"] = .array(warnings.map { .string($0) }) }
        if let reason = look.needsImages { result["needsImages"] = .string(reason) }
        if let reason = look.obstacle { result["obstacle"] = .string(reason) }
        if snapshot.objects[id]?.surfaceWear?.isShown == true { result["note"] = .string("Wear covers this paint. Apply object_wear again to bring it up to date.") }
        if let stack {
            result["width"] = .int(Int64(stack.width))
            result["height"] = .int(Int64(stack.height))
            result["bump"] = .double(stack.bump)
            if let reason = stack.heightProblem { result["heightProblem"] = .string(reason) }
            result["layers"] = .array(stack.layers.map { layer in
                .object(["id": .string(layer.id.uuidString), "name": .string(layer.name), "visible": .bool(layer.isVisible), "opacity": .double(layer.opacity),
                         "blend": .string(layer.blend.rawValue), "mask": .bool(layer.hasMask),
                         "channels": .array(PaintPlane.painted.filter(layer.holds).map { .string("\($0)") })])
            })
        } else { result["layers"] = .array([]) }
        return .json(.object(result))
    }
}
