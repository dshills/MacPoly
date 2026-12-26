import Foundation
import PolyCore
import simd

/// Goes through clips and looks for a hand or a forearm, with everything worn on it, that runs into what hangs from a strap.
public struct StrapArmCheck: Sendable {
    public struct Finding: Sendable, Equatable {
        public let clip: String
        /// The bone of the hanging piece, and the object that runs into it.
        public let piece: String, arm: String
        public let frame: Int
        /// How far it goes in, in meters.
        public let depth: Double
    }

    private struct Piece {
        let name: String
        var rest = [SIMD3<Double>](), bones = SIMD4<Int>.zero, share = SIMD4<Double>.zero
        /// Planes around the piece: a direction and how far the piece reaches that way.
        var planes = [(way: SIMD3<Double>, far: Double)](), middle = SIMD3<Double>.zero, radius = 0.0
    }
    private struct Point { let object: ObjectID, rest: SIMD3<Double>, bones: SIMD4<Int>, share: SIMD4<Double> }

    /// The worst moment of each clip and hanging piece that has one.
    public static func findings(for wearer: ObjectID, clips: [AnimationClip]? = nil, every: Int = 1, in scene: DocumentSnapshot, cancelled: () -> Bool = { false }) throws -> [Finding] {
        guard let rig = scene.objects[wearer]?.kind.meshData?.skinBinding.flatMap({ scene.skeletons[$0.skeletonID] }) else { return [] }
        let human = try HumanBones(rig), parents = Dictionary(rig.joints.map { ($0.id, $0.parentJointID) }, uniquingKeysWith: { a, _ in a }), low = Set([human.left.forearm, human.right.forearm])
        /// Whether a bone belongs to a forearm or a hand.
        let isArm = rig.joints.map { joint -> Bool in
            var next: JointID? = joint.id
            while let now = next { if low.contains(now) { return true }; next = parents[now] ?? nil }
            return false
        }
        let ways = (0..<240).map { i -> SIMD3<Double> in
            let y = 1 - 2 * (Double(i) + 0.5) / 240, r = (1 - y * y).squareRoot(), a = Double(i) * 2.399963
            return [cos(a) * r, y, sin(a) * r]
        }
        var pieces = [Piece](), points = [Point]()
        for (id, object) in scene.objects {
            guard let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = scene.meshes[data.meshID] else { continue }
            let place = scene.matrix(of: id, asSeenBy: rig)
            var own = [Int: Piece]()
            withExtendedLifetime(mesh) {
                for vertex in mesh.vertices {
                    guard let pull = skin.vertexWeights[vertex.id]?.four else { continue }
                    let rest = place.transformPoint(SIMD3(pgVec3d: vertex.position)), bones = SIMD4<Int>((0..<4).map { min(Int(pull.jointIndices[$0]), rig.joints.count - 1) }), share = SIMD4<Double>(pull.weights)
                    if object.strap != nil, let hook = (0..<4).first(where: { share[$0] > 0 && rig.joints[bones[$0]].name.hasPrefix("Hook ") }) {
                        own[bones[hook], default: Piece(name: rig.joints[bones[hook]].name, bones: bones, share: share)].rest.append(rest)
                    } else if (0..<4).reduce(0.0, { isArm[bones[$1]] ? $0 + share[$1] : $0 }) > 0.5 { points.append(Point(object: id, rest: rest, bones: bones, share: share)) }
                }
            }
            for var piece in own.values {
                piece.middle = piece.rest.reduce(.zero, +) / Double(piece.rest.count)
                piece.radius = piece.rest.map { simd_distance($0, piece.middle) }.max() ?? 0
                piece.planes = ways.map { way in (way, piece.rest.map { simd_dot($0, way) }.max() ?? 0) }
                piece.rest = []
                pieces.append(piece)
            }
        }
        guard !pieces.isEmpty else { return [] }
        let rest = rig.restWorldMatrices(), unbind = rig.joints.map { (rest[$0.id] ?? matrix_identity_double4x4).inverse }
        var found = [Finding]()
        for clip in clips ?? MotionCheck.clips(of: rig, in: scene) {
            var worst = [String: Finding]()
            for frame in stride(from: clip.startFrame, through: max(clip.endFrame, clip.startFrame), by: max(1, every)) {
                if cancelled() { throw CancellationError() }
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: scene.rigCurves, inOwnSpace: true)
                let moves = zip(rig.joints, unbind).map { (solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4) * $1 }
                func blend(_ bones: SIMD4<Int>, _ share: SIMD4<Double>) -> simd_double4x4 {
                    var sum = simd_double4x4()
                    for k in 0..<4 where share[k] > 0 { sum += moves[bones[k]] * share[k] }
                    return sum
                }
                let posed = points.map { blend($0.bones, $0.share).transformPoint($0.rest) }
                for piece in pieces {
                    // Back to where the piece is at rest. It is stiff, so one step does it for all of it.
                    let back = blend(piece.bones, piece.share).inverse
                    for (point, now) in zip(points, posed) {
                        let p = back.transformPoint(now)
                        guard simd_distance(p, piece.middle) < piece.radius else { continue }
                        var depth = Double.infinity
                        for plane in piece.planes { depth = min(depth, plane.far - simd_dot(plane.way, p)); if depth <= 0 { break } }
                        if depth > worst[piece.name]?.depth ?? 0 { worst[piece.name] = Finding(clip: clip.name, piece: piece.name, arm: scene.objects[point.object]?.name ?? "", frame: frame, depth: depth) }
                    }
                }
            }
            found += worst.values.sorted { $0.piece < $1.piece }
        }
        return found
    }
}
