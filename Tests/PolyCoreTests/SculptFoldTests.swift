import PolyCore
import XCTest
import simd

/// Strokes that fold the four-sided faces of a detail level over themselves.
final class SculptFoldTests: XCTestCase {
    private typealias V = SIMD3<Double>
    private let cage = MeshHandle.cube(size: V(2, 2, 2))

    private func positions(_ mesh: MeshHandle) -> [V] { mesh.vertices.map { V(pgVec3d: $0.position) } }
    private func stroke(_ sculpt: MultiresSculpt, _ kind: SculptBrushKind, dabs: Int = 100, radius: Double = 0.25, options: SculptBrushOptions? = nil) throws -> MultiresSculpt {
        let start = positions(sculpt.activeMesh).min { simd_distance($0, V(0.3, 0.2, 1)) < simd_distance($1, V(0.3, 0.2, 1)) }!, step = V(0.0008, 0, 0)
        let stroke = try SculptStroke(.levels(sculpt, cage: cage), brush: MultiresBrush(kind: kind, radius: radius, strength: 0.8, symmetryX: true, options: options))
        for i in 0..<dabs {
            try stroke.dab(SculptSample(position: start + step * Double(i), normal: simd_normalize(start), pressure: 1, delta: i == 0 ? .zero : step), view: V(0, 0, -1))
        }
        guard case .levels(let result) = try stroke.finish() else { throw PolyCoreError.invalidOperation("Unexpected result") }
        return result
    }

    private func commit(_ command: DocumentCommand, to history: TransactionHistory) throws {
        if case .failed(let error) = history.commit(command: command) { throw error }
    }

    func testStrokesThatFoldFacesAreKept() throws {
        let sculpt = try MultiresSculpt(cage: cage, levels: 4)
        XCTAssertNil(sculpt.record.folded)
        XCTAssertTrue(sculpt.surface === sculpt.activeMesh)
        var folded: [String] = []
        for kind in SculptBrushKind.allCases where ![.mask, .faceSet, .pose].contains(kind) {
            for options in [nil, SculptBrushOptions(autoMask: .all)] {
                let result = try stroke(sculpt, kind, options: options), mesh = result.activeMesh
                XCTAssertNotEqual(positions(mesh), positions(sculpt.activeMesh), kind.rawValue)
                XCTAssertEqual(mesh.hasFolds, !mesh.validate().isValid, kind.rawValue)
                XCTAssertEqual(result.record.folded, mesh.hasFolds ? true : nil, kind.rawValue)
                XCTAssertTrue(result.surface.validate().isValid, "\(kind.rawValue): everything outside the sculpt gets a sound surface")
                if mesh.hasFolds { folded.append(kind.rawValue) } else { XCTAssertTrue(result.surface === mesh) }
            }
        }
        for kind in ["twist", "pinch", "multiplaneScrape"] { XCTAssertTrue(folded.contains(kind), "\(kind) folds here: \(folded)") }
    }

    func testAFoldedLevelCanBeReopenedSwitchedAndSculptedOn() throws {
        let flat = try MultiresSculpt(cage: cage, levels: 4), folded = try stroke(flat, .twist, dabs: 20)
        XCTAssertTrue(folded.activeMesh.hasFolds)
        let record = try JSONDecoder().decode(MultiresSculpt.Record.self, from: JSONEncoder().encode(folded.record))
        let opened = try MultiresSculpt(cage: cage, record: record)
        XCTAssertEqual(opened, folded)
        XCTAssertEqual(opened.activeMesh.contentHashHex, folded.activeMesh.contentHashHex)
        XCTAssertEqual(opened.surface.contentHashHex, folded.surface.contentHashHex)
        let coarse = try folded.switching(to: 2, cage: cage)
        XCTAssertFalse(coarse.activeMesh.hasFolds)
        XCTAssertEqual(coarse.record.folded, true, "The finer level is still folded")
        XCTAssertEqual(try coarse.switching(to: 4, cage: cage).activeMesh.contentHashHex, folded.activeMesh.contentHashHex)
        // A finer level on top of the folds, and strokes on both.
        let finer = try folded.subdivided(cage: cage)
        XCTAssertEqual(finer.activeMesh.faceCount, 4 * folded.activeMesh.faceCount)
        XCTAssertTrue(finer.surface.validate().isValid)
        for kind in [SculptBrushKind.draw, .smooth, .twist] {
            XCTAssertTrue(try stroke(folded, kind).surface.validate().isValid, kind.rawValue)
            XCTAssertTrue(try stroke(finer, kind, dabs: 30).surface.validate().isValid, kind.rawValue)
        }
        // Face sets, hidden parts and masks work as on any level.
        let sets = try folded.settingFaceSetValues((0..<folded.activeMesh.faceCount).map { $0 % 2 == 0 ? 1 << 8 : 2 << 8 | 1 << 24 })
        XCTAssertTrue(sets.activeMesh.hasFolds)
        XCTAssertEqual(sets.visibleMesh.faceCount, folded.activeMesh.faceCount / 2)
        XCTAssertGreaterThanOrEqual(sets.visibleSurface.faceCount, sets.visibleMesh.faceCount)
        XCTAssertGreaterThan(sets.surface.faceCount, sets.activeMesh.faceCount)
    }

    func testOnlyFoldedFacesAreSplit() throws {
        let sculpt = try stroke(MultiresSculpt(cage: cage, levels: 4), .twist, dabs: 20)
        let mesh = sculpt.activeMesh, surface = sculpt.surface
        XCTAssertEqual(surface.vertices.map(\.id), mesh.vertices.map(\.id))
        XCTAssertEqual(positions(surface), positions(mesh))
        XCTAssertEqual(surface.vertices.map(\.mask), mesh.vertices.map(\.mask))
        let extra = surface.faceCount - mesh.faceCount
        XCTAssertGreaterThan(extra, 0)
        XCTAssertLessThan(extra, mesh.faceCount / 4)
        XCTAssertEqual(surface.faces.filter { $0.cornerCount == 3 }.count, 2 * extra)
        XCTAssertEqual(Set(surface.faces.map(\.id)).intersection(mesh.faces.map(\.id)).count, mesh.faceCount)
        let from = Dictionary(uniqueKeysWithValues: mesh.corners.map { ($0.id, $0) })
        for corner in surface.corners { if let old = from[corner.id] {
            XCTAssertTrue(old.vertexID == corner.vertexID && old.uv.x == corner.uv.x && old.uv.y == corner.uv.y)
        } }
        XCTAssertTrue(try surface.inspect().get().isWatertight)
    }

    /// The check stays as strict as it was everywhere else.
    func testOrdinaryEditsStillRefuseFoldedFaces() throws {
        let sculpt = try stroke(MultiresSculpt(cage: cage, levels: 4), .twist, dabs: 20), mesh = sculpt.activeMesh
        let copy = mesh.clone(withNewID: MeshID())
        XCTAssertFalse(copy.validate().isValid)
        XCTAssertThrowsError(try mesh.applySubdivide(levels: 1, preserveBoundaries: true).get())
        XCTAssertThrowsError(try MultiresSculpt(cage: cage, levels: 4).activeMesh.rebuildingWithPositions(positions(mesh)).get())
        let scene = DocumentSnapshot.makeDefault(), id = try XCTUnwrap(scene.meshes.keys.first), history = TransactionHistory(initialSnapshot: scene)
        XCTAssertThrowsError(try commit(.replaceMesh(meshID: id, newMesh: mesh.clone(withNewID: id), label: "Fold"), to: history))
        XCTAssertNoThrow(try commit(.replaceMesh(meshID: id, newMesh: sculpt.surface.clone(withNewID: id), label: "Copy"), to: history))
    }

    func testSubdivisionDistinguishesSculptFromPoseAtTheSamePositions() throws {
        let rest = try MultiresSculpt(cage: cage, levels: 4)
        let sculpt = try stroke(rest, .twist, dabs: 20)
        let pose = try XCTUnwrap(rest.activeMesh.deformedKeepingFolds(to: positions(sculpt.activeMesh)))
        XCTAssertTrue(pose.hasFolds)
        // Choosing to retain folds in the result does not authorize a raw sculpt as input.
        XCTAssertThrowsError(try sculpt.activeMesh.applySubdivide(levels: 1, preserveBoundaries: true, keepsFolds: true).get()) { error in
            guard case PolyCoreError.geometryFailure(.degenerateGeometry, _, let diagnostics) = error else {
                return XCTFail("Expected the folded face to fail validation, got \(error)")
            }
            XCTAssertFalse(diagnostics.isEmpty)
        }
        let smooth = try pose.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        XCTAssertTrue(smooth.validate().isValid)
        let moving = try pose.applySubdivide(levels: 1, preserveBoundaries: true, keepsFolds: true).get().mesh
        XCTAssertEqual(moving.faceCount, 4 * pose.faceCount)
        XCTAssertEqual(positions(moving), positions(smooth))
    }

    func testAFoldedStrokeIsOneUndoStep() throws {
        var scene = DocumentSnapshot.makeDefault()
        let mesh = try XCTUnwrap(scene.meshes.values.first)
        let flat = try MultiresSculpt(cage: mesh, levels: 4)
        scene.sculpts[mesh.meshID] = flat
        let history = TransactionHistory(initialSnapshot: scene)
        let start = positions(flat.activeMesh).max { $0.z + 0.2 * $0.x < $1.z + 0.2 * $1.x }!
        let samples = (0..<30).map { SculptSample(position: start + V(0.0004 * Double($0), 0, 0), normal: simd_normalize(start), pressure: 1, delta: V(0.0004, 0, 0)) }
        let folded = try flat.applying(MultiresBrush(kind: .twist, radius: 0.4 * simd_length(start), strength: 1), samples: samples, cage: mesh)
        XCTAssertTrue(folded.activeMesh.hasFolds)
        try commit(.setMultires(meshID: mesh.meshID, sculpt: folded), to: history)
        XCTAssertEqual(history.committedSnapshot.sculpts[mesh.meshID], folded)
        _ = history.undo()
        XCTAssertEqual(history.committedSnapshot.sculpts[mesh.meshID], flat)
        _ = history.redo()
        XCTAssertEqual(history.committedSnapshot.sculpts[mesh.meshID]?.surface.contentHashHex, folded.surface.contentHashHex)
    }
}
