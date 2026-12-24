import Foundation
import simd

/// Script commands for ready characters and their motion.
enum AutomationCharacters {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, services: AutomationServices) throws -> AutomationAuthoring.Outcome {
        guard let rigID = a.skeletonID else { throw AutomationError("\(a.op): 'skeletonID' is missing.") }
        if a.op == "motion.check" {
            guard scene.skeletons[rigID] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
            guard let check = services.checkMotion else { throw AutomationError("\(a.op) is not available here.") }
            let clips = try check(rigID, a.clipID, a.speed, scene)
            guard a.clipID == nil || !clips.isEmpty else { throw AutomationError("\(a.op): 'clipID' must name a clip that moves this armature.") }
            return .init(output: ["clips": clips])
        }

        var settings = HumanMoveSettings(speed: a.speed ?? 1, fps: a.fps ?? 30, replaces: a.replace ?? false)
        if let moves = a.moves { settings.moves = try moves.map { try choice(HumanMove.self, $0, "moves", a.op) } }
        if let style = a.style { settings.style = try choice(HumanMove.Style.self, style, "style", a.op) }
        do {
            if a.op == "character.moves" {
                guard scene.skeletons[rigID] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
                let made = try scene.humanMovesCommand(settings, skeletonID: rigID, name: try a.name.map { try AutomationRegistry.name($0) })
                return .init(output: ["clips": made.moves.map(describe)], command: made.command)
            }
            guard let id = a.id else { throw AutomationError("\(a.op): 'id' is missing.") }
            var colors = [CharacterBody.Part: SIMD3<Double>]()
            for (part, value) in [(CharacterBody.Part.skin, a.skin), (.hair, a.hair), (.top, a.top), (.bottom, a.bottom), (.shoes, a.shoes), (.eyes, a.eyes)] {
                guard let value else { continue }
                guard value.count == 4 else { throw AutomationError("\(a.op): '\(part.rawValue)' needs four numbers from 0 to 1.") }
                colors[part] = [value[0], value[1], value[2]]
            }
            let place = a.translation ?? [0, 0, 0]
            guard place.count == 3 else { throw AutomationError("\(a.op): 'translation' needs three numbers.") }
            let body = CharacterBody(try a.build.map { try choice(CharacterBody.Build.self, $0, "build", a.op) } ?? .hero, height: a.height, head: a.head, legs: a.legs, width: a.width, colors: colors)
            let made = try scene.characterCommand(body, name: try AutomationRegistry.name(a.name), objectID: id, skeletonID: rigID, at: [place[0], place[1], place[2]], turn: a.turnDegrees ?? 0, moves: settings)
            return .init(output: ["id": id.uuidString, "skeletonID": rigID.uuidString, "clips": made.moves.map(describe)], command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }

    private static func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ text: String, _ field: String, _ op: String) throws -> T where T.RawValue == String {
        guard let found = T(rawValue: text) else { throw AutomationError("\(op): '\(field)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
        return found
    }

    private static func describe(_ made: MadeMove) -> [String: Any] {
        var item: [String: Any] = ["clipID": made.clipID.uuidString, "name": made.name, "move": made.motion.move.rawValue, "frames": made.motion.frames, "fps": made.motion.fps,
                                   "loops": made.motion.move.loops, "speed": made.motion.speed]
        item["hitFrame"] = made.motion.hitFrame
        item["jumpHeight"] = made.motion.height
        return item
    }
}
