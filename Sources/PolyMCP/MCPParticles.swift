import Foundation
import PolyCore
import PolyEvaluation
import simd

// Lengths are metres and angles degrees in these tools. The document keeps radians.

extension MCPToolRegistry {
    static let effectSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func varied(_ key: String, _ text: String) -> [String: JSONValue] {
            [key: S.number(text), "\(key)Variation": S.number("How much \(key) differs between particles, 0 to 1.")]
        }
        func clearable(_ text: String) -> JSONValue { .object(["type": .array([.string("number"), .string("null")]), "description": .string(text)]) }
        func names(_ text: String) -> JSONValue { S.array(items: .object(["type": .string("string")]), description: text) }
        var particles: [String: JSONValue] = [
            "action": S.string("Operation", enumValues: ["add", "apply", "remove", "inspect", "solve"]),
            "name": S.string("add: name of the new object. By default the starter."),
            "position": S.vec3("add: world position of the new object. By default just above the ground, and snow high up."),
            "objects": names("Mesh object names or UUIDs. Required for apply, remove and solve."),
            "starter": S.string("Settings that look right at once, scaled to each object. Other fields change them further.", enumValues: ParticleStarter.allCases.map(\.rawValue)),
            "enabled": S.boolean("False keeps the settings and makes no particles."),
            "showEmitter": S.boolean("Draw the emitting mesh as well."),
            "origin": S.string("faces: anywhere on the surface. points: at the vertices. volume: inside, needs a closed mesh.", enumValues: ParticleEmitter.Origin.allCases.map(\.rawValue)),
            "look": S.string("ball: round balls in the emitter's first material. Or use lookObjects or lookCollection.", enumValues: ["ball"]),
            "lookObjects": names("Mesh objects that the particles are copies of, 1 to 64."),
            "lookCollection": S.string("Name or UUID of a collection whose meshes the particles are copies of."),
            "startFrame": S.integer("First frame in which particles are born. May lie before the clip, to have some in the air already."),
            "endFrame": S.integer("Last frame in which particles are born."),
            "rate": S.number("Particles per second."),
            "burst": S.integer("Particles born at once at the start of the first frame."),
            "spreadDegrees": S.number("0 leaves straight out of the surface, 180 in every direction."),
            "inherit": S.number("How much of the emitter's own motion particles keep."),
            "gravity": S.number("Share of the scene's gravity. Negative rises."),
            "drag": S.number("How quickly particles take on the speed of the air, per second. At 0 wind does not move them."),
            "hit": S.string("What happens at physics obstacles, falling bodies and the floor.", enumValues: ParticleEmitter.Hit.allCases.map(\.rawValue)),
            "bounce": S.number("Speed kept by a bounce, 0 to 1."),
            "friction": S.number("0 to 10."),
            "sizeOverLife": S.array(items: .object(["type": .string("array"), "items": .object(["type": .string("number")]), "minItems": .int(2), "maxItems": .int(2)]),
                                    description: "[life, factor] pairs in ascending order. Life runs from 0 to 1. Empty keeps the size."),
            "colorOverLife": S.array(items: .object(["type": .string("array"), "items": .object(["type": .string("number")]), "minItems": .int(4), "maxItems": .int(5)]),
                                     description: "[life, red, green, blue, alpha] in ascending order, linear color from 0 to 1. Alpha may be left out. Empty keeps the material."),
            "seed": S.integer("Another seed gives another pattern."),
            "substeps": S.integer("Steps per frame, 1 to 64."),
            "frame": S.integer("solve: the frame to solve up to. Default: the last frame in which particles are born.")
        ]
        for (key, text) in [("speed", "Meters per second along the surface normal."), ("life", "Seconds."), ("size", "Meters across."),
                            ("turn", "Degrees per second about an axis of each particle's own.")] {
            particles.merge(varied(key, text)) { a, _ in a }
        }
        return [
            MCPToolSchema(name: "object_particles",
                description: "Particles that mesh objects give off, which react to forces, wind, obstacles and falling bodies. add makes a small object that already gives off the particles of a starter. apply starts from each object's present settings, or from a starter, and changes only what you pass. remove takes them out. inspect reports settings, by default for every emitter. solve works them out up to a frame and reports how many are alive, without changing the document. Several objects change in one undo step. Forces come from force_field.",
                inputSchema: S.object(properties: particles, required: ["action"])),
            MCPToolSchema(name: "force_field",
                description: "Forces that move particles, falling bodies, cloth and soft bodies. wind blows one way. vortex spins the air about its axis. attraction pulls toward it, or pushes away with a negative strength. turbulence swirls. Each force is an empty object, so move or turn it with the ordinary object tools. add, update, remove or list. update changes only what you pass, and with a kind it also turns a plain empty object into a force.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["add", "update", "remove", "list"]),
                    "force": S.string("Name or UUID of the force object. Required for update and remove."),
                    "name": S.string("add: name of the new object. By default the kind."),
                    "kind": S.string("Required for add.", enumValues: ForceField.Kind.allCases.map(\.rawValue)),
                    "position": S.vec3("add: world position. Default [0, 1, 0]."),
                    "near": S.string("add: name or UUID of a mesh object to place the force beside, instead of position. Wind then blows toward it along +X."),
                    "keepObject": S.boolean("remove: true leaves a plain empty object. Default false."),
                    "direction": S.vec3("add: the way wind blows, or the axis that a vortex turns about, counterclockwise seen from its tip. By default wind blows along -Z and a vortex stands upright."),
                    "strength": S.number("Meters per second of moving air. For attraction, meters per second squared."),
                    "radius": clearable("Meters. Nothing is felt further away. null or 0 has no end."),
                    "falloff": S.number("How it fades toward the radius, 0 to 10. 0 is even all the way."),
                    "swirlSize": S.number("Turbulence: meters across one swirl."),
                    "seed": S.integer("Turbulence: another seed gives other swirls."),
                    "affects": S.array(items: S.string("Target", enumValues: ForceField.Target.allCases.map(\.rawValue)), description: "What it moves. Default all of them.")
                ], required: ["action"])),
            MCPToolSchema(name: "object_shatter",
                description: "Break a closed mesh object into solid pieces that are ready for physics_simulate. run adds the pieces, hides the original and selects the pieces, in one undo step. strength changes how firmly the pieces of a shattered object hold together. mass changes what all pieces weigh together. restore puts them back together: it deletes the pieces and brings the original back as it was, in one undo step. select selects the pieces. inspect lists the shattered objects. Without a strength, run picks one with which the object can stand. When a strength is too low to carry the object's own weight, the reply has a warning, and neededStrength with a strength that is enough. On failure nothing changes.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["run", "strength", "mass", "restore", "select", "inspect"]),
                    "object": S.string("Name or UUID. For run the mesh to break. For strength, mass, restore and select one of the pieces, or the hidden original."),
                    "pieces": S.integer("2 to 500. Default 20."),
                    "seed": S.integer("Another seed breaks along other lines."),
                    "focus": S.vec3("World position that gets the smallest pieces. By default they are all about the same size."),
                    "focusStrength": S.number("0 is even, 1 puts most pieces at the focus. Default 0.7."),
                    "insideMaterial": S.string("Material name or UUID for the broken faces. By default a new one."),
                    "hold": S.boolean("Pieces stay together until something hits them or a strong force breaks them apart. Default true."),
                    "strength": S.number("How much pull holds, in newtons per square meter. 10000 is like dry sand, 100000 (the default, or more if the object needs more to stand) breaks when it lands, 1000000 is like weak mortar, and 100000000 hardly breaks at all. It is adjusted to the size of the object, so that the same number feels the same on a cup and on a statue."),
                    "mass": S.number("Kilograms of all pieces together. By default the mass of the object, or its volume times 2400 kg per cubic meter when that is the usual 1 kg or it has no physics. A heavier object does not break sooner, because its bonds grow along.")
                ], required: ["action"]))
        ]
    }()

    // MARK: Particles

    func handleObjectParticles(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try EffectArguments(args, tool: "object_particles"), snapshot = await host.readSnapshot()
        let action = try input.action(["add", "apply", "remove", "inspect", "solve"])
        if action != "add", let stray = ["name", "position"].first(where: input.has) { throw EffectArguments.fail("'\(stray)' is for add.") }
        var targets = [ObjectID]()
        for name in try input.texts("objects") ?? [] {
            let id = try resolveMeshObject(name, in: snapshot).0.id
            if !targets.contains(id) { targets.append(id) }
        }
        if action == "inspect" {
            return .json(particleReport(targets.isEmpty ? snapshot.objectOrder.filter { snapshot.objects[$0]?.particles != nil } : targets, in: snapshot))
        }
        let clip = snapshot.shownClip, (frames, fps) = snapshot.effectFrames
        if action == "add" {
            guard !input.has("objects") else { throw EffectArguments.fail("add makes a new object. Use apply for objects that exist.") }
            guard let starter = try input.choice("starter", ParticleStarter.self) else { throw EffectArguments.fail("Give the 'starter' to add.", code: "MISSING_PARAM") }
            let base = starter.rawValue.capitalized, name = Self.freeName(try input.text("name") ?? base, in: snapshot)
            var (object, mesh) = EffectPlacement.emitter(starter, name: name, in: snapshot, frames: frames, fps: fps)
            if let position = try input.vector("position") { object.transform.translation = position }
            if let emitter = object.particles {
                object.particles = try applying(input, to: emitter, in: snapshot)
            }
            return .json(particleReport([object.id], in: try await host.applyCommand(.addObject(object: object, mesh: mesh, meshName: "\(name)Mesh"), label: "Add \(base)").snapshot))
        }
        guard !targets.isEmpty else { throw EffectArguments.fail("Name at least one mesh object in 'objects'.", code: "MISSING_PARAM") }
        if action == "solve" { return .json(try await solve(targets, frame: input.whole("frame"), clip: clip, in: snapshot)) }

        var settings = [ObjectID: ParticleEmitter?]()
        if action == "remove" {
            for id in targets where snapshot.objects[id]?.particles != nil { settings.updateValue(nil, forKey: id) }
            guard !settings.isEmpty else { throw EffectArguments.fail("These objects give off no particles.") }
        } else {
            let starter = try input.choice("starter", ParticleStarter.self)
            for id in targets { settings[id] = try applying(input, to: snapshot.particles(of: id, starter: starter), in: snapshot) }
        }
        let command = DocumentCommand.setParticles(settings: settings)
        return .json(particleReport(targets, in: try await host.applyCommand(command, label: command.undoLabel).snapshot))
    }

    private static func freeName(_ base: String, in snapshot: DocumentSnapshot) -> String {
        PolyCore.freeName(base, among: snapshot.objects.values.lazy.map(\.name))
    }

    /// The particles with the settings of the call. Names are looked up in the project.
    private func applying(_ input: EffectArguments, to particles: ParticleEmitter, in snapshot: DocumentSnapshot) throws -> ParticleEmitter {
        try input.checked {
            try particles.applying(input, object: { try resolveMeshObject($0, in: snapshot).0.id }, collection: { name in
                if let id = CollectionID(uuidString: name), snapshot.collections[id] != nil { return id }
                let found = snapshot.collections.values.filter { $0.name == name }
                guard found.count == 1 else {
                    throw EffectArguments.fail(found.isEmpty ? "There is no collection named '\(name)'." : "Several collections are named '\(name)'. Use a UUID.", code: "NOT_FOUND")
                }
                return found[0].id
            })
        }
    }

    private func solve(_ targets: [ObjectID], frame: Int?, clip: AnimationClip?, in snapshot: DocumentSnapshot) async throws -> JSONValue {
        var results = [JSONValue]()
        for id in targets {
            guard let object = snapshot.objects[id], let emitter = object.particles, emitter.isEnabled else {
                throw EffectArguments.fail("‘\(snapshot.objects[id]?.name ?? "The object")’ gives off no particles. Use apply first.")
            }
            let frame = frame ?? emitter.endFrame
            guard (-1_000_000...2_000_000).contains(frame) else { throw EffectArguments.fail("The frame must be from -1,000,000 to 2,000,000.") }
            do {
                let tick = (clip ?? AnimationClip(name: "Frames", fps: 24)).tick(atFrame: frame)
                let solved = try await effects.frame(of: id, in: snapshot, clip: clip?.id, tick: tick)
                results.append(.object(["object": .string(object.name), "objectID": .string(id.uuidString), "frame": .int(Int64(frame)), "alive": .int(Int64(solved.count))]))
            } catch is CancellationError {
                throw EffectArguments.fail("Solving was cancelled. Nothing changed.", code: "CANCELLED")
            } catch { throw EffectArguments.fail("‘\(object.name)’: \(error.localizedDescription)", code: "PARTICLES_FAILED") }
        }
        return .object(["revision": .int(Int64(snapshot.revision)), "solved": .array(results)])
    }

    private func particleReport(_ ids: [ObjectID], in snapshot: DocumentSnapshot) -> JSONValue {
        let shown = snapshot.shownFrames
        return .object(["revision": .int(Int64(snapshot.revision)),
                        "timeline": .object(["startFrame": .int(Int64(shown.lowerBound)), "endFrame": .int(Int64(shown.upperBound))]), "objects": .array(ids.map { id in
            var entry: [String: JSONValue] = ["name": .string(snapshot.objects[id]?.name ?? ""), "objectID": .string(id.uuidString), "particles": .null]
            entry["note"] = snapshot.timelineNote(particles: id).map { .string($0) }
            guard let p = snapshot.objects[id]?.particles else { return .object(entry) }
            var look: [String: JSONValue]
            switch p.look {
            case .ball: look = ["look": .string("ball")]
            case .objects(let sources): look = ["lookObjects": .array(sources.map { .string(snapshot.objects[$0]?.name ?? $0.uuidString) })]
            case .collection(let source): look = ["lookCollection": .string(snapshot.collections[source]?.name ?? source.uuidString)]
            }
            look.merge([
                "enabled": .bool(p.isEnabled), "showEmitter": .bool(p.showsEmitter), "origin": .string(p.origin.rawValue),
                "startFrame": .int(Int64(p.startFrame)), "endFrame": .int(Int64(p.endFrame)), "rate": .double(p.rate), "burst": .int(Int64(p.burst)),
                "speed": .double(p.speed.value), "speedVariation": .double(p.speed.variation), "life": .double(p.life.value), "lifeVariation": .double(p.life.variation),
                "size": .double(p.size.value), "sizeVariation": .double(p.size.variation), "turn": .double(p.turn.value * 180 / .pi), "turnVariation": .double(p.turn.variation),
                "spreadDegrees": .double(p.spread * 180 / .pi), "inherit": .double(p.inherit), "gravity": .double(p.gravity), "drag": .double(p.drag),
                "hit": .string(p.hit.rawValue), "bounce": .double(p.bounce), "friction": .double(p.friction),
                "sizeOverLife": .array(p.sizeOverLife.map { .array([.double($0.x), .double($0.y)]) }),
                "colorOverLife": .array(p.colorOverLife.map { .array([.double($0.position)] + (0..<4).map { [c = $0.color] i in .double(c[i]) }) }),
                "seed": .int(Int64(clamping: p.seed)), "substeps": .int(Int64(p.substeps))
            ]) { a, _ in a }
            entry["particles"] = .object(look)
            return .object(entry)
        })])
    }

    // MARK: Forces

    func handleForceField(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try EffectArguments(args, tool: "force_field"), snapshot = await host.readSnapshot()
        let action = try input.action(["add", "update", "remove", "list"])
        if action == "list" { return .json(forceReport(snapshot.objectOrder.filter { snapshot.objects[$0]?.forceField != nil }, in: snapshot)) }
        if action != "add", let stray = ["name", "position", "direction", "near"].first(where: input.has) {
            throw EffectArguments.fail("'\(stray)' is for add. Move, turn or rename a force with the ordinary object tools.")
        }
        guard action == "remove" || !input.has("keepObject") else { throw EffectArguments.fail("'keepObject' is for remove.") }
        if action == "add" {
            guard let kind = try input.choice("kind", ForceField.Kind.self) else { throw EffectArguments.fail("Give the 'kind' of force to add.", code: "MISSING_PARAM") }
            let base = kind.rawValue.capitalized, name = Self.freeName(try input.text("name") ?? base, in: snapshot)
            var object: SceneObject
            if let near = try input.text("near") {
                guard !input.has("position") else { throw EffectArguments.fail("Use one of near and position.") }
                object = EffectPlacement.force(kind, name: name, near: try resolveMeshObject(near, in: snapshot).0.id, in: snapshot)
            } else {
                object = SceneObject(name: name, collectionID: snapshot.rootCollectionID, transform: Transform(translation: try input.vector("position") ?? [0, 1, 0]), kind: .empty)
            }
            var field = object.forceField ?? .starting(as: kind)
            field = try input.checked { try field.applying(input) }
            if let direction = try input.vector("direction") {
                guard kind == .wind || kind == .vortex else { throw EffectArguments.fail("Only wind and a vortex have a direction.") }
                guard simd_length(direction) > 1e-9 else { throw EffectArguments.fail("The direction must not be zero.") }
                object.transform.rotation = Self.turn(from: kind == .wind ? [0, 0, -1] : [0, 1, 0], to: simd_normalize(direction))
            }
            object.forceField = field
            return .json(forceReport([object.id], in: try await host.applyCommand(.addObject(object: object), label: "Add \(base)").snapshot))
        }
        let force = try resolveObject(try requireString("force", in: args), in: snapshot)
        let kind = try input.choice("kind", ForceField.Kind.self)
        var plain: ForceField?
        if action == "update", case .empty = force.kind { plain = kind.map { ForceField.starting(as: $0) } }
        guard var field = force.forceField ?? plain else {
            throw EffectArguments.fail("‘\(force.name)’ is not a force. Use list to see the forces, or update with a kind to turn a plain empty object into one.")
        }
        if action == "remove", try input.flag("keepObject") == true {
            return .json(forceReport([], in: try await host.applyCommand(.setForceField(settings: [force.id: nil]), label: "Remove Force").snapshot))
        }
        if action == "remove" {
            let command = DocumentCommand.deleteObjects(objectIDs: [force.id], keepChildren: true)
            return .json(forceReport([], in: try await host.applyCommand(command, label: "Remove Force").snapshot))
        }
        if let kind { field = field.changing(to: kind) }
        field = try input.checked { try field.applying(input) }
        let command = DocumentCommand.setForceField(settings: [force.id: field])
        return .json(forceReport([force.id], in: try await host.applyCommand(command, label: command.undoLabel).snapshot))
    }

    /// The shortest turn between two directions of length 1.
    static func turn(from a: SIMD3<Double>, to b: SIMD3<Double>) -> Quatd {
        let axis = simd_cross(a, b), sine = simd_length(axis), cosine = simd_dot(a, b)
        guard sine > 1e-9 else {
            // Opposite directions: half a turn about anything across them.
            return cosine > 0 ? .identity : Quatd(axis: simd_normalize(simd_cross(a, abs(a.x) < 0.9 ? [1, 0, 0] : [0, 1, 0])), angleRadians: .pi)
        }
        return Quatd(axis: axis / sine, angleRadians: atan2(sine, cosine))
    }

    private func forceReport(_ ids: [ObjectID], in snapshot: DocumentSnapshot) -> JSONValue {
        .object(["revision": .int(Int64(snapshot.revision)), "forces": .array(ids.compactMap { id in
            guard let object = snapshot.objects[id], let f = object.forceField else { return nil }
            let world = snapshot.worldMatrix(objectID: id)
            var entry: [String: JSONValue] = [
                "name": .string(object.name), "objectID": .string(id.uuidString), "kind": .string(f.kind.rawValue), "strength": .double(f.strength),
                "radius": f.radius.map { .double($0) } ?? .null, "falloff": .double(f.falloff), "affects": .array(f.affects.sorted().map { .string($0.rawValue) }),
                "position": .from(world.transformPoint(.zero))
            ]
            if f.kind == .turbulence { (entry["swirlSize"], entry["seed"]) = (.double(f.scale), .int(Int64(clamping: f.seed))) }
            let axis = f.kind == .wind ? -world.columns.2 : world.columns.1, way = SIMD3(axis.x, axis.y, axis.z)
            if f.kind == .wind || f.kind == .vortex, simd_length(way) > 0 { entry["direction"] = .from(simd_normalize(way)) }
            return .object(entry)
        })])
    }

    // MARK: Shattering

    func handleObjectShatter(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try EffectArguments(args, tool: "object_shatter"), snapshot = await host.readSnapshot()
        let action = try input.action(["run", "strength", "mass", "restore", "select", "inspect"])
        if action == "inspect" { return .json(try await shatterReport(snapshot.shatterGroups, in: snapshot)) }
        let object = try resolveObject(try requireString("object", in: args), in: snapshot)
        if action != "run" {
            // An original can be shattered more than once. The last time is the one in sight.
            guard let group = snapshot.shatterGroup(of: object.id) ?? snapshot.shatterGroups.last(where: { $0.original == object.id }) else {
                throw EffectArguments.fail("‘\(object.name)’ is not held together with other pieces. Use run with hold first.")
            }
            if action == "select" {
                let pieces = group.pieces
                let report = try await shatterReport([group], in: snapshot)
                try await requireUnchanged(since: snapshot)
                await host.setSelection(SelectionState(selectedObjectIDs: pieces, activeObjectID: pieces.last))
                return .json(report)
            }
            if action == "restore" {
                guard let original = group.original.flatMap({ snapshot.objects[$0] }) else { throw EffectArguments.fail("The original object was deleted, so the pieces cannot be put back together.") }
                let label = "Put Back Together"
                let now = try await host.applyCommand(.batch(commands: group.puttingBack(original, in: snapshot), label: label), label: label).snapshot
                let gone = group.before?.insideMaterial.flatMap { now.materials[$0] == nil ? snapshot.materials[$0]?.name : nil }
                return .json(.object([
                    "revision": .int(Int64(now.revision)), "original": .string(original.name), "objectID": .string(original.id.uuidString),
                    "removedPieces": .int(Int64(group.pieces.count)), "removedMaterial": gone.map { .string($0) } ?? .null
                ]))
            }
            let command: DocumentCommand
            if action == "mass" {
                guard let mass = try input.number("mass") else { throw EffectArguments.fail("Give the 'mass' in kilograms.", code: "MISSING_PARAM") }
                command = .setShatterMass(group: group.id, mass: mass)
            } else {
                guard let strength = try input.number("strength") else { throw EffectArguments.fail("Give the 'strength' in newtons per square meter.", code: "MISSING_PARAM") }
                command = .setShatterStrength(group: group.id, strength: strength)
            }
            // The trial can take longer than the agent's deadline. Finish it before changing the document.
            let trial = try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
            let report = try await shatterReport(trial.shatterGroups.filter { $0.id == group.id }, in: trial)
            let checked = DocumentCommand.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), command], label: command.undoLabel)
            let after = try await host.applyCommand(checked, label: command.undoLabel).snapshot
            return .json(.object(["revision": .int(Int64(after.revision)), "groups": report["groups"] ?? .array([])]))
        }
        let mesh = try resolveMeshObject(object.id.uuidString, in: snapshot).0
        let settings = try input.checked { try ShatterSettings(input) { try resolveMaterial($0, in: snapshot).id } }
        let result: ShatterResult
        do { result = try await effects.pieces(of: mesh.id, in: snapshot, settings: settings) } catch is CancellationError {
            throw EffectArguments.fail("Shattering was cancelled. Nothing changed.", code: "CANCELLED")
        } catch {
            throw MCPToolError(code: "SHATTER_FAILED", message: "‘\(mesh.name)’: \(error.localizedDescription)",
                               suggestedAction: "The mesh must be closed. Try mesh_auto_repair, or another number of pieces.")
        }
        var advice = [String: JSONValue]()
        if let group = result.group {
            if let known = result.footing {
                advice = Self.footingFields(known)
            } else {
                let trial = try DocumentReducer.apply(command: .shatter(result), to: snapshot, selection: .init()).get().snapshot
                advice = try await standing(group, in: trial)
            }
        }
        guard !Task.isCancelled else { throw EffectArguments.fail("Shattering was cancelled. Nothing changed.", code: "CANCELLED") }
        // Breaking takes a while. Pieces of an older document must not land on newer work.
        let now = await host.readSnapshot()
        guard now.revision == snapshot.revision, now.documentID == snapshot.documentID else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed while the object was breaking. Nothing was applied. Run it again.")
        }
        let label = DocumentCommand.shatter(result).undoLabel
        let command = DocumentCommand.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), .shatter(result)], label: label)
        let after = try await host.applyCommand(command, label: label).snapshot
        var reply: [String: JSONValue] = [
            "revision": .int(Int64(after.revision)), "original": .string(mesh.name), "held": .bool(result.group != nil),
            "mass": .double(result.pieces.reduce(0) { $0 + ($1.physics?.mass ?? 0) }),
            "pieces": .array(result.pieces.map { .object(["name": .string(after.objects[$0.id]?.name ?? $0.name), "objectID": .string($0.id.uuidString)]) })
        ]
        if let group = result.group {
            reply["strength"] = .double(group.strength)
            reply.merge(advice) { $1 }
        }
        return .json(.object(reply))
    }

    private func shatterReport(_ groups: [ShatterGroup], in snapshot: DocumentSnapshot) async throws -> JSONValue {
        var list = [JSONValue]()
        for group in groups {
            var item: [String: JSONValue] = [
                "original": group.original.flatMap { snapshot.objects[$0] }.map { .string($0.name) } ?? .null, "strength": .double(group.strength),
                "mass": .double(group.mass(in: snapshot)), "bonds": .int(Int64(group.bonds.count)),
                "pieces": .array(group.pieces.map { .string(snapshot.objects[$0]?.name ?? $0.uuidString) })
            ]
            item.merge(try await standing(group, in: snapshot)) { $1 }
            list.append(.object(item))
        }
        return .object(["revision": .int(Int64(snapshot.revision)), "groups": .array(list)])
    }

    /// A warning when the pieces cannot carry themselves, and a strength with which they can.
    private func standing(_ group: ShatterGroup, in snapshot: DocumentSnapshot) async throws -> [String: JSONValue] {
        let found = await effects.footing(of: group, in: snapshot)
        guard !Task.isCancelled else { throw EffectArguments.fail("The standing check was cancelled. Nothing changed.", code: "CANCELLED") }
        return Self.footingFields(found)
    }

    private static func footingFields(_ found: ShatterFooting?) -> [String: JSONValue] {
        guard let footing = found, let warning = footing.warning else { return [:] }
        var fields: [String: JSONValue] = ["warning": .string(warning)]
        if let enough = footing.enough { fields["neededStrength"] = .double(enough) }
        return fields
    }
}

/// Fields of the three tools, checked by name and type.
private struct EffectArguments: EffectSettingsSource {
    let args: [String: JSONValue]

    static func fail(_ message: String, code: String = "INVALID_EFFECT") -> MCPToolError { MCPToolError(code: code, message: message) }

    init(_ args: [String: JSONValue], tool: String) throws {
        self.args = args
        let known = MCPToolRegistry.effectSchemas.first { $0.name == tool }?.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        if let stray = args.keys.sorted().first(where: { known[$0] == nil }) {
            throw Self.fail("\(tool) has no field '\(stray)'. Its fields are \(known.keys.sorted().joined(separator: ", ")).")
        }
    }

    func has(_ key: String) -> Bool { args[key] != nil }
    func isNull(_ key: String) -> Bool { args[key] == .null }

    private func read<T>(_ key: String, _ what: String, _ get: (JSONValue) -> T?) throws -> T? {
        guard let raw = args[key] else { return nil }
        guard let value = get(raw) else { throw Self.fail("Give '\(key)' as \(what).") }
        return value
    }

    func action(_ all: [String]) throws -> String {
        guard let action = args["action"]?.stringValue, all.contains(action) else { throw Self.fail("Use \(all.joined(separator: ", ")) as the action.", code: "INVALID_ACTION") }
        return action
    }
    func number(_ key: String) throws -> Double? { try read(key, "a number") { $0.doubleValue.flatMap { $0.isFinite ? $0 : nil } } }
    func whole(_ key: String) throws -> Int? { try read(key, "a whole number", \.intValue) }
    func flag(_ key: String) throws -> Bool? { try read(key, "true or false", \.boolValue) }
    func text(_ key: String) throws -> String? { try read(key, "text") { $0.stringValue.flatMap { $0.isEmpty ? nil : $0 } } }
    func seed() throws -> UInt64? { try read("seed", "a whole number from 0", \.uint64Value) }
    func vector(_ key: String) throws -> SIMD3<Double>? { try read(key, "[x, y, z]") { $0.vec3Value.flatMap { $0.isFinite ? $0 : nil } } }
    func texts(_ key: String) throws -> [String]? {
        try read(key, "a list of names") { raw in
            guard let list = raw.arrayValue else { return nil }
            let names = list.compactMap(\.stringValue)
            return names.count == list.count ? names : nil
        }
    }
    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
        try read(key, "one of \(T.allCases.map(\.rawValue).joined(separator: ", "))") { $0.stringValue.flatMap(T.init) }
    }
    /// Rows of numbers, each of one of these lengths.
    func rows(_ key: String, _ lengths: ClosedRange<Int>, _ what: String) throws -> [[Double]]? {
        try read(key, "a list of lists, with \(what)") { raw in
            guard let list = raw.arrayValue else { return nil }
            let rows = list.compactMap { row -> [Double]? in
                guard let items = row.arrayValue, lengths.contains(items.count) else { return nil }
                let numbers = items.compactMap(\.doubleValue).filter(\.isFinite)
                return numbers.count == items.count ? numbers : nil
            }
            return rows.count == list.count ? rows : nil
        }
    }

    /// What the shared settings refuse, as an answer of the tool.
    func checked<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch let refusal as EffectRefusal { throw Self.fail(refusal.message) }
    }
}
