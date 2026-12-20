import Foundation
import simd

/// A loft joins corresponding arc-length samples of ordered, editable local
/// sections. Closed sections wrap their seam, open sections retain both edges.
public struct LoftSource: Codable, Sendable, Hashable {
    public var sections: [CurveSource]
    public var intervals: Int
    public var capEnds: Bool

    public init(sections: [CurveSource], intervals: Int = 32, capEnds: Bool = false) {
        self.sections = sections
        self.intervals = intervals
        self.capEnds = capEnds
    }

    public func validate() throws {
        guard (2...128).contains(sections.count), (3...2048).contains(intervals),
              sections.allSatisfy({ $0.closed == sections[0].closed }), !capEnds || sections[0].closed else {
            throw PolyCoreError.invalidOperation("Loft sections must be all open or all closed. Only closed sections can be capped.")
        }
        for curve in sections { try curve.validate() }
    }

    public func generateMesh(id: MeshID = MeshID()) throws -> MeshHandle {
        try validate()
        let closed = sections[0].closed
        let width = closed ? intervals : intervals + 1
        let height = sections.count
        var positions: [SIMD3<Double>] = []
        var counts: [UInt32] = []
        var indices: [UInt32] = []
        var uvs: [SIMD2<Float>] = []
        func index(_ i: Int, _ j: Int) -> UInt32 { UInt32(i * width + j % width) }
        for (i, section) in sections.enumerated() {
            let frames = try section.frames()
            let length = frames[frames.count - 1].distance
            var hi = 1
            for j in 0..<width {
                let target = length * (Double(j) / Double(intervals))
                while hi < frames.count - 1 && frames[hi].distance < target { hi += 1 }
                let a = frames[hi - 1], b = frames[hi]
                let t = (target - a.distance) / (b.distance - a.distance)
                positions.append(a.position + (b.position - a.position) * t)
                if i == height - 1 || j == intervals { continue }
                let u0 = Float(j) / Float(intervals), u1 = Float(j + 1) / Float(intervals)
                let v0 = Float(i) / Float(height - 1), v1 = Float(i + 1) / Float(height - 1)
                counts.append(4)
                indices += [index(i, j), index(i, j + 1), index(i + 1, j + 1), index(i + 1, j)]
                uvs += [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)]
            }
        }
        if capEnds {
            for row in [0, height - 1] {
                counts.append(UInt32(width))
                for k in 0..<width {
                    let j = row == 0 ? width - 1 - k : k
                    indices.append(index(row, j))
                    let angle = 2 * Float.pi * Float(j) / Float(width)
                    uvs.append(SIMD2(0.5 + 0.5 * cos(angle), 0.5 + 0.5 * sin(angle)))
                }
            }
        }
        let result = try MeshHandle.buildFromRaw(id: id, positions: positions, faceCornerCounts: counts,
                                                  faceVertexIndices: indices, cornerUVs: uvs).get().mesh
        if capEnds && result.signedVolume < 0 { return try result.flipNormals().get().mesh }
        return result
    }
}

extension CurveSource {
    public func translated(by offset: SIMD3<Double>) -> Self {
        var result = self
        for i in result.points.indices {
            result.points[i].position += offset
            if let incoming = result.points[i].incoming { result.points[i].incoming = incoming + offset }
            if let outgoing = result.points[i].outgoing { result.points[i].outgoing = outgoing + offset }
        }
        return result
    }
}
