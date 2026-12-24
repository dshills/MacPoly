import Foundation
import PolyCore
import PolyGeometry
import simd

/// Looks at a clip the way a player would: do the feet stay where they stand, does a loop start again without a jump,
/// does the figure come apart. It also tells how fast the game has to move the figure. Nothing is changed.
public struct MotionCheck: Sendable {
    public enum Problem: String, Sendable, CaseIterable {
        case slidingFoot, footBelowFloor, neverTouchesFloor, loopJumps, suddenJump, gap, stretched
    }

    public struct Finding: Sendable {
        public let problem: Problem
        /// What is wrong, with the place and the size, and what helps.
        public let message: String, fix: String
        public let frame: Int?
        /// In meters, or as a factor for `stretched`.
        public let amount: Double
    }

    public let clipID: ClipID
    public let name: String
    public let fps: Int
    public let seconds: Double
    /// True when the clip is set up to start again.
    public let loops: Bool
    /// How fast the ground passes under the planted feet, in meters per second. Nil when no foot was found or none touches the floor.
    public let speed: Double?
    /// How far the clip itself carries the hips over the ground, in meters.
    public let travel: Double
    /// The farthest a planted foot drifts from its spot while it stands, in meters.
    public let slide: Double?
    public let findings: [Finding]
    public let notes: [String]

    static let mostFrames = 1200

    /// Clips that move this armature, sorted by name.
    public static func clips(of rig: SkeletonResource, in scene: DocumentSnapshot) -> [AnimationClip] {
        let goals = Set(rig.ikConstraints.compactMap(\.targetObjectID))
        return scene.clips.values.filter { clip in
            clip.actionTargets(in: scene).contains { target in
                switch target {
                case .jointRotation(let id, _), .jointTranslation(let id, _), .jointScale(let id, _): id == rig.id
                case .objectTranslation(let id): goals.contains(id)
                default: false
                }
            }
        }.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
    }

    /// `speed` is how fast the game moves the figure. Without it, the speed that suits the feet best is used.
    public init(_ clip: AnimationClip, of skeletonID: SkeletonID, in scene: DocumentSnapshot, speed given: Double? = nil, cancelled: () -> Bool = { false }) throws {
        guard let rig = scene.skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        clipID = clip.id
        name = clip.name
        fps = clip.fps
        loops = clip.terminalKeyFrame != nil
        var findings = [Finding](), notes = [String]()

        // Every frame, and for a loop also the one where it starts again.
        var frames = Array(clip.startFrame...clip.endFrame)
        if let end = clip.terminalKeyFrame, end > clip.endFrame { frames.append(end) }
        seconds = Double((frames.last ?? 0) - clip.startFrame) / Double(clip.fps)
        var isWhole = true
        if frames.count > Self.mostFrames {
            frames = Array(frames.prefix(Self.mostFrames))
            isWhole = false
            notes.append("Only the first \(Self.mostFrames) frames were checked.")
        }

        let shape = Shape(rig, scene: scene)
        let human = try? HumanBones(rig), size = human.map { BodyMeasure($0, in: scene) }
        if human == nil { notes.append("This armature has no pair of legs with known names, so feet and speed were not checked.") }
        let tall = max(shape.height, 1e-6)

        var joints = [[SIMD3<Double>]](), soles = [[[SIMD3<Double>]]]()
        var gaps = shape.seams.map { _ in (grown: 0.0, frame: 0) }, stretch = (factor: 1.0, frame: 0, point: SIMD3<Double>.zero)
        let feet = human.map { body in [true, false].map { shape.soles(of: body.side(isLeft: $0), floor: size?.floor ?? 0, leg: size?.leg ?? 1) } } ?? []
        for frame in frames {
            if cancelled() { throw CancellationError() }
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
            let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: scene.rigCurves)
            let worlds = rig.joints.map { solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4 }
            let skin = zip(worlds, shape.unbind).map { $0 * $1 }
            joints.append(worlds.map { $0.transformPoint(.zero) })
            soles.append(feet.map { $0.map { shape.points[$0].moved(by: skin) } })
            for (i, seam) in shape.seams.enumerated() {
                let a = seam.a.map { shape.points[$0].moved(by: skin) }, b = seam.b.map { shape.points[$0].moved(by: skin) }
                let grown = Self.nearest(a, b) - seam.rest
                if grown > gaps[i].grown { gaps[i] = (grown, frame) }
            }
            for edge in shape.edges {
                let a = shape.points[edge.a].moved(by: skin), long = simd_distance(a, shape.points[edge.b].moved(by: skin))
                if long > tall * 0.04, long / edge.length > stretch.factor { stretch = (long / edge.length, frame, a) }
            }
        }
        let bones = rig.joints.map(\.name)
        func cm(_ meters: Double) -> String { meters < 0.0995 ? String(format: "%.1f cm", meters * 100) : String(format: "%.2f m", meters) }

        // Travel over the ground.
        let root = human.flatMap { body in rig.joints.firstIndex { $0.id == body.hips } } ?? rig.joints.firstIndex { $0.parentJointID == nil } ?? 0
        var carried = SIMD3<Double>.zero
        if let first = joints.first, let last = joints.last, root < first.count { carried = last[root] - first[root]; carried.y = 0 }
        travel = simd_length(carried)

        // Feet.
        var pace: Double?, worstSlide: Double?
        if let human, let size, feet.allSatisfy({ !$0.isEmpty }) {
            let near = size.floor + size.leg * 0.006, dt = 1 / Double(clip.fps)
            // For each foot and each step between two frames, the way of the point that stands.
            var ways = [[SIMD3<Double>?]](repeating: [], count: 2), lowest = (y: Double.infinity, frame: 0, foot: 0)
            for foot in 0..<2 {
                for i in soles.indices {
                    if let low = soles[i][foot].map(\.y).min(), low < lowest.y { lowest = (low, frames[i], foot) }
                    guard i + 1 < soles.count else { continue }
                    let a = soles[i][foot], b = soles[i + 1][foot]
                    let standing = a.indices.filter { a[$0].y < near && b[$0].y < near }.min { a[$0].y + b[$0].y < a[$1].y + b[$1].y }
                    ways[foot].append(standing.map { var way = b[$0] - a[$0]; way.y = 0; return way })
                }
            }
            let paces = ways.joined().compactMap { $0 }.map { -simd_dot($0, human.forward) / dt }.sorted()
            if paces.isEmpty {
                if frames.count > 1 {
                    findings.append(.init(problem: .neverTouchesFloor, message: "No foot ever stands on the floor, which is at \(cm(size.floor)).",
                                          fix: "Lower the hips, or make the move anew with character_moves.", frame: nil, amount: lowest.y - size.floor))
                }
            } else {
                var best = given ?? paces[paces.count / 2]
                if given == nil, abs(best) < size.leg * 0.06 { best = 0 }
                pace = best
                let ground = human.forward * (-best * dt)
                var worst = (amount: 0.0, frame: frames[0], foot: 0)
                for foot in 0..<2 {
                    var drift = SIMD3<Double>.zero
                    for (i, way) in ways[foot].enumerated() {
                        guard let way else { drift = .zero; continue }
                        drift += way - ground
                        if simd_length(drift) > worst.amount { worst = (simd_length(drift), frames[i + 1], foot) }
                    }
                }
                worstSlide = worst.amount
                if worst.amount > size.leg * 0.04 {
                    findings.append(.init(problem: .slidingFoot,
                        message: "The \(worst.foot == 0 ? "left" : "right") foot slides \(cm(worst.amount)) while it stands, at frame \(worst.frame)" + (best == 0 ? "." : String(format: ", when the figure moves at %.2f m/s.", best)),
                        fix: given == nil ? "Keep the foot at one spot, or let it go back evenly while it stands. character_moves makes a clip that does." : "Move the figure at the speed that this check gives without 'speed'.",
                        frame: worst.frame, amount: worst.amount))
                }
            }
            if size.floor - lowest.y > size.leg * 0.015 {
                findings.append(.init(problem: .footBelowFloor, message: "The \(lowest.foot == 0 ? "left" : "right") foot goes \(cm(size.floor - lowest.y)) into the floor at frame \(lowest.frame).",
                                      fix: "Raise the hips or the foot there.", frame: lowest.frame, amount: size.floor - lowest.y))
            }
        } else if human != nil { notes.append("No mesh follows the feet, so sliding was not checked.") }
        self.speed = pace
        slide = worstSlide

        // Loops.
        if isWhole, loops, joints.count > 2 {
            let n = joints.count - 1
            var worst = (amount: 0.0, bone: 0), kink = (amount: 0.0, bone: 0)
            for j in bones.indices {
                let jump = simd_distance(joints[n][j] - carried, joints[0][j])
                if jump > worst.amount { worst = (jump, j) }
                let turn = simd_distance(joints[1][j] - joints[0][j], joints[n][j] - joints[n - 1][j])
                if turn > kink.amount { kink = (turn, j) }
            }
            // Quick moves turn sharply everywhere. Only a turn that stands out is a seam.
            let usual = (1..<n).map { i in simd_distance(joints[i + 1][kink.bone] - joints[i][kink.bone], joints[i][kink.bone] - joints[i - 1][kink.bone]) }.max() ?? 0
            if worst.amount > tall * 0.008 {
                findings.append(.init(problem: .loopJumps, message: "\(bones[worst.bone]) jumps \(cm(worst.amount)) where the loop starts again, at frame \(frames[n]).",
                                      fix: "Give frame \(frames[n]) the same pose as frame \(frames[0]).", frame: frames[n], amount: worst.amount))
            } else if kink.amount * Double(fps) / 30 > tall * 0.045, kink.amount > 1.8 * usual {
                findings.append(.init(problem: .loopJumps, message: "\(bones[kink.bone]) changes its speed at once where the loop starts again, at frame \(frames[n]).",
                                      fix: "Let the motion run evenly through the first and last pose.", frame: frames[n], amount: kink.amount))
            }
        } else if !loops, joints.count > 2, ["idle", "walk", "run", "cycle", "loop"].contains(where: clip.name.lowercased().contains) {
            notes.append("The name sounds like a loop, but the clip does not start again. Give it a loop frame if it should.")
        }

        // One frame in which something moves far more than in the frames around it.
        var leap = (amount: 0.0, frame: 0, bone: 0)
        if joints.count > 3 {
            for j in bones.indices {
                let steps = zip(joints, joints.dropFirst()).map { simd_distance($0[j], $1[j]) }
                for i in steps.indices where steps[i] > tall * 0.07 && steps[i] > leap.amount {
                    let around = [i - 1, i + 1].filter(steps.indices.contains).map { steps[$0] }.max() ?? 0
                    if steps[i] > 3 * around { leap = (steps[i], frames[i + 1], j) }
                }
            }
        }
        if leap.amount > 0 {
            findings.append(.init(problem: .suddenJump, message: "\(bones[leap.bone]) jumps \(cm(leap.amount)) in a single frame, at frame \(leap.frame).",
                                  fix: "Look at the keys around it. An elbow or knee may flip over there.", frame: leap.frame, amount: leap.amount))
        }

        if let worst = gaps.indices.max(by: { gaps[$0].grown < gaps[$1].grown }), gaps[worst].grown > tall * 0.012 {
            let seam = shape.seams[worst]
            findings.append(.init(problem: .gap, message: "A gap of \(cm(gaps[worst].grown)) opens \(seam.place) at frame \(gaps[worst].frame).",
                                  fix: "Join the parts into one mesh, let them overlap more, or let both follow the bone between them.", frame: gaps[worst].frame, amount: gaps[worst].grown))
        }
        if stretch.factor > 4 {
            let near = zip(bones, joints[frames.firstIndex(of: stretch.frame) ?? 0]).min { simd_distance($0.1, stretch.point) < simd_distance($1.1, stretch.point) }?.0 ?? "a bone"
            findings.append(.init(problem: .stretched, message: String(format: "The mesh near \(near) is pulled to %.1f times its length at frame \(stretch.frame).", stretch.factor),
                                  fix: "Some points follow the wrong bone. Look at the weights there.", frame: stretch.frame, amount: stretch.factor))
        }
        self.findings = findings
        self.notes = notes
    }

    private static func nearest(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double {
        var best = Double.infinity
        for p in a { for q in b { best = min(best, simd_distance_squared(p, q)) } }
        return best.squareRoot()
    }
}

/// The meshes on an armature, made light enough to look at in every frame.
private struct Shape {
    struct Point {
        let rest: SIMD3<Double>, bones: SIMD4<Int>, share: SIMD4<Double>
        var owner: Int { (0..<4).max { share[$0] < share[$1] }.map { bones[$0] } ?? 0 }
        func moved(by skin: [simd_double4x4]) -> SIMD3<Double> {
            var sum = SIMD3<Double>.zero
            for i in 0..<4 where share[i] > 0 { sum += skin[bones[i]].transformPoint(rest) * share[i] }
            return sum
        }
    }
    /// Two parts that touch or nearly touch at rest.
    struct Seam { let a, b: [Int]; let rest: Double; let place: String }

    private(set) var points = [Point](), edges = [(a: Int, b: Int, length: Double)](), seams = [Seam]()
    let unbind: [simd_double4x4]
    private(set) var height = 0.0
    private let index: [JointID: Int]

    init(_ rig: SkeletonResource, scene: DocumentSnapshot) {
        index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($0.element.id, $0.offset) })
        let worlds = rig.restWorldMatrices()
        unbind = rig.joints.map { (worlds[$0.id] ?? matrix_identity_double4x4).inverse }
        var parts = [Int](), names = [String]()
        for object in scene.objects.values.sorted(by: { $0.id < $1.id }) {
            guard let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = scene.meshes[data.meshID] else { continue }
            let world = scene.worldMatrix(objectID: object.id), base = points.count
            var place = [UInt64: Int]()
            for vertex in mesh.vertices {
                guard let pull = skin.vertexWeights[vertex.id] else { continue }
                var bones = SIMD4<Int>.zero, share = SIMD4<Double>.zero
                for i in 0..<4 where Int(pull.jointIndices[i]) < rig.joints.count { bones[i] = Int(pull.jointIndices[i]); share[i] = max(0, Double(pull.weights[i])) }
                let sum = share.sum()
                guard sum > 1e-6 else { continue }
                place[vertex.id] = points.count
                points.append(Point(rest: world.transformPoint(SIMD3(pgVec3d: vertex.position)), bones: bones, share: share / sum))
            }
            // Parts of the mesh that hang together.
            var leader = Array(base..<points.count)
            func top(_ i: Int) -> Int { var i = i; while leader[i - base] != i { leader[i - base] = leader[leader[i - base] - base]; i = leader[i - base] }; return i }
            var seen = Set<SIMD2<Int>>()
            let corners = mesh.corners
            for face in mesh.faces {
                let ring = (0..<Int(face.cornerCount)).compactMap { place[corners[Int(face.cornerStart) + $0].vertexID] }
                guard ring.count > 1 else { continue }
                for k in ring.indices {
                    let a = ring[k], b = ring[(k + 1) % ring.count]
                    leader[top(a) - base] = top(b)
                    guard edges.count < 60_000, seen.insert([min(a, b), max(a, b)]).inserted else { continue }
                    let long = simd_distance(points[a].rest, points[b].rest)
                    if long > 1e-6 { edges.append((a, b, long)) }
                }
            }
            for i in base..<points.count { parts.append(top(i)) }
            names += Array(repeating: object.name, count: points.count - base)
        }
        let bones = rig.joints.compactMap { worlds[$0.id]?.transformPoint(.zero).y }, all = points.isEmpty ? bones : points.map(\.rest.y)
        height = (all.max() ?? 1) - (all.min() ?? 0)
        findSeams(parts, names, rig)
    }

    private mutating func findSeams(_ parts: [Int], _ names: [String], _ rig: SkeletonResource) {
        let reach = height * 0.03
        guard reach > 0, Set(parts).count > 1 else { return }
        let skip = max(1, points.count / 20_000)
        var grid = [SIMD3<Int32>: [Int]]()
        func cell(_ p: SIMD3<Double>) -> SIMD3<Int32> { SIMD3<Int32>(Int32(clamping: Int((p.x / reach).rounded(.down))), Int32(clamping: Int((p.y / reach).rounded(.down))), Int32(clamping: Int((p.z / reach).rounded(.down)))) }
        for i in stride(from: 0, to: points.count, by: skip) { grid[cell(points[i].rest), default: []].append(i) }
        var close = [SIMD2<Int>: [(distance: Double, a: Int, b: Int)]]()
        for i in stride(from: 0, to: points.count, by: skip) {
            let c = cell(points[i].rest)
            for x in -1...1 { for y in -1...1 { for z in -1...1 {
                for j in grid[c &+ SIMD3(Int32(x), Int32(y), Int32(z))] ?? [] where parts[i] < parts[j] {
                    let d = simd_distance(points[i].rest, points[j].rest)
                    if d < reach { close[[parts[i], parts[j]], default: []].append((d, i, j)) }
                }
            } } }
        }
        for key in close.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }).prefix(400) {
            let pairs = (close[key] ?? []).sorted { $0.distance < $1.distance }
            var a = [Int](), b = [Int]()
            for pair in pairs where a.count < 40 || b.count < 40 {
                if a.count < 40, !a.contains(pair.a) { a.append(pair.a) }
                if b.count < 40, !b.contains(pair.b) { b.append(pair.b) }
            }
            guard let first = pairs.first else { continue }
            // Parts that follow the same bones cannot come apart.
            guard Set((a + b).map { points[$0].bones }).count > 1 || Set((a + b).map { points[$0].share }).count > 1 else { continue }
            let one = names[first.a], other = names[first.b], bone = rig.joints[points[first.b].owner].name
            seams.append(Seam(a: a, b: b, rest: first.distance, place: one == other ? "in “\(one)” near \(bone)" : "between “\(one)” and “\(other)” near \(bone)"))
        }
    }

    /// Points on the underside of a shoe.
    func soles(of side: HumanBones.Side, floor: Double, leg: Double) -> [Int] {
        let own = Set([side.foot, side.toes].compactMap { $0.flatMap { index[$0] } })
        let found = points.indices.filter { own.contains(points[$0].owner) && points[$0].rest.y < floor + leg * 0.05 }
        let skip = max(1, found.count / 200)
        return stride(from: 0, to: found.count, by: skip).map { found[$0] }
    }
}
