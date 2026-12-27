import Foundation
import PolyCore
import simd

/// Script commands for animals.
enum AutomationAnimals {
    static let addFields: Set<String> = ["id", "skeletonID", "name", "animal", "height", "length", "legs", "neck", "neckAngle", "head", "headAngle", "snout", "ears", "tail", "tailWidth", "tailAngle", "width", "cannon",
                                         "hooves", "mane", "antlers", "coat", "belly", "hair", "feet", "nose", "eyes", "earFur", "horn", "translation", "turnDegrees", "moves", "speed", "fps"]
    static let shapeFields = addFields.subtracting(["skeletonID", "name", "translation", "turnDegrees", "moves", "speed", "fps"])

    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot) throws -> AutomationAuthoring.Outcome {
        guard let rigID = a.skeletonID ?? (a.op == "animal.shape" ? SkeletonID() : nil) else { throw AutomationError("\(a.op): 'skeletonID' is missing.") }
        var settings = AnimalMoveSettings(speed: a.speed ?? 1, fps: a.fps ?? 30, replaces: a.replace ?? false)
        if let moves = a.moves { settings.moves = try moves.map { try choice(AnimalMove.self, $0, "moves", a.op) } }
        do {
            if a.op == "animal.moves" {
                guard scene.skeletons[rigID] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
                let made = try scene.animalMovesCommand(settings, skeletonID: rigID, name: try a.name.map { try AutomationRegistry.name($0) })
                return .init(output: ["clips": made.moves.map(describe)], command: made.command)
            }
            guard let id = a.id else { throw AutomationError("\(a.op): 'id' is missing.") }
            if a.op == "animal.shape" {
                guard let animal = scene.animal(id) else { throw AutomationError("\(a.op): 'id' must name an animal that still has its settings.") }
                let body = try Self.body(a, from: animal.record.body)
                return .init(output: ["id": id.uuidString], command: try scene.animalShapeCommand(body, objectID: id))
            }
            let place = a.translation ?? [0, 0, 0]
            guard place.count == 3 else { throw AutomationError("\(a.op): 'translation' needs three numbers.") }
            let taken = Set(scene.objects.values.map { $0.name.lowercased() }), wanted = try AutomationRegistry.name(a.name)
            let name = taken.contains(wanted.lowercased()) ? (2...).lazy.map { "\(wanted) \($0)" }.first { !taken.contains($0.lowercased()) }! : wanted
            let made = try scene.animalCommand(Self.body(a, from: nil), name: name, objectID: id, skeletonID: rigID, at: [place[0], place[1], place[2]], turn: a.turnDegrees ?? 0, moves: settings)
            return .init(output: ["id": id.uuidString, "name": name, "skeletonID": rigID.uuidString, "clips": made.moves.map(describe)], command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }

    /// Everything that is not named stays as it was, or as the chosen animal has it.
    private static func body(_ a: AutomationRegistry.Action, from old: AnimalBody?) throws -> AnimalBody {
        let kind = try a.animal.map { try choice(AnimalBody.Kind.self, $0, "animal", a.op) }
        var body = kind.map { AnimalBody($0) } ?? old ?? AnimalBody()
        if let height = a.height { body.height = height }
        for (part, value) in [(AnimalBody.Part.coat, a.coat), (.belly, a.belly), (.hair, a.hair), (.feet, a.feet), (.nose, a.nose), (.eyes, a.eyes), (.earFur, a.earFur), (.horn, a.horn)] {
            guard let value else { continue }
            guard value.count == 4 else { throw AutomationError("\(a.op): '\(part.rawValue)' needs four numbers from 0 to 1.") }
            body.colors[part] = [value[0], value[1], value[2]]
        }
        for (path, value) in [(\AnimalBody.Shape.length, a.length), (\.legs, a.legs), (\.neck, a.neck), (\.neckAngle, a.neckAngle), (\.head, a.head), (\.headAngle, a.headAngle), (\.snout, a.snout), (\.ears, a.ears),
                              (\.tail, a.tail), (\.tailWidth, a.tailWidth), (\.tailAngle, a.tailAngle), (\.width, a.width), (\.cannon, a.cannon)] { if let value { body.shape[keyPath: path] = value } }
        for (path, value) in [(\AnimalBody.Shape.hooves, a.hooves), (\.mane, a.mane), (\.antlers, a.antlers)] { if let value { body.shape[keyPath: path] = value } }
        return body
    }

    private static func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ text: String, _ field: String, _ op: String) throws -> T where T.RawValue == String {
        guard let found = T(rawValue: text) else { throw AutomationError("\(op): '\(field)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
        return found
    }

    private static func describe(_ made: MadeAnimalMove) -> [String: Any] {
        ["clipID": made.clipID.uuidString, "name": made.name, "move": made.motion.move.rawValue, "frames": made.motion.frames, "fps": made.motion.fps, "loops": made.motion.move.loops,
         "speed": made.motion.speed, "turnDegrees": made.motion.turn]
    }
}
