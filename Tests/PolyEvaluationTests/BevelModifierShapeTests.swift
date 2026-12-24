import PolyCore
import PolyEvaluation
import XCTest
import simd

final class BevelModifierShapeTests: XCTestCase {
    private func bevel(_ mesh: MeshHandle, _ kind: ModifierKind) throws -> MeshHandle {
        guard case .bevel(let width, let segments, let filter, let angle, let shape) = kind else { throw CocoaError(.featureUnsupported) }
        let made = try mesh.applyBevel(width: width, segments: UInt32(segments), filter: filter, angleDegrees: angle, shape: shape).get().mesh
        let check = made.validate()
        XCTAssertTrue(check.isValid, check.diagnostics.first?.message ?? "")
        return made
    }

    private func openEdges(_ mesh: MeshHandle) -> Int {
        var uses: [Set<UInt64>: Int] = [:]
        for face in mesh.faces {
            let ids = mesh.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.vertexID)
            for (a, b) in zip(ids, ids.dropFirst() + ids.prefix(1)) { uses[[a, b], default: 0] += 1 }
        }
        return uses.values.filter { $0 != 2 }.count
    }

    func testEveryProfileAndCornerKeepsTheCubeClosed() throws {
        let cube = MeshHandle.cube()
        for points in [false, true] { for corner in MeshBevelCorner.allCases where !points || corner != .point {
            for profile in [0, 0.25, 0.5, 0.75, 1] { for segments in [1, 2, 5, 16] {
                let made = try bevel(cube, .bevel(width: 0.3, segments: segments, filter: .all, angleDegrees: 30,
                                                  shape: .init(points: points, profile: profile, corner: corner)))
                XCTAssertGreaterThan(made.faces.count, 6)
                XCTAssertEqual(openEdges(made), 0, "\(points) \(corner) \(profile) \(segments)")
            } }
        } }
    }

    /// The modifier and the tool share one geometry function, so the same choices give the same shape.
    func testModifierMatchesTheTool() throws {
        let cube = MeshHandle.cube()
        let made = try bevel(cube, .bevel(width: 0.2, segments: 12, filter: .all, angleDegrees: 30, shape: .init(profile: 0.7, corner: .flat)))
        let tool = try cube.bevel(.edge, ids: cube.edges.map(\.id), width: 0.2, segments: 12, profile: 0.7, corner: .flat).result.mesh
        XCTAssertEqual(made.contentHashData, tool.contentHashData)
    }

    func testCornersIgnoreEdgesThatRunStraightThrough() throws {
        let divided = try MeshHandle.cube().subdivideFaces(faceIDs: nil, cuts: 1).get()
        let made = try bevel(divided, .bevel(width: 0.2, segments: 1, filter: .angle, angleDegrees: 30, shape: .init(points: true)))
        XCTAssertEqual(made.faces.count, 24 + 8, "Only the eight corners of the cube are cut.")
        let every = try bevel(divided, .bevel(width: 0.2, segments: 1, filter: .all, angleDegrees: 30, shape: .init(points: true)))
        XCTAssertGreaterThanOrEqual(every.faces.count, 24 + 26, "Every point is cut.")
    }

    func testPlainBevelKeepsItsOldResult() throws {
        let cube = MeshHandle.cube()
        let old = try cube.applyBevel(width: 0.1, segments: 3, filter: .all, angleDegrees: 30).get().mesh
        XCTAssertEqual(try bevel(cube, .bevel(width: 0.1, segments: 3, filter: .all, angleDegrees: 30, shape: .earlier)).contentHashData, old.contentHashData)
    }

    func testABevelLimitedToEverythingIsTheWholeBevel() throws {
        let cube = MeshHandle.cube(), all = [Float](repeating: 1, count: cube.vertexCount)
        for shape in [BevelShape(), .earlier, .init(corner: .point), .init(points: true)] {
            let whole = try cube.applyBevel(width: 0.3, segments: 4, filter: .all, angleDegrees: 30, shape: shape).get().mesh
            let limited = try cube.applyBevel(width: 0.3, segments: 4, filter: .all, angleDegrees: 30, shape: shape, within: all).get().mesh
            XCTAssertEqual(limited.contentHashData, whole.contentHashData, "\(shape)")
            let some = cube.vertices.map { Float($0.position.y > 0 ? 1 : 0.4) }
            let faded = try cube.applyBevel(width: 0.3, segments: 4, filter: .all, angleDegrees: 30, shape: shape, within: some).get().mesh
            XCTAssertTrue(faded.validate().isValid, "\(shape)")
        }
    }

    func testStackEvaluatesShapesAndRefusesBadOnes() throws {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        func add(_ shape: BevelShape, _ segments: Int = 4) -> Result<DocumentSnapshot, PolyCoreError> {
            DocumentReducer.apply(command: .addModifier(objectID: host, modifier: ModifierSpec(kind: .bevel(width: 0.3, segments: segments, filter: .all, angleDegrees: 30, shape: shape))),
                                  to: start, selection: .init()).map(\.snapshot)
        }
        XCTAssertThrowsError(try add(.init(profile: 1.2)).get())
        XCTAssertThrowsError(try add(.init(), 33).get())
        var counts: Set<Int> = []
        for shape in [BevelShape(), .init(points: true), .init(corner: .flat)] {
            let packet = try SceneEvaluator().evaluate(snapshot: add(shape).get())
            let mesh = try XCTUnwrap(packet.instances.first { $0.objectID == host }.flatMap { packet.meshes[$0.contentKey]?.meshHandle })
            counts.insert(mesh.faces.count)
        }
        XCTAssertEqual(counts.count, 3, "Each choice must reach the evaluated mesh.")
    }

    /// A corner too tight for the profile is no error, and the note names its modifier.
    func testANoteAboutOtherCornersNamesTheModifier() throws {
        let cone = MeshHandle.cone(segments: 3)
        let modifier = ModifierSpec(kind: .bevel(width: 0.2, segments: 8, filter: .all, angleDegrees: 30, shape: .init(profile: 0.9)))
        let made = ModifierStackEvaluator.evaluate(baseMesh: cone, modifiers: [modifier], quality: .full)
        XCTAssertTrue(made.isValid)
        let note = try XCTUnwrap(made.allDiagnostics.first)
        XCTAssertEqual(made.allDiagnostics.count, 1)
        XCTAssertEqual(note.severity, .info)
        XCTAssertEqual(note.code, ModifierStackEvaluator.bevelNoteCode)
        XCTAssertEqual(note.targetEntity, modifier.id.uuidString)
        XCTAssertTrue(note.message.contains("cut straight"), note.message)
        let round = ModifierSpec(kind: .bevel(width: 0.2, segments: 8, filter: .all, angleDegrees: 30))
        XCTAssertEqual(ModifierStackEvaluator.evaluate(baseMesh: cone, modifiers: [round], quality: .full).allDiagnostics, [])
    }
}
