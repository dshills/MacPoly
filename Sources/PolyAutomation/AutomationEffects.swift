import Foundation
@_spi(Automation) import PolyCore
import simd

/// Script commands for particles, forces and shattered objects. They change what the panels and the agent tools change.
enum AutomationEffects {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    static let fields: [String: Set<String>] = [
        "particles.set": ["id", "starter", "settings"], "particles.remove": ["id"],
        "force.add": ["id", "name", "kind", "nearID", "settings"], "force.set": ["id", "kind", "settings"], "force.remove": ["id"],
        "shatter.break": ["id", "settings"], "shatter.set": ["id", "settings"], "shatter.restore": ["id"]
    ]

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot, services: AutomationServices, cancelled: () -> Bool) throws -> Outcome? {
        guard fields[a.op] != nil else { return nil }
        do {
            guard let id = a.id else { throw EffectRefusal("'id' is missing.") }
            return switch a.op {
            case "particles.set", "particles.remove": try particles(a, id, scene)
            case "force.add", "force.set", "force.remove": try force(a, id, scene)
            default: try shatter(a, id, scene, services, cancelled)
            }
        } catch let refusal as EffectRefusal { throw AutomationError("\(a.op): \(refusal.message)") }
    }

    private static func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ text: String?, _ field: String) throws -> T? where T.RawValue == String {
        try text.map {
            guard let found = T(rawValue: $0) else { throw EffectRefusal("'\(field)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return found
        }
    }

    // MARK: Particles

    private static func particles(_ a: Action, _ id: ObjectID, _ scene: DocumentSnapshot) throws -> Outcome {
        guard let object = scene.objects[id], object.kind.meshData != nil else { throw EffectRefusal("'id' must name an existing mesh object.") }
        if a.op == "particles.remove" {
            guard object.particles != nil else { throw EffectRefusal("This object gives off no particles.") }
            return Outcome(command: .setParticles(settings: [id: nil]))
        }
        let settings = try ScriptedVolumeSettings(a.settings, known: ScriptingAPI.particleSettings, context: a.op)
        let next = try scene.particles(of: id, starter: choice(ParticleStarter.self, a.starter, "starter")).applying(settings, object: { name in
            guard let id = ObjectID(uuidString: name), scene.objects[id]?.kind.meshData != nil else { throw EffectRefusal("'lookObjects' must list the IDs of existing mesh objects.") }
            return id
        }, collection: { name in
            guard let id = CollectionID(uuidString: name), scene.collections[id] != nil else { throw EffectRefusal("'lookCollection' must be the ID of an existing collection.") }
            return id
        })
        var after = scene
        after.objects[id]?.particles = next
        let shown = after.shownFrames
        var output = ["timeline": "\(shown.lowerBound) to \(shown.upperBound)"]
        output["note"] = after.timelineNote(particles: id)
        return Outcome(output: output, command: .setParticles(settings: [id: next]))
    }

    // MARK: Forces

    private static func force(_ a: Action, _ id: ObjectID, _ scene: DocumentSnapshot) throws -> Outcome {
        let kind = try choice(ForceField.Kind.self, a.kind, "kind")
        let settings = try ScriptedVolumeSettings(a.settings, known: ScriptingAPI.forceSettings, context: a.op)
        if a.op == "force.add" {
            guard scene.objects[id] == nil else { throw EffectRefusal("'id' must be a new UUID.") }
            guard let kind else { throw EffectRefusal("'kind' is missing.") }
            if let near = a.nearID, scene.objects[near] == nil { throw EffectRefusal("'nearID' must name an existing object.") }
            let made = EffectPlacement.force(kind, name: freeName(try AutomationRegistry.name(a.name), among: scene.objects.values.lazy.map(\.name)), near: a.nearID, in: scene)
            var object = SceneObject(id: id, name: made.name, collectionID: made.collectionID, transform: made.transform, kind: .empty)
            object.forceField = try (made.forceField ?? .starting(as: kind)).applying(settings)
            return Outcome(output: ["id": id.uuidString], command: .addObject(object: object))
        }
        guard let object = scene.objects[id], case .empty = object.kind else { throw EffectRefusal("'id' must name an existing empty object.") }
        if a.op == "force.remove" {
            guard object.forceField != nil else { throw EffectRefusal("This object is not a force.") }
            return Outcome(command: .setForceField(settings: [id: nil]))
        }
        guard let field = object.forceField.map({ old in kind.map(old.changing(to:)) ?? old }) ?? kind.map({ .starting(as: $0) }) else {
            throw EffectRefusal("This object is not a force yet. Give the 'kind' it should become.")
        }
        return Outcome(command: .setForceField(settings: [id: try field.applying(settings)]))
    }

    // MARK: Shattering

    private static func shatter(_ a: Action, _ id: ObjectID, _ scene: DocumentSnapshot, _ services: AutomationServices,
                                _ cancelled: () -> Bool) throws -> Outcome {
        if a.op == "shatter.break" {
            guard let shatter = services.shatter else { throw EffectRefusal("Shattering is not available here.") }
            guard scene.objects[id]?.kind.meshData != nil else { throw EffectRefusal("'id' must name an existing mesh object.") }
            let settings = try ShatterSettings(ScriptedVolumeSettings(a.settings, known: ScriptingAPI.shatterSettings, context: a.op), material: { name in
                guard let id = MaterialID(uuidString: name), scene.materials[id] != nil else { throw EffectRefusal("'insideMaterial' must be the ID of an existing material.") }
                return id
            })
            let result = try Stoppable.run(cancelled) { try shatter(id, settings, scene) }
            var output: [String: Any] = ["pieces": result.pieces.map(\.id.uuidString), "mass": result.pieces.reduce(0) { $0 + ($1.physics?.mass ?? 0) }]
            if let group = result.group {
                var broken = scene
                if result.footing == nil, services.footing != nil {
                    for piece in result.pieces { broken.objects[piece.id] = piece }
                    for mesh in result.meshes { broken.meshes[mesh.meshID] = mesh }
                }
                output.merge(try standing(group, in: broken, services, known: result.footing, cancelled)) { $1 }
            }
            return Outcome(output: output, command: .shatter(result))
        }
        // An original can be shattered more than once. The last time is the one in sight.
        guard let group = scene.shatterGroup(of: id) ?? scene.shatterGroups.last(where: { $0.original == id }) else {
            throw EffectRefusal("'id' must name a piece that is held together with others, or the hidden original.")
        }
        if a.op == "shatter.restore" {
            guard let original = group.original.flatMap({ scene.objects[$0] }) else { throw EffectRefusal("The original was deleted, so the pieces cannot be put back together.") }
            return Outcome(output: ["id": original.id.uuidString], command: .batch(commands: group.puttingBack(original, in: scene), label: "Put Back Together"))
        }
        let settings = try ScriptedVolumeSettings(a.settings, known: [.init("strength:number"), .init("mass:number")], context: a.op)
        var commands = [DocumentCommand]()
        if let strength = try settings.number("strength") { commands.append(.setShatterStrength(group: group.id, strength: strength)) }
        if let mass = try settings.number("mass") { commands.append(.setShatterMass(group: group.id, mass: mass)) }
        guard !commands.isEmpty else { throw EffectRefusal("Give a 'strength' or a 'mass'.") }
        let command = DocumentCommand.batch(commands: commands, label: "Edit Shattered Pieces")
        // Changing mass can clamp individual pieces to the minimum. Use the same result the editor will show.
        let trial = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        guard let changed = trial.shatterGroups.first(where: { $0.id == group.id }) else { throw EffectRefusal("The shattered pieces no longer exist.") }
        return Outcome(output: try standing(changed, in: trial, services, cancelled), command: command)
    }

    /// How firmly the pieces hold, and a warning when that is too little to stand.
    private static func standing(_ group: ShatterGroup, in scene: DocumentSnapshot, _ services: AutomationServices, known: ShatterFooting? = nil,
                                 _ cancelled: () -> Bool) throws -> [String: Any] {
        var output: [String: Any] = ["strength": group.strength], found = known
        do {
            if found == nil, let footing = services.footing { found = try Stoppable.run(cancelled) { try footing(group, scene) } }
        } catch is CancellationError { throw CancellationError() } catch {}
        guard let found else { return output }
        if !found.stands { output["neededStrength"] = found.enough }
        output["warning"] = found.warning
        return output
    }
}

extension ScriptedVolumeSettings: EffectSettingsSource {
    func text(_ key: String) throws -> String? {
        try read(key, "text") { if case .text(let text) = $0, !text.isEmpty { text } else { nil } }
    }
    func seed() throws -> UInt64? {
        try read("seed", "a whole number from 0") { if case .number(let n) = $0 { UInt64(exactly: n) } else { nil } }
    }
    /// Scripts give all rows in one flat list.
    func rows(_ key: String, _ lengths: ClosedRange<Int>, _ what: String) throws -> [[Double]]? {
        let width = lengths.upperBound
        return try read(key, "one list of numbers, with \(what)") {
            guard case .numbers(let all) = $0, all.count.isMultiple(of: width), all.allSatisfy(\.isFinite) else { return nil }
            return stride(from: 0, to: all.count, by: width).map { Array(all[$0..<($0 + width)]) }
        }
    }
}
