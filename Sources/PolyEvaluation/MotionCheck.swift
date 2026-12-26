import Foundation
import PolyCore
import PolyGeometry
import simd

/// Looks at a clip the way a player would: do the feet stay where they stand, does a loop start again without a jump,
/// does the figure come apart. It also tells how fast the game has to move the figure. Nothing is changed.
public struct MotionCheck: Sendable {
    public enum Problem: String, Sendable, CaseIterable {
        case slidingFoot, footBelowFloor, neverTouchesFloor, loopJumps, suddenJump, gap, stretched, bodyBelowFloor, wrongFall, armTooFarBack
    }

    public struct Finding: Sendable {
        public let problem: Problem
        /// What is wrong, with the place and the size, and what helps.
        public let message: String, fix: String
        public let frame: Int?
        /// In meters, as a factor for `stretched`, or in degrees for `armTooFarBack`.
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
    /// The longest time in which no part of the figure touches the floor.
    public let flight: Flight?
    public let findings: [Finding]
    public let notes: [String]

    public struct Flight: Sendable {
        /// The first and the last frame in the air.
        public let first: Int, last: Int
        public let seconds: Double
        /// How far the balance point of the body rises above where it left the floor, in meters.
        public let rise: Double
        /// How fast the balance point falls, as a share of gravity on Earth. 1 is a real fall.
        public let gravity: Double
    }

    static let mostFrames = 1200
    /// How many times its length an edge may be pulled to.
    static let mostStretch = 4.0
    /// How far behind the chest an upper arm may point, in degrees. In 210 recordings of real people it was 54 at most, and lively moves need some room.
    static let mostBack = 62.0

    /// The body of an armature, prepared once for all its clips.
    public struct Figure: Sendable {
        fileprivate let rig: SkeletonResource, shape: Shape, body: StandingBody?

        /// `body` says how the figure stands. Without it, a body that `StandingBody` knows is found by the names of its bones.
        public init(_ skeletonID: SkeletonID, in scene: DocumentSnapshot, body: StandingBody? = nil) throws {
            guard let rig = scene.skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose an armature.") }
            self.rig = rig
            shape = Shape(rig, scene: scene)
            self.body = body ?? StandingBody(rig, in: scene)
        }
    }

    /// Clips that move this armature, sorted by name.
    public static func clips(of rig: SkeletonResource, in scene: DocumentSnapshot) -> [AnimationClip] {
        let goals = Set(rig.ikConstraints.flatMap(\.objectIDs))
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
    public init(_ clip: AnimationClip, of skeletonID: SkeletonID, in scene: DocumentSnapshot, speed: Double? = nil, cancelled: () -> Bool = { false }) throws {
        try self.init(clip, of: Figure(skeletonID, in: scene), in: scene, speed: speed, cancelled: cancelled)
    }

    /// For several clips of one figure. `scene` is the one that the figure was prepared from.
    public init(_ clip: AnimationClip, of figure: Figure, in scene: DocumentSnapshot, speed given: Double? = nil, cancelled: () -> Bool = { false }) throws {
        let rig = figure.rig, shape = figure.shape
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

        let body = figure.body, human = try? HumanBones(rig)
        if body == nil { notes.append("This armature has no pair of legs with known names, so feet and speed were not checked.") }
        let tall = max(shape.height, 1e-6)

        var lowestPoint = [(y: Double, bone: Int)]()
        var joints = [[SIMD3<Double>]](), soles = [[[SIMD3<Double>]]]()
        var gaps = shape.seams.map { _ in (grown: 0.0, frame: 0) }, stretch = (factor: Self.mostStretch, frame: 0, point: SIMD3<Double>.zero)
        var back = (angle: 0.0, frame: 0, isLeft: true)
        let number = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($0.element.id, $0.offset) }), chest = human.flatMap { number[$0.chest] }
        let smallestGap = tall * 0.012
        var widestGap = smallestGap
        let feet = body.map { body in body.legs.map { shape.soles(of: $0.bones, floor: body.floor, leg: body.legLength) } } ?? []
        // Any foot may stand on a single point, so all of theirs count. Elsewhere a sample tells enough.
        let footed = Set((body?.legs.flatMap(\.bones) ?? []).compactMap { number[$0] }), step = max(1, shape.points.count / 1500)
        let watched = shape.points.indices.filter { $0 % step == 0 || footed.contains(shape.points[$0].owner) }
        for frame in frames {
            if cancelled() { throw CancellationError() }
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
            let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            // Judged where the figure was made, so it may stand, face or travel anywhere.
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: scene.rigCurves, inOwnSpace: true)
            let worlds = rig.joints.map { solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4 }
            let skin = zip(worlds, shape.unbind).map { $0 * $1 }
            joints.append(worlds.map { $0.transformPoint(.zero) })
            if let human, let chest {
                let turn = skin[chest].inverse
                for isLeft in [true, false] {
                    let side = human.side(isLeft: isLeft)
                    guard let a = number[side.upperArm], let b = number[side.forearm],
                          let way = turn.transformDirection(worlds[b].transformPoint(.zero) - worlds[a].transformPoint(.zero)).normalized() else { continue }
                    let angle = asin(max(-1, min(1, -simd_dot(way, human.forward)))) * 180 / .pi
                    if angle > back.angle { back = (angle, frame, isLeft) }
                }
            }
            soles.append(feet.map { $0.map { shape.points[$0].moved(by: skin) } })
            var low = (y: Double.infinity, bone: 0)
            for i in watched { let y = shape.points[i].moved(by: skin).y; if y < low.y { low = (y, shape.points[i].owner) } }
            lowestPoint.append(low)
            // Only the widest gap is reported. The two places that were closest at rest show at once where it cannot be.
            for (i, seam) in shape.seams.enumerated() where shape.reach(seam, skin) - seam.rest >= widestGap {
                let grown = shape.distance(seam) { shape.points[$0].moved(by: skin) } - seam.rest
                if grown > gaps[i].grown { gaps[i] = (grown, frame) }
                widestGap = max(widestGap, grown)
            }
            shape.findStretch(skin, tall * 0.04, frame, &stretch)
        }
        let bones = rig.joints.map(\.name)
        func cm(_ meters: Double) -> String { meters < 0.0995 ? String(format: "%.1f cm", meters * 100) : String(format: "%.2f m", meters) }

        // Travel over the ground.
        let root = body.flatMap { body in rig.joints.firstIndex { $0.id == body.hips } } ?? rig.joints.firstIndex { $0.parentJointID == nil } ?? 0
        var carried = SIMD3<Double>.zero
        if let first = joints.first, let last = joints.last, root < first.count { carried = last[root] - first[root]; carried.y = 0 }
        travel = simd_length(carried)

        // Feet.
        var pace: Double?, worstSlide: Double?
        if let body, feet.allSatisfy({ !$0.isEmpty }) {
            let near = body.floor + body.legLength * 0.006, dt = 1 / Double(clip.fps)
            // For each foot and each step between two frames, the way of the point that stands.
            var ways = [[SIMD3<Double>?]](repeating: [], count: feet.count), lowest = (y: Double.infinity, frame: 0, foot: 0)
            for foot in feet.indices {
                for i in soles.indices {
                    if let low = soles[i][foot].map(\.y).min(), low < lowest.y { lowest = (low, frames[i], foot) }
                    guard i + 1 < soles.count else { continue }
                    let a = soles[i][foot], b = soles[i + 1][foot]
                    let standing = a.indices.filter { a[$0].y < near && b[$0].y < near }.min { a[$0].y + b[$0].y < a[$1].y + b[$1].y }
                    ways[foot].append(standing.map { var way = b[$0] - a[$0]; way.y = 0; return way })
                }
            }
            let paces = ways.joined().compactMap { $0 }.map { -simd_dot($0, body.forward) / dt }.sorted()
            if paces.isEmpty {
                if frames.count > 1 {
                    findings.append(.init(problem: .neverTouchesFloor, message: "No foot ever stands on the floor, which is at \(cm(body.floor)).",
                                          fix: "Lower the hips, or make the move anew with character_moves.", frame: nil, amount: lowest.y - body.floor))
                }
            } else {
                var best = given ?? paces[paces.count / 2]
                if given == nil, abs(best) < body.legLength * 0.06 { best = 0 }
                pace = best
                let ground = body.forward * (-best * dt)
                var worst = (amount: 0.0, frame: frames[0], foot: 0)
                for foot in feet.indices {
                    var drift = SIMD3<Double>.zero
                    for (i, way) in ways[foot].enumerated() {
                        guard let way else { drift = .zero; continue }
                        drift += way - ground
                        if simd_length(drift) > worst.amount { worst = (simd_length(drift), frames[i + 1], foot) }
                    }
                }
                worstSlide = worst.amount
                if worst.amount > body.legLength * 0.04 {
                    findings.append(.init(problem: .slidingFoot,
                        message: "The \(body.legs[worst.foot].name) slides \(cm(worst.amount)) while it stands, at frame \(worst.frame)" + (best == 0 ? "." : String(format: ", when the figure moves at %.2f m/s.", best)),
                        fix: given == nil ? "Keep the foot at one spot, or let it go back evenly while it stands. character_moves makes a clip that does." : "Move the figure at the speed that this check gives without 'speed'.",
                        frame: worst.frame, amount: worst.amount))
                }
            }
            if body.floor - lowest.y > body.legLength * 0.015 {
                findings.append(.init(problem: .footBelowFloor, message: "The \(body.legs[lowest.foot].name) goes \(cm(body.floor - lowest.y)) into the floor at frame \(lowest.frame).",
                                      fix: "Raise the hips or the foot there.", frame: lowest.frame, amount: body.floor - lowest.y))
            }
        } else if body != nil { notes.append("No mesh follows the feet, so sliding was not checked.") }
        self.speed = pace
        slide = worstSlide

        // Falling. In the air nothing holds the body up, so its balance point has to follow gravity.
        var flown: Flight?
        if let body {
            let feetBones = Set(body.legs.flatMap(\.bones))
            if let worst = lowestPoint.indices.filter({ lowestPoint[$0].y.isFinite && !feetBones.contains(rig.joints[lowestPoint[$0].bone].id) }).min(by: { lowestPoint[$0].y < lowestPoint[$1].y }),
               body.floor - lowestPoint[worst].y > body.legLength * 0.015 {
                let deep = body.floor - lowestPoint[worst].y
                findings.append(.init(problem: .bodyBelowFloor, message: "\(bones[lowestPoint[worst].bone]) goes \(cm(deep)) into the floor at frame \(frames[worst]).",
                                      fix: "Raise the hips there, or bend the limb more.", frame: frames[worst], amount: deep))
            }
            let air = lowestPoint.map { $0.y.isFinite && $0.y > body.floor + body.legLength * 0.012 }
            var best = 0..<0, from: Int?
            for i in 0...air.count {
                if i < air.count, air[i] { if from == nil { from = i } }
                else if let start = from { if i - start > best.count { best = start..<i }; from = nil }
            }
            let index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($0.element.id, $0.offset) }), seconds = Double(best.count + 1) / Double(clip.fps)
            // Shorter hops, as in a run, are over before anyone can tell. A figure that never lands is reported above.
            if best.count >= 5, seconds > 0.2, best.count < air.count {
                let heights = best.map { i in body.balance { index[$0].map { joints[i][$0] } ?? .zero }.y }
                // The parabola that fits best: height = a + b t + c t².
                let n = Double(heights.count), mid = (n - 1) / 2, dt = 1 / Double(clip.fps)
                let t = heights.indices.map { (Double($0) - mid) * dt }, t2 = t.map { $0 * $0 }, s2 = t2.reduce(0, +), s4 = t2.map { $0 * $0 }.reduce(0, +)
                let sum = heights.reduce(0, +), c = (n * zip(t2, heights).map(*).reduce(0, +) - s2 * sum) / (n * s4 - s2 * s2), b = zip(t, heights).map(*).reduce(0, +) / s2, a = (sum - c * s2) / n
                let off = zip(t, heights).map { abs(a + b * $0 + c * $0 * $0 - $1) }.max() ?? 0, share = -2 * c / 9.81
                let rise = (heights.max() ?? 0) - min(heights[0], heights[heights.count - 1]) , real = 9.81 * seconds * seconds / 8
                flown = Flight(first: frames[best.lowerBound], last: frames[best.upperBound - 1], seconds: seconds, rise: rise, gravity: share)
                if share < 0.6 || share > 2.5 || off > max(body.legLength * 0.05, rise * 0.12) {
                    findings.append(.init(problem: .wrongFall,
                        message: String(format: "The figure does not fall as a body does. It is in the air for %.2f s from frame \(frames[best.lowerBound]), and its balance point rises %.2f m. In that time a real jump rises %.2f m.", seconds, rise, real),
                        fix: String(format: "Lift the body %.2f m, or keep it in the air for %.2f s, and let its height follow a parabola. character_moves makes jumps and flips that do.", real, (8 * max(rise, 0.01) / 9.81).squareRoot()),
                        frame: frames[best.lowerBound], amount: abs(real - rise)))
                } else if abs(share - 1) > 0.15 { notes.append(String(format: "In the air it falls %.1f times as fast as on Earth. Set the game's gravity to match, or change the speed of the clip.", share)) }
            }
        }
        flight = flown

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
        // Small bodies move faster for their size, as in nature.
        let most = tall * 0.07 * max(1, (1.5 / tall).squareRoot())
        let goesOn = isWhole && loops
        if joints.count > 3 {
            for j in bones.indices {
                let steps = zip(joints, joints.dropFirst()).map { simd_distance($0[j], $1[j]) }
                for i in steps.indices where steps[i] > most && steps[i] > leap.amount {
                    // The step after the end of a loop is its first one.
                    let before = i > 0 ? i - 1 : goesOn ? steps.count - 1 : i + 1, after = i + 1 < steps.count ? i + 1 : goesOn ? 0 : i - 1
                    let around = max(steps[before], steps[after])
                    if steps[i] > 3 * around { leap = (steps[i], frames[i + 1], j) }
                }
            }
        }
        if leap.amount > 0 {
            findings.append(.init(problem: .suddenJump, message: "\(bones[leap.bone]) jumps \(cm(leap.amount)) in a single frame, at frame \(leap.frame).",
                                  fix: "Look at the keys around it. An elbow or knee may flip over there, or the move is too quick for \(clip.fps) frames per second: slow it down, or give it more frames.", frame: leap.frame, amount: leap.amount))
        }

        if let worst = gaps.indices.max(by: { gaps[$0].grown < gaps[$1].grown }), gaps[worst].grown > smallestGap {
            let seam = shape.seams[worst]
            findings.append(.init(problem: .gap, message: "A gap of \(cm(gaps[worst].grown)) opens \(seam.place) at frame \(gaps[worst].frame).",
                                  fix: "Join the parts into one mesh, let them overlap more, or let both follow the bone between them.", frame: gaps[worst].frame, amount: gaps[worst].grown))
        }
        if back.angle > Self.mostBack {
            findings.append(.init(problem: .armTooFarBack, message: String(format: "The \(back.isLeft ? "left" : "right") upper arm points %.0f degrees back from the chest at frame \(back.frame). A shoulder reaches about %.0f.", back.angle, Self.mostBack),
                                  fix: "Swing the arm back less, and bring it forward more.", frame: back.frame, amount: back.angle))
        }
        if stretch.factor > Self.mostStretch {
            let near = zip(bones, joints[frames.firstIndex(of: stretch.frame) ?? 0]).min { simd_distance($0.1, stretch.point) < simd_distance($1.1, stretch.point) }?.0 ?? "a bone"
            findings.append(.init(problem: .stretched, message: String(format: "The mesh near \(near) is pulled to %.1f times its length at frame \(stretch.frame).", stretch.factor),
                                  fix: "Some points follow the wrong bone. Look at the weights there.", frame: stretch.frame, amount: stretch.factor))
        }
        self.findings = findings
        self.notes = notes
    }
}

/// The meshes on an armature, made light enough to look at in every frame.
private struct Shape: Sendable {
    struct Point: Sendable {
        let rest: SIMD3<Double>, bones: SIMD4<Int>, share: SIMD4<Double>
        var owner: Int { (0..<4).max { share[$0] < share[$1] }.map { bones[$0] } ?? 0 }
        func moved(by skin: [simd_double4x4]) -> SIMD3<Double> {
            var sum = SIMD3<Double>.zero
            for i in 0..<4 where share[i] > 0 { sum += skin[bones[i]].transformPoint(rest) * share[i] }
            return sum
        }
    }
    /// A place on a triangle, as shares of its corners.
    struct Spot: Sendable { let corners: SIMD3<Int>, share: SIMD3<Double>, part: Int }
    /// One side of a seam: the triangles there, and places spread over them.
    struct Side: Sendable { var triangles = [SIMD3<Int>](), spots = [Spot]() }
    /// Two parts that touch or nearly touch at rest.
    struct Seam: Sendable { let a, b: Side; var rest: Double; let place: String }
    /// Edges whose ends follow the same few bones, and the ball that holds them at rest.
    struct Bundle: Sendable {
        let bones: [Int]
        var edges = [Int](), low = SIMD3<Double>(repeating: .infinity), high = SIMD3<Double>(repeating: -.infinity)
        /// The most that the shares of the bones change along an edge, for each meter.
        var steepest = 0.0
    }

    private(set) var points = [Point](), edges = [(a: Int, b: Int, length: Double)](), seams = [Seam](), bundles = [Bundle]()
    private var triangles = [SIMD3<Int>]()
    let unbind: [simd_double4x4]
    private(set) var height = 0.0
    private let index: [JointID: Int]

    init(_ rig: SkeletonResource, scene: DocumentSnapshot) {
        index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($0.element.id, $0.offset) })
        let worlds = rig.restWorldMatrices()
        unbind = rig.joints.map { (worlds[$0.id] ?? matrix_identity_double4x4).inverse }
        var parts = [Int](), names = [String]()
        for object in scene.objects.values.sorted(by: { $0.id < $1.id }) {
            guard object.hair == nil, object.garment == nil, object.strap == nil, object.ruffle == nil, let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = scene.meshes[data.meshID] else { continue }
            let world = scene.matrix(of: object.id, asSeenBy: rig), base = points.count
            var place = [UInt64: Int]()
            for vertex in mesh.vertices {
                guard let pull = skin.vertexWeights[vertex.id]?.four else { continue }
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
                for k in 1..<max(2, ring.count - 1) where ring.count > 2 { triangles.append([ring[0], ring[k], ring[k + 1]]) }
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
        bundleEdges()
    }

    private mutating func bundleEdges() {
        var known = [SIMD8<Int32>: Int]()
        for (i, edge) in edges.enumerated() {
            let a = points[edge.a], b = points[edge.b]
            var bones = [Int](), change = 0.0
            for k in 0..<4 { if a.share[k] > 0, !bones.contains(a.bones[k]) { bones.append(a.bones[k]) }; if b.share[k] > 0, !bones.contains(b.bones[k]) { bones.append(b.bones[k]) } }
            bones.sort()
            var key = SIMD8<Int32>(repeating: -1)
            for (k, bone) in bones.enumerated() {
                key[k] = Int32(bone)
                var more = 0.0
                for n in 0..<4 { if a.bones[n] == bone { more += a.share[n] }; if b.bones[n] == bone { more -= b.share[n] } }
                change += abs(more) / 2
            }
            let at = known[key] ?? bundles.count
            if at == bundles.count { known[key] = at; bundles.append(Bundle(bones: bones)) }
            bundles[at].edges.append(i)
            bundles[at].steepest = max(bundles[at].steepest, change / edge.length)
            bundles[at].low = simd_min(bundles[at].low, simd_min(a.rest, b.rest))
            bundles[at].high = simd_max(bundles[at].high, simd_max(a.rest, b.rest))
        }
    }

    /// Finds the edge that is pulled the most. An edge grows at most by the size of its bones, and by how far these carry one spot apart
    /// times how much their shares change along it. So whole bundles can be left out without looking at a single edge.
    func findStretch(_ skin: [simd_double4x4], _ shortest: Double, _ frame: Int, _ worst: inout (factor: Double, frame: Int, point: SIMD3<Double>)) {
        func size(_ m: simd_double3x3) -> Double { (simd_length_squared(m.columns.0) + simd_length_squared(m.columns.1) + simd_length_squared(m.columns.2)).squareRoot() }
        let turns = skin.map(\.upperLeft3x3), sizes = turns.map(size)
        var first: Int?
        for bundle in bundles {
            let center = (bundle.low + bundle.high) / 2, radius = simd_distance(bundle.low, bundle.high) / 2
            var apart = 0.0, grown = 0.0
            for (n, i) in bundle.bones.enumerated() {
                grown = max(grown, sizes[i])
                for j in bundle.bones.dropFirst(n + 1) {
                    apart = max(apart, simd_distance(skin[i].transformPoint(center), skin[j].transformPoint(center)) + size(turns[i] - turns[j]) * radius)
                }
            }
            guard (grown + bundle.steepest * apart) * 1.000001 > worst.factor else { continue }
            for i in bundle.edges {
                let edge = edges[i], a = points[edge.a].moved(by: skin), long = simd_distance(a, points[edge.b].moved(by: skin)), factor = long / edge.length
                // Of two that are pulled alike, the first one counts.
                if long > shortest, factor > worst.factor || first.map({ factor == worst.factor && i < $0 }) == true { worst = (factor, frame, a); first = i }
            }
        }
    }

    /// The two places of a seam that were closest at rest. The sides are never farther apart than these.
    func reach(_ seam: Seam, _ skin: [simd_double4x4]) -> Double {
        let at = { (i: Int) in points[i].moved(by: skin) }
        return simd_distance(place(seam.a.spots[0], at), place(seam.b.spots[0], at)) + 1e-9
    }

    private mutating func findSeams(_ parts: [Int], _ names: [String], _ rig: SkeletonResource) {
        let reach = height * 0.03
        guard reach > 0, Set(parts).count > 1 else { return }
        // Low-poly parts have large faces, so places all over the faces count and not only the corners.
        var spots = [Spot]()
        for corners in triangles {
            let p = points[corners.x].rest, q = points[corners.y].rest, r = points[corners.z].rest
            let long = max(simd_distance(p, q), simd_distance(q, r), simd_distance(r, p)), n = min(12, max(1, Int((long / (reach * 0.5)).rounded(.up))))
            for i in 0...n { for j in 0...(n - i) { spots.append(Spot(corners: corners, share: SIMD3(Double(i), Double(j), Double(n - i - j)) / Double(n), part: parts[corners.x])) } }
        }
        let skip = max(1, spots.count / 40_000)
        if skip > 1 { spots = stride(from: 0, to: spots.count, by: skip).map { spots[$0] } }
        let places = spots.map { spot in place(spot) { points[$0].rest } }
        func cell(_ p: SIMD3<Double>) -> SIMD3<Int32> { SIMD3<Int32>(Int32(clamping: Int((p.x / reach).rounded(.down))), Int32(clamping: Int((p.y / reach).rounded(.down))), Int32(clamping: Int((p.z / reach).rounded(.down)))) }
        var grid = [SIMD3<Int32>: [Int]]()
        for i in spots.indices { grid[cell(places[i]), default: []].append(i) }
        // For every place, the nearest one on each other part.
        var close = [SIMD2<Int>: [(distance: Double, a: Int, b: Int)]]()
        for (c, inside) in grid {
            var near = [Int]()
            for x in -1...1 { for y in -1...1 { for z in -1...1 { near += grid[c &+ SIMD3(Int32(x), Int32(y), Int32(z))] ?? [] } } }
            // Most places have only their own part around them.
            let part = spots[near[0]].part
            guard near.contains(where: { spots[$0].part != part }) else { continue }
            for i in inside {
                let own = spots[i].part, here = places[i]
                var best = [Int: (distance: Double, spot: Int)]()
                for j in near where spots[j].part != own {
                    let d = simd_distance(here, places[j])
                    if d < reach, d < best[spots[j].part]?.distance ?? .infinity { best[spots[j].part] = (d, j) }
                }
                for (other, found) in best { close[[min(own, other), max(own, other)], default: []].append(own < other ? (found.distance, i, found.spot) : (found.distance, found.spot, i)) }
            }
        }
        func side(_ chosen: [Int]) -> Side {
            var side = Side(), known = Set<SIMD3<Int>>(), taken = Set<Int>()
            for i in chosen {
                if side.triangles.count < 32, known.insert(spots[i].corners).inserted { side.triangles.append(spots[i].corners) }
                if side.spots.count < 32, taken.insert(i).inserted { side.spots.append(spots[i]) }
            }
            return side
        }
        // How close any two parts are. An ear and an antler that both sit on the skull stand side by side, and are no joint.
        let apart = close.mapValues { pairs in pairs.map(\.distance).min() ?? .infinity }
        func standSideBySide(_ key: SIMD2<Int>) -> Bool {
            guard let own = apart[key], own > height * 0.005 else { return false }
            func gap(_ a: Int, _ b: Int) -> Double { apart[[min(a, b), max(a, b)]] ?? .infinity }
            return apart.keys.contains { other in
                guard other != key, let base = other.x == key.x ? other.y : other.y == key.x ? other.x : nil else { return false }
                return gap(key.x, base) < own / 2 && gap(key.y, base) < own / 2
            }
        }
        for key in close.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }).prefix(200) where !standSideBySide(key) {
            let pairs = (close[key] ?? []).sorted { ($0.distance, $0.a, $0.b) < ($1.distance, $1.a, $1.b) }
            guard let first = pairs.first else { continue }
            let a = side(pairs.map(\.a)), b = side(pairs.map(\.b))
            // Parts that follow the same bones cannot come apart.
            let pulls = (a.triangles + b.triangles).flatMap { [points[$0.x], points[$0.y], points[$0.z]] }
            guard Set(pulls.map(\.bones)).count > 1 || Set(pulls.map(\.share)).count > 1 else { continue }
            let near = spots[first.b], one = names[spots[first.a].part], other = names[near.part], bone = rig.joints[points[near.corners[near.share.x > 0.34 ? 0 : near.share.y > 0.34 ? 1 : 2]].owner].name
            var seam = Seam(a: a, b: b, rest: 0, place: one == other ? "in “\(one)” near \(bone)" : "between “\(one)” and “\(other)” near \(bone)")
            seam.rest = distance(seam) { points[$0].rest }
            seams.append(seam)
        }
    }

    private func place(_ spot: Spot, _ at: (Int) -> SIMD3<Double>) -> SIMD3<Double> {
        at(spot.corners.x) * spot.share.x + at(spot.corners.y) * spot.share.y + at(spot.corners.z) * spot.share.z
    }

    /// How far the two sides of a seam are apart, from places on each to the faces of the other.
    func distance(_ seam: Seam, _ at: (Int) -> SIMD3<Double>) -> Double {
        var best = Double.infinity
        for (from, to) in [(seam.a, seam.b), (seam.b, seam.a)] {
            let faces = to.triangles.map { (at($0.x), at($0.y), at($0.z)) }
            for spot in from.spots {
                let p = place(spot, at)
                for face in faces { best = min(best, Self.squared(p, face.0, face.1, face.2)) }
            }
        }
        return best.squareRoot()
    }

    /// Squared distance from a point to a triangle.
    private static func squared(_ p: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Double {
        func edge(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
            let e = b - a, long = simd_length_squared(e), t = long > 0 ? min(1, max(0, simd_dot(p - a, e) / long)) : 0
            return simd_distance_squared(p, a + e * t)
        }
        let n = simd_cross(b - a, c - a), area = simd_length_squared(n)
        if area > 1e-24, simd_dot(simd_cross(b - a, p - a), n) >= 0, simd_dot(simd_cross(c - b, p - b), n) >= 0, simd_dot(simd_cross(a - c, p - c), n) >= 0 {
            let d = simd_dot(p - a, n)
            return d * d / area
        }
        return min(edge(a, b), edge(b, c), edge(c, a))
    }

    /// Points on the underside of a shoe.
    func soles(of bones: [JointID], floor: Double, leg: Double) -> [Int] {
        let own = Set(bones.compactMap { index[$0] })
        let found = points.indices.filter { own.contains(points[$0].owner) && points[$0].rest.y < floor + leg * 0.05 }
        let skip = max(1, found.count / 200)
        return stride(from: 0, to: found.count, by: skip).map { found[$0] }
    }
}
