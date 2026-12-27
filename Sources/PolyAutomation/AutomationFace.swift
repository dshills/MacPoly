import Foundation
import PolyCore

/// The script command that shapes a face and gives it a look.
enum AutomationFace {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot) throws -> AutomationAuthoring.Outcome {
        guard let id = a.id, let object = scene.objects[id], object.kind.meshData != nil else { throw AutomationError("\(a.op): 'id' must name a character.") }
        do {
            var now = scene, commands = [DocumentCommand]()
            func add(_ command: DocumentCommand) throws {
                now = try DocumentReducer.apply(command: command, to: now, selection: .init()).get().snapshot
                commands.append(command)
            }
            if a.settings != nil || a.reset == true || a.preset != nil {
                guard let figure = object.figure else { throw AutomationError("\(a.op): this face cannot be shaped. Add a character with faceStyle anime.") }
                var face = a.reset == true ? FaceShape(figure.face.style) : figure.face
                if let word = a.preset {
                    guard let preset = FaceShape.Preset(rawValue: word) else { throw AutomationError("\(a.op): 'preset' is one of \(FaceShape.Preset.allCases.map(\.rawValue).joined(separator: ", ")).") }
                    face = preset.face
                }
                for (name, value) in a.settings ?? [:] {
                    guard let setting = FaceShape.Setting(rawValue: name) else {
                        throw AutomationError("\(a.op): there is no face setting '\(name)'. Use \(FaceShape.Setting.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    guard case .number(let number) = value, (-1...1).contains(number) else { throw AutomationError("\(a.op): '\(name)' needs a number from -1 to 1.") }
                    face[setting] = number
                }
                if face != figure.face { try add(try now.faceCommand(face, on: id)) }
            }
            if let word = a.look {
                guard let look = FaceLook(rawValue: word) else { throw AutomationError("\(a.op): 'look' is one of \(FaceLook.allCases.map(\.rawValue).joined(separator: ", ")).") }
                try add(try now.faceLookCommand(look, amount: a.amount ?? 1, on: id))
            }
            let face = now.objects[id]?.figure?.face
            let expression = now.faceExpression(of: id)
            return .init(output: ["id": id.uuidString, "look": expression?.look.rawValue ?? "",
                                  "amount": expression?.amount ?? 0,
                                  "settings": Dictionary(uniqueKeysWithValues: face.map { face in FaceShape.Setting.allCases.map { ($0.rawValue, face[$0]) } } ?? [])],
                         command: .batch(commands: commands, label: "Shape Face"))
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
