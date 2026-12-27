import Foundation
import PolyCore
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

        if a.op == "motion.transfer" { return try transfer(a, to: rigID, scene: scene, services: services) }

        var settings = HumanMoveSettings(speed: a.speed ?? 1, fps: a.fps ?? 30, replaces: a.replace ?? false)
        if let moves = a.moves { settings.moves = try moves.map { try HumanMove(word: $0) ?? choice(HumanMove.self, $0, "moves", a.op) } }
        if let style = a.style { settings.style = try choice(HumanMove.Style.self, style, "style", a.op) }
        do {
            if a.op == "character.gun" {
                guard scene.skeletons[rigID] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
                guard let kind = a.gun else { throw AutomationError("\(a.op): 'gun' is missing.") }
                guard let ids = a.ids else { throw AutomationError("\(a.op): 'ids' is missing.") }
                guard let attach = services.attachments else { throw AutomationError("\(a.op) is not available here.") }
                let gun = try choice(HumanGun.self, kind, "gun", a.op)
                if a.moves == nil { settings.moves = gun.moves }
                let made = try scene.gunCommand(GunRequest(gun, skeletonID: rigID, ids: ids, settings: settings), attach: attach)
                return .init(output: ["gunID": made.gunID.uuidString, "boltID": made.pieces.bolt?.uuidString ?? "", "magazineID": made.pieces.magazine?.uuidString ?? "", "isNew": made.isNew,
                                      "hidden": made.hidden.map(\.uuidString), "clips": made.moves.map(describe)], command: try services.swingHair?(made.command, rigID, scene) ?? made.command)
            }
            if a.op == "character.moves" {
                guard scene.skeletons[rigID] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
                let made = try scene.humanMovesCommand(settings, skeletonID: rigID, name: try a.name.map { try AutomationRegistry.name($0) })
                return .init(output: try reply(["clips": made.moves.map(describe)], made.moves, rigID, scene), command: try services.swingHair?(made.command, rigID, scene) ?? made.command)
            }
            guard let id = a.id else { throw AutomationError("\(a.op): 'id' is missing.") }
            var colors = [CharacterBody.Part: SIMD3<Double>]()
            for (part, value) in [(CharacterBody.Part.skin, a.skin), (.hair, a.hair), (.top, a.top), (.bottom, a.bottom), (.shoes, a.shoes), (.eyes, a.eyes), (.lips, a.lips), (.belt, a.belt), (.eyeWhites, a.eyeWhites), (.pupils, a.pupils), (.brows, a.brows), (.mouth, a.mouth), (.nails, a.nails)] {
                guard let value else { continue }
                guard value.count == 4 else { throw AutomationError("\(a.op): '\(part.rawValue)' needs four numbers from 0 to 1.") }
                colors[part] = [value[0], value[1], value[2]]
            }
            let place = a.translation ?? [0, 0, 0]
            guard place.count == 3 else { throw AutomationError("\(a.op): 'translation' needs three numbers.") }
            let style = try a.faceStyle.map { try choice(FaceShape.Style.self, $0, "faceStyle", a.op) } ?? .natural
            let detail = try a.detail.map { try choice(CharacterBody.Detail.self, $0, "detail", a.op) } ?? (style == .anime ? .high : .lowPoly)
            let body = CharacterBody(try a.build.map { try choice(CharacterBody.Build.self, $0, "build", a.op) } ?? .hero, height: a.height, head: a.head, legs: a.legs, width: a.width,
                                     detail: detail, face: FaceShape(style), hand: try AutomationHands.look(a, isDetailed: detail != .lowPoly), colors: colors)
            let name = freeName(try AutomationRegistry.name(a.name), among: scene.objects.values.lazy.map(\.name))
            let made = try scene.characterCommand(body, name: name, objectID: id, skeletonID: rigID, at: [place[0], place[1], place[2]], turn: a.turnDegrees ?? 0,
                                                  expressions: a.expressions ?? true, blinks: a.blinks ?? true, moves: settings)
            let after = made.moves.contains { $0.motion.move.handsOnWeapon > 0 } ? try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot : scene
            return .init(output: try reply(["id": id.uuidString, "name": name, "skeletonID": rigID.uuidString, "clips": made.moves.map(describe),
                                             "expressions": a.expressions == false ? [] : (style == .anime ? FaceExpression.allCases : FaceExpression.basic).map(\.rawValue)], made.moves, rigID, after), command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }

    private static func transfer(_ a: AutomationRegistry.Action, to target: SkeletonID, scene: DocumentSnapshot, services: AutomationServices) throws -> AutomationAuthoring.Outcome {
        guard scene.skeletons[target] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        guard let source = a.sourceSkeletonID, scene.skeletons[source] != nil, source != target else { throw AutomationError("\(a.op): 'sourceSkeletonID' must name another existing armature.") }
        guard let clip = a.clipID, let move = scene.clips[clip] else { throw AutomationError("\(a.op): 'clipID' must name an existing clip.") }
        guard let transfer = services.transferMotion else { throw AutomationError("\(a.op) is not available here.") }
        var options = MoveTransferOptions()
        if let tempo = a.tempo { options.settings.tempo = try choice(MotionTransferSettings.Tempo.self, tempo, "tempo", a.op) }
        if let travel = a.travel { options.settings.travel = try choice(MotionTransferSettings.Travel.self, travel, "travel", a.op) }
        options.settings.facesForward = a.facesForward ?? true
        options.settings.plantsFeet = a.plantFeet ?? true
        options.settings.fps = a.fps
        options.loops = a.loops
        options.name = try a.name.map { try AutomationRegistry.name($0) }
        options.replaces = a.replace ?? false
        if a.startFrame != nil || a.endFrame != nil {
            let from = a.startFrame ?? move.startFrame, to = a.endFrame ?? move.endFrame
            guard from <= to else { throw AutomationError("\(a.op): 'startFrame' has to come before 'endFrame'.") }
            options.frames = from...to
        }
        let bones = a.bones ?? [], sources = a.sourceBones ?? [], still = a.stillBones ?? []
        guard bones.count == sources.count else { throw AutomationError("\(a.op): 'bones' and 'sourceBones' go together, one for one.") }
        let own = Set(scene.skeletons[target]!.joints.map(\.id)), theirs = Set(scene.skeletons[source]!.joints.map(\.id))
        guard own.isSuperset(of: bones + still), theirs.isSuperset(of: sources) else { throw AutomationError("\(a.op): a bone does not belong to its armature.") }
        for (bone, other) in zip(bones, sources) { options.corrections[bone] = .some(other) }
        for bone in still { options.corrections[bone] = .some(nil) }
        do {
            let made = try transfer(clip, source, target, options, scene)
            return .init(output: made.output, command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }

    private static func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ text: String, _ field: String, _ op: String) throws -> T where T.RawValue == String {
        guard let found = T(rawValue: text) else { throw AutomationError("\(op): '\(field)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
        return found
    }

    /// Weapon moves also tell where a handle goes.
    private static func reply(_ output: [String: Any], _ moves: [MadeMove], _ rigID: SkeletonID, _ scene: DocumentSnapshot) throws -> [String: Any] {
        func list(_ v: SIMD3<Double>) -> [Double] { [v.x, v.y, v.z] }
        var output = output
        for isBow in [false, true] where moves.contains(where: { $0.motion.move.handsOnWeapon > 0 && $0.motion.move.gun == nil && $0.motion.move.isBow == isBow }) {
            guard let grip = try scene.weaponGrip(skeletonID: rigID, isBow: isBow) else { continue }
            var item: [String: Any] = ["bone": grip.bone, "position": list(grip.position), "direction": list(grip.direction), "palm": list(grip.palm)]
            if isBow { item["arrow"] = list(grip.fingers) }
            output[isBow ? "bowGrip" : "grip"] = item
        }
        let guns = try HumanGun.allCases.filter { gun in moves.contains { $0.motion.move.gun == gun } }.compactMap { gun -> [String: Any]? in
            guard let grip = try scene.gunGrip(gun, skeletonID: rigID) else { return nil }
            let m = grip.measure
            return ["gun": gun.rawValue, "bone": grip.bone, "position": list(grip.position), "barrel": list(grip.barrel), "up": list(grip.up), "barrelHeight": m.barrelHeight,
                    "back": m.back, "front": m.front, "support": list(m.support), "magazine": list(m.magazine), "bolt": list(m.bolt), "boltTravel": m.travel]
        }
        if !guns.isEmpty { output["gunGrip"] = guns }
        return output
    }

    private static func describe(_ made: MadeMove) -> [String: Any] {
        var item: [String: Any] = ["clipID": made.clipID.uuidString, "name": made.name, "move": made.motion.move.rawValue, "frames": made.motion.frames, "fps": made.motion.fps,
                                   "loops": made.motion.move.loops, "speed": made.motion.speed]
        item["hitFrame"] = made.motion.hitFrame
        item["jumpHeight"] = made.motion.height
        item["seat"] = made.motion.seat.map { ["height": $0.height, "behind": $0.behind] }
        return item
    }
}
