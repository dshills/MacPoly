import CryptoKit
import Foundation
import PolyGeometry
import simd

/// Solved positions of every base mesh vertex over a range of frames, in the object's local space.
///
/// Positions are stored as 16-bit steps inside each frame's bounds. The evaluator uses them in place of the base
/// mesh positions, before shape keys, skinning and modifiers, while `topology` matches the base mesh.
public struct MeshMotion: Hashable, Sendable {
    public let fps: Double
    public let startFrame: Int
    public let vertexCount: Int
    /// Digest of the vertex IDs and faces the motion was made for.
    public let topology: String
    public let lower: [SIMD3<Float>]
    public let upper: [SIMD3<Float>]
    /// Little-endian x, y, z for each vertex, frame after frame.
    public let samples: Data
    public let digest: String

    public var frameCount: Int { lower.count }
    public var byteCount: Int { samples.count + lower.count * 32 }

    public static let maximumBytes = 1 << 30

    /// The digest covers everything, so long samples need not be read to compare two motions.
    public static func == (a: MeshMotion, b: MeshMotion) -> Bool { a.digest == b.digest }
    public func hash(into hasher: inout Hasher) { hasher.combine(digest) }

    /// Rejects anything malformed, so a value of this type is always safe to sample.
    public init(fps: Double, startFrame: Int, vertexCount: Int, topology: String, lower: [SIMD3<Float>], upper: [SIMD3<Float>],
                samples: Data) throws {
        guard (0.001...100_000).contains(fps), (-1_000_000...1_000_000).contains(startFrame), (1...4_000_000).contains(vertexCount),
              (1...PhysicsWorld.maximumFrames).contains(lower.count), upper.count == lower.count,
              samples.count == lower.count * vertexCount * 6, samples.count <= Self.maximumBytes,
              topology.utf8.count == 64, topology.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              zip(lower, upper).allSatisfy({ low, high in
                  (0..<3).allSatisfy { low[$0].isFinite && high[$0].isFinite && low[$0] <= high[$0] && (high[$0] - low[$0]).isFinite }
              }) else {
            throw PolyCoreError.invalidOperation("Invalid mesh motion. Simulate the object again.")
        }
        self.fps = fps
        self.startFrame = startFrame
        self.vertexCount = vertexCount
        self.topology = topology
        self.lower = lower
        self.upper = upper
        self.samples = samples.startIndex == 0 ? samples : Data(samples)
        var hash = SHA256()
        hash.update(data: Data("\(fps)/\(startFrame)/\(vertexCount)/\(topology)".utf8))
        for frame in lower.indices {
            for value in [lower[frame], upper[frame]] {
                for axis in 0..<3 { withUnsafeBytes(of: value[axis].bitPattern.littleEndian) { hash.update(bufferPointer: $0) } }
            }
        }
        hash.update(data: self.samples)
        digest = hash.finalize().hexText
    }

    /// `frames` holds the local positions in base mesh vertex order.
    public init(mesh: MeshHandle, fps: Double, startFrame: Int, frames: [[SIMD3<Double>]]) throws {
        var recorder = try Recorder(mesh: mesh, frameCount: frames.count)
        for frame in frames { try recorder.append(frame) }
        self = try recorder.motion(fps: fps, startFrame: startFrame)
    }

    /// Packs one frame at a time, so that a long run never holds every position at full size.
    public struct Recorder: Sendable {
        private let vertexCount: Int
        private let frameCount: Int
        private let topology: String
        private var lower = [SIMD3<Float>](), upper = [SIMD3<Float>](), samples = Data()
        private let disk: MappedSamples.Writer?

        /// `onDisk` keeps a long motion out of memory. Such a recorder must not be copied halfway.
        public init(mesh: MeshHandle, frameCount: Int, onDisk: Bool = false) throws {
            vertexCount = mesh.vertexCount
            guard (1...PhysicsWorld.maximumFrames).contains(frameCount), vertexCount <= MeshMotion.maximumBytes / 6 / frameCount else {
                throw PolyCoreError.invalidOperation("This motion is too large to keep. Use fewer frames or a lighter mesh.")
            }
            self.frameCount = frameCount
            topology = MeshMotion.topology(of: mesh)
            let size = frameCount * vertexCount * 6
            disk = onDisk && size >= MappedSamples.threshold ? try MappedSamples.Writer() : nil
            samples.reserveCapacity(disk == nil ? size : MappedSamples.threshold + vertexCount * 6)
        }

        public mutating func append(_ frame: [SIMD3<Double>]) throws {
            guard lower.count < frameCount, frame.count == vertexCount, frame.allSatisfy(\.isFinite) else {
                throw PolyCoreError.invalidOperation("Invalid mesh motion. Simulate the object again.")
            }
            var low = SIMD3<Double>(repeating: .infinity), high = -low
            for point in frame { low = simd_min(low, point); high = simd_max(high, point) }
            // Rounding to Float must not leave a point outside its frame's bounds.
            var l = SIMD3<Float>(), h = SIMD3<Float>()
            for axis in 0..<3 {
                l[axis] = Float(low[axis]); if Double(l[axis]) > low[axis] { l[axis] = l[axis].nextDown }
                h[axis] = Float(high[axis]); if Double(h[axis]) < high[axis] { h[axis] = h[axis].nextUp }
            }
            let base = SIMD3<Double>(l), size = SIMD3<Double>(h) - base
            var words = [UInt16]()
            words.reserveCapacity(vertexCount * 3)
            for point in frame {
                for axis in 0..<3 {
                    let step = size[axis] > 0 ? (point[axis] - base[axis]) / size[axis] * 65535 : 0
                    words.append(UInt16(max(0, min(65535, step.rounded()))).littleEndian)
                }
            }
            lower.append(l)
            upper.append(h)
            words.withUnsafeBytes { samples.append(contentsOf: $0) }
            if let disk, samples.count >= MappedSamples.threshold || lower.count == frameCount {
                try disk.append(samples)
                samples.removeAll(keepingCapacity: lower.count < frameCount)
            }
        }

        public func motion(fps: Double, startFrame: Int) throws -> MeshMotion {
            guard lower.count == frameCount else {
                throw PolyCoreError.invalidOperation("Invalid mesh motion. Simulate the object again.")
            }
            return try MeshMotion(fps: fps, startFrame: startFrame, vertexCount: vertexCount, topology: topology,
                                  lower: lower, upper: upper, samples: disk?.finish() ?? samples)
        }
    }

    /// Positions at a frame of the motion. Between two frames they blend, outside the range the nearest frame holds.
    public func positions(at frame: Double) -> [SIMD3<Double>] {
        let place = frame.isFinite ? max(0, min(Double(frameCount - 1), frame - Double(startFrame))) : 0
        let first = Int(place), blend = place - Double(first), second = min(first + 1, frameCount - 1)
        return samples.withUnsafeBytes { raw in
            func read(_ frame: Int, _ vertex: Int, _ base: SIMD3<Double>, _ step: SIMD3<Double>) -> SIMD3<Double> {
                let at = (frame * vertexCount + vertex) * 6
                func word(_ offset: Int) -> Double {
                    Double(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: at + offset, as: UInt16.self)))
                }
                return base + SIMD3(word(0), word(2), word(4)) * step
            }
            let a = SIMD3<Double>(lower[first]), aStep = (SIMD3<Double>(upper[first]) - a) / 65535
            let b = SIMD3<Double>(lower[second]), bStep = (SIMD3<Double>(upper[second]) - b) / 65535
            return (0..<vertexCount).map { vertex in
                let start = read(first, vertex, a, aStep)
                return blend == 0 ? start : start + (read(second, vertex, b, bStep) - start) * blend
            }
        }
    }

    public func matches(_ mesh: MeshHandle) -> Bool {
        mesh.vertexCount == vertexCount && Self.topology(of: mesh) == topology
    }

    /// Moving points does not change it. Adding, removing or reconnecting them does.
    public static func topology(of mesh: MeshHandle) -> String {
        // The records are the mesh's own memory.
        defer { withExtendedLifetime(mesh) {} }
        var hash = SHA256()
        let corners = mesh.corners
        var words = [UInt64]()
        words.reserveCapacity(mesh.vertices.count + mesh.faces.count + corners.count + 2)
        words.append(UInt64(mesh.vertices.count).littleEndian)
        for vertex in mesh.vertices { words.append(vertex.id.littleEndian) }
        for face in mesh.faces {
            words.append(UInt64(face.cornerCount).littleEndian)
            for corner in 0..<Int(face.cornerCount) { words.append(corners[Int(face.cornerStart) + corner].vertexID.littleEndian) }
        }
        words.withUnsafeBytes { hash.update(bufferPointer: $0) }
        return hash.finalize().hexText
    }
}

extension MeshHandle {
    /// The same mesh with its points moved. Authored corner normals turn with the surface around them.
    public func moving(to positions: [SIMD3<Double>]) -> Result<MeshHandle, PolyCoreError> {
        defer { withExtendedLifetime(self) {} }
        let authored = UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue)
        guard positions.count == vertexCount, corners.contains(where: { $0.flags & authored != 0 }) else {
            return rebuildingWithPositions(positions)
        }
        let corners = corners, rest = vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        var indices = [UInt64: Int](minimumCapacity: rest.count)
        for (index, vertex) in vertices.enumerated() { indices[vertex.id] = index }
        let place = corners.map { indices[$0.vertexID] ?? 0 }

        // How the surface turned at each corner, then the mean of those turns at each vertex.
        func frame(_ points: [SIMD3<Double>], _ before: Int, _ at: Int, _ after: Int) -> simd_double3x3? {
            guard let along = (points[after] - points[at]).normalized(),
                  let normal = simd_cross(along, points[before] - points[at]).normalized() else { return nil }
            return simd_double3x3(columns: (along, simd_cross(normal, along), normal))
        }
        var turns = [simd_double3x3](repeating: .init(0), count: rest.count)
        for face in faces {
            let start = Int(face.cornerStart), count = Int(face.cornerCount)
            for corner in 0..<count {
                let before = place[start + (corner + count - 1) % count], at = place[start + corner], after = place[start + (corner + 1) % count]
                guard let old = frame(rest, before, at, after), let new = frame(positions, before, at, after) else { continue }
                turns[at] += new * old.transpose
            }
        }
        for index in turns.indices { turns[index] = Self.nearestRotation(turns[index]) }
        let normals = corners.enumerated().map { index, corner -> SIMD3<Float> in
            guard corner.flags & authored != 0 else { return .zero }
            let normal = SIMD3(Double(corner.splitNormal.x), Double(corner.splitNormal.y), Double(corner.splitNormal.z))
            return SIMD3<Float>((turns[place[index]] * normal).normalized() ?? normal)
        }
        return replacing(positions: positions, cornerNormals: normals)
    }

    private static func nearestRotation(_ sum: simd_double3x3) -> simd_double3x3 {
        var turn = sum
        for _ in 0..<20 {
            let size = simd_determinant(turn)
            // Opposite turns cancel out. There is no sensible mean, so leave the normals alone.
            guard size.isFinite, size > 1e-9 else { return matrix_identity_double3x3 }
            let next = 0.5 * (turn + turn.inverse.transpose)
            let change = next - turn
            turn = next
            if simd_length(change.columns.0) + simd_length(change.columns.1) + simd_length(change.columns.2) < 1e-12 { break }
        }
        return turn
    }
}

/// Everything one physics run writes into a document.
public struct PhysicsBake: Hashable, Sendable {
    /// The solved keys, together with the tracks of the source clip that physics did not replace.
    public var clip: AnimationClip
    public var sourceClipID: ClipID?
    public var inputs: String
    public var motions: [ObjectID: MeshMotion]

    public init(clip: AnimationClip, sourceClipID: ClipID? = nil, inputs: String, motions: [ObjectID: MeshMotion] = [:]) {
        self.clip = clip
        self.sourceClipID = sourceClipID
        self.inputs = inputs
        self.motions = motions
    }
}
