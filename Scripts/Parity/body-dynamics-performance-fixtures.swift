// M11 uses the same clothed subjects as Studio portrait review. Leave those recipes untouched.
import Foundation
import PolyEvaluation
import PolyCore

func performanceRecipes() throws -> [String: StudioCharacter] {
    func read(_ name: String) throws -> StudioCharacter {
        let url = URL(fileURLWithPath: "Scripts/StudioPortrait/\(name).mpcharacter")
        return try StudioCharacter.read(Data(contentsOf: url))
    }
    let jump = try read("Theo"), reach = try read("Contact")
    var idle = jump
    idle.motion = .idle
    var walk = StudioCharacter(.theo)
    walk.motion = .walk
    walk.wearsHair = false
    walk.fittings.outerwear = .shirt
    walk.breastDynamics = jump.breastDynamics
    for (frame, turn) in [(12, -19.0), (30, 21.0), (48, 0.0)] {
        var head = StudioCharacter.PoseCue()
        head[.turn] = turn
        try walk.editPose(.add(head), region: .head, frame: frame, last: 60)
    }
    // Combine the M6 left-side mask with the M7 and M8 settings from Reach.
    var combined = jump
    combined.breastDynamics?.mask = try read("Morgan").breastDynamics!.mask
    combined.lowerBodyDynamics = reach.lowerBodyDynamics
    combined.upperBodyDynamics = reach.upperBodyDynamics
    combined.wearsHair = true
    var breathing = combined
    breathing.motion = .idle
    var fast = combined
    fast.speed = 1.25
    return ["Jump": jump, "Idle": idle, "Walk": walk, "Reach": reach,
            "Combined": combined, "Breathing": breathing, "Retimed": fast]
}
