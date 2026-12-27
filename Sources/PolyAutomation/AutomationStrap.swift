import Foundation
import PolyCore

/// The script command for straps, lacing and what hangs from them.
enum AutomationStrap {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot) throws -> AutomationAuthoring.Outcome {
        guard let rig = a.skeletonID, scene.skeletons[rig] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        guard let wearer = scene.wearer(following: rig) else { throw AutomationError("\(a.op): no mesh follows this armature, so there is nobody to wear a strap.") }
        do {
            let set = try a.strapSet.map { name in
                guard let set = StrapSet(rawValue: name.lowercased()) else { throw AutomationError("\(a.op): 'strapSet' must be one of \(StrapSet.allCases.map(\.rawValue).joined(separator: ", ")).") }
                return set
            }
            let made = try scene.strapChange(on: wearer, set: set, edit: a.strap, target: a.id, remove: a.remove ?? false)
            let after = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot, report = after.strapReport(made.straps)
            let straps: [[String: Any]] = report.map { ["id": $0.id.uuidString, "name": $0.name, "triangles": $0.triangles, "hooks": $0.hooks] }
            return .init(output: ["straps": straps, "triangles": report.reduce(0) { $0 + $1.triangles }], command: made.command)
        } catch let error as AutomationError { throw error } catch { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
