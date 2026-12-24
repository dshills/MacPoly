import Foundation
import PolyCore
import simd

/// Points that move on their own, from a file with its own idea of points.
enum PointMotionReader {
    /// `seconds` holds the time of each sample, in order. `behind` is the file's point for each vertex. `read` hands over the file's points of a sample.
    static func cache(_ mesh: MeshHandle, name: String, behind: [Int]?, seconds: [Double], read: (Int) throws -> [SIMD3<Double>]) throws -> MeshCache {
        guard let first = seconds.first, let last = seconds.last, last > first else { throw ExchangeError.invalidInput("The points never move.") }
        let gaps = zip(seconds, seconds.dropFirst()).map { $1 - $0 }.filter { $0 > 1e-6 }
        let shortest = gaps.min() ?? 1.0 / 24, mean = (last - first) / Double(seconds.count - 1)
        // Evenly spaced samples stay as they are. Others are read at an even pace.
        let isEven = seconds.count <= PhysicsWorld.maximumFrames && gaps.count == seconds.count - 1 && (gaps.max() ?? 0) - shortest < mean * 1e-3 + 2e-6 && (0.001...100_000).contains(1 / mean)
        var fps = 1 / mean, frames = seconds.count
        if !isEven {
            fps = min(Double(PhysicsWorld.maximumFrames - 1) / (last - first), 1 / max(shortest, 1.0 / 240))
            frames = Int(((last - first) * fps - 1e-4).rounded(.up)) + 1
        }
        var recorder = try MeshMotion.Recorder(mesh: mesh, frameCount: frames, onDisk: true)
        var low = 0, held = [Int: [SIMD3<Double>]]()
        func points(_ sample: Int) throws -> [SIMD3<Double>] {
            if let known = held[sample] { return known }
            let made = try read(sample)
            held = held.filter { abs($0.key - sample) <= 1 }
            held[sample] = made
            return made
        }
        for frame in 0..<frames {
            try Task.checkCancellation()
            // Reading hands out temporary buffers, which would otherwise pile up.
            try autoreleasepool {
                var now: [SIMD3<Double>]
                if isEven { now = try read(frame) } else {
                    let time = min(last, first + Double(frame) / fps)
                    while low + 2 < seconds.count, seconds[low + 1] <= time { low += 1 }
                    let share = min(1, max(0, (time - seconds[low]) / max(1e-9, seconds[low + 1] - seconds[low])))
                    now = try points(low)
                    if share > 1e-4 {
                        let next = try points(low + 1)
                        guard next.count == now.count else { throw ExchangeError.invalidInput("The number of points changes.") }
                        now = zip(now, next).map { $0 + ($1 - $0) * share }
                    }
                }
                guard behind.map({ $0.allSatisfy(now.indices.contains) }) ?? (now.count == mesh.vertexCount) else { throw ExchangeError.invalidInput("The number of points changes.") }
                try recorder.append(behind.map { list in list.map { now[$0] } } ?? now)
            }
        }
        return MeshCache(motion: try recorder.motion(fps: fps, startFrame: 0), name: name, delay: first)
    }

    /// Why a mesh stands still, in plain words.
    static func explain(_ error: any Error, _ title: String) throws -> String {
        switch error {
        case let error as PolyCoreError: "‘\(title)’ keeps its first shape. \(error.localizedDescription)"
        case ExchangeError.invalidInput: "‘\(title)’ keeps its first shape, because its moving points are damaged or change in number."
        default: throw error
        }
    }
}

/// Curves as Alembic and USD store them: all points in one list, with a count for each curve.
struct CurveSet {
    enum Kind { case linear, bezier, bSpline, catmullRom }

    static let maximum = 64

    let points: [SIMD3<Double>]
    let counts: [Int]
    let widths: [Double]
    let kind: Kind
    let isClosed: Bool
    /// Smooth curves start and end exactly at their outer points.
    var isPinned = false

    struct Strand {
        let range: Range<Int>
        let radius: Double
        let set: CurveSet

        /// The curve for all points of the file, at rest or at another time.
        func source(_ all: [SIMD3<Double>]) -> CurveSource? {
            guard range.upperBound <= all.count else { return nil }
            return set.curve(Array(all[range]), radius: radius)
        }
    }

    var isValid: Bool {
        !points.isEmpty && points.allSatisfy(\.isFinite) && counts.allSatisfy { $0 > 0 && $0 <= points.count } && counts.count <= points.count && counts.reduce(0, +) == points.count
    }

    /// The curves that have a length.
    var strands: [Strand] {
        var start = 0, result = [Strand]()
        for (number, count) in counts.enumerated() {
            let range = start..<start + count
            start += count
            let length = zip(points[range], points[range].dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
            guard length > 0, length.isFinite else { continue }
            // Files often give a width without meaning it, so a curve never gets thicker than a twentieth of its length.
            let width = (widths.count == points.count ? widths[range.lowerBound] : widths.count == counts.count ? widths[number] : widths.first) ?? 0
            result.append(Strand(range: range, radius: max(1e-6, width.isFinite && width > 0 && width < length / 20 ? width / 2 : length / 200), set: self))
        }
        return result
    }

    private func curve(_ points: [SIMD3<Double>], radius: Double) -> CurveSource? {
        let last = points.count - 1
        switch kind {
        case .linear: return CurveSource(points: points.map { CurvePoint($0) }, basis: .poly, cyclic: isClosed, bevelRadius: radius)
        case .bezier:
            guard points.count >= 4 else { return nil }
            let knots = stride(from: 0, to: points.count, by: 3).map { i in
                CurvePoint(points[i], incoming: i > 0 ? points[i - 1] : isClosed ? points[last] : nil, outgoing: i < last ? points[i + 1] : nil)
            }
            return CurveSource(points: knots, basis: .bezier, cyclic: isClosed, bevelRadius: radius)
        case .bSpline:
            guard points.count >= 2 else { return nil }
            return CurveSource(points: points.map { CurvePoint($0) }, basis: .nurbs, cyclic: isClosed, degree: min(3, last), knots: isPinned ? .clamped : .uniform, bevelRadius: radius)
        case .catmullRom:
            // The outer points of an open curve only give its direction.
            let shown = isClosed || isPinned || points.count < 4 ? Array(points.indices) : Array(1..<last)
            return CurveSource(points: shown.map { i in
                let before = points[i > 0 ? i - 1 : isClosed ? last : 0], after = points[i < last ? i + 1 : isClosed ? 0 : last], step = (after - before) / 6
                return CurvePoint(points[i], incoming: points[i] - step, outgoing: points[i] + step)
            }, basis: .bezier, cyclic: isClosed, bevelRadius: radius)
        }
    }

    /// The points of a curve's mesh at another time.
    static func surface(_ strand: Strand, _ points: [SIMD3<Double>]) throws -> [SIMD3<Double>] {
        guard let source = strand.source(points), let mesh = try? source.generateMesh() else { throw ExchangeError.invalidInput("A curve is damaged.") }
        return withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
    }
}

extension DocumentSnapshot {
    /// The first curve becomes the object itself. The others become objects below it. Returns nil for a kind that cannot be drawn.
    mutating func add(_ set: CurveSet, to id: ObjectID, title: String, materialSlots: [MaterialID?] = []) throws -> [(object: ObjectID, mesh: MeshHandle, strand: CurveSet.Strand)]? {
        var result = [(object: ObjectID, mesh: MeshHandle, strand: CurveSet.Strand)]()
        // A zero with a minus sign does not come back from a project, which would then count as changed.
        let points = set.points.map { $0 + SIMD3<Double>.zero }
        for strand in set.strands {
            guard let source = strand.source(points), (try? source.validate()) != nil else { return nil }
            let mesh = try source.generateMesh(), data = MeshObjectData(meshID: mesh.meshID, materialSlots: materialSlots)
            meshes[mesh.meshID] = mesh
            meshNames[mesh.meshID] = title
            geometrySources[mesh.meshID] = .curve(source)
            guard !result.isEmpty else {
                objects[id]?.kind = .mesh(data)
                result.append((id, mesh, strand))
                continue
            }
            let extra = SceneObject(name: "\(title) \(result.count + 1)", collectionID: rootCollectionID, parentID: id, childOrder: objectOrder.count,
                                    viewportVisible: objects[id]?.viewportVisible ?? true, renderVisible: objects[id]?.renderVisible ?? true, kind: .mesh(data))
            objects[extra.id] = extra
            objectOrder.append(extra.id)
            collections[rootCollectionID]?.objectIDs.append(extra.id)
            result.append((extra.id, mesh, strand))
        }
        return result
    }

    /// The same scene standing still, without bones, shape keys and moving points.
    func withoutMotion() -> DocumentSnapshot {
        var result = self
        result.clips = [:]
        result.renderSettings.activeClipID = nil
        result.meshCaches = [:]
        result.skeletons = [:]
        for (id, object) in objects {
            guard var data = object.kind.meshData, data.skinBinding != nil || !data.shapeKeys.isEmpty else { continue }
            data.skinBinding = nil
            data.shapeKeys = []
            result.objects[id]?.kind = .mesh(data)
        }
        return result
    }
}
