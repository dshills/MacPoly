import Foundation
import PolyCore
import simd

/// The path of an object or a bone through a clip, and the poses around the playhead.
/// These are drawn over the view. They are never part of a render packet, so
/// neither renders nor exports can contain them.
public struct MotionTrails: Sendable, Equatable {
    public enum Subject: Sendable, Hashable {
        case object(ObjectID)
        case bone(SkeletonID, JointID)
    }

    public struct Path: Sendable, Equatable {
        public let subject: Subject
        public let frames: [Int]
        public let points: [SIMD3<Double>]
        /// Where a key sits, in frames, with its position.
        public let keys: [(frame: Double, point: SIMD3<Double>)]

        public static func == (a: Path, b: Path) -> Bool {
            a.subject == b.subject && a.frames == b.frames && a.points == b.points
                && a.keys.map(\.frame) == b.keys.map(\.frame) && a.keys.map(\.point) == b.keys.map(\.point)
        }
    }

    public struct Ghost: Sendable, Equatable {
        public let frame: Int
        /// Pairs of line ends in world space.
        public let lines: [SIMD3<Double>]
    }

    public struct Request: Sendable, Hashable {
        public var subjects: [Subject]
        public var clipID: ClipID
        public var range: ClosedRange<Int>
        /// Frames of the ghosts.
        public var ghosts: [Int]
        public init(subjects: [Subject], clipID: ClipID, range: ClosedRange<Int>, ghosts: [Int] = []) {
            self.subjects = subjects
            self.clipID = clipID
            self.range = range
            self.ghosts = ghosts
        }
    }

    /// Long ranges are sampled more coarsely. Key positions stay exact.
    public static let maximumSamples = 512
    public static let maximumSubjects = 64
    public static let maximumKeys = 512
    public static let maximumGhosts = 20
    public static let maximumGhostLines = 6000

    public let paths: [Path]
    public let ghosts: [Ghost]
    /// Above one, only every so many frames were sampled.
    public let stride: Int

    /// Evaluates only transforms and bones, never whole scenes. Safe to run off the main thread.
    public static func sample(_ snapshot: DocumentSnapshot, _ request: Request) throws -> MotionTrails {
        guard let clip = snapshot.clips[request.clipID] else { throw PolyCoreError.clipNotFound(request.clipID) }
        guard !request.subjects.isEmpty, request.subjects.count <= maximumSubjects else {
            throw PolyCoreError.invalidOperation("Show trails for 1 to \(maximumSubjects) objects or bones.")
        }
        guard request.ghosts.count <= maximumGhosts else { throw PolyCoreError.invalidOperation("Show at most \(maximumGhosts) ghosts.") }
        guard (request.ghosts + [request.range.lowerBound, request.range.upperBound]).allSatisfy({ $0.magnitude <= 1_000_000_000 }) else {
            throw PolyCoreError.invalidOperation("The frame range is too large.")
        }
        for subject in request.subjects {
            switch subject {
            case .object(let id): guard snapshot.objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
            case .bone(let rig, let id):
                guard snapshot.skeletons[rig]?.joints.contains(where: { $0.id == id }) == true else {
                    throw PolyCoreError.invalidOperation("The bone is missing.")
                }
            }
        }
        let rigs = Set(request.subjects.compactMap { if case .bone(let id, _) = $0 { return id }; return nil })
        let count = request.range.upperBound - request.range.lowerBound + 1
        let step = max(1, (count + maximumSamples - 1) / maximumSamples)
        var frames = Array(Swift.stride(from: request.range.lowerBound, through: request.range.upperBound, by: step))
        if frames.last != request.range.upperBound { frames.append(request.range.upperBound) }

        let curves = snapshot.rigCurves
        struct Moment { var worlds: [ObjectID: simd_double4x4]; var rigs: [SkeletonID: EvaluatedSkeleton]; var pose: EvaluatedPose }
        func moment(_ tick: Int64, rigs wanted: Set<SkeletonID>) throws -> Moment {
            try Task.checkCancellation()
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: request.clipID, tick: tick)
            guard !result.hasErrors else { throw PolyCoreError.invalidAnimationParameter(result.diagnostics.map(\.message).joined(separator: " ")) }
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: result.pose)
            var solved = [SkeletonID: EvaluatedSkeleton]()
            for id in wanted {
                guard let rig = snapshot.skeletons[id] else { continue }
                solved[id] = try SkinningEvaluator.checkedSkeleton(rig, pose: result.pose, objectWorldMatrices: worlds, curves: curves)
            }
            return Moment(worlds: worlds, rigs: solved, pose: result.pose)
        }
        func place(_ subject: Subject, _ moment: Moment) -> SIMD3<Double> {
            switch subject {
            case .object(let id): return moment.worlds[id]?.transformPoint(.zero) ?? .zero
            // The tail shows how a bone swings. Its head often does not move at all.
            case .bone(let rig, let id): return moment.rigs[rig]?.bones.first { $0.jointID == id }?.tailWorld ?? .zero
            }
        }

        var points = [[SIMD3<Double>]](repeating: [], count: request.subjects.count)
        for frame in frames {
            let now = try moment(clip.tick(atFrame: frame), rigs: rigs)
            for (i, subject) in request.subjects.enumerated() { points[i].append(place(subject, now)) }
        }

        // Keys may lie between frames, so they are placed by their own time.
        let first = clip.tick(atFrame: request.range.lowerBound), last = clip.tick(atFrame: request.range.upperBound)
        var times = [[Int64]](repeating: [], count: request.subjects.count)
        for (i, subject) in request.subjects.enumerated() {
            var found = Set<Int64>()
            for track in clip.tracks where Self.moves(subject, track.target) {
                for key in track.keyframes where (first...last).contains(key.tick) { found.insert(key.tick) }
            }
            times[i] = Array(found.sorted().prefix(maximumKeys))
        }
        var marks = [Int64: Moment]()
        for tick in Set(times.joined()).sorted().prefix(maximumKeys) { marks[tick] = try moment(tick, rigs: rigs) }
        let rate = clip.preciseFPS
        let paths = request.subjects.enumerated().map { i, subject in
            Path(subject: subject, frames: frames, points: points[i], keys: times[i].compactMap { tick in
                marks[tick].map { (TimeClock.ticksToSeconds(tick) * rate, place(subject, $0)) }
            })
        }

        var ghosts = [Ghost]()
        if !request.ghosts.isEmpty {
            // A bone shows the whole figure. An object shows the edges of its own mesh.
            let objects = Array(Set(request.subjects.compactMap { subject -> ObjectID? in
                if case .object(let id) = subject { return id }
                return nil
            })).sorted()
            var figures = rigs
            for id in objects { if let rig = snapshot.objects[id]?.kind.meshData?.skinBinding?.skeletonID { figures.insert(rig) } }
            for frame in request.ghosts {
                let now = try moment(clip.tick(atFrame: frame), rigs: figures)
                var lines = [SIMD3<Double>]()
                for id in rigs.sorted() {
                    for bone in now.rigs[id]?.bones ?? [] where lines.count < maximumGhostLines * 2 { lines += [bone.headWorld, bone.tailWorld] }
                }
                for id in objects { lines += try outline(id, snapshot: snapshot, worlds: now.worlds, rigs: now.rigs, pose: now.pose, room: maximumGhostLines - lines.count / 2) }
                ghosts.append(Ghost(frame: frame, lines: lines))
            }
        }
        return MotionTrails(paths: paths, ghosts: ghosts, stride: step)
    }

    private static func moves(_ subject: Subject, _ target: TrackTarget) -> Bool {
        switch (subject, target) {
        case (.object(let id), .objectTranslation(let other)), (.object(let id), .objectRotation(let other)), (.object(let id), .objectScale(let other)): return id == other
        case (.bone(_, let id), .jointTranslation(_, let other)), (.bone(_, let id), .jointRotation(_, let other)), (.bone(_, let id), .jointScale(_, let other)): return id == other
        default: return false
        }
    }

    /// Cage edges after skinning, or a cross when the object has no mesh. Dense meshes show an even share of their edges.
    private static func outline(_ id: ObjectID, snapshot: DocumentSnapshot, worlds: [ObjectID: simd_double4x4],
                                rigs: [SkeletonID: EvaluatedSkeleton], pose: EvaluatedPose, room: Int) throws -> [SIMD3<Double>] {
        guard room > 3, let object = snapshot.objects[id], let world = worlds[id] else { return [] }
        guard let data = object.kind.meshData, let mesh = snapshot.meshes[data.meshID] else {
            return [[0.1, 0, 0], [0, 0.1, 0], [0, 0, 0.1]].flatMap { [world.transformPoint(-$0), world.transformPoint($0)] }
        }
        let rig = data.skinBinding?.skeletonID
        let shown = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: world, shapeKeys: data.shownShapeKeys(), skinBinding: data.skinBinding,
                                                 evaluatedSkeleton: rig.flatMap { rigs[$0] }, pose: pose, skeleton: rig.flatMap { snapshot.skeletons[$0] })
        let edges = shown.edges, step = max(1, (edges.count + room - 1) / room)
        var lines = [SIMD3<Double>]()
        lines.reserveCapacity(min(edges.count, room) * 2)
        for i in Swift.stride(from: 0, to: edges.count, by: step) {
            guard let a = shown.findVertex(id: edges[i].v0), let b = shown.findVertex(id: edges[i].v1) else { continue }
            lines.append(world.transformPoint(SIMD3(pgVec3d: a.position)))
            lines.append(world.transformPoint(SIMD3(pgVec3d: b.position)))
        }
        return lines
    }
}
