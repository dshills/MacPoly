import CryptoKit
import PolyCore
import PolyGeometry
import XCTest

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

/// Bevels recorded at git 33778112, before corners of four or more edges and
/// open borders were supported. The digest covers vertex IDs, positions, face
/// loops, materials, face flags and UVs.
final class BevelBaselineTests: XCTestCase {
    static func digest(_ mesh: MeshHandle) -> String {
        var hash = SHA256()
        func add(_ value: Int64) { withUnsafeBytes(of: value.littleEndian) { hash.update(bufferPointer: $0) } }
        func add(_ value: Double, _ scale: Double) { add(Int64((value * scale).rounded())) }
        for v in mesh.vertices {
            add(Int64(v.id))
            for x in [v.position.x, v.position.y, v.position.z] { add(x, 1e6) }
        }
        for f in mesh.faces {
            add(Int64(f.id)); add(Int64(f.materialSlot)); add(Int64(f.flags)); add(Int64(f.cornerCount))
            for c in mesh.corners[Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount)] {
                add(Int64(c.vertexID)); add(Double(c.uv.x), 1e4); add(Double(c.uv.y), 1e4)
            }
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func sources() throws -> [(String, MeshHandle)] {
        let cube = MeshHandle.cube()
        let cutter = try MeshHandle.cube(size: [1.1, 1.3, 3]).applyTransform(Transform(translation: [0.6, 0.7, 0.2]).matrix).get().mesh
        return [
            ("cube", cube),
            ("grid cube", try cube.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh),
            ("cylinder", .cylinder(segments: 12)),
            ("cone", .cone(segments: 7)),
            ("sphere", .uvSphere(segments: 12, rings: 8)),
            ("torus", .torus(majorSegments: 10, minorSegments: 6)),
            ("sheet", .sinusoidGrid(quadsX: 7, quadsZ: 6, sizeX: 3, sizeZ: 3, amplitude: 0.2, seed: 4)),
            ("difference", try cube.boolean(with: cutter, op: .difference).get()),
            ("union", try cube.boolean(with: cutter, op: .union).get()),
        ]
    }

    func testBevelsThatWorkedKeepTheirResult() throws {
        var recorded: [String: String] = [:]
        for (name, mesh) in try Self.sources() {
            var random = SeededRandom(71)
            let border = Set(try mesh.inspect().get().boundaryEdges)
            let onBorder = Set(mesh.edges.filter { border.contains($0.id) }.flatMap { [$0.v0, $0.v1] })
            for segments: UInt32 in [1, 2, 3, 8] {
                for density in [0.0, 0.1, 0.35, 1.0] {
                    var degree: [UInt64: Int] = [:], ids: [UInt64] = []
                    for edge in mesh.edges.shuffled(using: &random) where !onBorder.contains(edge.v0) && !onBorder.contains(edge.v1) {
                        guard ids.isEmpty || random.unit() < density, degree[edge.v0, default: 0] < 3,
                              degree[edge.v1, default: 0] < 3 else { continue }
                        degree[edge.v0, default: 0] += 1
                        degree[edge.v1, default: 0] += 1
                        ids.append(edge.id)
                    }
                    let shortest = try XCTUnwrap(mesh.edges.map { mesh.edgeLength(edgeID: $0.id) }.min())
                    let label = "\(name) \(segments) \(density)"
                    let width = shortest * 0.2
                    let result = mesh.bevelEdges(edgeIDs: ids, width: width, segments: segments)
                    recorded[label] = (try? result.get()).map { Self.digest($0.mesh) } ?? "refused"
                }
            }
        }
        for filter in [BevelFilter.all, .angle, .sharp] {
            let result = MeshHandle.cube().applyBevel(width: 0.2, segments: 3, filter: filter, angleDegrees: 30)
            recorded["modifier \(filter)"] = Self.digest(try result.get().mesh)
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/bevel-baseline.json")
        if ProcessInfo.processInfo.environment["MACPOLY_RECORD_BEVELS"] == "1" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(recorded).write(to: file)
        }
        let expected = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        XCTAssertEqual(expected.count, recorded.count)
        XCTAssertGreaterThan(expected.values.filter { $0 != "refused" }.count, 120)
        for (label, digest) in expected.sorted(by: { $0.key < $1.key }) where digest != "refused" {
            XCTAssertEqual(recorded[label], digest, label)
        }
    }
}
