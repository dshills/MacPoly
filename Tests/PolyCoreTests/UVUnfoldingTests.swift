import XCTest
import simd
@testable import PolyCore

/// An automatic unwrap must never lay one face on another.
final class UVUnfoldingTests: XCTestCase {
    private func beveled(_ mesh: MeshHandle, _ width: Double, segments: UInt32 = 1) throws -> MeshHandle {
        let ends = mesh.faces.filter { abs(mesh.faceNormal(faceID: $0.id).y) > 0.9 || mesh.faceCount == 6 }
        let edges = Set(ends.flatMap { mesh.corners[Int($0.cornerStart)..<Int($0.cornerStart + $0.cornerCount)].map(\.edgeID) })
        return try mesh.bevelEdges(edgeIDs: edges.sorted(), width: width, segments: segments).get().mesh
    }

    /// A bent pipe with open ends.
    private func pipe() throws -> MeshHandle {
        let around = 10, along = 14
        var points = [SIMD3<Double>](), faces = [UInt32]()
        for i in 0...along {
            let turn = Double(i) / Double(along) * .pi * 0.75, middle = SIMD3(cos(turn), sin(turn), 0)
            for k in 0..<around {
                let a = Double(k) / Double(around) * 2 * .pi
                points.append(middle * (1 + 0.2 * cos(a)) + SIMD3(0, 0, 0.2 * sin(a)))
            }
        }
        for i in 0..<along {
            for k in 0..<around {
                let next = (k + 1) % around
                faces += [i * around + k, i * around + next, (i + 1) * around + next, (i + 1) * around + k].map(UInt32.init)
            }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: around * along), faceVertexIndices: faces).get().mesh
    }

    /// A round body with lids that is wider in the middle.
    private func barrel(_ sides: Int) throws -> MeshHandle {
        let rings = 5
        var points = [SIMD3<Double>](), counts = [UInt32](), faces = [Int]()
        for r in 0..<rings {
            let y = Double(r) / Double(rings - 1) - 0.5, wide = 0.38 - 0.35 * y * y
            points += (0..<sides).map { let a = Double($0) / Double(sides) * 2 * .pi; return [wide * cos(a), y, -wide * sin(a)] }
        }
        for r in 0..<(rings - 1) {
            for k in 0..<sides {
                let next = (k + 1) % sides
                faces += [r * sides + k, r * sides + next, (r + 1) * sides + next, (r + 1) * sides + k]
                counts.append(4)
            }
        }
        faces += (0..<sides).reversed() + (0..<sides).map { (rings - 1) * sides + $0 }
        counts += [UInt32(sides), UInt32(sides)]
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: counts, faceVertexIndices: faces.map(UInt32.init)).get().mesh
    }

    private func shapes() throws -> [(String, MeshHandle)] {
        [("cube", .cube()), ("beveled box", try beveled(.cube(size: [1.2, 0.8, 0.8]), 0.02)), ("box, round bevel", try beveled(.cube(), 0.2, segments: 3)),
         ("12-sided cylinder", .cylinder(radius: 0.3, height: 0.9, segments: 12)), ("cylinder", .cylinder()), ("open cylinder", .cylinder(capEnds: false)),
         ("beveled cylinder", try beveled(.cylinder(radius: 0.3, height: 0.9, segments: 12), 0.03, segments: 3)),
         ("barrel", try barrel(12)), ("cone", .cone()), ("tall cone", .cone(radiusBottom: 0.1, height: 3, segments: 8)), ("bucket", .cone(radiusTop: 0.6)),
         ("sphere", .uvSphere()), ("small sphere", .uvSphere(segments: 8, rings: 6)), ("torus", .torus()), ("small torus", .torus(majorSegments: 8, minorSegments: 6)),
         ("thick torus", .torus(minorRadius: 0.6)), ("pipe", try pipe()), ("plane", .plane(segX: 4, segZ: 4)),
         ("rounded box", try GeneratedShape.roundedBox().makeMesh(id: MeshID())), ("gear", try GeneratedShape.gear().makeMesh(id: MeshID())),
         ("spring", try GeneratedShape.spring().makeMesh(id: MeshID())), ("column", try GeneratedShape.column().makeMesh(id: MeshID())),
         ("staircase", try GeneratedShape.staircase().makeMesh(id: MeshID())), ("tree", try GeneratedShape.tree().makeMesh(id: MeshID())),
         ("pine", try AlpineFairytaleGenerators.snowyPineTree()), ("windmill", try MonumentalEngineeringGenerators.dutchWindmill()),
         ("tea house", try JapaneseGardenGenerators.japaneseTeaHouse()), ("rock", try GrandV8WondersGenerators.floatingSkyIslandRock())]
    }

    func testNoShapeFoldsOverItself() throws {
        for (name, mesh) in try shapes() {
            let flat = try mesh.uvSmartUnwrap(clearExistingSeams: true).get().mesh, analysis = try flat.uvAnalyze().get()
            XCTAssertEqual(analysis.overlappingFaces, [], name)
            XCTAssertEqual(analysis.collapsedFaces, [], name)
            XCTAssertEqual(flat.faceCount, mesh.faceCount, name)
            XCTAssertTrue(flat.corners.allSatisfy { (-1e-4...1.0001).contains($0.uv.x) && (-1e-4...1.0001).contains($0.uv.y) }, name)
        }
    }

    /// A band is rolled out in one piece, and its cut is where the back is.
    func testABarrelIsRolledOutWithOneCut() throws {
        let mesh = MeshHandle.cylinder(radius: 0.3, height: 0.9, segments: 12), flat = try mesh.uvSmartUnwrap().get()
        XCTAssertEqual(flat.report.islandCount, 3)
        XCTAssertEqual(flat.report.autoSeamEdgeCount, 25)
        let seam = UInt32(1 << 1)
        let upright = flat.mesh.edges.filter { $0.flags & seam != 0 }.compactMap { edge -> Double? in
            guard let a = flat.mesh.findVertex(id: edge.v0), let b = flat.mesh.findVertex(id: edge.v1), abs(a.position.y - b.position.y) > 0.5 else { return nil }
            return a.position.z
        }
        XCTAssertEqual(upright.count, 1)
        XCTAssertLessThan(try XCTUnwrap(upright.first), -0.2)
        // An open tube needs nothing but that cut.
        XCTAssertEqual(try MeshHandle.cylinder(capEnds: false).uvSmartUnwrap().get().report.islandCount, 1)
    }

    func testABeveledBoxStaysInLargePieces() throws {
        let flat = try beveled(.cube(size: [1.2, 0.8, 0.8]), 0.02).uvSmartUnwrap().get()
        XCTAssertEqual(flat.report.overlappingFaceCount, 0)
        XCTAssertLessThanOrEqual(flat.report.islandCount, 6)
    }

    /// Shapes that came out right before get the same pieces as before.
    func testPiecesThatDoNotFoldAreLeftAlone() throws {
        let cube = try MeshHandle.cube().uvSmartUnwrap().get()
        XCTAssertEqual(cube.report.islandCount, 6)
        XCTAssertEqual(cube.report.autoSeamEdgeCount, 12)
        let flat = try MeshHandle.plane(segX: 4, segZ: 4).uvUnfolded(cutting: [])
        XCTAssertTrue(flat.cuts.isEmpty)
    }

    func testRoundShapesStayInFewPieces() throws {
        XCTAssertEqual(try MeshHandle.uvSphere().uvSmartUnwrap().get().report.islandCount, 6)
        let cone = try MeshHandle.cone(radiusBottom: 0.1, height: 3, segments: 8).uvSmartUnwrap().get().report
        XCTAssertLessThanOrEqual(cone.islandCount, 5)
        XCTAssertGreaterThan(cone.uvCoverageFraction, 0.1)
    }

    /// One closed ball used to spoil the whole mesh, because nothing cut it open.
    func testAClosedBallBesideABoxIsCutToo() throws {
        let box = MeshHandle.cube(), ball = MeshHandle.uvSphere(segments: 12, rings: 8), both = [box, ball]
        var points = [SIMD3<Double>](), counts = [UInt32](), order = [UInt32]()
        for (i, mesh) in both.enumerated() { withExtendedLifetime(mesh) {
            let at = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, UInt32($0 + points.count)) })
            points += mesh.vertices.map { [$0.position.x + Double(i) * 4, $0.position.y, $0.position.z] }
            counts += mesh.faces.map(\.cornerCount)
            order += mesh.faces.flatMap { face in mesh.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map { at[$0.vertexID]! } }
        } }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: counts, faceVertexIndices: order).get().mesh
        let flat = try mesh.uvSmartUnwrap().get()
        XCTAssertEqual(flat.report.overlappingFaceCount, 0)
        XCTAssertGreaterThanOrEqual(flat.report.islandCount, 7)
    }
}
