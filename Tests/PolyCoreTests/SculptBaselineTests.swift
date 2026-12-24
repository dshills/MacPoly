import Foundation
import XCTest
import CryptoKit
import PolyCore
import simd

/// Strokes with the brushes from before the sculpt options must keep their exact result while every option is off.
final class SculptBaselineTests: XCTestCase {
    // The hash of a mesh includes its ID.
    private static let id = MeshID(rawValue: UUID(uuidString: "6B1D1C52-1F6B-4D53-9C0E-2F0B7B6B7A01")!)
    private let kinds: [SculptBrushKind] = [.draw, .smooth, .grab, .inflate, .mask, .crease, .pinch, .clayStrips, .flatten,
                                            .snakeHook, .twist, .elasticGrab, .scrape, .clothFold]

    private func ball() throws -> MeshHandle {
        let ball = try MeshHandle.uvSphere(id: Self.id, radius: 1, segments: 40, rings: 24).commitTriangulate().get().mesh
        // An uneven surface, so that planes and normals differ from place to place.
        return try ball.rebuildingWithPositions(ball.vertices.map {
            let p = SIMD3<Double>(pgVec3d: $0.position)
            let wave: Double = sin(9 * p.y) * cos(7 * p.z)
            return p * (1 + 0.04 * wave)
        }).get()
    }

    private func path(symmetric: Bool) -> [SIMD3<Double>] {
        (0..<7).map { i in simd_normalize(SIMD3(symmetric ? 0.25 + 0.05 * Double(i) : -0.2 + 0.08 * Double(i), 0.3 + 0.06 * Double(i), 0.9)) }
    }

    func testEarlierBrushesAreUnchanged() throws {
        let mesh = try ball(), cage = MeshHandle.cube(id: Self.id, size: SIMD3(2, 2, 2))
        let levels = try MultiresSculpt(cage: cage, levels: 4)
        var found: [String: String] = [:]
        for kind in kinds {
            var hash = SHA256()
            for symmetric in [false, true] {
                let points = path(symmetric: symmetric), normals = points.map { simd_normalize($0) }
                let dabs = try mesh.beginSculptSession().get()
                for i in points.indices {
                    _ = try dabs.dab(brush: kind, worldPos: points[i], prevWorldPos: points[max(0, i - 1)], surfaceNormal: normals[i], radius: 0.35,
                                     strength: 0.5, pressure: 0.8, symmetryX: symmetric, viewDirection: -normals[i], invert: false).get()
                }
                hash.update(data: Data(try dabs.finish().get().mesh.contentHashHex.utf8))
                let stroke = try mesh.beginSculptSession().get()
                _ = try stroke.stroke(brush: kind, points: points, normals: normals, pressures: points.map { _ in 0.7 }, radius: 0.3, strength: 0.4,
                                      symmetryX: symmetric, frontFaceOnly: false, invert: true).get()
                hash.update(data: Data(try stroke.finish().get().mesh.contentHashHex.utf8))
                let brush = MultiresBrush(kind: kind, radius: 0.3, strength: 0.4, symmetryX: symmetric)
                let samples = points.indices.map { i in
                    SculptSample(position: points[i] * 0.95, normal: normals[i], pressure: 0.9, delta: i == 0 ? .zero : (points[i] - points[i - 1]) * 0.95)
                }
                hash.update(data: Data(try levels.applying(brush, samples: samples, cage: cage).activeMesh.contentHashHex.utf8))
                let dynamic = try DynamicTopologySession(mesh: mesh, detailSize: 0.07)
                for sample in samples { try dynamic.dab(brush: brush, sample: sample) }
                hash.update(data: Data(try dynamic.finish().contentHashHex.utf8))
            }
            found[kind.rawValue] = hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertEqual(found, Self.recorded, found.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \"\($0.value)\"" }.joined(separator: ", "))
    }

    /// Recorded with the libraries of commit 19aabc83, before the sculpt options.
    private static let recorded = [
        "clayStrips": "80eeb8d351636da6", "clothFold": "bc42e6d0af0c9101", "crease": "de07e948edaad327", "draw": "69310640788c10c1",
        "elasticGrab": "bdd88d16e5da89f9", "flatten": "cb88f86d89c39977", "grab": "7b3756d279ba4369", "inflate": "ccb859e1cdfd421b",
        "mask": "9deae57cb25f4a6c", "pinch": "67703a4fe44f6b63", "scrape": "e5da15fe3cbd1266", "smooth": "276ec7065a716e89",
        "snakeHook": "0c04b3d4fab61faa", "twist": "a58e02cdd6f1a42d"
    ]
}
