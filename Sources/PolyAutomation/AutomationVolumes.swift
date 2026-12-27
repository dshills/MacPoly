import Foundation
import PolyCore
import simd

/// Commands of `AutomationRegistry` for smoke, fire and fog. A bake is the result of a long calculation, so only the tool `volume_bake` makes one.
enum AutomationVolumes {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    static let fields: [String: Set<String>] = [
        "volume.add": ["id", "name", "kind", "translation", "settings"], "volume.set": ["id", "kind", "keep", "settings"],
        "volume.emitter": ["id", "sourceID", "enabled", "settings"], "volume.obstacle": ["id", "sourceID", "enabled"],
        "volume.removeSource": ["id", "sourceID"]
    ]

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot) throws -> Outcome? {
        guard fields[a.op] != nil else { return nil }
        do { return try outcome(of: a, in: scene) } catch let refusal as VolumeRefusal { throw AutomationError("\(a.op): \(refusal.message)") }
    }

    private static func outcome(of a: Action, in scene: DocumentSnapshot) throws -> Outcome {
        func kind() throws -> SceneVolume.Kind? {
            try a.kind.map { name in
                guard let kind = SceneVolume.Kind(rawValue: name) else { throw VolumeRefusal("Choose smoke, fire or fog in 'kind'.") }
                return kind
            }
        }
        func volume() throws -> (id: ObjectID, now: SceneVolume) {
            guard let id = a.id, let now = scene.objects[id]?.volume else { throw VolumeRefusal("'id' must name existing smoke, fire or fog.") }
            return (id, now)
        }
        func source() throws -> ObjectID {
            guard let id = a.sourceID, scene.objects[id]?.kind.meshData != nil else { throw VolumeRefusal("'sourceID' must name an existing mesh object.") }
            return id
        }
        /// Changes the lists of smoke and fire.
        func change(_ edit: (inout GasSettings, SceneVolume.Kind) throws -> Void) throws -> Outcome {
            var (id, next) = try volume()
            guard var gas = next.simulation else { throw VolumeRefusal("Fog has no emitters or obstacles. Use smoke or fire.") }
            try edit(&gas, next.kind)
            next.simulation = gas
            return Outcome(command: .setVolume(objectID: id, next))
        }

        switch a.op {
        case "volume.add":
            guard let id = a.id, scene.objects[id] == nil else { throw VolumeRefusal("'id' must be a new UUID.") }
            guard let kind = try kind() else { throw VolumeRefusal("Choose smoke, fire or fog in 'kind'.") }
            let place = try a.translation.map { v -> SIMD3<Double> in
                guard v.count == 3, v.allSatisfy(\.isFinite) else { throw VolumeRefusal("'translation' must be three numbers.") }
                return SIMD3(v[0], v[1], v[2])
            }
            let settings = try ScriptedVolumeSettings(a.settings, known: ScriptingAPI.volumeSettings, context: a.op)
            let fit = try scene.timing(of: SceneVolume(kind: kind).applying(settings), keepsFrames: settings.has("startFrame") || settings.has("endFrame"))
            let made = try fit.volume.object(id: id, name: freeName(AutomationRegistry.name(a.name), among: scene.objects.values.lazy.map(\.name)), at: place, in: scene)
            var output = ["id": id.uuidString, "name": made.name, "timeline": "\(fit.frames.lowerBound) to \(fit.frames.upperBound)"]
            output["note"] = fit.message
            return Outcome(output: output, command: .batch(commands: [.addObject(object: made, mesh: nil)] + fit.commands, label: "Add \(kind.title)"))

        case "volume.set":
            let (id, now) = try volume(), kind = try kind()
            guard kind != nil || a.settings?.isEmpty == false else { throw VolumeRefusal("Name at least one thing to change.") }
            let settings = try ScriptedVolumeSettings(a.settings, known: ScriptingAPI.volumeSettings, context: a.op)
            let next = try (kind.map { now.changed(to: $0) } ?? now).applying(settings)
            let kept = try ScriptedVolumeSettings(a.keep.map { ["keep": .texts($0)] }, known: [.init("keep:texts")], context: a.op).sides("keep")
            return Outcome(command: try SceneVolume.edit(id, to: next, keeping: kept, hasSize: settings.has("size"), in: scene))

        case "volume.emitter":
            let source = try source(), settings = try ScriptedVolumeSettings(a.settings, known: ScriptingAPI.emitterSettings, context: a.op)
            return try change { gas, kind in
                let place = gas.emitters.firstIndex { $0.objectID == source }
                var emitter = try (place.map { gas.emitters[$0] } ?? GasEmitter(objectID: source, for: kind)).applying(settings)
                emitter.isEnabled = a.enabled ?? emitter.isEnabled
                if let place { gas.emitters[place] = emitter } else { gas.emitters.append(emitter) }
            }

        case "volume.obstacle":
            let source = try source()
            return try change { gas, _ in
                let place = gas.obstacles.firstIndex { $0.objectID == source }
                var obstacle = place.map { gas.obstacles[$0] } ?? GasObstacle(objectID: source)
                obstacle.isEnabled = a.enabled ?? obstacle.isEnabled
                if let place { gas.obstacles[place] = obstacle } else { gas.obstacles.append(obstacle) }
            }

        default:
            return try change { gas, _ in
                // The object itself may be gone already.
                guard let source = a.sourceID, gas.emitters.contains(where: { $0.objectID == source }) || gas.obstacles.contains(where: { $0.objectID == source }) else {
                    throw VolumeRefusal("'sourceID' must name an emitter or obstacle of this volume.")
                }
                gas.emitters.removeAll { $0.objectID == source }
                gas.obstacles.removeAll { $0.objectID == source }
            }
        }
    }
}

/// The settings of one script command, also of those for particles, forces and shattering. An unknown name is refused rather than dropped.
struct ScriptedVolumeSettings: VolumeSettingsSource {
    private let values: [String: AutomationValue]

    init(_ values: [String: AutomationValue]?, known: [ScriptingAPI.Field], context: String) throws {
        self.values = values ?? [:]
        let names = Set(known.map(\.name))
        guard let extra = self.values.keys.filter({ !names.contains($0) }).min() else { return }
        throw AutomationError("\(context): unknown setting '\(extra.prefix(64))'. Supported: \(names.sorted().joined(separator: ", ")).")
    }

    func read<T>(_ key: String, _ what: String, _ get: (AutomationValue) -> T?) throws -> T? {
        guard let value = values[key] else { return nil }
        guard let found = get(value) else { throw VolumeRefusal("Give '\(key)' as \(what).") }
        return found
    }

    func has(_ key: String) -> Bool { values[key] != nil }
    /// Settings of a script are never empty.
    func isNull(_ key: String) -> Bool { false }
    func number(_ key: String) throws -> Double? {
        try read(key, "a number") { if case .number(let n) = $0, n.isFinite { n } else { nil } }
    }
    func whole(_ key: String) throws -> Int? {
        try read(key, "a whole number") { if case .number(let n) = $0 { Int(exactly: n) } else { nil } }
    }
    func flag(_ key: String) throws -> Bool? {
        try read(key, "true or false") { if case .flag(let on) = $0 { on } else { nil } }
    }
    func vector(_ key: String) throws -> SIMD3<Double>? {
        try read(key, "[x, y, z]") { if case .numbers(let v) = $0, v.count == 3, v.allSatisfy(\.isFinite) { SIMD3(v[0], v[1], v[2]) } else { nil } }
    }
    func texts(_ key: String) throws -> [String]? {
        try read(key, "a list of names") {
            switch $0 {
            case .texts(let names): names
            // An empty list has no kind.
            case .numbers(let none) where none.isEmpty: []
            default: nil
            }
        }
    }
    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
        try read(key, "one of \(T.allCases.map(\.rawValue).joined(separator: ", "))") { if case .text(let name) = $0 { T(rawValue: name) } else { nil } }
    }
}
