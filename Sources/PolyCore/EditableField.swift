import Foundation
import simd

/// Cell-centered local density grid. Values are unsigned bytes, X varies
/// fastest, the origin is the sample center at (0,0,0), outside is vacuum.
public struct VolumeSource: Codable, Sendable, Hashable {
    public var dimensions: SIMD3<Int>
    public var origin: SIMD3<Double>
    public var spacing: SIMD3<Double>
    public var density: Data
    public var threshold: Double

    public init(dimensions: SIMD3<Int>, origin: SIMD3<Double>, spacing: SIMD3<Double>,
                density: Data, threshold: Double = 0.5) {
        self.dimensions = dimensions
        self.origin = origin
        self.spacing = spacing
        self.density = density
        self.threshold = threshold
    }

    public static func sphere() -> Self {
        let n = 24
        let spacing = 2.0 / Double(n - 1)
        var density = Data()
        for z in 0..<n {
            for y in 0..<n {
                for x in 0..<n {
                    let p = SIMD3(Double(x), Double(y), Double(z)) * spacing - 1
                    let value = max(0, min(1, 1.5 - 1.5 * simd_length(p)))
                    density.append(UInt8((255 * value).rounded()))
                }
            }
        }
        return Self(dimensions: SIMD3(repeating: n), origin: SIMD3(repeating: -1),
                    spacing: SIMD3(repeating: spacing), density: density)
    }

    public func validate() throws {
        guard (1...96).contains(dimensions.min()), dimensions.max() <= 96,
              dimensions.x * dimensions.y * dimensions.z == density.count,
              simd_length_squared(origin).isFinite, simd_length_squared(spacing).isFinite, spacing.min() >= 1e-4,
              threshold > 0, threshold < 1 else {
            throw PolyCoreError.invalidOperation("Check the grid dimensions, density count, positive spacing and threshold (0–1).")
        }
    }

    public func generateMesh(id: MeshID = MeshID()) throws -> MeshHandle {
        try validate()
        let n = dimensions
        var field = ScalarField(size: n &+ 2, origin: origin - spacing, spacing: spacing)
        for z in 0..<n.z {
            for y in 0..<n.y {
                for x in 0..<n.x {
                    let i = x + n.x * (y + n.y * z)
                    field.samples[field.index(x + 1, y + 1, z + 1)] = Double(density[density.startIndex + i]) / 255
                }
            }
        }
        return try field.surface(id: id, threshold: threshold)
    }
}

/// Compact support gives a bounded sampling domain. A negative strength carves
/// the density contributed by neighboring positive elements.
public struct MetaballSource: Codable, Sendable, Hashable {
    public struct Element: Codable, Sendable, Hashable {
        public var center: SIMD3<Double>
        public var radius: Double
        public var strength: Double

        public init(center: SIMD3<Double>, radius: Double = 1, strength: Double = 1) {
            self.center = center
            self.radius = radius
            self.strength = strength
        }
    }

    public var elements: [Element]
    public var resolution: Int
    public var threshold: Double

    public init(elements: [Element], resolution: Int = 32, threshold: Double = 0.25) {
        self.elements = elements
        self.resolution = resolution
        self.threshold = threshold
    }

    public func validate() throws {
        guard (1...64).contains(elements.count), (8...96).contains(resolution), threshold.isFinite, threshold > 0,
              elements.allSatisfy({ simd_length_squared($0.center) <= 1e16 && (1e-3...1e8).contains($0.radius)
                  && $0.strength.isFinite && abs($0.strength) <= 100 }) else {
            throw PolyCoreError.invalidOperation("Check metaball centers, radii, strengths, threshold and resolution.")
        }
    }

    public func generateMesh(id: MeshID = MeshID()) throws -> MeshHandle {
        try validate()
        var low = elements[0].center
        var high = low
        for element in elements {
            low = simd_min(low, element.center - element.radius)
            high = simd_max(high, element.center + element.radius)
        }
        let pitch = (high - low).max() / Double(resolution)
        guard pitch.isFinite, pitch > 0 else { throw PolyCoreError.invalidOperation("Invalid metaball bounds.") }
        let cells = resolution + 3
        var field = ScalarField(size: SIMD3(repeating: cells), origin: low - pitch, spacing: SIMD3(repeating: pitch))
        for element in elements {
            let lower = (element.center - element.radius - field.origin) / pitch
            let upper = (element.center + element.radius - field.origin) / pitch
            let radius2 = element.radius * element.radius
            for z in max(0, Int(lower.z))...min(cells - 1, Int(upper.z)) {
                for y in max(0, Int(lower.y))...min(cells - 1, Int(upper.y)) {
                    for x in max(0, Int(lower.x))...min(cells - 1, Int(upper.x)) {
                        let point = field.origin + SIMD3(Double(x), Double(y), Double(z)) * pitch
                        let t = 1 - simd_distance_squared(point, element.center) / radius2
                        if t > 0 { field.samples[field.index(x, y, z)] += t * t * element.strength }
                    }
                }
            }
        }
        return try field.surface(id: id, threshold: threshold)
    }
}

private struct ScalarField {
    let size: SIMD3<Int>
    let origin: SIMD3<Double>
    let spacing: SIMD3<Double>
    var samples: [Double]

    init(size: SIMD3<Int>, origin: SIMD3<Double>, spacing: SIMD3<Double>) {
        self.size = size
        self.origin = origin
        self.spacing = spacing
        samples = Array(repeating: 0, count: size.x * size.y * size.z)
    }

    func index(_ x: Int, _ y: Int, _ z: Int) -> Int { x + size.x * (y + size.y * z) }

    private func position(_ i: Int) -> SIMD3<Double> {
        let x = i % size.x, y = (i / size.x) % size.y, z = i / (size.x * size.y)
        return origin + SIMD3(Double(x), Double(y), Double(z)) * spacing
    }

    /// Six consistently ordered tetrahedra per cube share all face diagonals.
    /// Use one vertex per lattice edge even when two cells share that edge.
    func surface(id: MeshID, threshold: Double) throws -> MeshHandle {
        var positions: [SIMD3<Double>] = []
        var edges: [UInt64: UInt32] = [:]
        var indices: [UInt32] = []
        let row = size.x, plane = row * size.y
        let ring = [1, 1 + row, row, row + plane, plane, plane + 1, 1]
        let diagonal = 1 + row + plane

        func vertex(_ a: Int, _ b: Int) -> UInt32 {
            let key = (UInt64(min(a, b)) << 32) | UInt64(max(a, b))
            if let existing = edges[key] { return existing }
            // Treat exact level hits as exterior and separate incident cuts
            // by a small fraction of the cell to avoid zero-area triangles.
            let fraction = (threshold - samples[a]) / (samples[b] - samples[a])
            let t = max(0.001, min(0.999, fraction))
            let point = position(a) + t * (position(b) - position(a))
            let index = UInt32(positions.count)
            positions.append(point)
            edges[key] = index
            return index
        }

        func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32, interior: SIMD3<Double>) {
            let p = positions[Int(a)]
            let normal = simd_cross(positions[Int(b)] - p, positions[Int(c)] - p)
            if simd_dot(normal, interior - p) > 0 {
                indices += [a, c, b]
            } else {
                indices += [a, b, c]
            }
        }

        var inside: [Int] = [], outside: [Int] = []
        for z in 0..<(size.z - 1) {
            for y in 0..<(size.y - 1) {
                for x in 0..<(size.x - 1) {
                    let i = index(x, y, z)
                    let first = samples[i] > threshold
                    if (samples[i + diagonal] > threshold) == first &&
                        ring.allSatisfy({ (samples[i + $0] > threshold) == first }) { continue }
                    guard indices.count < 3_000_000 else {
                        throw PolyCoreError.invalidOperation("Reduce field resolution to keep the surface below one million triangles.")
                    }
                    for k in 0..<6 {
                        inside.removeAll(keepingCapacity: true)
                        outside.removeAll(keepingCapacity: true)
                        for j in [i, i + ring[k], i + ring[k + 1], i + diagonal] {
                            if samples[j] > threshold { inside.append(j) } else { outside.append(j) }
                        }
                        if inside.isEmpty || outside.isEmpty { continue }
                        let reference = position(inside[0])
                        if inside.count == 2 {
                            let a = vertex(inside[0], outside[0]), b = vertex(inside[0], outside[1])
                            let c = vertex(inside[1], outside[1]), d = vertex(inside[1], outside[0])
                            triangle(a, b, c, interior: reference)
                            triangle(a, c, d, interior: reference)
                        } else {
                            if inside.count == 3 { swap(&inside, &outside) }
                            let a = vertex(inside[0], outside[0])
                            let b = vertex(inside[0], outside[1])
                            let c = vertex(inside[0], outside[2])
                            triangle(a, b, c, interior: reference)
                        }
                    }
                }
            }
        }
        guard !positions.isEmpty else {
            throw PolyCoreError.invalidOperation("No surface crossed the threshold. Adjust density, resolution or isovalue.")
        }
        return try MeshHandle.buildFromRaw(id: id, positions: positions,
            faceCornerCounts: Array(repeating: 3, count: indices.count / 3), faceVertexIndices: indices).get().mesh
    }
}
