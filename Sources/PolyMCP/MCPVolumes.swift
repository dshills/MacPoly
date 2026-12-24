import Foundation
import PolyCore
import PolyEvaluation
import simd

// Smoke, fire and fog. Lengths are metres, frames are whole numbers and colors linear.

extension MCPToolRegistry {
    static let volumeSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func frame(_ text: String) -> JSONValue { .object(["type": .array([.string("integer"), .string("null")]), "description": .string(text)]) }
        let emitter = S.object(properties: [
            "object": S.string("Mesh object name or UUID."), "enabled": S.boolean("False leaves it out of the bake."),
            "smoke": S.number("Density added per second."), "heat": S.number("Heat added per second. Hot gas rises."),
            "fuel": S.number("Fuel added per second. Only fire burns it."), "speed": S.number("Meters per second away from the surface."),
            "inheritsMotion": S.number("Share of the object's own motion that the gas takes along, 0 to 1."),
            "startFrame": frame("First frame it emits. null has no limit."), "endFrame": frame("Last frame it emits. null has no limit.")
        ], required: ["object"])
        return [
            MCPToolSchema(name: "scene_volume",
                description: "Smoke, fire and fog in a box. add makes a new object. update changes only what you pass. remove deletes the object. inspect reports settings, bake status, size estimate and problems, by default for every volume. Fog shows at once. Smoke and fire need at least one mesh emitter and volume_bake. density, color, anisotropy, glow, temperature and flameDetail never need a new bake.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["add", "update", "remove", "inspect"]),
                    "object": S.string("Volume object name or UUID. Required for update and remove."),
                    "name": S.string("add: name of the new object. By default the kind, numbered when taken."),
                    "kind": S.string("Required for add. Changing it on update keeps the box, and between smoke and fire also the emitters, obstacles, frames and cells.",
                                     enumValues: SceneVolume.Kind.allCases.map(\.rawValue)),
                    "position": S.vec3("Middle of the box, relative to its parent. By default add stands the box on the ground at the origin."),
                    "size": S.vec3("Sides of the box in meters, each 0.1 to 100. Default [2, 3, 2]. A box that would hold too many cells gets fewer, unless you pass cells."),
                    "keep": S.array(items: S.string("Side", enumValues: GasSettings.Side.allCases.map(\.rawValue)),
                                    description: "update with size: sides that stay where they are, such as [bottom], as when a dot on the box is dragged. Objects parented to the box keep their place too. Without it the box grows around its middle."),
                    "fit": S.boolean("add: true places and sizes the box as Add does in the app. Smoke and fire fit around the emitters, or get a small source that pictures do not show when you name none. Fog fills the scene. Leave out position and size."),
                    "density": S.number("Light removed per meter where the baked density is 1, or everywhere in fog. 0 to 1000."),
                    "color": S.vec3("Linear red, green and blue from 0 to 1. The share of light that scatters on."),
                    "anisotropy": S.number("Where light scatters to: 1 straight on, 0 everywhere, -1 back. -0.95 to 0.95."),
                    "glow": S.number("Brightness of flames. 0 is dark."),
                    "temperature": S.number("Color of the hottest flames in kelvin, 500 to 20000."),
                    "flameDetail": S.number("Fire: fine tongues of flame that are added when it is drawn, 0 to 1. Default 0.55. They are not part of the simulation. 0 shows only the simulation."),
                    "emitters": S.array(items: .object(["anyOf": .array([.object(["type": .string("string")]), emitter])]),
                                        description: "Smoke and fire: up to 16 mesh objects that give off gas, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out."),
                    "obstacles": S.array(items: .object(["anyOf": .array([.object(["type": .string("string")]), S.object(properties: [
                                            "object": S.string("Mesh object name or UUID."), "enabled": S.boolean("False leaves it out of the bake.")
                                        ], required: ["object"])])]),
                                        description: "Smoke and fire: up to 16 mesh objects that gas flows around, as names or as objects with settings. Replaces the present list. A listed object keeps the settings you leave out."),
                    "detail": S.string("Smoke and fire: chooses the cells. draft 32, normal 64, fine 128 or fewer if the box cannot hold them. finest is as many as the box can hold.",
                                       enumValues: VolumeDetail.allCases.map(\.rawValue)),
                    "cells": S.integer("Cells along the longest side, 8 to 256, with at most 2097152 cells in all. Default 64. Use this or detail. inspect tells the largestCells of the box."),
                    "startFrame": S.integer("First baked frame. Default 0."), "endFrame": S.integer("Last baked frame. Default 119. At most 2000 frames."),
                    "buoyancy": S.number("How fast the hottest gas speeds up, meters per second squared."),
                    "weight": S.number("How fast smoke of density 1 pulls itself down, meters per second squared."),
                    "swirl": S.number("Keeps small whirls alive, 0 to 10."), "turbulence": S.number("Strength of random pushes, meters per second squared."),
                    "fade": S.number("Share of smoke that disappears per second."), "cooling": S.number("Share of heat lost per second."),
                    "burn": S.number("Fuel burnt per second."),
                    "openSides": S.array(items: S.string("Side", enumValues: GasSettings.Side.allCases.map(\.rawValue)), description: "Sides of the box that gas leaves through."),
                    "falloff": S.string("Fog: the same everywhere, or thinner higher up.", enumValues: FogShape.Falloff.allCases.map(\.rawValue)),
                    "height": S.number("Fog with height falloff: meters over which it thins to about a third."),
                    "edge": S.number("Fog: share of the box over which it fades in from its sides, 0 to 1."),
                    "noise": S.number("Fog: how much noise thins it, 0 to 1."), "noiseSize": S.number("Fog: size of its patches in meters."),
                    "drift": S.vec3("Fog: how the noise moves, meters per second."),
                    "seed": S.integer("Another number gives other whirls or patches.")
                ], required: ["action"])),
            MCPToolSchema(name: "volume_bake",
                description: "Bake smoke or fire made with scene_volume. run solves every frame and stores the result in the project in one undo step. By default run answers when the bake is stored. With wait false it answers at once and bakes on: status then shows running with its progress, and failure if it stored nothing. cancel stops a bake that you started and changes nothing. The person sees a running bake and can cancel it too. If they pause you, a finished bake waits with waitsForPerson true and is stored when you may build again. One bake runs at a time. clear takes the baked frames out. status tells whether the bake is current and what a new one may take. One bake may take 480 MB and all bakes of a project 1 GB. estimate names the limit that applies: limitedBy is bake or project. On failure nothing changes.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation", enumValues: ["run", "cancel", "clear", "status"]),
                    "object": S.string("Smoke or fire object, by name or UUID."),
                    "wait": S.boolean("run: false answers at once and bakes in the background. If the document changes meanwhile, the bake is kept and shows as outOfDate. Default true.")
                ], required: ["action", "object"]))
        ]
    }()

    private static func volumeError(_ message: String, code: String = "INVALID_VOLUME") -> MCPToolError { MCPToolError(code: code, message: message) }

    private func resolveVolume(_ name: String, in snapshot: DocumentSnapshot) throws -> (object: SceneObject, volume: SceneVolume) {
        let object = try resolveObject(name, in: snapshot)
        guard let volume = object.volume else { throw Self.volumeError("‘\(object.name)’ is not smoke, fire or fog. Add one with scene_volume.", code: "NOT_A_VOLUME") }
        return (object, volume)
    }

    // MARK: Settings

    func handleSceneVolume(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try PhysicsArguments(args, tool: "scene_volume", schemas: Self.volumeSchemas, code: "INVALID_VOLUME"), snapshot = await host.readSnapshot()
        let command: DocumentCommand, focus: ObjectID
        switch try requireString("action", in: args) {
        case "inspect":
            let ids = try input.text("object").map { [try resolveVolume($0, in: snapshot).object.id] } ?? snapshot.objectOrder.filter { snapshot.objects[$0]?.volume != nil }
            return .json(volumeReport(ids, in: snapshot))
        case "remove":
            let id = try resolveVolume(try requireString("object", in: args), in: snapshot).object.id
            let output = try await host.applyCommand(.deleteObjects(objectIDs: [id], keepChildren: true), label: nil).snapshot
            return .json(volumeReport(output.objectOrder.filter { output.objects[$0]?.volume != nil }, in: output))
        case "add":
            guard let kind = try input.choice("kind", SceneVolume.Kind.self) else { throw Self.volumeError("Choose smoke, fire or fog in 'kind'.", code: "MISSING_PARAM") }
            guard !input.has("object") else { throw Self.volumeError("add makes a new object. Use 'name' for its name, or update to change one.") }
            guard !input.has("keep") else { throw Self.volumeError("'keep' is for update with a new size.") }
            if try input.flag("fit") == true {
                guard !input.has("position"), !input.has("size") else { throw Self.volumeError("'fit' chooses the place and size. Leave out 'position' and 'size', or leave out 'fit'.") }
                let addition = try fittedVolume(kind, input, in: snapshot)
                var volume = addition.object.volume ?? SceneVolume(kind: kind)
                volume = try input.volume(from: volume, in: snapshot, resolve: resolveSource)
                command = .batch(commands: addition.commands(with: volume), label: "Add \(kind.title)")
                focus = addition.id
                break
            }
            let volume = try input.volume(from: SceneVolume(kind: kind), in: snapshot, resolve: resolveSource)
            let place = try input.vector("position") ?? [0, volume.size.y / 2, 0]
            let object = SceneObject(name: try input.text("name") ?? Self.freeVolumeName(kind.rawValue.capitalized, in: snapshot),
                                     collectionID: snapshot.rootCollectionID, transform: Transform(translation: place), kind: .empty, volume: volume)
            command = .batch(commands: [.addObject(object: object, mesh: nil)], label: "Add \(kind.rawValue.capitalized)")
            focus = object.id
        case "update":
            let (object, old) = try resolveVolume(try requireString("object", in: args), in: snapshot)
            guard !input.has("name") else { throw Self.volumeError("update does not rename. Use object_rename.") }
            guard !input.has("fit") else { throw Self.volumeError("'fit' is for add. Use 'size' and 'position' to change a box.") }
            var next = old
            if let kind = try input.choice("kind", SceneVolume.Kind.self) { next = old.changed(to: kind) }
            next = try input.volume(from: next, in: snapshot, resolve: resolveSource)
            var commands = [DocumentCommand.setVolume(objectID: object.id, next)]
            if let kept = try input.sides("keep") {
                guard input.has("size"), !input.has("position") else { throw Self.volumeError("'keep' needs a new 'size' and goes without 'position'.") }
                guard Set(kept.map(\.axis)).count == kept.count else { throw Self.volumeError("'keep' names two sides across from each other. Keep one of them.") }
                guard !VolumeResize.keepsMiddle(object.id, in: snapshot) else {
                    throw Self.volumeError("An animation, a constraint or a locked child holds the middle of ‘\(object.name)’ in place. Leave out 'keep'.")
                }
                let moved = VolumeResize.transforms(object.id, to: next.size, keeping: kept, in: snapshot)
                if !moved.isEmpty { commands.append(.transformObjects(transforms: moved, label: "Edit Volume")) }
            }
            if let place = try input.vector("position") {
                var transform = object.transform
                transform.translation = place
                commands.append(.transformObjects(transforms: [object.id: transform], label: "Edit Volume"))
            }
            command = .batch(commands: commands, label: "Edit Volume")
            focus = object.id
        default: throw Self.volumeError("Use add, update, remove or inspect.", code: "INVALID_ACTION")
        }
        return .json(volumeReport([focus], in: try await host.applyCommand(command, label: nil).snapshot))
    }

    private func resolveSource(_ name: String, _ snapshot: DocumentSnapshot) throws -> ObjectID { try resolveMeshObject(name, in: snapshot).0.id }

    /// The box that Add makes in the app. A named emitter that no box fits around is refused instead of left out.
    private func fittedVolume(_ kind: SceneVolume.Kind, _ input: PhysicsArguments, in snapshot: DocumentSnapshot) throws -> VolumeAddition {
        let bounds = try commandBounds(snapshot).filter { snapshot.objects[$0.key]?.kind.meshData != nil && snapshot.effectiveViewportVisible(objectID: $0.key) }
        let emitters = try input.volume(from: SceneVolume(kind: kind), in: snapshot, resolve: resolveSource).simulation?.emitters.map(\.objectID) ?? []
        if let stray = emitters.first(where: { bounds[$0].map(VolumeAddition.canEmit) != true }) {
            throw Self.volumeError("No box fits around ‘\(snapshot.objects[stray]?.name ?? "")’. It is hidden, flat ground or larger than 20 meters. Give 'position' and 'size' instead of 'fit'.")
        }
        let given = try input.text("name")
        let addition = VolumeAddition(kind, selected: emitters, bounds: bounds, in: snapshot) {
            $0 == kind.title ? given ?? Self.freeVolumeName($0, in: snapshot) : Self.freeVolumeName($0, in: snapshot)
        }
        guard emitters.isEmpty == (addition.source != nil || kind == .fog) else {
            throw Self.volumeError("The emitters are more than 20 meters apart, so no box fits around them. Give 'position' and 'size' instead of 'fit'.")
        }
        return addition
    }

    private static func freeVolumeName(_ base: String, in snapshot: DocumentSnapshot) -> String {
        let taken = Set(snapshot.objects.values.map(\.name))
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    private func volumeReport(_ ids: [ObjectID], in snapshot: DocumentSnapshot, activity: VolumeBakeActivity? = nil) -> JSONValue {
        func vector(_ v: SIMD3<Double>) -> JSONValue { .from(v) }
        return .object([
            "revision": .int(Int64(snapshot.revision)), "bakedBytes": .int(Int64(snapshot.volumeBytes)), "maximumBakedBytes": .int(Int64(VolumeBake.maximumBytes)),
            "maximumBytesPerBake": .int(Int64(VolumeBake.maximumBytesPerBake)),
            "volumes": .array(ids.compactMap { id in
                guard let object = snapshot.objects[id], let volume = object.volume else { return nil }
                var entry: [String: JSONValue] = [
                    "objectID": .string(id.uuidString), "name": .string(object.name), "kind": .string(volume.kind.rawValue), "size": vector(volume.size),
                    "position": vector(object.transform.translation), "density": .double(volume.look.density), "color": vector(volume.look.color),
                    "anisotropy": .double(volume.look.anisotropy), "glow": .double(volume.look.glow), "temperature": .double(volume.look.temperature)]
                if volume.kind == .fire { entry["flameDetail"] = .double(volume.look.flameDetail) }
                if let fog = volume.fog {
                    entry.merge(["falloff": .string(fog.falloff.rawValue), "height": .double(fog.height), "edge": .double(fog.edge), "noise": .double(fog.noise),
                                 "noiseSize": .double(fog.noiseSize), "drift": vector(fog.drift), "seed": .int(Int64(fog.seed))]) { $1 }
                }
                guard let gas = volume.simulation else { return .object(entry) }
                func name(_ id: ObjectID, _ known: String?) -> [String: JSONValue] {
                    var source: [String: JSONValue] = ["object": .string(snapshot.objects[id]?.name ?? known ?? id.uuidString), "objectID": .string(id.uuidString)]
                    if snapshot.objects[id] == nil { source["missing"] = .bool(true) }
                    return source
                }
                func frame(_ value: Int?) -> JSONValue { value.map { .int(Int64($0)) } ?? .null }
                entry.merge([
                    "cells": .int(Int64(gas.cells)), "detail": volume.detail.map { .string($0.rawValue) } ?? .null,
                    "largestCells": .int(Int64(VolumeDetail.largestCells(for: volume.size))), "startFrame": .int(Int64(gas.startFrame)), "endFrame": .int(Int64(gas.endFrame)),
                    "buoyancy": .double(gas.buoyancy), "weight": .double(gas.weight), "swirl": .double(gas.swirl), "turbulence": .double(gas.turbulence),
                    "fade": .double(gas.fade), "cooling": .double(gas.cooling), "burn": .double(gas.burn), "seed": .int(Int64(gas.seed)),
                    "openSides": .array(GasSettings.Side.allCases.filter(gas.openSides.contains).map { .string($0.rawValue) }),
                    "emitters": .array(gas.emitters.map { e in
                        .object(name(e.objectID, e.name).merging([
                            "enabled": .bool(e.isEnabled), "smoke": .double(e.smoke), "heat": .double(e.heat), "fuel": .double(e.fuel), "speed": .double(e.speed),
                            "inheritsMotion": .double(e.inheritsMotion), "startFrame": frame(e.startFrame), "endFrame": frame(e.endFrame)]) { $1 })
                    }),
                    "obstacles": .array(gas.obstacles.map { .object(name($0.objectID, $0.name).merging(["enabled": .bool($0.isEnabled)]) { $1 }) }),
                    "status": .string(volumes.status(id, snapshot).rawValue),
                    "problems": .array(volumes.problems(id, snapshot).map { .object(["message": .string($0.message), "blocksBake": .bool(!$0.isWarning)]) }),
                    "bake": .null
                ]) { $1 }
                if let progress = activity?.progress {
                    entry["running"] = .object(["progress": .double(progress), "startedBy": .string(activity?.isByAgent == true ? "agent" : "person")]
                        .merging(activity?.isHeld == true ? ["waitsForPerson": .bool(true)] : [:]) { $1 })
                }
                if let failure = activity?.failure { entry["failure"] = .string(failure) }
                if let e = VolumeRun.estimate(of: id, in: snapshot) {
                    entry["estimate"] = .object(["dimensions": .array((0..<3).map { .int(Int64(e.dimensions[$0])) }), "frames": .int(Int64(e.frameCount)),
                                                 "maximumBytes": .int(Int64(e.maximumBytes)), "availableBytes": .int(Int64(e.availableBytes)), "limitedBy": .string(e.isLimitedByProject ? "project" : "bake"),
                                                 "surelyFits": .bool(e.surelyFits)])
                }
                if let bake = snapshot.volumeBakes[id] {
                    entry["bake"] = .object(["dimensions": .array((0..<3).map { .int(Int64(bake.dimensions[$0])) }), "startFrame": .int(Int64(bake.startFrame)),
                                             "frames": .int(Int64(bake.frameCount)), "fps": .double(bake.fps), "bytes": .int(Int64(bake.byteCount))])
                }
                return .object(entry)
            })
        ])
    }

    // MARK: Bake

    func handleVolumeBake(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let input = try PhysicsArguments(args, tool: "volume_bake", schemas: Self.volumeSchemas, code: "INVALID_VOLUME")
        let snapshot = await host.readSnapshot(), action = try requireString("action", in: args)
        let (object, volume) = try resolveVolume(try requireString("object", in: args), in: snapshot), id = object.id
        guard volume.needsBake else { throw Self.volumeError("‘\(object.name)’ is fog and needs no bake.", code: "NOT_NEEDED") }
        guard action == "run" || !input.has("wait") else { throw Self.volumeError("'wait' is for run.") }
        guard action == "status" || action == "cancel" || !snapshot.isReadOnly else {
            throw MCPToolError(code: "READ_ONLY", message: "This project is read-only, so its bakes cannot change. Nothing was baked.", suggestedAction: "Save an editable copy and open it.")
        }
        let bakes = (host as? any VolumeBakeHost)?.volumeBakes ?? volumeJobs
        func report() async -> MCPToolCallResult {
            let now = await host.readSnapshot()
            return .json(volumeReport([id], in: now, activity: await bakes.activity(of: id, in: now.documentID)))
        }
        switch action {
        case "status": return await report()
        case "cancel":
            try await bakes.cancel(id, in: snapshot)
            return await report()
        case "clear":
            guard snapshot.volumeBakes[id] != nil else { throw Self.volumeError("‘\(object.name)’ has no bake to clear.") }
            let command = DocumentCommand.setVolumeBake(objectID: id, nil)
            return .json(volumeReport([id], in: try await host.applyCommand(command, label: command.undoLabel).snapshot))
        case "run":
            guard !snapshot.effectiveLocked(objectID: id) else { throw Self.volumeError("‘\(object.name)’ is locked. Unlock it first.") }
            let wait = try input.flag("wait") ?? true, volumes = volumes
            // Known problems are told at once, also when the caller does not wait.
            let blocking = await Task.detached { volumes.problems(id, snapshot).filter { !$0.isWarning } }.value
            guard blocking.isEmpty else { throw Self.volumeProblem(PhysicsRefusal(problems: blocking, in: snapshot), in: snapshot) }
            let work = try await bakes.start(id, in: snapshot, onlyIfUnchanged: wait)
            guard wait else { return await report() }
            do {
                try await withTaskCancellationHandler { try await work.value } onCancel: { Task { try? await bakes.cancel(id, in: snapshot) } }
            } catch let error as PhysicsRefusal { throw Self.volumeProblem(error, in: snapshot)
            } catch let error as SimulationCacheError { throw Self.volumeError(error.localizedDescription, code: "BAKE_FAILED") }
            return .json(volumeReport([id], in: await host.readSnapshot()))
        default: throw Self.volumeError("Use run, cancel, clear or status.", code: "INVALID_ACTION")
        }
    }

    private static func volumeProblem(_ error: PhysicsRefusal, in snapshot: DocumentSnapshot) -> MCPToolError {
        MCPToolError(code: "VOLUME_PROBLEM", message: error.localizedDescription, suggestedAction: "Fix it with scene_volume, then run again.",
                     diagnostics: error.problems.map { .init(code: "volume.problem", severity: .error, message: $0.text(in: snapshot), targetEntity: $0.objectID?.uuidString) })
    }
}

private extension PhysicsArguments {
    func fail(_ message: String) -> MCPToolError { Self.fail(message, code: "INVALID_VOLUME") }

    func volume(from old: SceneVolume, in snapshot: DocumentSnapshot, resolve: (String, DocumentSnapshot) throws -> ObjectID) throws -> SceneVolume {
        var v = old
        v.size = try vector("size") ?? v.size
        v.look.density = try number("density") ?? v.look.density
        v.look.color = try vector("color") ?? v.look.color
        v.look.anisotropy = try number("anisotropy") ?? v.look.anisotropy
        v.look.glow = try number("glow") ?? v.look.glow
        v.look.temperature = try number("temperature") ?? v.look.temperature
        if let detail = try number("flameDetail") {
            guard v.kind == .fire else { throw fail("Only fire has 'flameDetail'.") }
            v.look.flameDetail = detail
        }
        let gasOnly = ["emitters", "obstacles", "detail", "cells", "startFrame", "endFrame", "buoyancy", "weight", "swirl", "turbulence", "fade", "cooling", "burn", "openSides"]
        let fogOnly = ["falloff", "height", "edge", "noise", "noiseSize", "drift"]
        if let stray = (v.kind == .fog ? gasOnly : fogOnly).first(where: has) {
            throw fail(v.kind == .fog ? "Fog has no '\(stray)'. Use smoke or fire." : "Only fog has '\(stray)'.")
        }
        let seed = try whole("seed").map { value -> UInt32 in
            guard let seed = UInt32(exactly: value) else { throw fail("Give 'seed' as a whole number from 0 to 4294967295.") }
            return seed
        }
        if var fog = v.fog {
            fog.falloff = try choice("falloff", FogShape.Falloff.self) ?? fog.falloff
            fog.height = try number("height") ?? fog.height
            fog.edge = try number("edge") ?? fog.edge
            fog.noise = try number("noise") ?? fog.noise
            fog.noiseSize = try number("noiseSize") ?? fog.noiseSize
            fog.drift = try vector("drift") ?? fog.drift
            fog.seed = seed ?? fog.seed
            v.fog = fog
        }
        guard var gas = v.simulation else { return v }
        if let detail = try choice("detail", VolumeDetail.self) {
            guard !has("cells") else { throw fail("Give 'detail' or 'cells', not both.") }
            gas.cells = detail.cells(for: v.size)
        } else if let cells = try whole("cells") {
            gas.cells = cells
        } else if has("size") {
            gas.cells = min(gas.cells, VolumeDetail.largestCells(for: v.size))
        }
        gas.startFrame = try whole("startFrame") ?? gas.startFrame
        gas.endFrame = try whole("endFrame") ?? gas.endFrame
        // Whole numbers near the limits of Int would overflow the frame count before the document can refuse them.
        guard (-1_000_000...1_000_000).contains(gas.startFrame), (-2_000_000...2_000_000).contains(gas.endFrame) else { throw fail("Choose from 1 to 2,000 frames.") }
        gas.buoyancy = try number("buoyancy") ?? gas.buoyancy
        gas.weight = try number("weight") ?? gas.weight
        gas.swirl = try number("swirl") ?? gas.swirl
        gas.turbulence = try number("turbulence") ?? gas.turbulence
        gas.fade = try number("fade") ?? gas.fade
        gas.cooling = try number("cooling") ?? gas.cooling
        gas.burn = try number("burn") ?? gas.burn
        gas.seed = seed ?? gas.seed
        gas.openSides = try sides("openSides") ?? gas.openSides
        if has("emitters") {
            guard let list = args["emitters"]?.arrayValue else { throw fail("Give 'emitters' as a list of names or objects.") }
            gas.emitters = try list.map { item in
                if let name = item.stringValue { return try emitter(name, old: gas.emitters, kind: v.kind, in: snapshot, resolve: resolve) }
                guard let fields = item.objectValue, let name = fields["object"]?.stringValue else { throw fail("Each emitter is a name, or an object with 'object' and its settings.") }
                let known: Set = ["object", "enabled", "smoke", "heat", "fuel", "speed", "inheritsMotion", "startFrame", "endFrame"]
                if let stray = fields.keys.sorted().first(where: { !known.contains($0) }) { throw fail("An emitter has no field '\(stray)'. Its fields are \(known.sorted().joined(separator: ", ")).") }
                var e = try emitter(name, old: gas.emitters, kind: v.kind, in: snapshot, resolve: resolve)
                let own = PhysicsArguments(unchecked: fields, code: "INVALID_VOLUME")
                e.isEnabled = try own.flag("enabled") ?? e.isEnabled
                e.smoke = try own.number("smoke") ?? e.smoke
                e.heat = try own.number("heat") ?? e.heat
                e.fuel = try own.number("fuel") ?? e.fuel
                e.speed = try own.number("speed") ?? e.speed
                e.inheritsMotion = try own.number("inheritsMotion") ?? e.inheritsMotion
                e.startFrame = own.isNull("startFrame") ? nil : try own.whole("startFrame") ?? e.startFrame
                e.endFrame = own.isNull("endFrame") ? nil : try own.whole("endFrame") ?? e.endFrame
                return e
            }
        }
        if has("obstacles") {
            guard let list = args["obstacles"]?.arrayValue else { throw fail("Give 'obstacles' as a list of names or objects.") }
            gas.obstacles = try list.map { item in
                let fields = item.objectValue ?? [:]
                guard let name = item.stringValue ?? fields["object"]?.stringValue else { throw fail("Each obstacle is a name, or an object with 'object' and 'enabled'.") }
                if let stray = fields.keys.sorted().first(where: { !["object", "enabled"].contains($0) }) { throw fail("An obstacle has no field '\(stray)'. Its fields are enabled, object.") }
                let id = try resolve(name, snapshot)
                var obstacle = gas.obstacles.first { $0.objectID == id } ?? GasObstacle(objectID: id)
                obstacle.isEnabled = try PhysicsArguments(unchecked: fields, code: "INVALID_VOLUME").flag("enabled") ?? obstacle.isEnabled
                return obstacle
            }
        }
        v.simulation = gas
        return v
    }

    func sides(_ key: String) throws -> Set<GasSettings.Side>? {
        try texts(key).map { names in
            Set(try names.map { name in
                guard let side = GasSettings.Side(rawValue: name) else { throw fail("'\(name)' is not a side. Use left, right, bottom, top, back or front.") }
                return side
            })
        }
    }

    private func emitter(_ name: String, old: [GasEmitter], kind: SceneVolume.Kind, in snapshot: DocumentSnapshot,
                         resolve: (String, DocumentSnapshot) throws -> ObjectID) throws -> GasEmitter {
        let id = try resolve(name, snapshot)
        return old.first { $0.objectID == id } ?? GasEmitter(objectID: id, for: kind)
    }
}
