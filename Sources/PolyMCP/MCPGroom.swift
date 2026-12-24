import Foundation
import simd
import PolyCore
import PolyEvaluation

extension MCPToolRegistry {
    static let groomingSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let object = S.string("Mesh object name or UUID.")
        return [
            MCPToolSchema(name: "mesh_groom", description: "Create an empty groom, bind or append distributed guides, plant individual roots, style or inspect guides on the evaluated mesh. Stroke points are world coordinates. Distances and radii use local meters. Rebinding is atomic.",
                inputSchema: S.object(properties: [
                    "object": object,
                    "action": S.string("Operation", enumValues: ["empty","bind","append","plant","inspect","stroke","configure","rebind","remove"]),
                    "count": S.integer("Guide count, 1 to 100000."),
                    "segments": S.integer("Segments per guide, 1 to 32."),
                    "length": S.number("Initial guide length."),
                    "rootRadius": S.number("Initial strand radius."),
                    "seed": S.integer("Distribution seed."),
                    "children": S.integer("Interpolated children per guide, 0 to 16."),
                    "clump": S.number("Child attraction to parent tips, 0 to 1."),
                    "curl": S.number("0 straight to 1 ringlets. For empty, bind and configure, and always adjustable later."),
                    "frizz": S.number("0 smooth to 1 wild single hairs."),
                    "braid": S.number("0 open. Up to 1 plaits the hairs of each guide into three strands. Use 6 or more children and few long guides."),
                    "materialSlot": S.integer("Zero-based emitter material slot."),
                    "maxDistance": S.number("Maximum local projection distance. Required for rebind and plant."),
                    "brush": S.string("What the stroke does. comb lays hair along the stroke, grab pulls only what is under it, slide moves roots, pinch gathers, puff raises. Hair keeps its length unless you grow or trim it.", enumValues: GroomBrushKind.allCases.map(\.rawValue)),
                    "points": S.array(items: S.vec3("World point"), description: "Ordered world-space stroke samples or root locations for plant."),
                    "pressures": S.array(items: S.number("Per-point pressure from 0 to 1."), description: "One pressure per point."),
                    "radius": S.number("Brush radius."),
                    "strength": S.number("Brush strength from 0 to 1."),
                    "invert": S.boolean("Do the opposite: spread, lay flat, thin out, shorten or comb against the stroke."),
                    "symmetryX": S.boolean("Mirror dabs on local X.")
                ], required: ["object","action"])),
            MCPToolSchema(name: "mesh_multires", description: "Create, subdivide the highest detail level, switch, reshape, reproject, inspect or remove a multiresolution sculpt. Use mesh_sculpt_stroke on the active level.",
                inputSchema: S.object(properties: [
                    "object": object, "action": S.string("Operation", enumValues: ["create","subdivide","switch","reshape","reproject","inspect","remove"]),
                    "levels": S.integer("Subdivision levels to initialize."),
                    "level": S.integer("Level to edit."),
                    "target": S.string("Local-space mesh providing new positions or a replacement cage."),
                    "tolerance": S.number("Maximum reprojection distance.")
                ], required: ["object","action"]))
        ]
    }()

    func handleGroom(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let action = try requireString("action", in: args)
        let id = object.id
        for key in ["count", "segments", "seed", "children", "materialSlot"] {
            guard let raw = args[key] else { continue }
            if case .int = raw { continue }
            guard let value = raw.doubleValue, Int(exactly: value) != nil else {
                throw MCPToolError(code: "GROOM_INVALID_INTEGER", message: "Provide an integer for \(key).")
            }
        }
        var groom = snapshot.grooms[id]
        var result: [String: JSONValue] = ["objectID": .string(id.uuidString)]
        if action == "remove" {
            guard groom != nil else { throw GroomError.noSurface }
            groom = nil
        } else {
            let pose = try commandPose(snapshot)
            let packet = renderEngine.evaluator.evaluate(snapshot: snapshot, clipID: pose.clipID, tick: pose.evaluatedTick, quality: .full)
            guard let instance = packet.instances.first(where: { $0.objectID == id }), !instance.hasInvalidModifier,
                  let mesh = packet.meshes[instance.contentKey]?.meshHandle else { throw GroomError.noSurface }
            let selectedSlot = args["materialSlot"]?.intValue ?? Int(groom?.materialSlot ?? 0)
            guard let slot = UInt32(exactly: selectedSlot), slot == 0 || slot < instance.materialSlots.count else {
                throw GroomError.invalidSettings
            }
            let children = args["children"]?.intValue ?? groom?.children ?? 0
            let clump = Float(args["clump"]?.doubleValue ?? Double(groom?.clump ?? 0))
            let now = groom?.shape ?? .plain
            func share(_ key: String, _ old: Float) -> Float { args[key]?.doubleValue.map(Float.init) ?? old }
            let shape = GroomShape(curl: share("curl", now.curl), frizz: share("frizz", now.frizz), braid: share("braid", now.braid))
            if action == "empty" {
                guard args["count"] == nil || args["count"]?.intValue == 0 else {
                    throw MCPToolError(code: "GROOM_EMPTY_COUNT", message: "Use bind to create a populated layer.")
                }
                guard groom == nil else { throw MCPToolError(code: "GROOM_EXISTS", message: "A groom already exists. Append guides or remove the layer first.") }
                groom = try .empty(on: mesh, children: children, clump: clump, materialSlot: slot).configured(children: children, clump: clump, materialSlot: slot, shape: shape)
            } else if action == "bind" {
                guard groom == nil else { throw MCPToolError(code: "GROOM_EXISTS", message: "Remove or rebind the existing guides first.") }
                groom = try .bind(to: mesh, count: Int(args["count"]?.intValue ?? 256),
                    length: args["length"]?.doubleValue ?? 0.15, radius: args["rootRadius"]?.doubleValue ?? 0.002,
                    segments: Int(args["segments"]?.intValue ?? 4), children: children, clump: clump, materialSlot: slot,
                    seed: UInt64(bitPattern: Int64(args["seed"]?.intValue ?? 1))).configured(children: children, clump: clump, materialSlot: slot, shape: shape)
            } else {
                guard let current = groom else { throw MCPToolError(code: "GROOM_NOT_FOUND", message: "Bind guides to this mesh first.") }
                switch action {
                case "append", "plant":
                    guard children == current.children, clump == current.clump, slot == current.materialSlot, shape == current.shape else {
                        throw MCPToolError(code: "GROOM_SETTINGS", message: "Use configure to edit layer settings separately.")
                    }
                    let length = args["length"]?.doubleValue ?? 0.15
                    let radius = args["rootRadius"]?.doubleValue ?? 0.002
                    let segments = args["segments"]?.intValue ?? 4
                    if action == "append" {
                        groom = try current.addingGuides(on: mesh, count: args["count"]?.intValue ?? 256,
                            length: length, radius: radius, segments: segments,
                            seed: UInt64(bitPattern: Int64(args["seed"]?.intValue ?? 1)))
                    } else {
                        guard let distance = args["maxDistance"]?.doubleValue, distance.isFinite, distance > 0,
                              let points = args["points"]?.arrayValue, !points.isEmpty,
                              points.count <= 100_000 - current.guides.count else {
                            throw MCPToolError(code: "GROOM_PLANT_INPUT", message: "Provide root positions and a positive projection limit. Use at most 100,000 guides per layer.")
                        }
                        let index = try mesh.makeSurfaceIndex().get()
                        let inverse = instance.worldMatrix.inverse
                        let hits = try points.map { value -> SurfaceHit in
                            guard let point = value.vec3Value, point.isFinite,
                                  let hit = index.nearest(to: inverse.transformPoint(point), maxDistance: distance) else {
                                throw MCPToolError(code: "GROOM_PLANT_MISSED", message: "At least one point missed the evaluated surface. No roots changed.")
                            }
                            return hit
                        }
                        groom = try current.planting(on: mesh, hits: hits, length: length, radius: radius, segments: segments)
                    }
                    result["added"] = .int(Int64((groom?.guides.count ?? 0) - current.guides.count))
                case "inspect":
                    let strands = try current.deformed(on: mesh, includeChildren: false)
                    result["firstRoot"] = strands.first?.points.first.map { .from($0) } ?? .null
                case "configure": groom = try current.configured(children: children, clump: clump, materialSlot: slot, shape: shape)
                case "rebind":
                    let report = try current.rebound(to: mesh, maxDistance: args["maxDistance"]?.doubleValue ?? 0)
                    result["maximumDistance"] = .double(report.maximumDistance)
                    result["meanDistance"] = .double(report.meanDistance)
                    groom = report.groom
                case "stroke":
                    guard let kind = GroomBrushKind(rawValue: try requireString("brush", in: args)),
                          let points = args["points"]?.arrayValue, !points.isEmpty else { throw GroomError.invalidSettings }
                    let local = try points.map { value -> SIMD3<Double> in
                        guard let v = value.vec3Value else { throw GroomError.invalidSettings }
                        return instance.worldMatrix.inverse.transformPoint(v)
                    }
                    let brush = GroomBrush(kind: kind, radius: args["radius"]?.doubleValue ?? 0.25,
                        strength: args["strength"]?.doubleValue ?? 0.5, invert: args["invert"]?.boolValue ?? false,
                        symmetryX: args["symmetryX"]?.boolValue ?? false)
                    let samples = try brushSamples(local, pressures: args["pressures"], mesh: mesh)
                    groom = try current.applying(brush, samples: samples, on: mesh)
                default: throw MCPToolError(code: "INVALID_ACTION", message: "Unknown groom action.")
                }
            }
        }
        if let groom {
            result["count"] = .int(Int64(groom.guides.count))
            result["hash"] = .string(groom.contentHash)
            result["children"] = .int(Int64(groom.children))
            result["segments"] = .int(Int64(groom.segmentCount))
        }
        if groom != snapshot.grooms[id] {
            _ = try await host.applyCommand(.setGroom(objectID: id, groom: groom), label: "Edit Groom")
        }
        return .json(.object(result))
    }

    func handleMultires(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, id, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let current = snapshot.sculpts[id]
        let command: DocumentCommand?
        switch try requireString("action", in: args) {
        case "inspect": command = nil
        case "remove": command = .setMultires(meshID: id, sculpt: nil)
        case "create":
            guard current == nil else { throw MCPToolError(code: "MULTIRES_EXISTS", message: "This mesh already has sculpt levels.") }
            let sculpt = try MultiresSculpt(cage: mesh, levels: Int(args["levels"]?.intValue ?? 4))
            command = .setMultires(meshID: id, sculpt: sculpt)
        case "subdivide":
            command = try snapshot.subdivideSculpt(meshID: id)
        case "switch":
            guard let current, let level = args["level"]?.intValue else {
                throw MCPToolError(code: "MISSING_LEVEL", message: "An existing sculpt and target level are required.")
            }
            command = .setMultires(meshID: id, sculpt: try current.switching(to: Int(level), cage: mesh))
        case "reshape", "reproject":
            guard let current else { throw MCPToolError(code: "MISSING_SCULPT", message: "Create sculpt levels first.") }
            let (_, _, target) = try resolveMeshObject(try requireString("target", in: args), in: snapshot)
            if args["action"]?.stringValue == "reshape" {
                command = .setMultires(meshID: id, sculpt: try current.reshaped(to: target, cage: mesh))
            } else {
                command = try snapshot.reprojectSculpt(meshID: id, onto: target, tolerance: args["tolerance"]?.doubleValue ?? 0)
            }
        default: throw MCPToolError(code: "INVALID_ACTION", message: "Unknown multiresolution action.")
        }
        var output = snapshot
        if let command { output = try await host.applyCommand(command, label: "Edit Sculpt Levels").snapshot }
        let sculpt = output.sculpts[id]
        return .json(.object(["objectID": .string(object.id.uuidString), "levels": .int(Int64(sculpt?.levels ?? 0)),
                              "level": .int(Int64(sculpt?.activeLevel ?? 0)),
                              "quads": .int(Int64(sculpt?.activeMesh.faceCount ?? 0)),
                              "detailSamples": .int(Int64(sculpt?.record.levels.reduce(0) { $0 + $1.patches.count } ?? 0))]))
    }

    func strokePressures(_ value: JSONValue?, count: Int) throws -> [Double] {
        guard let value else { return Array(repeating: 1, count: count) }
        guard let array = value.arrayValue, array.count == count else {
            throw MCPToolError(code: "INVALID_PRESSURE", message: "Supply one pressure per stroke sample.")
        }
        return try array.map {
            guard let p = $0.doubleValue, (0...1).contains(p) else {
                throw MCPToolError(code: "INVALID_PRESSURE", message: "Pressure must be between zero and one.")
            }
            return p
        }
    }

    func brushSamples(_ local: [SIMD3<Double>], pressures: JSONValue?, mesh: MeshHandle) throws -> [SculptSample] {
        let index = try mesh.makeSurfaceIndex().get()
        let weights = try strokePressures(pressures, count: local.count)
        return try local.enumerated().map { i, point in
            guard let hit = index.nearest(to: point) else { throw GroomError.noSurface }
            return SculptSample(position: point, normal: hit.normal, pressure: weights[i],
                                delta: i == 0 ? .zero : point - local[i-1])
        }
    }

    func advancedSculptStroke(_ args: [String: JSONValue], snapshot: DocumentSnapshot, id: MeshID, mesh: MeshHandle,
                              brush: MultiresBrush, points: [SIMD3<Double>], remesh: Bool) async throws -> MCPToolCallResult {
        let command: DocumentCommand
        let result: MeshHandle
        var details: [String: JSONValue] = [:]
        guard (args["radialSymmetryCount"]?.intValue ?? 1) == 1 else {
            throw MCPToolError(code: "UNSUPPORTED_SYMMETRY", message: "Use X symmetry for multiresolution and dynamic strokes.")
        }
        if let value = args["detailSize"] {
            guard let detail = value.doubleValue, detail.isFinite, detail > 1e-8,
                  snapshot.sculpts[id] == nil, snapshot.geometrySources[id] == nil,
                  snapshot.objectsUsingMesh(id).allSatisfy({ host in
                      guard let data = snapshot.objects[host]?.kind.meshData else { return false }
                      return data.skinBinding == nil && data.shapeKeys.isEmpty && snapshot.grooms[host] == nil
                  }) else {
                throw MCPToolError(code: "DYNAMIC_TOPOLOGY_CONFLICT", message: "Use positive detail size and a mesh without live sculpt levels, geometry source, skin, shapes or groom.")
            }
            let samples = try brushSamples(points, pressures: args["pressures"], mesh: mesh)
            let session = try DynamicTopologySession(mesh: mesh, detailSize: detail, documentID: snapshot.documentID)
            for sample in samples {
                if remesh { try session.remesh(around: sample.position, radius: brush.radius) }
                else { try session.dab(brush: brush, sample: sample) }
            }
            result = try session.finish()
            details["splits"] = .int(Int64(session.splitCount))
            details["collapses"] = .int(Int64(session.collapseCount))
            command = .replaceMesh(meshID: id, newMesh: result, label: "Dynamic Topology Stroke")
        } else {
            guard !remesh, let current = snapshot.sculpts[id] else {
                throw MCPToolError(code: "MISSING_DETAIL_SIZE", message: "Supply detailSize for a local remesh.")
            }
            let samples = try brushSamples(points, pressures: args["pressures"], mesh: current.activeMesh)
            let sculpt = try current.applying(brush, samples: samples, cage: mesh)
            command = .setMultires(meshID: id, sculpt: sculpt)
            result = sculpt.activeMesh
            details["level"] = .int(Int64(sculpt.activeLevel))
        }
        _ = try await host.applyCommand(command, label: "Sculpt Stroke")
        details["vertexCount"] = .int(Int64(result.vertexCount))
        details["faceCount"] = .int(Int64(result.faceCount))
        details["pointCount"] = .int(Int64(points.count))
        return .json(.object(details))
    }
}
