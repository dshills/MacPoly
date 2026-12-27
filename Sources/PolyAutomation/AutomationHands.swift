import Foundation
import PolyCore

/// The hands of a character for scripts: `character.hands`, and the hand settings of `character.add`.
enum AutomationHands {
    static func look(_ a: AutomationRegistry.Action, isDetailed: Bool) throws -> HandModel.Look? {
        if let kind = a.hands, !["full", "simple"].contains(kind) { throw AutomationError("\(a.op): 'hands' must be full or simple.") }
        let settings = [a.handSize, a.fingerLength, a.fingerThickness, a.knuckles, a.nailLength]
        guard isDetailed else {
            guard a.hands != "full", settings.allSatisfy({ $0 == nil }) else { throw AutomationError("\(a.op): a lowPoly character has simple hands. Use detail medium or more for full hands.") }
            return nil
        }
        if a.hands == "simple" { return nil }
        return .init(size: a.handSize ?? 1, fingerLength: a.fingerLength ?? 1, fingerThickness: a.fingerThickness ?? 1, knuckles: a.knuckles ?? 1, nails: a.nailLength ?? 1)
    }

    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, services: AutomationServices) throws -> AutomationAuthoring.Outcome {
        guard let hands = services.poseHands else { throw AutomationError("\(a.op) is not available here.") }
        guard let rig = a.skeletonID, scene.skeletons[rig] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        func ready(_ text: String?, _ field: String) throws -> HandPose.Ready? {
            guard let text else { return nil }
            guard let pose = HandPose.Ready(rawValue: text) else { throw AutomationError("\(a.op): '\(field)' must be one of \(HandPose.Ready.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return pose
        }
        guard let side = HandRequest.Side(rawValue: a.side ?? "both") else { throw AutomationError("\(a.op): 'side' must be left, right or both.") }
        let frame = try a.frame.map { value in
            guard let whole = Int(exactly: value) else { throw AutomationError("\(a.op): 'frame' must be a whole number.") }
            return whole
        }
        guard let grasp = HandGrasp(rawValue: a.grasp ?? "auto") else { throw AutomationError("\(a.op): 'grasp' must be one of \(HandGrasp.allCases.map(\.rawValue).joined(separator: ", ")).") }
        let request = HandRequest(skeletonID: rig, side: side, pose: try ready(a.pose, "pose") ?? (a.gripID == nil ? .relaxed : .hold), toward: try ready(a.toward, "toward"), amount: a.amount ?? 0.5,
                                  curl: a.curl ?? 0, spread: a.spread ?? 0, thumb: a.thumb ?? 0, gripID: a.gripID, movesWrist: a.wrist ?? true, clipID: a.clipID, frame: frame, grasp: grasp)
        do {
            let made = try hands(request, scene)
            var outcome = AutomationAuthoring.Outcome(command: made.command)
            outcome.output = ["touching": made.touching.keys.map(\.rawValue).sorted().map { ["side": $0, "fingers": made.touching[HandRequest.Side(rawValue: $0)!]!] as [String: Any] }, "clips": made.clips, "notes": made.notes]
            return outcome
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
