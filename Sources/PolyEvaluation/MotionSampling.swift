import Foundation
import PolyCore
import simd

public extension SkeletonMotion {
    static let mostSamples = 20_000

    /// Reads a clip as the armature really moves in it, with layers, constraints and IK.
    /// `frames` takes a part of the clip. `loops` says whether it starts again. Without it, the clip and its poses tell.
    init(_ clip: AnimationClip, of skeletonID: SkeletonID, in scene: DocumentSnapshot, frames range: ClosedRange<Int>? = nil,
         loops wanted: Bool? = nil, cancelled: () -> Bool = { false }) throws {
        guard let rig = scene.skeletons[skeletonID], !rig.joints.isEmpty else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        var frames = clip.startFrame...clip.endFrame, isCycle = false
        if let range {
            frames = max(range.lowerBound, clip.startFrame)...max(range.lowerBound, clip.startFrame, min(range.upperBound, clip.endFrame))
            guard range.lowerBound <= clip.endFrame, range.upperBound >= clip.startFrame else {
                throw PolyCoreError.invalidOperation("“\(clip.name)” runs from frame \(clip.startFrame) to \(clip.endFrame).")
            }
        } else if let end = clip.terminalKeyFrame, end > clip.endFrame, wanted != false {
            frames = clip.startFrame...end
            isCycle = true
        }
        guard frames.count <= Self.mostSamples else {
            throw PolyCoreError.invalidOperation("“\(clip.name)” has \(frames.count) frames. Choose a part with at most \(Self.mostSamples).")
        }
        // Only this clip, armature and goals matter, however large the project is.
        var poses = [Pose]()
        poses.reserveCapacity(frames.count)
        for frame in frames {
            if cancelled() { throw CancellationError() }
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
            let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            // In the space of the bones at rest, wherever the figure stands now and however large it is there.
            poses.append(Self.pose(SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: scene.rigCurves, inOwnSpace: true).jointWorldMatrices, of: rig))
        }
        // Without a mesh, the motion itself tells more about its feet.
        let hasBody = scene.objects.values.contains { $0.kind.meshData?.skinBinding?.skeletonID == skeletonID }
        self.init(name: clip.name, skeleton: rig, rate: clip.preciseFPS, poses: poses, loops: false, size: hasBody ? BodyMeasure(of: rig, in: scene) : nil)
        loops = poses.count > 2 && (wanted ?? (isCycle || endsAsItBegins))
        // Asked to loop although the ends differ: the way back to the first pose takes one more frame.
        if loops, !isCycle, !endsAsItBegins, var close = poses.first, let last = poses.last {
            var step = last.places[root] - poses[poses.count - 2].places[root], way = last.places[root] - close.places[root]
            step.y = 0
            way.y = 0
            if simd_length(way) > height * 0.05 { close.places = close.places.map { $0 + way + step } }
            self.poses.append(close)
        }
    }

    /// For secondary motion we already have every solved frame, including
    /// the terminal key. A traveling cycle also repeats after its displacement.
    internal static func isCompleteCycle(_ clip: AnimationClip, rig: SkeletonResource, frames: [[JointID: simd_double4x4]]) -> Bool {
        guard frames.count > 2 else { return false }
        if let end = clip.terminalKeyFrame, end > clip.endFrame { return true }
        let samples = frames.map { pose($0, of: rig) }
        return SkeletonMotion(name: clip.name, skeleton: rig, rate: clip.preciseFPS, poses: samples, loops: false).endsAsItBegins
    }

    private var root: Int { skeleton.joints.firstIndex { $0.id == BodyParts(skeleton)[.hips] } ?? skeleton.joints.firstIndex { $0.parentJointID == nil } ?? 0 }
    private var height: Double {
        let first = poses.first?.places ?? []
        guard var low = first.first else { return 0 }
        var high = low
        for p in first { low = simd_min(low, p); high = simd_max(high, p) }
        return (high - low).max()
    }

    /// The last pose is the first one again, and the motion runs through it. A jump that ends as it began is no loop: it comes to rest.
    private var endsAsItBegins: Bool {
        let n = poses.count - 1, tall = height, root = root
        guard n > 5, seconds > 0.3, tall > 1e-6 else { return false }
        func shape(_ i: Int) -> [SIMD3<Double>] {
            let p = poses[i].places
            var base = p[root]
            base.y = 0
            return p.map { $0 - base }
        }
        let first = shape(0), last = shape(n), next = shape(1), before = shape(n - 1)
        guard zip(first, last).allSatisfy({ simd_distance($0, $1) < tall * 0.012 }) else { return false }
        let leaving = zip(next, first).map { $0 - $1 }, coming = zip(last, before).map { $0 - $1 }
        let fast = leaving.map(simd_length).max() ?? 0
        return fast * rate > tall * 0.15 && zip(leaving, coming).allSatisfy { simd_distance($0, $1) < fast * 0.5 }
    }
}

public extension BodyMeasure {
    /// The body on any armature whose legs and arms can be told, whatever its bones are called.
    init?(of rig: SkeletonResource, in scene: DocumentSnapshot) {
        guard let human = BodyParts(rig).human(rig) else { return nil }
        self.init(human, in: scene)
    }
}

/// A move on its way to another armature: one undo step, with what a person or an agent wants to know about it.
public struct BroughtMove: Sendable {
    public let command: DocumentCommand
    public let clip: TransferredClip
    public let match: BoneMatch
    /// How the new clip looks to a player. Nil when it was not looked at yet, which takes far longer than the move itself on a detailed body.
    public private(set) var check: MotionCheck?
    /// How large the figure stands in the project, compared with its bones. 1 until somebody resizes it.
    public let size: Double
    /// Parts that the caller left without a match on purpose.
    let leftOut: Set<BodyPart>
    let skeletonID: SkeletonID

    /// How fast the ground passes below the figure as it stands in the project, in meters per second.
    public var speed: Double { clip.motion.speed * size }

    /// What does not look right yet, in words for a person. Empty when all is well.
    public var concerns: [String] { said(match.missing) + findings.map(\.message) }

    /// The same for scripts and agents, who know which bones they left out.
    public var unexpected: [String] { said(match.missing.filter { !leftOut.contains($0) }) + findings.map(\.message) }

    public var findings: [MotionCheck.Finding] { check?.findings ?? [] }

    private func said(_ missing: [BodyPart]) -> [String] {
        let names = missing.prefix(2).map { "the \($0.title.lowercased())" }.joined(separator: " and ")
        return missing.isEmpty ? [] : [missing.count < 3 ? "No match for \(names), so \(missing.count == 1 ? "it does" : "they do") not follow the move."
            : "\(missing.count) parts of the body have no match and do not follow the move, such as \(names)."]
    }

    /// All that is worth knowing beyond the concerns.
    public var notes: [String] {
        let resized = abs(size - 1) > 0.005 && clip.motion.speed > 0.05
            ? [String(format: "The figure stands %.2f times as large as it was made. The speed given here counts that in, the speed from a motion check does not.", size)] : []
        return clip.motion.notes + (check?.notes ?? []) + resized
    }

    /// The same move with a look at every frame of it. `scene` is the project it was made for.
    public func checked(in scene: DocumentSnapshot, cancelled: () -> Bool = { false }) throws -> BroughtMove {
        var after = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        guard let made = after.clips[clip.clipID], let now = after.skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("The motion could not be written.") }
        // The check knows bones by plain names.
        if (try? HumanBones(now)) == nil, let plain = BodyParts(now).human(now) { after.skeletons[skeletonID] = plain.skeleton }
        var result = self
        result.check = try MotionCheck(made, of: skeletonID, in: after, cancelled: cancelled)
        return result
    }
}

public extension DocumentSnapshot {
    /// Brings a motion to an armature of this project. Corrections name a source bone by target bone, or nil to leave the target bone out.
    /// Without a name the clip is called after the figure and the move. Without `checks` nobody looked at the result yet.
    func bringMove(_ motion: SkeletonMotion, to skeletonID: SkeletonID, corrections: [JointID: JointID?] = [:], settings: MotionTransferSettings = .init(),
                   name: String? = nil, replaces: Bool = false, shows: Bool = true, checks: Bool = true, cancelled: () -> Bool = { false }) throws -> BroughtMove {
        guard let rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose the armature that gets the move.") }
        var match = BoneMatch(from: motion.skeleton, to: rig)
        for (target, source) in corrections { match.set(source, for: target) }
        let made = try MotionTransfer.transfer(motion, to: rig, match: match, size: BodyMeasure(of: rig, in: self), outline: outline(of: rig), settings: settings, cancelled: cancelled)
        let written = try transferCommand(made, to: skeletonID, name: name ?? transferredName(motion.name, from: motion.skeleton, to: rig), replaces: replaces, shows: shows)
        let move = BroughtMove(command: written.command, clip: written.clip, match: match, check: nil,
                           size: rigPlace(of: rig).map { cbrt(abs($0.determinant)) } ?? 1, leftOut: Set(match.missing.filter { part in match.targetParts[part].map { corrections[$0] == .some(.none) } ?? false }), skeletonID: skeletonID)
        return checks ? try move.checked(in: self, cancelled: cancelled) : move
    }

    /// The outermost points of the skin that each bone carries, at rest and as seen by the armature.
    func outline(of rig: SkeletonResource) -> [JointID: [SIMD3<Double>]] {
        var ways = [SIMD3<Double>]()
        for x in -1...1 { for y in -1...1 { for z in -1...1 where (x, y, z) != (0, 0, 0) { ways.append(simd_normalize([Double(x), Double(y), Double(z)])) } } }
        var best = [Int: [(far: Double, point: SIMD3<Double>)]]()
        for object in objects.values.sorted(by: { $0.id < $1.id }) {
            guard let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = meshes[data.meshID] else { continue }
            let world = matrix(of: object.id, asSeenBy: rig)
            for vertex in mesh.vertices {
                guard let pull = skin.vertexWeights[vertex.id] else { continue }
                let strongest = (0..<4).max { pull.weights[$0] < pull.weights[$1] } ?? 0, owner = Int(pull.jointIndices[strongest])
                guard rig.joints.indices.contains(owner) else { continue }
                let p = world.transformPoint(SIMD3(pgVec3d: vertex.position))
                var mine = best[owner] ?? ways.map { _ in (-Double.infinity, .zero) }
                for (k, way) in ways.enumerated() { let far = simd_dot(p, way); if far > mine[k].far { mine[k] = (far, p) } }
                best[owner] = mine
            }
        }
        return Dictionary(uniqueKeysWithValues: best.map { (rig.joints[$0].id, Array(Set($1.map(\.point)))) })
    }
}
