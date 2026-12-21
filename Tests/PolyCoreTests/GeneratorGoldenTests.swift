import XCTest
import Foundation
import PolyCore
import PolyGeometry

final class GeneratorGoldenTests: XCTestCase {
    /// Compare positions, winding, corner UVs, material slots and flags in emission order.
    /// The V9.5 dome reference has its formerly unordered rim quads in canonical order.
    func testGeneratorsMatchV95GoldenFingerprints() throws {
        let actual = GeneratorGoldenHarness.computeAll()
        let repeated = GeneratorGoldenHarness.computeAll()
        let expected = GeneratorGoldenFingerprints.v95
        XCTAssertEqual(Set(actual.keys), Set(expected.keys), "Generator inventory changed")
        XCTAssertEqual(Set(repeated.keys), Set(expected.keys), "Generator inventory changed on repeat")
        for name in expected.keys.sorted() {
            XCTAssertEqual(actual[name], repeated[name], "\(name) is nondeterministic")
            XCTAssertEqual(actual[name], expected[name], "\(name) drifted from V9.5 golden geometry")
        }

        if let recordPath = ProcessInfo.processInfo.environment["MACPOLY_GOLDEN_RECORD"] {
            let data = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys, .prettyPrinted])
            try data.write(to: URL(fileURLWithPath: recordPath))
        }
    }

    func testDomeRimOrderAtEverySubdivisionLevel() throws {
        for level in 0...3 {
            let mesh = try PrecisionStructuralGenerators.geodesicDome(subdivisions: level)
            let indices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            let corners = mesh.corners
            let rim = mesh.faces.filter { $0.cornerCount == 4 }
            XCTAssertFalse(rim.isEmpty)
            var previous = (-1, -1)
            for face in rim {
                let start = Int(face.cornerStart)
                let edge = (try XCTUnwrap(indices[corners[start].vertexID]),
                            try XCTUnwrap(indices[corners[start + 1].vertexID]))
                XCTAssertTrue(previous < edge, "Rim out of order at subdivision level \(level)")
                previous = edge
            }
        }
    }
}
