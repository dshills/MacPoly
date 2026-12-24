import Foundation
import PolyCore
import PolyEvaluation
import simd

extension MCPToolRegistry {
    static let riggingSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let names = { (text: String) in S.array(items: .object(["type": .string("string")]), description: text) }
        let numbers = { (text: String) in S.array(items: S.vec3("World position."), description: text) }
        return [
            MCPToolSchema(name: "rig_shape_weights", description: "Bind a mesh to an armature with weights that follow the shape of the mesh, so that one leg does not pull the other. Works on open meshes and meshes made of parts, and names vertices it could not solve. rig_bind_automatic_weights still gives the plain distance method.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."), "skeleton": S.string("Armature name or UUID."),
                    "useDualQuaternion": S.boolean("Keep volume in twists. Default: as the present binding, else false.")
                ], required: ["object", "skeleton"])),
            MCPToolSchema(name: "rig_weight_tool", description: "Edit the weights of a bound mesh in one step. mirror copies one side to the other by bone name and position. Locked bones keep their weights.",
                inputSchema: S.object(properties: [
                    "object": S.string("Bound mesh name or UUID."),
                    "tool": S.string("Operation", enumValues: ["smooth", "sharpen", "limit", "clean", "mirror", "gradient"]),
                    "strength": S.number("smooth and sharpen: 0 to 1, default 0.5."), "repeats": S.integer("smooth and sharpen: 1 to 200, default 3."),
                    "bones": S.integer("limit: most bones per vertex, 1 to 4, default 4."), "threshold": S.number("clean: remove weights below this, default 0.01."),
                    "from": S.string("mirror: the side to copy from. Default: the left side of the armature.", enumValues: ["+X", "-X"]),
                    "bone": S.string("gradient: bone name or UUID."), "start": S.vec3("gradient: world position with full weight."),
                    "end": S.vec3("gradient: world position without weight."), "radial": S.boolean("gradient: around start instead of along the line."),
                    "vertexIDs": S.array(items: .object(["type": .string("integer")]), description: "Only these vertices. Default all.")
                ], required: ["object", "tool"])),
            MCPToolSchema(name: "rig_weight_stroke", description: "Paint the weight of one bone along a path of world positions on the resting mesh, as one undo step.",
                inputSchema: S.object(properties: [
                    "object": S.string("Bound mesh name or UUID."), "bone": S.string("Bone name or UUID."),
                    "points": numbers("Brush centers, 1 to 10000."), "radius": S.number("Meters, default 0.1."), "strength": S.number("0 to 1, default 0.5."),
                    "mode": S.string("Default add.", enumValues: WeightPaintBrushMode.allCases.map(\.rawValue)), "mirrored": S.boolean("Paint the other side as well.")
                ], required: ["object", "bone", "points"])),
            MCPToolSchema(name: "rig_pose_edit", description: "Pose bones without changing their rest place or weights. rotate and scale take several bones. move drags the goal of an IK chain, or turns the bones above with followChain. mirror copies the pose of the bones to the other side. rotate, move and scale add to the pose that is already there, at a frame of a clip as well, unless you pass fromRest. For a whole animation use rig_animate. save keeps the pose in the armature, and blend with amount 1 puts it back. All of these carry IK goals. Give clip and frame to write keys.",
                inputSchema: S.object(properties: [
                    "skeleton": S.string("Armature name or UUID."),
                    "action": S.string("Operation", enumValues: ["rotate", "move", "scale", "reset", "mirror", "save", "blend", "inBetween"]),
                    "bones": names("Bone names or UUIDs. reset, mirror, save, blend and inBetween use all bones when omitted."),
                    "axis": S.vec3("rotate: world axis."), "degrees": S.number("rotate: angle about each bone's own head."),
                    "offset": S.vec3("move: world offset in meters."), "factor": S.vec3("scale: factors along each bone's own axes."),
                    "followChain": S.integer("move: turn this many bones above, 1 to 32, when the bone has no IK."),
                    "pose": S.string("blend: name or UUID of a saved pose. save: a new name."), "amount": S.number("blend and inBetween: 0 to 1, default 0.5."),
                    "fromRest": S.boolean("rotate, move and scale: measure from the rest pose instead of adding to the present one. Default false."),
                    "clip": S.string("Write keys into this clip."), "frame": S.integer("Frame of the keys. Needs clip.")
                ], required: ["skeleton", "action"])),
            MCPToolSchema(name: "rig_bone_relation", description: "Add, change, remove or list constraints that make bones follow curves, objects or other bones. splineIK lays a chain ending at the bone along a curve object. Names in the app: dampedTrack is Aim At, limitRotation is Limit Turn, copyRotation is Match Turn, stretchTo is Stretch To, splineIK is Bend Along a Curve.",
                inputSchema: S.object(properties: [
                    "skeleton": S.string("Armature name or UUID."), "action": S.string("Operation", enumValues: ["set", "remove", "list"]),
                    "constraint": S.string("UUID or name of an existing constraint, to change or remove it."),
                    "bone": S.string("Bone name or UUID."), "name": S.string("Name shown in the app."),
                    "kind": S.string("Constraint", enumValues: ["dampedTrack", "limitRotation", "copyRotation", "stretchTo", "splineIK"]),
                    "influence": S.number("0 to 1, default 1."), "enabled": S.boolean("Default true."),
                    "targetObject": S.string("dampedTrack and stretchTo: object name or UUID."), "targetBone": S.string("dampedTrack, stretchTo and copyRotation: bone name or UUID."),
                    "targetPosition": S.vec3("dampedTrack and stretchTo: world position."),
                    "aimAxis": S.string("dampedTrack: bone axis, default +Y.", enumValues: TrackAimAxis.allCases.map(\.rawValue)),
                    "minDegrees": S.vec3("limitRotation: smallest angles from rest."), "maxDegrees": S.vec3("limitRotation: largest angles from rest."),
                    "fromRest": S.boolean("copyRotation: copy the turn from rest instead of the world direction. Default true."),
                    "keepVolume": S.boolean("stretchTo: get thinner when longer. Default true."),
                    "curve": S.string("splineIK: curve object name or UUID."), "chainLength": S.integer("splineIK: number of bones, 1 to 128."),
                    "stretch": S.boolean("splineIK: fill the whole curve. Default false."), "twistDegrees": S.number("splineIK: twist from start to end.")
                ], required: ["skeleton", "action"])),
            MCPToolSchema(name: "rig_add_human", description: "Create bones, IK and weights inside a mesh of a standing person who faces +Z, in one undo step. Markers are guessed from the mesh when omitted. With preview, only the markers are returned.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."), "name": S.string("Armature name."), "preview": S.boolean("Return the markers without changing the document."),
                    "markers": S.object(properties: Dictionary(uniqueKeysWithValues: HumanRigMarkers.Marker.allCases.map {
                        ($0.rawValue, S.vec3($0.isCentered ? "World position on the center." : "World position. The other side is mirrored."))
                    }))
                ], required: ["object"])),
            MCPToolSchema(name: "motion_trails", description: "Report the path of objects and bones through a clip with key positions. Nothing is added to the document.",
                inputSchema: S.object(properties: [
                    "objects": names("Object names or UUIDs."), "skeleton": S.string("Armature of the bones."), "bones": names("Bone names or UUIDs. The path follows the tail."),
                    "clip": S.string("Clip name or UUID. Default the active clip."), "startFrame": S.integer("Default the clip start."), "endFrame": S.integer("Default the clip end.")
                ]))
        ]
    }()

    func handleRigging(_ tool: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if let schema = Self.riggingSchemas.first(where: { $0.name == tool })?.inputSchema,
           let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let snapshot = await host.readSnapshot()
        do {
            switch tool {
            case "rig_shape_weights": return try await shapeWeights(args, snapshot)
            case "rig_weight_tool": return try await weightTool(args, snapshot)
            case "rig_weight_stroke": return try await weightStroke(args, snapshot)
            case "rig_pose_edit": return try await poseEdit(args, snapshot)
            case "rig_bone_relation": return try await boneRelation(args, snapshot)
            case "rig_add_human": return try await addHuman(args, snapshot)
            case "rig_animate": return try await handleRigAnimate(args, snapshot)
            default: return try motionTrails(args, snapshot)
            }
        } catch let error as PolyCoreError {
            throw MCPToolError(code: "RIG_REFUSED", message: error.localizedDescription)
        } catch is CancellationError {
            throw MCPToolError(code: "CANCELLED", message: "The work was cancelled. Nothing was changed.")
        }
    }

    /// The first value whose JSON type differs from the tool's schema, in words. A value of the wrong type
    /// would otherwise read as absent, and the tool would do something else than was asked.
    static func mistyped(_ value: JSONValue, _ schema: JSONValue, _ name: String) -> String? {
        let fits: Bool, wanted: String
        switch schema["type"]?.stringValue {
        case "string": fits = value.stringValue != nil; wanted = "text"
        case "boolean": fits = value.boolValue != nil; wanted = "true or false"
        case "number": fits = value.doubleValue != nil; wanted = "a number"
        case "integer": fits = value.intValue != nil; wanted = "a whole number"
        case "array" where schema["minItems"]?.intValue == 3: return value.vec3Value == nil ? "Provide three numbers for \(name)." : nil
        case "array":
            guard let list = value.arrayValue else { return "Provide a list for \(name)." }
            guard let item = schema["items"] else { return nil }
            for (i, entry) in list.enumerated() { if let problem = mistyped(entry, item, "\(name)[\(i)]") { return problem } }
            return nil
        case "object":
            guard let fields = value.objectValue else { return "Provide named values for \(name)." }
            for (key, entry) in fields.sorted(by: { $0.key < $1.key }) {
                if let known = schema["properties"]?[key], let problem = mistyped(entry, known, name == "arguments" ? key : "\(name).\(key)") { return problem }
            }
            return nil
        default: return nil
        }
        return fits ? nil : "Provide \(wanted) for \(name)."
    }

    /// Runs long weight work that stops soon after the calling task is cancelled.
    private func cancellable<T>(_ body: (WeightWork) throws -> T) async throws -> T {
        let work = WeightWork()
        return try await withTaskCancellationHandler { try body(work) } onCancel: { work.cancel() }
    }

    /// Applies a command that was prepared from `snapshot`, unless the document has moved on.
    func applyRigging(_ command: DocumentCommand, from snapshot: DocumentSnapshot, label: String) async throws -> DocumentSnapshot {
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
        return try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), command], label: label), label: label).snapshot
    }

    private func number(_ key: String, _ args: [String: JSONValue], _ fallback: Double) throws -> Double {
        guard let raw = args[key] else { return fallback }
        guard let value = raw.doubleValue, value.isFinite else { throw MCPToolError(code: "INVALID_NUMBER", message: "Provide a number for \(key).") }
        return value
    }

    private func whole(_ key: String, _ args: [String: JSONValue], _ fallback: Int) throws -> Int {
        guard let value = Int(exactly: try number(key, args, Double(fallback))) else { throw MCPToolError(code: "INVALID_NUMBER", message: "Provide a whole number for \(key).") }
        return value
    }

    private func vector(_ key: String, _ args: [String: JSONValue]) throws -> SIMD3<Double> {
        guard let value = args[key]?.vec3Value, value.isFinite else { throw MCPToolError(code: "INVALID_VECTOR", message: "Provide three numbers for \(key).") }
        return value
    }

    private func bones(_ args: [String: JSONValue], in rig: SkeletonResource) throws -> Set<JointID>? {
        guard let raw = args["bones"] else { return nil }
        guard case .array(let list) = raw, !list.isEmpty else { throw MCPToolError(code: "INVALID_BONES", message: "Provide a list of bone names.") }
        return Set(try list.map {
            guard let name = $0.stringValue else { throw MCPToolError(code: "INVALID_BONES", message: "Provide bone names or UUIDs.") }
            return try resolveJoint(name, in: rig).id
        })
    }

    /// Where the mesh and its bones are at rest. With an armature, as seen from its bones.
    private func restPlace(_ object: ObjectID, _ snapshot: DocumentSnapshot, for rig: SkeletonResource? = nil) throws -> simd_double4x4 {
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: .init())
        return rig.map { snapshot.matrix(of: object, asSeenBy: $0, objects: worlds) } ?? worlds[object] ?? snapshot.worldMatrix(objectID: object)
    }

    private func boundMesh(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) throws -> (SceneObject, MeshHandle, MeshSkinBinding, SkeletonResource) {
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        guard let binding = object.kind.meshData?.skinBinding, let rig = snapshot.skeletons[binding.skeletonID] else {
            throw MCPToolError(code: "NOT_BOUND", message: "‘\(object.name)’ is not bound to an armature.", suggestedAction: "Bind it with rig_shape_weights first.")
        }
        return (object, mesh, binding, rig)
    }

    private static func listed(_ ids: [UInt64]) -> JSONValue { .array(ids.prefix(100).map { .int(Int64(clamping: $0)) }) }

    private func shapeWeights(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let rig = try resolveSkeleton(try requireString("skeleton", in: args), in: snapshot)
        let quaternion = args["useDualQuaternion"]?.boolValue ?? object.kind.meshData?.skinBinding?.useDualQuaternion ?? false
        let place = try restPlace(object.id, snapshot, for: rig)
        let result = try await cancellable { try HeatWeights.solve(mesh: mesh, meshWorldMatrix: place, skeleton: rig, useDualQuaternion: quaternion, work: $0) }
        _ = try await applyRigging(.bindMeshToSkeleton(objectID: object.id, binding: result.binding), from: snapshot, label: "Weights by Shape")
        return .json(.object([
            "objectID": .string(object.id.uuidString), "skeletonID": .string(rig.id.uuidString), "weightedVertexCount": .int(Int64(result.binding.vertexWeights.count)),
            "partsWithoutVisibleBone": .int(Int64(result.hiddenParts)), "unsolvedVertexCount": .int(Int64(result.unsolvedVertexIDs.count)),
            "unsolvedVertexIDs": Self.listed(result.unsolvedVertexIDs)
        ]))
    }

    private func weightTool(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let (object, mesh, binding, rig) = try boundMesh(args, snapshot)
        let tool: WeightTool
        switch try requireString("tool", in: args) {
        case "smooth": tool = .smooth(strength: try number("strength", args, 0.5), repeats: try whole("repeats", args, 3))
        case "sharpen": tool = .sharpen(strength: try number("strength", args, 0.5), repeats: try whole("repeats", args, 3))
        case "limit": tool = .limit(bones: try whole("bones", args, 4))
        case "clean": tool = .clean(below: try number("threshold", args, 0.01))
        case "mirror":
            switch args["from"]?.stringValue {
            case nil: tool = .mirror(rig.leftSide)
            case "+X": tool = .mirror(.positiveToNegative)
            case "-X": tool = .mirror(.negativeToPositive)
            default: throw MCPToolError(code: "INVALID_SIDE", message: "Mirror from +X or -X.")
            }
        case "gradient":
            tool = .gradient(bone: try resolveJoint(try requireString("bone", in: args), in: rig).id, start: try vector("start", args), end: try vector("end", args),
                             radial: args["radial"]?.boolValue ?? false)
        default: throw MCPToolError(code: "INVALID_TOOL", message: "Use smooth, sharpen, limit, clean, mirror or gradient.")
        }
        var chosen: Set<UInt64>?
        if let raw = args["vertexIDs"] {
            guard case .array(let list) = raw else { throw MCPToolError(code: "INVALID_VERTICES", message: "Provide a list of vertex IDs.") }
            chosen = Set(try list.map {
                guard let value = $0.intValue, let id = UInt64(exactly: value) else { throw MCPToolError(code: "INVALID_VERTICES", message: "Vertex IDs are whole numbers.") }
                return id
            })
        }
        let place = try restPlace(object.id, snapshot, for: rig)
        let result = try await cancellable { try binding.applying(tool, mesh: mesh, world: place, skeleton: rig, vertexIDs: chosen, work: $0) }
        if result.changedVertices > 0 {
            _ = try await applyRigging(.bindMeshToSkeleton(objectID: object.id, binding: result.binding), from: snapshot, label: tool.title)
        }
        return .json(.object([
            "objectID": .string(object.id.uuidString), "changedVertexCount": .int(Int64(result.changedVertices)),
            "skippedVertexCount": .int(Int64(result.skippedVertexIDs.count)), "skippedVertexIDs": Self.listed(result.skippedVertexIDs),
            "bonesWithoutOtherSide": .array(result.unpairedBones.map { .string($0) })
        ]))
    }

    private func weightStroke(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let (object, mesh, binding, rig) = try boundMesh(args, snapshot)
        let bone = try resolveJoint(try requireString("bone", in: args), in: rig)
        guard !rig.lockedWeightIndices.contains(where: { rig.joints[Int($0)].id == bone.id }) else {
            throw MCPToolError(code: "BONE_LOCKED", message: "The weights of ‘\(bone.name)’ are locked.")
        }
        guard case .array(let list)? = args["points"], (1...10_000).contains(list.count) else {
            throw MCPToolError(code: "INVALID_POINTS", message: "Provide 1 to 10000 world positions.")
        }
        let radius = try number("radius", args, 0.1), strength = try number("strength", args, 0.5)
        guard radius > 0, (0...1).contains(strength), let mode = WeightPaintBrushMode(rawValue: args["mode"]?.stringValue ?? "add") else {
            throw MCPToolError(code: "INVALID_BRUSH", message: "Use a radius above 0, a strength from 0 to 1 and a known mode.")
        }
        let brush = WeightStroke.Brush(radius: radius, strength: strength, mode: mode, mirrored: args["mirrored"]?.boolValue ?? false)
        let stroke = try WeightStroke(binding: binding, mesh: mesh, world: restPlace(object.id, snapshot), skeleton: rig, rest: restPlace(object.id, snapshot, for: rig))
        let index = rig.joints.firstIndex { $0.id == bone.id } ?? 0
        var touched = Set<Int>()
        for raw in list {
            guard let point = raw.vec3Value, point.isFinite else { throw MCPToolError(code: "INVALID_POINTS", message: "Every point needs three numbers.") }
            try Task.checkCancellation()
            touched.formUnion(stroke.dab(at: point, joint: index, brush: brush).map { Int($0) })
        }
        if stroke.hasChanges { _ = try await applyRigging(.bindMeshToSkeleton(objectID: object.id, binding: stroke.finished()), from: snapshot, label: "Paint Weights") }
        return .json(.object(["objectID": .string(object.id.uuidString), "bone": .string(bone.name), "changedPlaces": .int(Int64(stroke.hasChanges ? touched.count : 0))]))
    }

    private func poseEdit(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let rig = try resolveSkeleton(try requireString("skeleton", in: args), in: snapshot), chosen = try bones(args, in: rig)
        let clip = args["clip"] == nil ? nil : try resolveClip(args["clip"]?.stringValue, in: snapshot)
        guard (clip == nil) == (args["frame"] == nil) else { throw MCPToolError(code: "INVALID_KEY", message: "Give clip and frame together to write keys.") }
        let frame = try whole("frame", args, 0)
        guard abs(frame) <= 10_000_000 else { throw MCPToolError(code: "INVALID_KEY", message: "The frame is out of range.") }
        let tick = clip?.tick(atFrame: frame) ?? 0
        let pose = clip.map { AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: $0.id, tick: tick).pose } ?? .init()
        let current = PoseDrag.locals(of: rig, pose: pose)
        let placed = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: pose), goals = snapshot.goalPositions(of: rig.id, objects: placed)
        let action = try requireString("action", in: args), amount = try number("amount", args, 0.5)
        func drag(_ motion: PoseDrag.Motion) throws -> PoseChange {
            guard let chosen else { throw MCPToolError(code: "INVALID_BONES", message: "Name the bones to pose.") }
            if fromRest { return try PoseDrag(skeleton: rig.atRest(), bones: chosen, objects: placed.filter { $0.key == rig.carrier?.objectID }, curves: snapshot.rigCurves, chain: whole("followChain", args, 0)).change(motion) }
            return try PoseDrag(skeleton: rig, bones: chosen, pose: pose, objects: placed,
                                curves: snapshot.rigCurves, chain: whole("followChain", args, 0)).change(motion)
        }
        let fromRest = args["fromRest"]?.boolValue ?? false, adds = ["rotate", "move", "scale"].contains(action)
        guard !fromRest || adds else { throw MCPToolError(code: "INVALID_ACTION", message: "fromRest goes with rotate, move and scale. Nothing was changed.") }
        // Adding to a pose that is there already surprises callers, so the reply says so.
        let wasPosed = clip != nil && adds && !fromRest && rig.joints.contains { bone in
            guard chosen?.contains(bone.id) ?? false, let now = current[bone.id], let rest = try? bone.restLocalTransform.normalized() else { return false }
            return now.rotation.angularDistanceRadians(to: rest.rotation) > 1e-6 || simd_distance(now.translation, rest.translation) > 1e-9 || simd_distance(now.scale, rest.scale) > 1e-9
        }
        let command: DocumentCommand, label: String
        if action == "inBetween" {
            guard let clip else { throw MCPToolError(code: "INVALID_KEY", message: "Give the clip and frame of the in-between.") }
            let ids = chosen ?? Set(rig.joints.map(\.id))
            let targets = Set(ids.flatMap { [TrackTarget.jointRotation(rig.id, $0), .jointTranslation(rig.id, $0), .jointScale(rig.id, $0)] }
                + rig.ikConstraints.filter { ids.contains($0.endEffectorJointID) }.flatMap { $0.objectIDs.map { .objectTranslation($0) } })
            command = try snapshot.inBetweenCommand(clipID: clip.id, tick: tick, targets: targets, amount: amount)
            label = "Set In-Between"
        } else if action == "save" {
            let name = try requireString("pose", in: args)
            var next = rig, settings = rig.rigAuthoring ?? RigAuthoring(mode: .pose)
            guard !settings.poses.contains(where: { $0.name == name }) else { throw MCPToolError(code: "POSE_EXISTS", message: "A saved pose is already named ‘\(name)’.") }
            settings.poses.append(try rig.copiedPose(chosen, current: current, goals: goals, name: name))
            next.rigAuthoring = settings
            try next.validateRig()
            command = .updateSkeleton(skeleton: next)
            label = "Save Pose"
        } else {
            let change: PoseChange
            switch action {
            case "rotate":
                let axis = try vector("axis", args)
                guard axis.length > 1e-9 else { throw MCPToolError(code: "INVALID_VECTOR", message: "The axis has no direction.") }
                change = try drag(.rotate(Quatd(axis: simd_normalize(axis), angleDegrees: number("degrees", args, 0))))
                label = "Rotate Bones"
            case "move": change = try drag(.move(vector("offset", args))); label = "Move Bones"
            case "scale": change = try drag(.scale(vector("factor", args))); label = "Scale Bones"
            case "reset": change = rig.resetting(chosen); label = "Reset Pose"
            case "mirror": change = try rig.pasting(rig.copiedPose(chosen, current: current, goals: goals), mirrored: true); label = "Mirror Pose"
            case "blend":
                let wanted = try requireString("pose", in: args)
                let poses = rig.rigAuthoring?.poses ?? []
                guard let saved = try poses.first(where: { $0.id == UUID(uuidString: wanted) }) ?? oneNamed(wanted, "saved poses", in: poses, name: \.name, id: \.id.uuidString) else {
                    throw MCPToolError(code: "POSE_NOT_FOUND", message: "No saved pose is named ‘\(wanted)’.")
                }
                change = try rig.blending(toward: saved.id, amount: amount, current: current, goals: goals, bones: chosen)
                label = "Blend Pose"
            default: throw MCPToolError(code: "INVALID_ACTION", message: "Use rotate, move, scale, reset, mirror, save, blend or inBetween.")
            }
            do {
                command = try snapshot.poseCommand(change, skeletonID: rig.id, current: current, objects: placed, keys: clip.map { .init(clipID: $0.id, tick: tick) },
                                                   keysUnchanged: true, activeClip: clip?.id ?? snapshot.renderSettings.activeClipID, label: label)
            } catch is PoseUnchanged {
                return .json(.object(["skeletonID": .string(rig.id.uuidString), "changed": .bool(false), "note": .string("The bones are already in this pose, so nothing had to change.")]))
            }
        }
        let output = try await applyRigging(command, from: snapshot, label: label)
        guard let posed = output.skeletons[rig.id] else { throw MCPToolError(code: "RIG_REFUSED", message: "The armature is missing.") }
        let after = clip.map { AnimationEvaluator.evaluateWithDiagnostics(snapshot: output, clipID: $0.id, tick: tick).pose } ?? .init()
        let solved = SkinningEvaluator.evaluateSkeleton(posed, pose: after, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: output, pose: after), curves: output.rigCurves)
        var reply: [String: JSONValue] = ["skeletonID": .string(rig.id.uuidString), "changed": .bool(true), "bones": .array(solved.bones.filter { chosen?.contains($0.jointID) ?? true }.map {
            .object(["name": .string($0.name), "head": .from($0.headWorld), "tail": .from($0.tailWorld)])
        })]
        if wasPosed { reply["note"] = .string("This was added to the pose the clip already had at frame \(frame). Pass fromRest to measure from rest, or give all poses at once with rig_animate.") }
        return .json(.object(reply))
    }

    private func boneRelation(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        var rig = try resolveSkeleton(try requireString("skeleton", in: args), in: snapshot)
        let wanted = args["constraint"]?.stringValue
        let old = try wanted.flatMap { name in try rig.relations.first { $0.id.uuidString == name } ?? oneNamed(name, "constraints", in: rig.relations, name: \.name, id: \.id.uuidString) }
        if wanted != nil, old == nil { throw MCPToolError(code: "CONSTRAINT_NOT_FOUND", message: "The armature has no such constraint.") }
        switch try requireString("action", in: args) {
        case "list": break
        case "remove":
            guard let old else { throw MCPToolError(code: "CONSTRAINT_NOT_FOUND", message: "Name the constraint to remove.") }
            try rig.removeRelation(old.id)
            _ = try await applyRigging(.updateSkeleton(skeleton: rig), from: snapshot, label: "Remove \(old.name)")
        case "set":
            func target() throws -> BoneTarget {
                if let name = args["targetObject"]?.stringValue { return .object(try resolveObject(name, in: snapshot).id) }
                if let name = args["targetBone"]?.stringValue { return .joint(try resolveJoint(name, in: rig).id) }
                return .point(try vector("targetPosition", args))
            }
            let kind: BoneRelation.Kind
            switch args["kind"]?.stringValue {
            case nil:
                guard let old else { throw MCPToolError(code: "INVALID_KIND", message: "Choose the kind of constraint.") }
                kind = old.kind
            case "dampedTrack":
                guard let axis = TrackAimAxis(rawValue: args["aimAxis"]?.stringValue ?? "+Y") else { throw MCPToolError(code: "INVALID_AXIS", message: "Use an axis such as +Y.") }
                kind = .dampedTrack(target: try target(), axis: axis)
            case "limitRotation": kind = .limitRotation(minDegrees: try vector("minDegrees", args), maxDegrees: try vector("maxDegrees", args))
            case "copyRotation": kind = .copyRotation(source: try resolveJoint(try requireString("targetBone", in: args), in: rig).id, fromRest: args["fromRest"]?.boolValue ?? true)
            case "stretchTo": kind = .stretchTo(target: try target(), keepVolume: args["keepVolume"]?.boolValue ?? true)
            case "splineIK":
                let curve = try resolveObject(try requireString("curve", in: args), in: snapshot)
                guard snapshot.curveSource(for: curve.id) != nil else { throw MCPToolError(code: "NOT_A_CURVE", message: "‘\(curve.name)’ is not a curve object.") }
                kind = .splineIK(curve: curve.id, chainLength: try whole("chainLength", args, 3), stretch: args["stretch"]?.boolValue ?? false, twistDegrees: try number("twistDegrees", args, 0))
            default: throw MCPToolError(code: "INVALID_KIND", message: "Use dampedTrack, limitRotation, copyRotation, stretchTo or splineIK.")
            }
            let bone = try args["bone"]?.stringValue.map { try resolveJoint($0, in: rig).id } ?? old?.jointID
            guard let bone else { throw MCPToolError(code: "MISSING_PARAM", message: "Name the bone to constrain.") }
            let relation = BoneRelation(id: old?.id ?? UUID(), name: args["name"]?.stringValue ?? old?.name ?? kind.title, jointID: bone, kind: kind,
                                        influence: try number("influence", args, old?.influence ?? 1), enabled: args["enabled"]?.boolValue ?? old?.enabled ?? true)
            try rig.setRelation(relation)
            _ = try await applyRigging(.updateSkeleton(skeleton: rig), from: snapshot, label: old == nil ? "Add \(kind.title)" : "Edit \(relation.name)")
        default: throw MCPToolError(code: "INVALID_ACTION", message: "Use set, remove or list.")
        }
        let shown = rig
        return .json(.object(["skeletonID": .string(rig.id.uuidString), "constraints": .array(rig.relations.map { item in
            .object(["id": .string(item.id.uuidString), "name": .string(item.name), "kind": .string(item.kind.title), "influence": .double(item.influence),
                     "enabled": .bool(item.enabled), "bone": .string(shown.joints.first { $0.id == item.jointID }?.name ?? "")])
        })]))
    }

    private func addHuman(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let place = try restPlace(object.id, snapshot)
        var markers = try HumanRigMarkers(mesh: mesh, world: place)
        if let raw = args["markers"] {
            guard case .object(let fields) = raw else { throw MCPToolError(code: "INVALID_MARKERS", message: "Provide marker positions by name.") }
            for (key, value) in fields {
                guard let marker = HumanRigMarkers.Marker(rawValue: key), let point = value.vec3Value, point.isFinite else {
                    throw MCPToolError(code: "INVALID_MARKERS", message: "‘\(key)’ is not a marker with three numbers.")
                }
                markers[marker] = point
            }
        }
        var output: [String: JSONValue] = ["objectID": .string(object.id.uuidString),
            "markers": .object(Dictionary(uniqueKeysWithValues: HumanRigMarkers.Marker.allCases.map { ($0.rawValue, .from(markers[$0])) }))]
        if let problem = markers.problem { output["problem"] = .string(problem) }
        if args["preview"]?.boolValue == true { return .json(.object(output)) }
        let made = try await cancellable { try snapshot.humanRigCommand(objectID: object.id, markers: markers, name: args["name"]?.stringValue, meshWorldMatrix: place, work: $0) }
        let after = try await applyRigging(made.command, from: snapshot, label: "Add Human Rig")
        output["skeletonID"] = .string(made.skeletonID.uuidString)
        output["bones"] = .array((after.skeletons[made.skeletonID]?.joints ?? []).map { .string($0.name) })
        output["ik"] = .array((after.skeletons[made.skeletonID]?.ikConstraints ?? []).map { .string($0.name) })
        output["unsolvedVertexCount"] = .int(Int64(made.weights.unsolvedVertexIDs.count))
        return .json(.object(output))
    }

    private func motionTrails(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) throws -> MCPToolCallResult {
        let clip = try resolveClip(args["clip"]?.stringValue ?? snapshot.renderSettings.activeClipID?.uuidString, in: snapshot)
        var subjects = [MotionTrails.Subject](), labels = [String]()
        if case .array(let list)? = args["objects"] {
            for name in list.compactMap(\.stringValue) {
                let object = try resolveObject(name, in: snapshot)
                subjects.append(.object(object.id))
                labels.append(object.name)
            }
        }
        if args["bones"] != nil {
            let rig = try resolveSkeleton(try requireString("skeleton", in: args), in: snapshot), chosen = try bones(args, in: rig) ?? []
            for bone in rig.joints where chosen.contains(bone.id) {
                subjects.append(.bone(rig.id, bone.id))
                labels.append(bone.name)
            }
        }
        let start = try whole("startFrame", args, clip.startFrame), end = try whole("endFrame", args, clip.endFrame)
        guard start <= end else { throw MCPToolError(code: "INVALID_RANGE", message: "The end frame has to follow the start frame.") }
        let trails = try MotionTrails.sample(snapshot, .init(subjects: subjects, clipID: clip.id, range: start...end))
        return .json(.object(["clipID": .string(clip.id.uuidString), "frameStep": .int(Int64(trails.stride)), "paths": .array(zip(labels, trails.paths).map { name, path in
            .object(["name": .string(name), "frames": .array(path.frames.map { .int(Int64($0)) }), "points": .array(path.points.map { .from($0) }),
                     "keys": .array(path.keys.map { .object(["frame": .double($0.frame), "point": .from($0.point)]) })])
        })]))
    }
}
