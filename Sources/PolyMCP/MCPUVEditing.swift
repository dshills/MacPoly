import Foundation
import PolyCore
import simd

extension MCPToolRegistry {
    static let uvEditingSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let pair = S.array(items: S.number("Number"), description: "Two numbers, U then V. V points down.")
        return [
            MCPToolSchema(name: "uv_edit", description: "Edit the active UV map of a mesh in place: move, split, stitch, relax, unfold around pins, straighten, line up, pack, stack or copy. Other maps, pins, cut marks and materials stay. One undo step. Use action inspect for pieces, bounds and stretch.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("inspect reports pieces. transform moves, turns and scales. set places single corners. split cuts faces loose. rip opens edges inside a piece. stitch moves the partner piece here and joins it, weld joins both halfway. relax evens out stretch, relaxBrush does so along a path. pin and unpin hold and release corners. movePins drags pinned corners and unfolds the rest. straighten makes a grid of quads even. turnToEdge levels the longest outline edge, turnUpright points world up to the top. stack lays matching pieces on the first one. copy takes the map of another object with the same faces.", enumValues: UVAction.allCases.map(\.rawValue)),
                    "faces": S.array(items: S.integer("Face ID"), description: "Faces to work on. The first is the active one. Without faces, edges or corners, relax and pack take the whole map."),
                    "edges": S.array(items: S.integer("Edge ID"), description: "Edges for rip, stitch and weld, or both ends of each edge for other actions."),
                    "corners": S.array(items: S.integer("Corner ID"), description: "Face corners to work on. Every corner at the same UV point follows."),
                    "move": pair, "scale": pair,
                    "degrees": S.number("Turn in degrees, clockwise on screen."),
                    "pivot": S.array(items: S.number("Number"), description: "Center of the turn and scale. Default is the middle of the selection."),
                    "positions": S.array(items: S.array(items: S.number("Number"), description: "[cornerID, u, v]"), description: "For set and movePins."),
                    "path": S.array(items: pair, description: "For relaxBrush. Places in UV space, one dab each."),
                    "radius": S.number("For relaxBrush. Radius in UV units (default 0.1)."),
                    "strength": S.number("For relaxBrush. 0 to 1 (default 0.5)."),
                    "keepBorders": S.boolean("For relax and relaxBrush. Keep outlines in place (default true)."),
                    "follow": S.boolean("For straighten. Go on through connected quads (default false)."),
                    "side": S.string("For align.", enumValues: UVAlignment.allCases.map(\.rawValue)),
                    "axis": S.string("For distribute.", enumValues: UVAxis.allCases.map(\.rawValue)),
                    "rotation": S.string("For pack. Default any.", enumValues: UVPackSettings.Rotation.allCases.map(\.rawValue)),
                    "tile": S.integer("For pack. UDIM tile to fill, 1001 to 2000 (default 1001)."),
                    "boxMin": pair, "boxMax": pair,
                    "textureSize": S.integer("For pack. Image size in pixels that padding refers to (default 2048)."),
                    "padding": S.integer("For pack. Pixels between pieces (default 4)."),
                    "keepScale": S.boolean("For pack. Keep every piece at its size."),
                    "equalizeScale": S.boolean("For pack. Give every piece the same image detail."),
                    "keepStacks": S.boolean("For pack. Pieces on top of each other stay together."),
                    "source": S.string("For copy. The object to take UVs from."),
                    "allowShared": S.boolean("Several objects can use one mesh. Allow the edit to change all of them (default false).")
                ], required: ["object", "action"])),
            MCPToolSchema(name: "uv_layout_image", description: "Save the active UV map of a mesh as a PNG with a clear background, to paint over in another app.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "outputPath": S.string("Destination .png file path."),
                    "size": S.integer("Width and height in pixels, \(UVLayoutPicture.sizes.lowerBound) to \(UVLayoutPicture.sizes.upperBound) (default 2048)."),
                    "tile": S.integer("UDIM tile, 1001 to 2000 (default 1001)."),
                    "filled": S.boolean("Tint the faces (default true)."),
                    "color": S.vec3("Line color, 0 to 1 for red, green and blue (default black).")
                ], required: ["object", "outputPath"]))
        ]
    }()

    enum UVAction: String, CaseIterable {
        case inspect, transform, set, split, rip, stitch, weld, relax, relaxBrush, pin, unpin, movePins, straighten, align, distribute, turnToEdge, turnUpright, pack, stack, copy
    }

    private func uvInvalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_UV_EDIT", message: message) }

    func handleUVEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        guard let action = UVAction(rawValue: try requireString("action", in: args)) else {
            throw uvInvalid("Use one of \(UVAction.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        let users = snapshot.objectsUsingMesh(meshID).compactMap { snapshot.objects[$0]?.name }.sorted()
        let selection = try uvSelection(args, on: mesh)
        if action == .inspect { return try uvReport(mesh, users: users, selection: selection) }
        guard users.count < 2 || args["allowShared"]?.boolValue == true else {
            throw MCPToolError(code: "SHARED_MESH", message: "\(users.joined(separator: ", ")) use the same mesh and would all change.",
                               suggestedAction: "Pass allowShared to change all of them, or make the mesh unique first.")
        }
        let edited: MeshHandle, label: String
        var note: String?, corners: Set<UInt64>?
        if action == .copy {
            let (source, _, other) = try resolveMeshObject(try requireString("source", in: args), in: snapshot)
            guard other.meshID != meshID else { throw uvInvalid("‘\(source.name)’ and ‘\(object.name)’ already use the same mesh.") }
            edited = try mesh.copyingUVs(from: other)
            label = "Copy UVs"
        } else if action == .pin || action == .unpin {
            let layout = try UVLayout(mesh), ids = layout.cornerIDs(layout.marks(selection.corners))
            guard !ids.isEmpty else { throw uvInvalid("Give the faces, edges or corners to \(action.rawValue).") }
            edited = try mesh.uvSetPins(cornerIDs: ids.sorted(), pinned: action == .pin).get().mesh
            label = action == .pin ? "Pin UVs" : "Unpin UVs"
        } else {
            let edit = try uvEditValue(action, args, object: object, in: snapshot, mesh: mesh, selection: selection)
            let output = try edit.apply(to: mesh, selection: selection, keepGoing: { !Task.isCancelled })
            (edited, note, corners, label) = (output.mesh, output.note, output.corners, edit.label)
        }
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: edited, label: label), label: label)
        var next = selection
        if let corners { next.corners = corners }
        return try uvReport(edited, users: users, selection: next, note: note, warnings: paintWarnings(edited, in: snapshot))
    }

    private func uvPair(_ key: String, _ args: [String: JSONValue]) throws -> SIMD2<Double>? {
        guard let raw = args[key] else { return nil }
        guard let list = raw.arrayValue?.compactMap(\.doubleValue), list.count == 2, raw.arrayValue?.count == 2, list.allSatisfy(\.isFinite) else {
            throw uvInvalid("Give two numbers for \(key).")
        }
        return SIMD2(list[0], list[1])
    }

    private func uvSelection(_ args: [String: JSONValue], on mesh: MeshHandle) throws -> UVSelection {
        func ids(_ key: String, known: () -> Set<UInt64>) throws -> [UInt64]? {
            guard let raw = args[key] else { return nil }
            guard let list = raw.arrayValue, !list.isEmpty else { throw uvInvalid("Give at least one ID in \(key).") }
            let values = list.compactMap(\.uint64Value)
            guard values.count == list.count, Set(values).isSubset(of: known()) else { throw uvInvalid("\(key) has an ID that is not part of this mesh.") }
            return values
        }
        guard ["faces", "edges", "corners"].count(where: { args[$0] != nil }) <= 1 else { throw uvInvalid("Give faces, edges or corners, not several of them.") }
        if let faces = try ids("faces", known: { Set(mesh.faces.map(\.id)) }) {
            return UVSelection(corners: UVSelection.corners(of: Set(faces), on: mesh), active: faces.first)
        }
        if let edges = try ids("edges", known: { Set(mesh.edges.map(\.id)) }) { return UVSelection(SelectionState(selectedEdgeIDs: Set(edges)), on: mesh) }
        return UVSelection(corners: Set(try ids("corners", known: { Set(mesh.corners.map(\.id)) }) ?? []))
    }

    private func uvEditValue(_ action: UVAction, _ args: [String: JSONValue], object: SceneObject, in snapshot: DocumentSnapshot,
                             mesh: MeshHandle, selection: UVSelection) throws -> UVEdit {
        func whole(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
            guard let raw = args[key] else { return fallback }
            guard let value = raw.intValue, range.contains(value) else { throw uvInvalid("Give a whole number from \(range.lowerBound) to \(range.upperBound) for \(key).") }
            return value
        }
        func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            guard let raw = args[key] else { return nil }
            guard let value = raw.stringValue.flatMap(T.init) else { throw uvInvalid("Use \(T.allCases.map(\.rawValue).joined(separator: ", ")) for \(key).") }
            return value
        }
        func positions() throws -> [UInt64: SIMD2<Float>] {
            var result = [UInt64: SIMD2<Float>]()
            for item in args["positions"]?.arrayValue ?? [] {
                guard let list = item.arrayValue, list.count == 3, let id = list[0].uint64Value, let u = list[1].doubleValue, let v = list[2].doubleValue,
                      abs(u) < 1e6, abs(v) < 1e6 else { throw uvInvalid("Give each position as [cornerID, u, v].") }
                result[id] = SIMD2(Float(u), Float(v))
            }
            guard !result.isEmpty else { throw uvInvalid("Give at least one position.") }
            return result
        }
        switch action {
        case .inspect, .copy, .pin, .unpin: throw uvInvalid("This action does not edit.")
        case .set: return .place(try positions())
        case .movePins: return .movePins(try positions())
        case .transform:
            let move = try uvPair("move", args) ?? .zero, scale = try uvPair("scale", args) ?? .one, pivot = try uvPair("pivot", args)
            var degrees = 0.0
            if let raw = args["degrees"] {
                guard let value = raw.doubleValue, value.isFinite else { throw uvInvalid("Give a number for degrees.") }
                degrees = value
            }
            guard move != .zero || scale != .one || degrees != 0 else { throw uvInvalid("Give move, degrees or scale.") }
            return .transform(move: SIMD2<Float>(move), radians: Float(degrees * .pi / 180), scale: SIMD2<Float>(scale), pivot: pivot.map { SIMD2<Float>($0) })
        case .split: return .split
        case .rip: return .rip
        case .stitch: return .stitch
        case .weld: return .weld
        case .relaxBrush:
            func number(_ key: String, _ fallback: Double) throws -> Float {
                guard let raw = args[key] else { return Float(fallback) }
                guard let value = raw.doubleValue, abs(value) < 1e6 else { throw uvInvalid("Give a number for \(key).") }
                return Float(value)
            }
            let path = try (args["path"]?.arrayValue ?? []).map { item -> SIMD2<Float> in
                guard let list = item.arrayValue, list.count == 2, let u = list[0].doubleValue, let v = list[1].doubleValue, abs(u) < 1e6, abs(v) < 1e6 else {
                    throw uvInvalid("Give each place of the path as [u, v].")
                }
                return SIMD2(Float(u), Float(v))
            }
            return .relaxBrush(path: path, radius: try number("radius", 0.1), strength: try number("strength", 0.5), keepBorders: args["keepBorders"]?.boolValue ?? true)
        case .relax: return .relax(keepBorders: args["keepBorders"]?.boolValue ?? true)
        case .straighten: return .straighten(follow: args["follow"]?.boolValue ?? false)
        case .align:
            guard let side = try choice("side", UVAlignment.self) else { throw uvInvalid("Give the side to align to.") }
            return .align(side)
        case .distribute:
            guard let axis = try choice("axis", UVAxis.self) else { throw uvInvalid("Give the axis, u or v.") }
            return .distribute(axis)
        case .turnToEdge: return .turnToLongestEdge
        case .turnUpright: return .turnUpright(up: snapshot.localUp(of: object.id))
        case .stack: return .stack
        case .pack:
            var settings = UVPackSettings()
            settings.rotation = try choice("rotation", UVPackSettings.Rotation.self) ?? settings.rotation
            settings.textureSize = UInt32(try whole("textureSize", 2048, 1...16384))
            settings.paddingPixels = UInt32(try whole("padding", 4, 0...4096))
            settings.keepScale = args["keepScale"]?.boolValue ?? false
            settings.equalize = args["equalizeScale"]?.boolValue ?? false
            settings.keepStacks = args["keepStacks"]?.boolValue ?? false
            settings.fill(tile: try whole("tile", 1001, 1001...2000))
            if let low = try uvPair("boxMin", args), let high = try uvPair("boxMax", args) {
                (settings.min, settings.max) = (low, high)
            } else if args["boxMin"] != nil || args["boxMax"] != nil { throw uvInvalid("Give both boxMin and boxMax.") }
            return .pack(settings)
        }
    }

    private func uvReport(_ mesh: MeshHandle, users: [String], selection: UVSelection, note: String? = nil,
                          warnings: [String: JSONValue] = [:]) throws -> MCPToolCallResult {
        let layout = try UVLayout(mesh), islands = try mesh.uvGetIslands().get()
        let angle = layout.stretch(.angle), area = layout.stretch(.area)
        func pair(_ p: SIMD2<Float>) -> JSONValue { .array([.double(Double(p.x)), .double(Double(p.y))]) }
        let limit = 256
        var result: [String: JSONValue] = [
            "pieceCount": .int(Int64(islands.count)), "pointCount": .int(Int64(layout.points.count)),
            "sharedBy": .array(users.map { .string($0) }),
            "pieces": .array(islands.prefix(limit).map { piece in
                .object(["faceCount": .int(Int64(piece.faceIDs.count)), "firstFace": piece.faceIDs.first.map { .int(Int64(clamping: $0)) } ?? .null,
                         "min": pair(piece.minUV), "max": pair(piece.maxUV), "pinned": .bool(piece.pinned)])
            }),
            "piecesTruncated": .bool(islands.count > limit),
            "worstAngleStretch": .double(Double(angle.max() ?? 0)),
            "averageAngleStretch": .double(angle.isEmpty ? 0 : Double(angle.reduce(0, +)) / Double(angle.count)),
            "worstAreaStretch": .double(Double(area.map(abs).max() ?? 0))
        ]
        if !selection.corners.isEmpty, let box = UVLayout.bounds(of: layout.points, marks: layout.marks(selection.corners)) {
            result["selectionMin"] = pair(box.min)
            result["selectionMax"] = pair(box.max)
        }
        if let note { result["note"] = .string(note) }
        return .json(.object(result.merging(warnings) { a, _ in a }))
    }

    /// Warns when a new UV map moved paint. Empty otherwise.
    func paintWarnings(_ edited: MeshHandle, in snapshot: DocumentSnapshot) -> [String: JSONValue] {
        snapshot.paintMoveWarning(for: edited).map { ["warnings": .array([.from($0)])] } ?? [:]
    }

    func handleUVLayoutImage(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (_, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let url = resolvePathURL(try requireString("outputPath", in: args))
        guard url.pathExtension.lowercased() == "png" else { throw uvInvalid("The file name has to end in .png.") }
        func whole(_ key: String, _ fallback: Int) throws -> Int {
            guard let raw = args[key] else { return fallback }
            guard let value = raw.intValue else { throw uvInvalid("Give a whole number for \(key).") }
            return value
        }
        var color = SIMD3<Double>.zero
        if let raw = args["color"] {
            guard let value = raw.vec3Value, value.isFinite else { throw uvInvalid("Give three numbers for color.") }
            color = value
        }
        let size = try whole("size", 2048), tile = try whole("tile", 1001)
        let data = try UVLayoutPicture.png(UVLayout(mesh), size: size, tile: tile, filled: args["filled"]?.boolValue ?? true, color: color)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return .json(.object(["path": .string(url.path), "size": .int(Int64(size)), "tile": .int(Int64(tile))]))
    }
}
