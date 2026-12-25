import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

final class PointLightBakerTests: XCTestCase {
    private var doc = DocumentSnapshot.makeEmpty()

    private func add(_ name: String, _ mesh: MeshHandle, at transform: Transform = .init()) -> ObjectID {
        doc.meshes[mesh.meshID] = mesh
        let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: transform, kind: .mesh(.init(meshID: mesh.meshID)))
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    private func apply(_ command: DocumentCommand, _ to: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: to, selection: SelectionState()).get().snapshot
    }

    private func mesh(_ id: ObjectID, _ doc: DocumentSnapshot) throws -> MeshHandle {
        try XCTUnwrap(doc.objects[id]?.kind.meshData.flatMap { doc.meshes[$0.meshID] })
    }

    private func bake(_ ids: [ObjectID], _ doc: DocumentSnapshot, _ shade: @escaping (LightBakePoint) -> SIMD4<Float>) throws -> (PointLightResult, DocumentSnapshot) {
        let made = try LightBaker.bakePoints(ids, settings: LightBakeSettings(samples: 16, bounces: 1), in: doc) { points, _ in points.map(shade) }
        return (made, try apply(made.command, doc))
    }

    /// World places of the corners.
    private func corners(_ id: ObjectID, _ doc: DocumentSnapshot) throws -> [SIMD3<Double>] {
        let world = doc.worldMatrix(objectID: id), mesh = try mesh(id, doc)
        let places = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position) })
        return try mesh.corners.map { let p = try XCTUnwrap(places[$0.vertexID]), q = world * SIMD4(p.x, p.y, p.z, 1); return SIMD3(q.x, q.y, q.z) }
    }

    /// Light that changes evenly comes back exactly, except for the light pull toward the average.
    func testEvenChangesComeBack() throws {
        let box = add("Box", .cube(), at: Transform(translation: [3, 0, 0], scale: [2, 1, 1]))
        let (made, after) = try bake([box], doc) { SIMD4(0.5 + 0.1 * $0.position.x, 0.4, $0.face.y > 0.9 ? 1 : 0, 1) }
        XCTAssertEqual(made.points, 24, "Each side of a hard edge has its own light.")
        XCTAssertTrue(made.notes.isEmpty, "\(made.notes)")
        let light = try XCTUnwrap(mesh(box, after).pointLight), places = try corners(box, after)
        var tops = 0
        for (value, place) in zip(light, places) {
            XCTAssertEqual(Double(value.x), 0.5 + 0.1 * place.x, accuracy: 0.015)
            XCTAssertEqual(value.y, 0.4, accuracy: 1e-4)
            XCTAssertTrue(value.z < 1e-4 || value.z > 0.9999, "\(value.z)")
            if value.z > 0.5 { tops += 1 }
        }
        XCTAssertEqual(tops, 4)
    }

    /// Corners of a crate that stands a little in the ground take the light beside them and do not turn black.
    func testPointsInsideOtherObjectsAreLeftOut() throws {
        let box = add("Box", .cube())
        let after = try bake([box], doc) { $0.position.y < -0.4 ? .zero : SIMD4(0.8, 0.8, 0.8, 1) }.1
        for value in try XCTUnwrap(mesh(box, after).pointLight) { XCTAssertEqual(value.x, 0.8, accuracy: 1e-3) }
    }

    func testSaysWhenThePointsAreTooFew() throws {
        let box = add("Floor", .cube())
        let made = try bake([box], doc) { Int((($0.position.x + 5) * 8).rounded(.down)) % 2 == 0 ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 1) }.0
        XCTAssertTrue(made.notes.contains { $0.contains("‘Floor’") && $0.contains("Add points") }, "\(made.notes)")
    }

    func testSharedMeshesPaintAndRemoval() throws {
        let cube = try MeshHandle.cube().addingColorLayer(name: "Paint", colors: (0..<24).map { SIMD4(Float($0) / 24, 0.2, 0.3, 1) })
        let first = add("First", cube), other = add("Other", cube, at: Transform(translation: [5, 0, 0]))
        let (made, after) = try bake([first, other], doc) { SIMD4(repeating: $0.position.x > 2 ? 0.25 : 0.75) + SIMD4(0, 0, 0, 1) }
        XCTAssertTrue(made.notes.contains { $0.contains("meshes of their own") })
        XCTAssertEqual(try mesh(first, after).pointLight?.first?.x ?? 0, 0.75, accuracy: 1e-4)
        XCTAssertEqual(try mesh(other, after).pointLight?.first?.x ?? 0, 0.25, accuracy: 1e-4)
        XCTAssertEqual(try mesh(other, after).cornerColors(), cube.cornerColors())
        XCTAssertTrue(after.hasBakedLight)
        let plain = try apply(LightBaker.removal([first], in: after), after)
        XCTAssertFalse(try mesh(first, plain).hasPointLight)
        XCTAssertTrue(try mesh(other, plain).hasPointLight)
        XCTAssertThrowsError(try LightBaker.removal([first], in: plain))
    }

    func testKnowsWhenItIsOld() throws {
        let box = add("Box", .cube()), still = add("Still", .cube(), at: Transform(translation: [5, 0, 0]))
        let lamp = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 3, 0]), kind: .light(LightData(kind: .point, intensity: 10)))
        doc = try apply(.addObject(object: lamp, mesh: nil), doc)
        let even: (LightBakePoint) -> SIMD4<Float> = { _ in SIMD4(0.5, 0.5, 0.5, 1) }
        let baked = try bake([box, still], doc, even).1
        XCTAssertTrue(OldBake.find(in: baked).isEmpty)
        let settings = LightBakeSettings(samples: 16, bounces: 1)
        XCTAssertEqual(OldBake.find([box], current: true, in: baked).first?.again, .points([box], settings))
        let moved = try apply(.setTransform(objectID: box, transform: Transform(translation: [0, 1, 0])), baked), old = try XCTUnwrap(OldBake.find(in: moved).first)
        XCTAssertEqual(old.reasons, [.place])
        XCTAssertTrue(old.isInPoints)
        XCTAssertEqual(old.again, .points([box], settings), "The other one still fits.")
        XCTAssertTrue(OldBake.find(light: false, in: moved).isEmpty)
        XCTAssertTrue(OldBake.find(in: try bake([box], moved, even).1).isEmpty)
        let kept = try apply(OldBake.keeping(old, in: moved), moved)
        XCTAssertTrue(OldBake.find(in: kept).isEmpty)
        XCTAssertTrue(try mesh(box, kept).hasPointLight)
        let dark = try apply(.setTransform(objectID: lamp.id, transform: Transform(translation: [0, 5, 0])), baked)
        XCTAssertEqual(OldBake.find(in: dark).map(\.reasons), [[.lamps]])
        XCTAssertEqual(OldBake.find(in: dark).first?.objectIDs, [box, still])
    }

    func testMisfitsAndTheOtherKindOfLight() throws {
        let box = add("Box", .cube())
        let even: (LightBakePoint) -> SIMD4<Float> = { _ in SIMD4(0.5, 0.5, 0.5, 1) }
        let baked = try bake([box], doc, even).1
        // Light in an image takes the place of light in points.
        let image = try apply(LightBaker.bake([box], settings: LightBakeSettings(size: 64, samples: 1, bounces: 0, padding: 2), in: baked) { points, _ in points.map(even) }.command, baked)
        XCTAssertFalse(try mesh(box, image).hasPointLight)
        XCTAssertEqual(LightBaker.pointMisfits([box], in: image).map(\.name), ["Box"])
        XCTAssertThrowsError(try bake([box], image, even))
        guard var data = doc.objects[box]?.kind.meshData else { return XCTFail() }
        data.modifiers = [ModifierSpec(name: "Round", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))]
        doc.objects[box]?.kind = .mesh(data)
        XCTAssertTrue(LightBaker.pointMisfits([box], in: doc).first?.reason.contains("Round") == true)
        data.modifiers[0].enabled = false
        doc.objects[box]?.kind = .mesh(data)
        XCTAssertTrue(LightBaker.pointMisfits([box], in: doc).isEmpty)
    }
}
