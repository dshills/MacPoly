import Foundation
import PolyCore
import PolyEvaluation
import simd

// Lengths are metres and angles degrees in these tools. The document keeps radians.

extension MCPToolRegistry {
    static let physicsSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func names(_ text: String) -> JSONValue { S.array(items: .object(["type": .string("string")]), description: text) }
        func clearable(_ text: String) -> JSONValue {
            .object(["type": .array([.string("number"), .string("null")]), "description": .string(text)])
        }
        return [
            MCPToolSchema(name: "object_physics",
                description: "Make mesh objects fall and collide (rigid), stay as something to hit (obstacle), or behave as cloth or as a soft body that keeps its volume. apply starts from each object's present settings and changes only what you pass. remove takes objects out of physics. inspect reports settings, by default for every object with physics. Nothing moves until physics_simulate runs. Several objects change in one undo step.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["apply", "remove", "inspect"]),
                    "objects": names("Mesh object names or UUIDs. Required for apply and remove."),
                    "kind": S.string("rigid falls and collides. obstacle pushes others, follows its own animation and is never pushed. cloth is a sheet. soft needs a closed mesh. Default rigid.",
                                     enumValues: ObjectPhysics.Kind.allCases.map(\.rawValue)),
                    "enabled": S.boolean("False keeps the settings but leaves the object out of the run."),
                    "shape": S.string("Collision shape. automatic uses a hull for moving bodies and the exact surface for obstacles. mesh is for obstacles only. gameAsset uses the collision shapes of the object's Game Asset settings.",
                                      enumValues: ObjectPhysics.Shape.allCases.map(\.rawValue)),
                    "mass": S.number("Kilograms, for the whole object. Ignored for obstacles."),
                    "friction": S.number("0 is slippery, 1 grips. Up to 10."),
                    "bounce": S.number("0 does not bounce, 1 keeps all its speed."),
                    "linearDamping": S.number("Share of speed lost per second, 0 to 1."),
                    "angularDamping": S.number("Share of spin lost per second, 0 to 1."),
                    "velocity": S.vec3("Starting speed in world space, meters per second."),
                    "angularVelocity": S.vec3("Starting spin about the world axes, degrees per second."),
                    "startsAsleep": S.boolean("Stay still until something touches it or a force is strong enough to move it."),
                    "releaseFrame": clearable("Follow the object's own keys until this frame, then fall with the speed it has. null releases it at the first frame."),
                    "groups": S.array(items: S.integer("1 to 32"), description: "Collision groups. Two objects collide when they share one. Default [1]. An empty list collides with nothing."),
                    "fabric": S.string("Cloth and soft bodies: starting stiffness, damping and air drag. Keeps pins, thickness and volume.",
                                       enumValues: PhysicsFabric.Preset.allCases.map(\.rawValue)),
                    "stretch": S.number("Resistance to stretching, 0 to 1."),
                    "shear": S.number("Resistance to skewing, 0 to 1."),
                    "bend": S.number("Resistance to bending, 0 to 1."),
                    "fabricDamping": S.number("Share of inner motion lost per second, 0 to 1."),
                    "thickness": S.number("Gap in meters kept between the surface and anything it touches."),
                    "selfCollision": S.boolean("Keep the surface from passing through itself."),
                    "airDrag": S.number("How strongly wind and air catch the surface, 0 to 10."),
                    "volume": S.number("Soft bodies: 1 keeps the starting volume, above 1 inflates."),
                    "pins": S.array(items: S.integer("Vertex ID"), description: "Vertex IDs that hold their place. Replaces the present pins. For one object. Use this or pinRule."),
                    "pinRule": S.string("Pin points by place, seen in the world at the first physics frame: one side (left is -X, front is +Z), the two ends of the top edge, the four corners of a sheet, its open edges, or none.",
                                        enumValues: PhysicsPinRule.allCases.map(\.rawValue)),
                    "pinTarget": .object(["type": .array([.string("string"), .string("null")]),
                                          "description": .string("Object that carries the pinned points. null keeps them on the cloth's own animation.")])
                ], required: ["action"])),
            MCPToolSchema(name: "physics_joint",
                description: "Join two mesh objects, or one object and the world. Kinds: fixed, hinge (turns about the axis), ball, slider (moves along the axis), spring, distance. add, update, remove or list. update changes only what you pass. Position and axis are in world space at the first physics frame, and the joint then follows the first object.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["add", "update", "remove", "list"]),
                    "joint": S.string("Joint name or UUID. Required for update and remove."),
                    "name": S.string("New name. By default the kind, numbered when taken."),
                    "kind": S.string("Required for add.", enumValues: PhysicsJoint.Kind.allCases.map(\.rawValue)),
                    "first": S.string("Mesh object name or UUID. Required for add."),
                    "second": .object(["type": .array([.string("string"), .string("null")]),
                                       "description": .string("The other mesh object. Leave it out of add, or pass null, to attach the first object to the world.")]),
                    "position": S.vec3("World position. By default the place where the two objects touch or the middle of the gap between them, or the origin of a single object. Spring and distance joints start at the center of the first object."),
                    "secondPosition": .object(["type": .array([.string("array"), .string("null")]), "items": .object(["type": .string("number")]), "minItems": .int(3), "maxItems": .int(3),
                                               "description": .string("Spring and distance joints: world position where they hold the second object, or the fixed point in the world without one. null, the default, is the second object's center of mass, or in the world the place where position starts. Giving first or second another object puts that end back to its default unless you pass its point.")]),
                    "axis": S.vec3("World direction of the joint axis. By default a hinge stands upright, or lies along X between objects above each other. Others run from the first object to the second."),
                    "lowerLimit": clearable("Hinge: degrees, -180 to 180. Slider and distance: meters. null is free."),
                    "upperLimit": clearable("Hinge: degrees, -180 to 180. Ball: how far it swings from the axis, 0 to 180 degrees. Slider and distance: meters. null is free, and keeps the starting length of a distance joint."),
                    "motorSpeed": clearable("Hinge: degrees per second. Slider: meters per second. null has no motor."),
                    "motorStrength": S.number("The most the motor may use: newton meters for a hinge, newtons for a slider."),
                    "springStiffness": S.number("Spring joints: newtons per meter."),
                    "springDamping": S.number("Spring joints: newton seconds per meter."),
                    "breakForce": clearable("Newtons. The joint is gone for the rest of the run once the force on it passes this. null never breaks."),
                    "connectedCollide": S.boolean("Let the two joined objects collide with each other. Default false."),
                    "enabled": S.boolean("False leaves the joint out of the run.")
                ], required: ["action"])),
            MCPToolSchema(name: "physics_scene",
                description: "Gravity, wind, floor, frames and quality for the physics of the whole scene. set changes only what you pass. inspect reports the settings, how many objects and joints take part, the state of the result and any problems.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["set", "inspect"]),
                    "gravity": S.vec3("Meters per second squared. Default [0, -9.81, 0]."),
                    "wind": S.vec3("Speed of the air, meters per second."),
                    "floorHeight": clearable("World height of an endless floor in meters. null has no floor. Default 0."),
                    "startFrame": S.integer("Frame the run starts from. Default 0."),
                    "endFrame": S.integer("Last frame to solve. Default 119."),
                    "quality": S.string("Steps and iterations together: draft 4, normal 8, high 16, best 32.", enumValues: PhysicsQuality.allCases.map(\.rawValue)),
                    "substeps": S.integer("Steps per frame, 1 to 64. More keeps fast and small things from slipping through."),
                    "iterations": S.integer("Solver passes per step, 1 to 64. More makes stacks and joints firmer."),
                    "timeScale": S.number("1 is real time, 0.5 is slow motion.")
                ], required: ["action"])),
            MCPToolSchema(name: "physics_simulate",
                description: "Solve the physics set up with object_physics, physics_joint and physics_scene. run stores the motion as a clip, makes it the active clip and replaces the last result, in one undo step. remove takes the result out and brings the authored animation back. status tells whether the result is current. Problems name their object. On failure nothing changes.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["run", "remove", "status"]),
                    "sourceClip": S.string("run: name or UUID of the clip that animates obstacles and held bodies. By default the clip the last run started from, or the active clip.")
                ], required: ["action"]))
        ]
    }()

    // MARK: Objects

    func handleObjectPhysics(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try PhysicsArguments(args, tool: "object_physics"), snapshot = await host.readSnapshot()
        let action = try requireString("action", in: args)
        guard ["apply", "remove", "inspect"].contains(action) else { throw PhysicsArguments.fail("Use apply, remove or inspect.", code: "INVALID_ACTION") }
        var targets = [ObjectID]()
        for name in try input.texts("objects") ?? [] {
            let id = try resolveMeshObject(name, in: snapshot).0.id
            if !targets.contains(id) { targets.append(id) }
        }
        if action == "inspect" {
            return .json(objectReport(targets.isEmpty ? snapshot.objectOrder.filter { snapshot.objects[$0]?.physics != nil } : targets, in: snapshot))
        }
        guard !targets.isEmpty else { throw PhysicsArguments.fail("Name at least one mesh object in 'objects'.", code: "MISSING_PARAM") }

        var settings = [ObjectID: ObjectPhysics?]()
        if action == "remove" {
            for id in targets where snapshot.objects[id]?.physics != nil { settings.updateValue(nil, forKey: id) }
            guard !settings.isEmpty else { throw PhysicsArguments.fail("These objects have no physics to remove.") }
        } else {
            guard !input.has("pins") || targets.count == 1 else { throw PhysicsArguments.fail("Vertex IDs belong to one mesh. Give one object, or use pinRule.") }
            guard !input.has("pins") || !input.has("pinRule") else { throw PhysicsArguments.fail("Use pins or pinRule, not both.") }
            let rule = try input.choice("pinRule", PhysicsPinRule.self)
            let places = rule == nil || rule == PhysicsPinRule.none ? nil : try PhysicsPlaces(snapshot)
            var target: ObjectID??
            if input.isNull("pinTarget") { target = .some(nil) }
            else if let name = try input.text("pinTarget") { target = .some(try resolveObject(name, in: snapshot).id) }
            for id in targets {
                var physics = try input.physics(from: snapshot.objects[id]?.physics)
                if let target { physics.fabric.pinTarget = target }
                if input.has("pins") || rule != nil {
                    let (object, _, mesh) = try resolveMeshObject(id.uuidString, in: snapshot)
                    if let rule {
                        physics.fabric.pinnedVertexIDs = try rule.vertices(of: mesh, named: object.name, world: places?.matrices[id] ?? matrix_identity_double4x4)
                    } else {
                        let ids = try input.identifiers("pins"), known = Set(mesh.vertices.map(\.id))
                        if let missing = ids.first(where: { !known.contains($0) }) {
                            throw PhysicsArguments.fail("‘\(object.name)’ has no vertex \(missing).")
                        }
                        physics.fabric.pinnedVertexIDs = ids
                    }
                }
                settings.updateValue(physics, forKey: id)
            }
        }
        let output = try await host.applyCommand(.setObjectPhysics(settings: settings), label: nil).snapshot
        return .json(objectReport(targets, in: output))
    }

    private func objectReport(_ ids: [ObjectID], in snapshot: DocumentSnapshot) -> JSONValue {
        let problems = physics.problems(snapshot).filter { $0.objectID.map(ids.contains) ?? false }
        return .object([
            "revision": .int(Int64(snapshot.revision)),
            "status": .string(physics.status(snapshot).code),
            "problems": Self.problemList(problems, in: snapshot),
            "objects": .array(ids.compactMap { snapshot.objects[$0] }.map { object in
                var entry: [String: JSONValue] = ["objectID": .string(object.id.uuidString), "name": .string(object.name), "hasPhysics": .bool(object.physics != nil)]
                guard let physics = object.physics else { return .object(entry) }
                entry.merge([
                    "kind": .string(physics.kind.rawValue), "enabled": .bool(physics.isEnabled), "shape": .string(physics.shape.rawValue),
                    "mass": .double(physics.mass), "friction": .double(physics.friction), "bounce": .double(physics.bounce),
                    "linearDamping": .double(physics.linearDamping), "angularDamping": .double(physics.angularDamping),
                    "velocity": .from(physics.velocity),
                    "angularVelocity": .from(SIMD3(physics.angularVelocity.x.physicsDegrees, physics.angularVelocity.y.physicsDegrees, physics.angularVelocity.z.physicsDegrees)),
                    "startsAsleep": .bool(physics.startsAsleep),
                    "releaseFrame": physics.releaseFrame.map { .int(Int64($0)) } ?? .null,
                    "groups": .array((0..<32).filter { physics.collisionGroups >> UInt32($0) & 1 == 1 }.map { .int($0 + 1) })
                ]) { $1 }
                guard physics.isDeformable else { return .object(entry) }
                let fabric = physics.fabric
                entry.merge([
                    "stretch": .double(fabric.stretch), "shear": .double(fabric.shear), "bend": .double(fabric.bend),
                    "fabricDamping": .double(fabric.damping), "thickness": .double(fabric.thickness),
                    "selfCollision": .bool(fabric.selfCollision), "airDrag": .double(fabric.airDrag), "volume": .double(fabric.volume),
                    "pinCount": .int(Int64(fabric.pinnedVertexIDs.count)),
                    "pinTarget": fabric.pinTarget.map { .string(snapshot.objects[$0]?.name ?? $0.uuidString) } ?? .null
                ]) { $1 }
                // A large cloth would flood the reply.
                if fabric.pinnedVertexIDs.count <= 1000 { entry["pins"] = .array(fabric.pinnedVertexIDs.map { .int(Int64(clamping: $0)) }) }
                return .object(entry)
            })
        ])
    }

    // MARK: Joints

    func handlePhysicsJoint(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try PhysicsArguments(args, tool: "physics_joint"), snapshot = await host.readSnapshot()
        var joints = snapshot.physics?.joints ?? []
        func index() throws -> Int {
            let key = try requireString("joint", in: args)
            let matches = joints.indices.filter { joints[$0].name == key || joints[$0].id.uuidString.caseInsensitiveCompare(key) == .orderedSame }
            guard let match = matches.first else { throw PhysicsArguments.fail("There is no joint called ‘\(key)’. Use list to see them.", code: "JOINT_NOT_FOUND") }
            guard matches.count == 1 else { throw PhysicsArguments.fail("\(matches.count) joints are called ‘\(key)’. Use the joint's UUID.") }
            return match
        }
        var focus: UUID?
        switch try requireString("action", in: args) {
        case "list": return .json(jointReport(nil, in: snapshot))
        case "remove": joints.remove(at: try index())
        case "add":
            guard let kind = try input.choice("kind", PhysicsJoint.Kind.self) else { throw PhysicsArguments.fail("Choose the kind of joint.", code: "MISSING_PARAM") }
            let first = try resolveMeshObject(try requireString("first", in: args), in: snapshot).0
            let second = try input.text("second").map { try resolveMeshObject($0, in: snapshot).0 }
            guard first.id != second?.id else { throw PhysicsArguments.fail("Choose two different objects.") }
            var joint = PhysicsJoint(name: Self.freeName(kind.rawValue.capitalized, in: joints), kind: kind, first: first.id, second: second?.id)
            let places = try PhysicsPlaces(snapshot)
            try places.place(&joint, position: try input.vector("position") ?? places.start(of: joint, evaluator: renderEngine.evaluator),
                             axis: try input.vector("axis") ?? places.axis(for: joint, evaluator: renderEngine.evaluator))
            try places.placeSecond(&joint, input)
            try input.apply(to: &joint)
            joints.append(joint)
            focus = joint.id
        case "update":
            let at = try index()
            var joint = joints[at]
            let places = try PhysicsPlaces(snapshot), frame = try places.frame(of: joint)
            if let kind = try input.choice("kind", PhysicsJoint.Kind.self), kind != joint.kind {
                // Limits and speeds of another kind have other units.
                joint.kind = kind
                (joint.lowerLimit, joint.upperLimit, joint.motorSpeed) = (nil, nil, nil)
                if !kind.hasTwoPoints { joint.secondPosition = nil }
            }
            let owner = joint.first, partner = joint.second
            if let name = try input.text("first") { joint.first = try resolveMeshObject(name, in: snapshot).0.id }
            if input.isNull("second") { joint.second = nil } else if let name = try input.text("second") { joint.second = try resolveMeshObject(name, in: snapshot).0.id }
            var position = try input.vector("position")
            let axis = try input.vector("axis")
            if joint.kind.hasTwoPoints {
                // A place on the old object means nothing on the new one.
                if position == nil, joint.first != owner { position = try places.start(of: joint, evaluator: renderEngine.evaluator) }
                if joint.second != partner { joint.secondPosition = nil }
            }
            if position != nil || axis != nil || joint.first != owner {
                try places.place(&joint, position: position ?? frame.position, axis: axis, rotation: frame.rotation)
            }
            try places.placeSecond(&joint, input)
            try input.apply(to: &joint)
            joints[at] = joint
            focus = joint.id
        default: throw PhysicsArguments.fail("Use add, update, remove or list.", code: "INVALID_ACTION")
        }
        let output = try await host.applyCommand(.setScenePhysics(world: snapshot.physics?.world ?? .init(), joints: joints), label: nil).snapshot
        return .json(jointReport(focus, in: output))
    }

    private static func freeName(_ base: String, in joints: [PhysicsJoint]) -> String {
        let taken = Set(joints.map(\.name))
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    private func jointReport(_ focus: UUID?, in snapshot: DocumentSnapshot) -> JSONValue {
        // The list must also work while the scene has an error that keeps it from being posed.
        let places = try? PhysicsPlaces(snapshot), joints = snapshot.physics?.joints ?? []
        var result: [String: JSONValue] = ["revision": .int(Int64(snapshot.revision)), "status": .string(physics.status(snapshot).code)]
        if let focus { result["jointID"] = .string(focus.uuidString) }
        func name(_ id: ObjectID) -> JSONValue { .string(snapshot.objects[id]?.name ?? id.uuidString) }
        var notes = [String]()
        let shown = focus.map { id in joints.filter { $0.id == id } } ?? joints
        for id in Set(shown.flatMap { [$0.first, $0.second].compactMap { $0 } }).sorted() where snapshot.objects[id]?.physics == nil {
            notes.append("‘\(snapshot.objects[id]?.name ?? "")’ has no physics yet. Set it with object_physics.")
        }
        result["notes"] = .array(notes.map { .string($0) })
        result["joints"] = .array(joints.map { joint in
            func value(_ number: Double?, angle: Bool) -> JSONValue { number.map { .double(angle ? $0.physicsDegrees : $0) } ?? .null }
            var entry: [String: JSONValue] = [
                "id": .string(joint.id.uuidString), "name": .string(joint.name), "kind": .string(joint.kind.rawValue), "enabled": .bool(joint.isEnabled),
                "first": name(joint.first), "second": joint.second.map(name) ?? .null,
                "breakForce": value(joint.breakForce, angle: false), "connectedCollide": .bool(joint.connectedCollide)]
            if let frame = try? places?.frame(of: joint) {
                entry["position"] = .from(frame.position)
                entry["axis"] = .from(frame.rotation.rotate([1, 0, 0]))
            }
            if joint.kind.hasTwoPoints { entry["secondPosition"] = (try? places?.secondPoint(of: joint)).map { .from($0) } ?? .null }
            if joint.kind.hasLowerLimit { entry["lowerLimit"] = value(joint.lowerLimit, angle: joint.kind.turns) }
            if joint.kind.hasUpperLimit { entry["upperLimit"] = value(joint.upperLimit, angle: joint.kind.turns) }
            if joint.kind.hasMotor {
                entry["motorSpeed"] = value(joint.motorSpeed, angle: joint.kind.turns)
                entry["motorStrength"] = .double(joint.motorStrength)
            }
            if joint.kind == .spring {
                entry["springStiffness"] = .double(joint.springStiffness)
                entry["springDamping"] = .double(joint.springDamping)
            }
            return .object(entry)
        })
        return .object(result)
    }

    // MARK: Scene and run

    func handlePhysicsScene(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try PhysicsArguments(args, tool: "physics_scene"), snapshot = await host.readSnapshot()
        switch try requireString("action", in: args) {
        case "inspect": return .json(sceneReport(snapshot))
        case "set":
            var world = snapshot.physics?.world ?? PhysicsWorld()
            world.gravity = try input.vector("gravity") ?? world.gravity
            world.wind = try input.vector("wind") ?? world.wind
            world.groundHeight = try input.clearable("floorHeight", world.groundHeight)
            world.startFrame = try input.whole("startFrame") ?? world.startFrame
            world.endFrame = try input.whole("endFrame") ?? world.endFrame
            if let quality = try input.choice("quality", PhysicsQuality.self) { (world.substeps, world.iterations) = (quality.steps, quality.steps) }
            world.substeps = try input.whole("substeps") ?? world.substeps
            world.iterations = try input.whole("iterations") ?? world.iterations
            world.timeScale = try input.number("timeScale") ?? world.timeScale
            let output = try await host.applyCommand(.setScenePhysics(world: world, joints: snapshot.physics?.joints ?? []), label: nil).snapshot
            return .json(sceneReport(output))
        default: throw PhysicsArguments.fail("Use set or inspect.", code: "INVALID_ACTION")
        }
    }

    func handlePhysicsSimulate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try PhysicsArguments(args, tool: "physics_simulate"), snapshot = await host.readSnapshot()
        let command: DocumentCommand
        switch try requireString("action", in: args) {
        case "status": return .json(sceneReport(snapshot))
        case "remove":
            guard snapshot.physics?.result != nil else { throw PhysicsArguments.fail("There is no physics result to remove.") }
            command = .setPhysicsResult(nil)
        case "run":
            do {
                let clip = try input.text("sourceClip").map { try PhysicsService.sourceClip($0, in: snapshot) }
                command = .setPhysicsResult(try await physics.simulate(snapshot, sourceClipID: clip))
            } catch let error as PhysicsRefusal {
                throw MCPToolError(code: "PHYSICS_PROBLEM", message: error.localizedDescription,
                    suggestedAction: "Fix the named objects with object_physics or physics_joint, then run again.",
                    diagnostics: error.problems.map { .init(code: "physics.problem", severity: .error, message: $0.text(in: snapshot), targetEntity: $0.objectID?.uuidString) })
            } catch is CancellationError {
                throw PhysicsArguments.fail("The run was cancelled. Nothing changed.", code: "CANCELLED")
            } catch let error as SimulationCacheError {
                throw PhysicsArguments.fail(error.localizedDescription, code: "PHYSICS_FAILED")
            }
            // Solving takes a while. A result made from an older document must not land on newer work.
            let now = await host.readSnapshot()
            guard now.revision == snapshot.revision, now.documentID == snapshot.documentID else {
                throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed during the run. Nothing was applied. Run it again.")
            }
        default: throw PhysicsArguments.fail("Use run, remove or status.", code: "INVALID_ACTION")
        }
        return .json(sceneReport(try await host.applyCommand(command, label: command.undoLabel).snapshot))
    }

    private static func problemList(_ problems: [PhysicsProblem], in snapshot: DocumentSnapshot) -> JSONValue {
        .array(problems.map { problem in
            var entry: [String: JSONValue] = ["message": .string(problem.message), "blocksRun": .bool(!problem.isWarning)]
            if let id = problem.objectID {
                entry["objectID"] = .string(id.uuidString)
                entry["object"] = .string(snapshot.objects[id]?.name ?? "")
            }
            return .object(entry)
        })
    }

    private func sceneReport(_ snapshot: DocumentSnapshot) -> JSONValue {
        let world = snapshot.physics?.world ?? PhysicsWorld()
        let active = snapshot.objects.values.compactMap(\.physics).filter(\.isEnabled)
        var report: [String: JSONValue] = [
            "revision": .int(Int64(snapshot.revision)), "status": .string(physics.status(snapshot).code),
            "gravity": .from(world.gravity), "wind": .from(world.wind), "floorHeight": world.groundHeight.map { .double($0) } ?? .null,
            "startFrame": .int(Int64(world.startFrame)), "endFrame": .int(Int64(world.endFrame)),
            "substeps": .int(Int64(world.substeps)), "iterations": .int(Int64(world.iterations)), "timeScale": .double(world.timeScale),
            "objects": .object(Dictionary(uniqueKeysWithValues: ObjectPhysics.Kind.allCases.map { kind in
                (kind.rawValue, .int(Int64(active.count { $0.kind == kind })))
            })),
            "joints": .int(Int64(snapshot.physics?.joints.count ?? 0)),
            "problems": Self.problemList(physics.problems(snapshot), in: snapshot),
            "result": .null
        ]
        if let result = snapshot.physics?.result, let clip = snapshot.clips[result.clipID] {
            var entry: [String: JSONValue] = [
                "clipID": .string(clip.id.uuidString), "clip": .string(clip.name), "fps": .int(Int64(clip.fps)),
                "startFrame": .int(Int64(clip.startFrame)), "endFrame": .int(Int64(clip.endFrame)), "tracks": .int(Int64(clip.tracks.count)),
                "deformedObjects": .array(snapshot.objectOrder.filter { snapshot.meshMotions[$0] != nil }.compactMap { snapshot.objects[$0].map { .string($0.name) } }),
                "isActiveClip": .bool(snapshot.renderSettings.activeClipID == clip.id)]
            if let source = result.sourceClipID.flatMap({ snapshot.clips[$0] }) { entry["sourceClip"] = .string(source.name) }
            report["result"] = .object(entry)
        }
        return .object(report)
    }
}

// MARK: - Reading arguments

enum PhysicsQuality: String, CaseIterable {
    case draft, normal, high, best
    var steps: Int {
        switch self {
        case .draft: 4
        case .normal: 8
        case .high: 16
        case .best: 32
        }
    }
}

private extension Double {
    /// Whole turns come out exact, so that 180 degrees is not a hair more than half a turn.
    var physicsRadians: Double { self / 180 * .pi }
    /// Rounded far below anything visible, so that 45 comes back as 45.
    var physicsDegrees: Double {
        let degrees = self / .pi * 180
        return abs(degrees) < 1e6 ? (degrees * 1e9).rounded() / 1e9 : degrees
    }
}

private extension PhysicsJoint.Kind {
    var turns: Bool { self == .hinge || self == .ball }
    var hasLowerLimit: Bool { [.hinge, .slider, .distance].contains(self) }
    var hasUpperLimit: Bool { hasLowerLimit || self == .ball }
    var hasMotor: Bool { self == .hinge || self == .slider }
    var hasTwoPoints: Bool { self == .spring || self == .distance }
}

/// Checked access to the arguments of one physics tool. A misspelled or badly typed field is an error, never ignored.
struct PhysicsArguments {
    let args: [String: JSONValue]
    private var code = "INVALID_PHYSICS"

    static func fail(_ message: String, code: String = "INVALID_PHYSICS") -> MCPToolError { MCPToolError(code: code, message: message) }

    /// For fields inside a list, whose names were checked already.
    init(unchecked args: [String: JSONValue], code: String) {
        self.args = args
        self.code = code
    }

    init(_ args: [String: JSONValue], tool: String, schemas: [MCPToolSchema] = MCPToolRegistry.physicsSchemas, code: String = "INVALID_PHYSICS") throws {
        self.args = args
        self.code = code
        let known = schemas.first { $0.name == tool }?.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        if let stray = args.keys.sorted().first(where: { known[$0] == nil }) {
            throw Self.fail("\(tool) has no field '\(stray)'. Its fields are \(known.keys.sorted().joined(separator: ", ")).", code: code)
        }
    }

    func has(_ key: String) -> Bool { args[key] != nil }
    func isNull(_ key: String) -> Bool { args[key] == .null }

    private func read<T>(_ key: String, _ what: String, _ get: (JSONValue) -> T?) throws -> T? {
        guard let raw = args[key] else { return nil }
        guard let value = get(raw) else { throw Self.fail("Give '\(key)' as \(what).", code: code) }
        return value
    }

    func number(_ key: String) throws -> Double? { try read(key, "a number", \.doubleValue) }
    func whole(_ key: String) throws -> Int? { try read(key, "a whole number", \.intValue) }
    func flag(_ key: String) throws -> Bool? { try read(key, "true or false", \.boolValue) }
    func text(_ key: String) throws -> String? {
        if isNull(key) { return nil }
        return try read(key, "text") { $0.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
    }
    func vector(_ key: String) throws -> SIMD3<Double>? { try read(key, "[x, y, z]") { $0.vec3Value.flatMap { $0.isFinite ? $0 : nil } } }
    func texts(_ key: String) throws -> [String]? {
        try read(key, "a list of names") { raw in
            guard let list = raw.arrayValue else { return nil }
            let names = list.compactMap(\.stringValue)
            return names.count == list.count ? names : nil
        }
    }
    func identifiers(_ key: String) throws -> [UInt64] {
        try read(key, "a list of vertex IDs") { raw in
            guard let list = raw.arrayValue else { return nil }
            let ids = list.compactMap(\.uint64Value)
            return ids.count == list.count ? Set(ids).sorted() : nil
        } ?? []
    }
    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
        try read(key, "one of \(T.allCases.map(\.rawValue).joined(separator: ", "))") { $0.stringValue.flatMap(T.init) }
    }
    /// The new value, nothing for null, or the present value when the field is not there.
    func clearable(_ key: String, _ now: Double?) throws -> Double? {
        if isNull(key) { return nil }
        return try number(key) ?? now
    }

    func physics(from current: ObjectPhysics?) throws -> ObjectPhysics {
        var v = current ?? ObjectPhysics()
        if let kind = try choice("kind", ObjectPhysics.Kind.self), kind != v.kind || current == nil {
            v.kind = kind
            // The exact surface is for obstacles only, and firm cotton is not what a new soft body should feel like.
            if kind != .obstacle, v.shape == .mesh { v.shape = .automatic }
            if kind == .soft, v.fabric == PhysicsFabric() { v.fabric = v.fabric.applying(.jelly) }
        }
        v.isEnabled = try flag("enabled") ?? v.isEnabled
        v.shape = try choice("shape", ObjectPhysics.Shape.self) ?? v.shape
        v.mass = try number("mass") ?? v.mass
        v.friction = try number("friction") ?? v.friction
        v.bounce = try number("bounce") ?? v.bounce
        v.linearDamping = try number("linearDamping") ?? v.linearDamping
        v.angularDamping = try number("angularDamping") ?? v.angularDamping
        v.velocity = try vector("velocity") ?? v.velocity
        if let spin = try vector("angularVelocity") { v.angularVelocity = SIMD3(spin.x.physicsRadians, spin.y.physicsRadians, spin.z.physicsRadians) }
        v.startsAsleep = try flag("startsAsleep") ?? v.startsAsleep
        v.releaseFrame = isNull("releaseFrame") ? nil : try whole("releaseFrame") ?? v.releaseFrame
        if let groups = try read("groups", "a list of whole numbers from 1 to 32", { raw -> UInt32? in
            guard let list = raw.arrayValue else { return nil }
            var bits: UInt32 = 0
            for item in list {
                guard let group = item.intValue, (1...32).contains(group) else { return nil }
                bits |= 1 << UInt32(group - 1)
            }
            return bits
        }) { v.collisionGroups = groups }
        if let preset = try choice("fabric", PhysicsFabric.Preset.self) { v.fabric = v.fabric.applying(preset) }
        v.fabric.stretch = try number("stretch") ?? v.fabric.stretch
        v.fabric.shear = try number("shear") ?? v.fabric.shear
        v.fabric.bend = try number("bend") ?? v.fabric.bend
        v.fabric.damping = try number("fabricDamping") ?? v.fabric.damping
        v.fabric.thickness = try number("thickness") ?? v.fabric.thickness
        v.fabric.selfCollision = try flag("selfCollision") ?? v.fabric.selfCollision
        v.fabric.airDrag = try number("airDrag") ?? v.fabric.airDrag
        v.fabric.volume = try number("volume") ?? v.fabric.volume
        return v
    }

    /// Everything about a joint but its kind, objects and place.
    func apply(to joint: inout PhysicsJoint) throws {
        let kind = joint.kind
        for (key, fits) in [("lowerLimit", kind.hasLowerLimit), ("upperLimit", kind.hasUpperLimit), ("motorSpeed", kind.hasMotor),
                            ("motorStrength", kind.hasMotor), ("springStiffness", kind == .spring), ("springDamping", kind == .spring),
                            ("secondPosition", kind.hasTwoPoints)]
        where has(key) && !isNull(key) && !fits { throw Self.fail("A \(kind.rawValue) joint has no \(key).") }
        func measure(_ key: String, _ now: Double?) throws -> Double? {
            guard has(key) else { return now }
            return try clearable(key, now).map { kind.turns ? $0.physicsRadians : $0 }
        }
        if let name = try text("name") { joint.name = name }
        joint.lowerLimit = try measure("lowerLimit", joint.lowerLimit)
        joint.upperLimit = try measure("upperLimit", joint.upperLimit)
        joint.motorSpeed = try measure("motorSpeed", joint.motorSpeed)
        joint.motorStrength = try number("motorStrength") ?? joint.motorStrength
        joint.springStiffness = try number("springStiffness") ?? joint.springStiffness
        joint.springDamping = try number("springDamping") ?? joint.springDamping
        joint.breakForce = try clearable("breakForce", joint.breakForce)
        joint.connectedCollide = try flag("connectedCollide") ?? joint.connectedCollide
        joint.isEnabled = try flag("enabled") ?? joint.isEnabled
    }
}

// MARK: - Places

/// Where everything stands when a run starts: at the first physics frame of the clip that physics starts from.
private struct PhysicsPlaces {
    let snapshot: DocumentSnapshot
    let matrices: [ObjectID: simd_double4x4]
    private let frame: Int

    init(_ document: DocumentSnapshot) throws {
        var scene = document
        // While a result plays, its own clip is active and the objects are no longer where the run starts.
        if let result = document.physics?.result, result.clipID == document.renderSettings.activeClipID { scene.renderSettings.activeClipID = result.sourceClipID }
        snapshot = scene
        frame = document.physics?.world.startFrame ?? 0
        let posed = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: frame)
        guard !posed.hasErrors else {
            throw MCPToolError(code: "POSE_EVALUATION_FAILED", message: posed.diagnostics.map(\.message).joined(separator: " "), suggestedAction: "Fix the active clip.")
        }
        matrices = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: posed.pose)
    }

    private func matrix(_ id: ObjectID) throws -> simd_double4x4 {
        guard let matrix = matrices[id] else { throw PolyCoreError.objectNotFound(id) }
        return matrix
    }

    private func rotation(_ id: ObjectID) throws -> Quatd {
        do { return try Transform.decompose(matrix: matrix(id)).rotation } catch {
            throw PhysicsArguments.fail("‘\(snapshot.objects[id]?.name ?? "")’ is skewed or flattened by its scale or its parents. Apply its transform before you add a joint.")
        }
    }

    func frame(of joint: PhysicsJoint) throws -> (position: SIMD3<Double>, rotation: Quatd) {
        (try matrix(joint.first).transformPoint(joint.position), try rotation(joint.first) * joint.rotation)
    }

    /// Writes a world frame into the first object's space. Without an axis the world rotation stays as given.
    func place(_ joint: inout PhysicsJoint, position: SIMD3<Double>, axis: SIMD3<Double>?, rotation current: Quatd = .identity) throws {
        let own = try rotation(joint.first)
        var world = current
        if let axis {
            guard let unit = axis.normalized() else { throw PhysicsArguments.fail("The joint axis needs a direction.") }
            // The shortest turn from the present axis keeps the rest of the frame steady.
            let now = current.rotate([1, 0, 0]), cross = simd_cross(now, unit), dot = simd_dot(now, unit)
            let turn = simd_length(cross) > 1e-12 ? Quatd(axis: cross, angleRadians: atan2(simd_length(cross), dot))
                : dot > 0 ? .identity : Quatd(axis: current.rotate([0, 1, 0]), angleRadians: .pi)
            world = turn * current
        }
        joint.position = try matrix(joint.first).inverse.transformPoint(position)
        joint.rotation = (own.inverse * world).normalized() ?? .identity
    }

    func secondPoint(of joint: PhysicsJoint) throws -> SIMD3<Double>? {
        guard let point = joint.secondPosition, let second = joint.second else { return joint.secondPosition }
        return try matrix(second).transformPoint(point)
    }

    /// Reads the second attachment from the world into the second object's space. It stays as it is when not passed.
    func placeSecond(_ joint: inout PhysicsJoint, _ input: PhysicsArguments) throws {
        guard input.has("secondPosition") else { return }
        joint.secondPosition = nil
        if input.isNull("secondPosition") { return }
        guard let point = try input.vector("secondPosition") else { return }
        joint.secondPosition = try joint.second.map { try matrix($0).inverse.transformPoint(point) } ?? point
    }

    /// Where a joint goes without a given position. One that spans a distance starts at the first object's center.
    func start(of joint: PhysicsJoint, evaluator: SceneEvaluator) throws -> SIMD3<Double> {
        guard joint.kind.hasTwoPoints else { return try meeting(joint.first, joint.second, evaluator: evaluator) }
        let box = try bounds(joint.first, evaluator)
        guard box.isValid else { throw PhysicsArguments.fail("An object without any surface cannot place the joint. Give a position.") }
        return box.center
    }

    private func bounds(_ id: ObjectID, _ evaluator: SceneEvaluator) throws -> BoundingBox3d {
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID, frame: frame, quality: .full)
        let shown = packet.instances.filter { $0.objectID == id }.reduce(BoundingBox3d.empty) { $0.union($1.worldBounds) }
        if shown.isValid { return shown }
        // Hidden objects take part in physics but are not drawn.
        let world = try matrix(id), mesh = snapshot.objects[id]?.kind.meshData.flatMap { snapshot.meshes[$0.meshID] }
        return BoundingBox3d(points: mesh?.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) } ?? [])
    }

    /// The middle of the box that two objects share, or of the gap between them.
    func meeting(_ first: ObjectID, _ second: ObjectID?, evaluator: SceneEvaluator) throws -> SIMD3<Double> {
        guard let second else { return try matrix(first).transformPoint(.zero) }
        let a = try bounds(first, evaluator), b = try bounds(second, evaluator)
        guard a.isValid, b.isValid else { throw PhysicsArguments.fail("An object without any surface cannot place the joint. Give a position.") }
        return (simd_max(a.min, b.min) + simd_min(a.max, b.max)) / 2
    }

    func axis(for joint: PhysicsJoint, evaluator: SceneEvaluator) throws -> SIMD3<Double> {
        let up = SIMD3<Double>(0, 1, 0)
        guard let second = joint.second else { return joint.kind == .slider ? up : joint.kind == .hinge ? up : -up }
        let between = (try bounds(second, evaluator).center - bounds(joint.first, evaluator).center).normalized()
        guard joint.kind == .hinge else { return between ?? up }
        return abs(between?.y ?? 0) > 0.7 ? [1, 0, 0] : up
    }
}

/// Points of a mesh by where they are.
enum PhysicsPinRule: String, CaseIterable {
    case none, top, bottom, left, right, front, back, topCorners, corners, openEdges

    func vertices(of mesh: MeshHandle, named name: String, world: simd_double4x4) throws -> [UInt64] {
        let points = mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
        let chosen: [Int]
        switch self {
        case .none: return []
        case .top: chosen = try side([0, 1, 0], points, name)
        case .bottom: chosen = try side([0, -1, 0], points, name)
        case .left: chosen = try side([-1, 0, 0], points, name)
        case .right: chosen = try side([1, 0, 0], points, name)
        case .front: chosen = try side([0, 0, 1], points, name)
        case .back: chosen = try side([0, 0, -1], points, name)
        case .topCorners:
            let edge = try side([0, 1, 0], points, name)
            let middle = edge.reduce(SIMD3<Double>.zero) { $0 + points[$1] } / Double(edge.count)
            let first = Self.farthest(from: middle, edge, points)
            chosen = [first, Self.farthest(from: points[first], edge, points)]
        case .corners:
            // Measured along the object's own axes, so that a turned sheet has the same corners.
            let scale = SIMD3(simd_length(world.columns.0), simd_length(world.columns.1), simd_length(world.columns.2))
            let own = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * scale }, box = BoundingBox3d(points: own)
            guard box.isValid else { throw Self.fail(name, "has no points to pin.") }
            let axes = [0, 1, 2].sorted { box.extents[$0] > box.extents[$1] }.prefix(2)
            chosen = (0..<4).map { corner in
                var goal = SIMD2<Double>.zero
                for (bit, axis) in axes.enumerated() { goal[bit] = corner >> bit & 1 == 0 ? box.min[axis] : box.max[axis] }
                func distance(_ index: Int) -> Double { simd_distance_squared(SIMD2(own[index][axes[0]], own[index][axes[1]]), goal) }
                return own.indices.reduce(0) { distance($1) < distance($0) ? $1 : $0 }
            }
        case .openEdges:
            struct Edge: Hashable { let a, b: UInt64 }
            var uses = [Edge: Int]()
            let corners = mesh.corners
            for face in mesh.faces {
                let start = Int(face.cornerStart), count = Int(face.cornerCount)
                for i in 0..<count {
                    let a = corners[start + i].vertexID, b = corners[start + (i + 1) % count].vertexID
                    uses[Edge(a: min(a, b), b: max(a, b)), default: 0] += 1
                }
            }
            let ids = Set(uses.filter { $0.value == 1 }.flatMap { [$0.key.a, $0.key.b] })
            guard !ids.isEmpty else { throw Self.fail(name, "is closed and has no open edge. Choose another rule.") }
            return ids.sorted()
        }
        return Set(chosen.map { mesh.vertices[$0].id }).sorted()
    }

    private static func fail(_ name: String, _ message: String) -> MCPToolError {
        MCPToolError(code: "INVALID_PINS", message: "‘\(name)’ " + message)
    }

    private static func farthest(from point: SIMD3<Double>, _ candidates: [Int], _ points: [SIMD3<Double>]) -> Int {
        candidates.reduce(candidates[0]) { simd_distance_squared(points[$1], point) > simd_distance_squared(points[$0], point) ? $1 : $0 }
    }

    private func side(_ direction: SIMD3<Double>, _ points: [SIMD3<Double>], _ name: String) throws -> [Int] {
        let box = BoundingBox3d(points: points), heights = points.map { simd_dot($0, direction) }
        guard box.isValid, let low = heights.min(), let high = heights.max() else { throw Self.fail(name, "has no points to pin.") }
        guard high - low > 1e-6 * box.diagonal else {
            throw Self.fail(name, "is flat in that direction, so every point would be pinned. Choose another side or corners.")
        }
        return heights.indices.filter { heights[$0] >= high - (high - low) * 1e-3 }
    }
}
