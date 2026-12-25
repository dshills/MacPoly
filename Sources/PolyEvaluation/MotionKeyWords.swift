import Foundation
import PolyCore

extension MotionKeys {
    /// What a rule does, to go after the name of its object: “is carried by ‘Truck’”.
    static func words(_ rule: ObjectConstraint, in scene: DocumentSnapshot) -> String {
        func name(_ id: ObjectID?) -> String { id.flatMap { scene.objects[$0] }.map { "‘\($0.name)’" } ?? "something that was deleted" }
        func name(_ link: BoneLink) -> String {
            guard let bone = scene.bone(link) else { return "a bone that was deleted" }
            let owner = link.characterID.flatMap { scene.objects[$0]?.name } ?? scene.skeletons[link.skeletonID]?.name
            return "‘\(bone.name)’" + (owner.map { " of ‘\($0)’" } ?? "")
        }
        let target = rule.bone.map { name($0) } ?? name(rule.kind.dependency)
        switch rule.kind {
        case .childOf: return "is carried by \(target)"
        case .attachToBone: return "is attached to \(target)"
        case .trackTo: return "aims at \(target)"
        case .copyLocation: return "takes its position from \(target)"
        case .copyRotation: return "takes its rotation from \(target)"
        case .copyScale: return "takes its size from \(target)"
        case .limitLocation: return "keeps its position within limits"
        case .limitRotation: return "keeps its rotation within limits"
        case .orbitAround: return "orbits around \(target)"
        case .followCurve: return "follows \(target)"
        case .followPath: return "follows a path"
        case .rule(let kind):
            switch kind {
            case .distance: return "keeps its distance from \(target)"
            case .surface(_, let ground): return ground == nil ? "stays on a level floor" : "stays on \(target)"
            case .match: return "matches \(target)"
            case .limitScale: return "keeps its size within limits"
            case .mix(let members): return "follows \(list(members.map { member in member.bone.map { name($0) } ?? name(member.objectID) }))" + (members.count > 1 ? " together" : "")
            case .move: return "moves in step with \(target)"
            }
        }
    }
}
