import Foundation
import PolyCore
import PolyEvaluation

// The four stages of the Try Alice preview, before drawing. Keep inputs
// fixed without relying on a particular source picture or Vision version.
let runs = Int(CommandLine.arguments.dropFirst().first ?? "3") ?? 0
guard runs > 0 else { fatalError("Supply a positive number of runs.") }
var body = CharacterBody(.realistic, height: 1.72, head: 0.139, legs: 0.557, width: 0.818,
                         detail: .medium, face: FaceShape.Preset.defiant.face,
                         colors: [.top: [0.162, 0.009, 0.024], .bottom: [0.888, 0.624, 0.418]])
body.bareLegs = true

func time() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
func ms(_ duration: UInt64) -> String { String(format: "%.2f", Double(duration) / 1e6) }
print("run fit_ms pose_ms grip_ms face_ms total_ms objects triangles")
for run in 1...runs {
    let initial = DocumentSnapshot.makeEmpty(), id = ObjectID()
    let start = time()
    let made = try NewFigure.add(body, name: "Preview", objectID: id, expressions: true, blinks: false,
                                 moves: .init(moves: []), hair: .ribbonBraids, skirt: .storybook, to: initial)
    let scene = try DocumentReducer.apply(command: made.command, to: initial, selection: .init()).get().snapshot
    let fitted = time()
    let carry = try scene.humanMovesCommand(.init(moves: [.shoulderCarry]), skeletonID: made.skeletonID, name: "Preview")
    let command = try HairMotion.adding(to: carry.command, of: made.skeletonID, in: scene)
    let posed = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    let animated = time()
    let equipped = try CarryMotion.withMallet(for: made.skeletonID, moves: carry.moves, name: "Preview",
                                               height: body.height, in: posed)
    let held = time()
    let expression = try equipped.faceLookCommand(.smirk, amount: 0.48, on: id)
    let ready = try DocumentReducer.apply(command: expression, to: equipped, selection: .init()).get().snapshot
    let end = time()

    guard let state = ready.faceExpression(of: id), state.look == .smirk, state.amount == 0.48,
          let clip = carry.moves.first?.clipID, ready.clips[clip] != nil,
          let hair = made.hairID, equipped.objects[hair]?.hair?.drawn == .ribbonBraids,
          equipped.objects.values.contains(where: { $0.name == "Preview Mallet" }),
          equipped.ruffles(on: id).count == 4 else { fatalError("Incomplete storybook figure") }
    var triangles = 0
    for mesh in equipped.meshes.values {
        guard mesh.validate().isValid else { fatalError("Invalid mesh") }
        triangles += mesh.cornerCount - 2 * mesh.faceCount
    }
    print(run, ms(fitted - start), ms(animated - fitted), ms(held - animated), ms(end - held), ms(end - start), equipped.objects.count, triangles)
}
