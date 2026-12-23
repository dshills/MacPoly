import CryptoKit
import Foundation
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
        let count = mesh.vertices.count
        guard frames.allSatisfy({ $0.count == count && $0.allSatisfy(\.isFinite) }),
              frames.count <= PhysicsWorld.maximumFrames, frames.count * count * 6 <= Self.maximumBytes else {
            throw PolyCoreError.invalidOperation("This motion is too large to keep. Use fewer frames or a lighter mesh.")
        }
        var lower = [SIMD3<Float>](), upper = [SIMD3<Float>](), words = [UInt16]()
        words.reserveCapacity(frames.count * count * 3)
        for frame in frames {
            var low = SIMD3<Double>(repeating: .infinity), high = -low
            for point in frame { low = simd_min(low, point); high = simd_max(high, point) }
            // Rounding to Float must not leave a point outside its frame's bounds.
            var l = SIMD3<Float>(), h = SIMD3<Float>()
            for axis in 0..<3 {
                l[axis] = Float(low[axis]); if Double(l[axis]) > low[axis] { l[axis] = l[axis].nextDown }
                h[axis] = Float(high[axis]); if Double(h[axis]) < high[axis] { h[axis] = h[axis].nextUp }
            }
            let base = SIMD3<Double>(l), size = SIMD3<Double>(h) - base
            for point in frame {
                for axis in 0..<3 {
                    let step = size[axis] > 0 ? (point[axis] - base[axis]) / size[axis] * 65535 : 0
                    words.append(UInt16(max(0, min(65535, step.rounded()))).littleEndian)
                }
            }
            lower.append(l)
            upper.append(h)
        }
        try self.init(fps: fps, startFrame: startFrame, vertexCount: count, topology: Self.topology(of: mesh),
                      lower: lower, upper: upper, samples: words.withUnsafeBytes { Data($0) })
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
        mesh.vertices.count == vertexCount && Self.topology(of: mesh) == topology
    }

    /// Moving points does not change it. Adding, removing or reconnecting them does.
    public static func topology(of mesh: MeshHandle) -> String {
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
