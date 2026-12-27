import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyExchange

// Build a dressed figure in code, export one walking clip as GLB and record what MacPoly shows on every frame.
// This is the native side of Scripts/Parity/walk_rotation.sh.
enum SampleFailure: Error { case usage, geometry(String), evaluation(Int, [String]), blocked([String]) }

/// What rig_consumer.py compares on one frame. Matrices are column by column.
struct Sample: Encodable {
    let frame: Int
    var heads = [String: SIMD3<Double>](), matrices = [String: [Double]]()
    var points = [String: [SIMD3<Double>]](), tracked = [String: [SIMD3<Double>]]()
}
/// The same bones and points before anything moves them.
struct Bind: Encodable { var bones = [String: [Double]](), tracked = [String: [SIMD3<Double>]]() }
struct Fixture: Encodable {
    let move: String, clip: String, turn: Double, swing: Double, fps: Int, frames: Int, speed: Double
    let forward: SIMD3<Double>, floor: Double, leg: Double, joints: Int, shapes: Int
    /// Bones by side: forearm, twist, hand, foot, toes.
    let bones: [String: [String: String]]
    /// The boot object, and which of its tracked points lie under each foot.
    let boots: String, soles: [String: [Int]]
    /// The part of the cycle in which a foot stands, and where in the cycle each foot comes down. See `Gait.walk` in HumanMoves.swift.
    let stance: Double, strikes: [String: Double]
    /// Exporter remarks that had to be accepted.
    let losses: [String]
}

func numbers(_ m: simd_double4x4) -> [Double] { (0..<16).map { m[$0 / 4][$0 % 4] } }
func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
    try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
}

let arguments = CommandLine.arguments
guard arguments.count == 5, let move = HumanMove(rawValue: arguments[1]), move == .walk || move == .carryWalk,
      let turn = Double(arguments[2]), let swing = Double(arguments[3]) else { throw SampleFailure.usage }
let folder = URL(fileURLWithPath: arguments[4])

// The Atelier proportions, boots, gloves and skirt of NewFigureTests.checkFreeFingers.
var body = CharacterBody(.realistic, height: 1.72, head: 0.124, legs: 0.60, width: 0.8176034496533231, detail: .medium, face: FaceShape.Preset.atelier.face)
body.bareLegs = true
let place: SIMD3<Double> = turn == 0 ? .zero : [2, 0, -1]
let empty = DocumentSnapshot.makeEmpty(), wearer = ObjectID(), carries = move.isCarry
let made = try NewFigure.add(body, name: "Ada", objectID: wearer, at: place, turn: turn, blinks: false, moves: .init(moves: [move]),
                             hair: nil, skirt: .storybook, mallet: carries, to: empty)
var scene = try run(made.command, empty)
guard let step = made.moves.first(where: { $0.motion.move == move }), var clip = scene.clips[step.clipID] else { throw SampleFailure.geometry("clip") }
guard let rig = scene.skeletons[made.skeletonID] else { throw SampleFailure.geometry("rig") }
let human = try HumanBones(rig), measure = BodyMeasure(human, in: scene)
let titles = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.name) })
guard Set(titles.values).count == rig.joints.count else { throw SampleFailure.geometry("bone names") }

// A walk barely turns the wrists: empty hands follow the forearm, and a carried mallet holds the right one still.
// Key a roll to and fro on both hands, so that the bones in the forearms have something to share.
let evaluator = SceneEvaluator()
for (side, sign) in [(human.left, 1.0), (human.right, -1.0)] where swing != 0 {
    guard let hand = rig.joints.first(where: { $0.id == side.hand }), let end = clip.terminalKeyFrame else { throw SampleFailure.geometry("hand keys") }
    let along = simd_normalize(hand.restLocalTransform.translation), target = TrackTarget.jointRotation(rig.id, hand.id)
    let keys = try (clip.startFrame...end).map { frame -> Keyframe in
        let packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame, quality: .full)
        guard let worlds = packet.skeletons.first(where: { $0.id == rig.id })?.jointWorldMatrices, let above = worlds[side.forearm], let own = worlds[hand.id] else { throw SampleFailure.geometry("hand") }
        let phase = Double(frame - clip.startFrame) / Double(end - clip.startFrame)
        let roll = Quatd(axis: along, angleDegrees: sign * swing * sin(2 * .pi * phase))
        guard let local = try (roll * Transform.decompose(matrix: above.inverse * own).rotation).normalized() else { throw SampleFailure.geometry("hand turn") }
        return Keyframe(tick: clip.tick(atFrame: frame), value: .quat(local))
    }
    clip.tracks.removeAll { $0.target == target }
    clip.tracks.append(AnimationTrack(target: target, keyframes: keys))
}
scene.clips[clip.id] = clip
scene.renderSettings.activeClipID = clip.id

// Follow the same vertices from rest through the whole clip.
func piece(_ kind: Garment.Kind, _ objects: [ObjectID: SceneObject]) throws -> SceneObject {
    guard let found = objects.values.first(where: { $0.garment?.kind == kind }) else { throw SampleFailure.geometry("\(kind)") }
    return found
}
func surface(_ id: ObjectID, _ packet: RenderPacket) throws -> [UInt64: SIMD3<Double>] {
    guard let shown = packet.instances.first(where: { $0.objectID == id }), let mesh = packet.meshes[shown.contentKey]?.meshHandle else { throw SampleFailure.geometry(id.uuidString) }
    return withExtendedLifetime(mesh) {
        let used = Set(mesh.corners.map(\.vertexID))
        return Dictionary(uniqueKeysWithValues: mesh.vertices.filter { used.contains($0.id) }.map { ($0.id, shown.worldMatrix.transformPoint(SIMD3(pgVec3d: $0.position))) })
    }
}
let boots = try piece(.boots, scene.objects), gloves = try piece(.gloves, scene.objects)
var still = scene
for id in [boots.id, gloves.id] {
    guard var data = still.objects[id]?.kind.meshData else { throw SampleFailure.geometry("mesh") }
    data.skinBinding = nil
    data.shapeKeys = []
    still.objects[id]?.kind = .mesh(data)
}
let resting = evaluator.evaluate(snapshot: still, clipID: nil, frame: 0, quality: .full)
let bootRest = try surface(boots.id, resting), gloveRest = try surface(gloves.id, resting)
guard let pulls = boots.kind.meshData?.skinBinding?.vertexWeights else { throw SampleFailure.geometry("boot weights") }
let floor = place.y + measure.floor
var soles = [String: [Int]](), bootIDs = [UInt64]()
for (key, side) in [("L", human.left), ("R", human.right)] {
    let own = Set([side.foot, side.toes].compactMap { $0 })
    let under = bootRest.filter { id, point in
        guard point.y < floor + measure.leg * 0.05, let pull = pulls[id] else { return false }
        return (0..<4).reduce(0.0) { $0 + (own.contains(rig.joints[Int(pull.jointIndices[$1])].id) ? Double(pull.weights[$1]) : 0) } > 0.5
    }.keys.sorted()
    guard under.count > 20 else { throw SampleFailure.geometry("sole \(key)") }
    soles[key] = Array(bootIDs.count..<bootIDs.count + under.count)
    bootIDs += under
}
let gloveAll = gloveRest.keys.sorted(), gloveIDs = stride(from: 0, to: gloveAll.count, by: max(1, gloveAll.count / 600)).map { gloveAll[$0] }
var bind = Bind()
for bone in rig.joints { bind.bones[bone.name] = numbers(bone.inverseBindMatrix.inverse) }
bind.tracked = [boots.name: bootIDs.map { bootRest[$0]! }, gloves.name: gloveIDs.map { gloveRest[$0]! }]

// A loop is also compared where it starts again.
let last = clip.terminalKeyFrame ?? clip.endFrame
var samples = [Sample]()
for frame in clip.startFrame...last {
    let packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame, quality: .full)
    guard !packet.hasBlockingErrors, let posed = packet.skeletons.first(where: { $0.id == rig.id }), posed.failure == nil else {
        throw SampleFailure.evaluation(frame, packet.diagnostics.map(\.message))
    }
    var sample = Sample(frame: frame - clip.startFrame)
    for bone in rig.joints {
        guard let matrix = posed.jointWorldMatrices[bone.id] else { throw SampleFailure.geometry(bone.name) }
        sample.heads[bone.name] = matrix.transformPoint(.zero)
        sample.matrices[bone.name] = numbers(matrix)
    }
    let boot = try surface(boots.id, packet), glove = try surface(gloves.id, packet)
    sample.tracked = try [boots.name: bootIDs.map { id in guard let p = boot[id] else { throw SampleFailure.geometry("boot point") }; return p },
                          gloves.name: gloveIDs.map { id in guard let p = glove[id] else { throw SampleFailure.geometry("glove point") }; return p }]
    if let mallet = made.malletID, let name = scene.objects[mallet]?.name {
        let all = try surface(mallet, packet).sorted { $0.key < $1.key }.map(\.value)
        sample.points[name] = stride(from: 0, to: all.count, by: max(1, all.count / 160)).map { all[$0] }
    }
    samples.append(sample)
}

// The same request as "macpoly export --clip". The other clips stay in the scene.
var options = GLBExportOptions(clipID: clip.id)
let report = GLBExporter.preflightGLBExport(snapshot: scene, options: options)
guard !report.isBlocked else { throw SampleFailure.blocked(report.errors.map(\.message)) }
options.approvedLosses = report.requiredLossCodes
try GLBExporter.exportGLB(snapshot: scene, options: options).data.write(to: folder.appendingPathComponent("Walk.glb"))

func names(_ side: HumanBones.Side, _ key: String) throws -> [String: String] {
    guard let twist = rig.joints.first(where: { $0.name == "Forearm Twist.\(key)" }), let toes = side.toes else { throw SampleFailure.geometry("bones \(key)") }
    return ["forearm": titles[side.forearm]!, "twist": twist.name, "hand": titles[side.hand]!, "foot": titles[side.foot]!, "toes": titles[toes]!]
}
let fixture = Fixture(move: move.rawValue, clip: clip.name, turn: turn, swing: swing, fps: clip.fps, frames: samples.count, speed: step.motion.speed,
                      forward: Quatd(axis: [0, 1, 0], angleDegrees: turn).rotate([0, 0, 1]), floor: floor, leg: measure.leg, joints: rig.joints.count,
                      shapes: scene.objects[wearer]?.kind.meshData?.shapeKeys.count ?? 0,
                      bones: try ["L": names(human.left, "L"), "R": names(human.right, "R")], boots: boots.name, soles: soles, stance: 0.60, strikes: ["L": 0, "R": 0.5],
                      losses: report.losses.map { "\($0.code.rawValue): \($0.message)" })
let encoder = JSONEncoder()
encoder.outputFormatting = .sortedKeys
try encoder.encode(samples).write(to: folder.appendingPathComponent("reference.json"))
try encoder.encode(bind).write(to: folder.appendingPathComponent("bind.json"))
try encoder.encode(fixture).write(to: folder.appendingPathComponent("fixture.json"))
print("Sampled", samples.count, "frames,", rig.joints.count, "bones,", bootIDs.count, "sole points and", gloveIDs.count, "glove points")
