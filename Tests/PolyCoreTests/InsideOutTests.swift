import XCTest
import simd
@testable import PolyCore

/// Closed parts whose faces look inward stay dark in final pictures.
final class InsideOutTests: XCTestCase {
    private typealias Shape = (points: [SIMD3<Double>], faces: [[Int]])

    private func box(_ size: Double, at place: SIMD3<Double> = .zero, inward: Bool = false) -> Shape {
        let points = (0..<8).map { i in place + (SIMD3(Double(i & 1), Double(i >> 1 & 1), Double(i >> 2 & 1)) - 0.5) * size }
        let faces = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
        return (points, inward ? faces.map { $0.reversed() } : faces)
    }

    private func mesh(_ shapes: Shape...) throws -> MeshHandle {
        var points: [SIMD3<Double>] = [], counts: [UInt32] = [], indices: [UInt32] = []
        for shape in shapes {
            counts += shape.faces.map { UInt32($0.count) }
            indices += shape.faces.flatMap { $0 }.map { UInt32(points.count + $0) }
            points += shape.points
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
    }

    private func assertTurns(_ mesh: MeshHandle, faces: Int, volume: Double, line: UInt = #line) throws {
        let turned = try XCTUnwrap(try mesh.rightSideOut(), line: line)
        XCTAssertEqual(mesh.insideOutParts.reduce(0) { $0 + $1.faceIDs.count }, faces, line: line)
        XCTAssertEqual(turned.insideOutParts, [], line: line)
        XCTAssertEqual(turned.signedVolume, volume, accuracy: 1e-9, line: line)
        XCTAssertEqual(turned.vertices.map(\.id), mesh.vertices.map(\.id), line: line)
        XCTAssertEqual(turned.faces.map(\.id), mesh.faces.map(\.id), line: line)
        XCTAssertTrue(turned.validate().isValid, line: line)
    }

    func testAnInvertedBoxIsFoundAndTurned() throws {
        XCTAssertNil(try mesh(box(2)).rightSideOut())
        let wrong = try mesh(box(2, at: [100, 0, 0], inward: true))
        XCTAssertEqual(wrong.insideOutParts.map(\.volume), [8])
        XCTAssertEqual(wrong.insideOutParts.first?.bounds.min, [99, -1, -1])
        try assertTurns(wrong, faces: 6, volume: 8)
    }

    func testOnlyTheInvertedPartOfTwoIsTurned() throws {
        try assertTurns(try mesh(box(1), box(1, at: [3, 0, 0], inward: true)), faces: 6, volume: 2)
        // Pushed into each other, like a blade in its hilt.
        try assertTurns(try mesh(box(1), box(0.8, at: [0.5, 0, 0], inward: true)), faces: 6, volume: 1 + 0.512)
    }

    func testTheInnerWallOfAHollowShapeIsRight() throws {
        XCTAssertEqual(try mesh(box(2), box(1, inward: true)).insideOutParts, [])
        // The whole hollow shape the wrong way round: both walls turn, and the hollow stays.
        try assertTurns(try mesh(box(2, inward: true), box(1)), faces: 12, volume: 8 - 1)
        // A solid piece in the hollow is right as well.
        XCTAssertEqual(try mesh(box(3), box(2, inward: true), box(1)).insideOutParts, [])
    }

    func testOpenSurfacesHaveNoInside() throws {
        XCTAssertEqual(try mesh((box(1).points, [[0, 2, 3, 1]])).insideOutParts, [])
        let cup = box(1, inward: true)
        XCTAssertEqual(try mesh((cup.points, Array(cup.faces.dropLast()))).insideOutParts, [])
        // Two sheets on each other, as in a leaf with a front and a back.
        XCTAssertEqual(try mesh((box(1).points, [[0, 2, 3, 1]]), (box(1).points, [[0, 1, 3, 2]])).insideOutParts, [])
    }

    /// Many scripts give each face points of its own to get hard edges.
    func testFacesWithPointsOfTheirOwnStillMakeABox() throws {
        func apart(_ shape: Shape) -> Shape { (shape.faces.flatMap { $0.map { shape.points[$0] } }, shape.faces.indices.map { f in (0..<4).map { f * 4 + $0 } }) }
        XCTAssertEqual(try mesh(apart(box(1))).insideOutParts, [])
        try assertTurns(try mesh(apart(box(1, inward: true))), faces: 6, volume: 1)
        // One face looks the other way: that is another fault, and turning everything would not cure it.
        var mixed = apart(box(1, inward: true))
        mixed.faces[0].reverse()
        XCTAssertEqual(try mesh(mixed).insideOutParts, [])
    }

    func testEverythingMacPolyAddsLooksOutward() throws {
        let made: [String: MeshHandle] = [
            "cube": .cube(), "ball": .uvSphere(), "cylinder": .cylinder(), "cone": .cone(), "ring": .torus(), "plane": .plane(),
            "rounded box": try ParametricMeshGenerators.roundedBox(id: MeshID(), width: 1, height: 1, depth: 1, bevelRadius: 0.1, segments: 3),
            "gear": try ParametricMeshGenerators.mechanicalGear(id: MeshID())
        ]
        for (name, mesh) in made { XCTAssertEqual(mesh.insideOutParts, [], name) }
    }

    func testTheSceneNamesTheObjectAndTurnsItsDetailLevels() throws {
        var doc = DocumentSnapshot.makeEmpty()
        func add(_ name: String, _ mesh: MeshHandle, slots: [MaterialID?] = [], to doc: inout DocumentSnapshot) -> ObjectID {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: .identity, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: slots)))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            doc.meshes[mesh.meshID] = mesh
            return object.id
        }
        let blade = add("Blade", try mesh(box(1, inward: true)), to: &doc), far = add("Blade far", try mesh(box(0.9, inward: true)), to: &doc)
        let hilt = add("Hilt", try mesh(box(1), box(1, at: [3, 0, 0], inward: true)), to: &doc)
        doc.objects[blade]?.gameAsset = GameAssetSpec(levels: [DetailLevel(source: .authored(far), screenCoverage: 0.3)])
        let found = InsideOutCheck.findings(for: doc.objectOrder, in: doc)
        XCTAssertEqual(found.map(\.objectID), [blade, far, hilt])
        XCTAssertEqual(found[0].message, "‘Blade’ is inside out, so lamps can't light it in final pictures.")
        XCTAssertEqual(found[2].message, "A part of ‘Hilt’ is inside out, so lamps can't light it in final pictures.")

        let command = try XCTUnwrap(try InsideOutCheck.command(for: [blade], in: doc))
        let after = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
        XCTAssertEqual(InsideOutCheck.findings(for: after.objectOrder, in: after).map(\.objectID), [hilt])
        XCTAssertNil(try InsideOutCheck.command(for: [blade], in: after))
    }

    func testARoomAroundTheCameraLooksInwardOnPurpose() throws {
        var doc = DocumentSnapshot.makeDefault()
        let camera = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.cameraData != nil })
        let room = try mesh(box(200, inward: true))
        let object = SceneObject(name: "Sky", collectionID: doc.rootCollectionID, transform: .identity, kind: .mesh(MeshObjectData(meshID: room.meshID)))
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.meshes[room.meshID] = room
        XCTAssertEqual(InsideOutCheck.findings(for: [object.id], in: doc), [])
        doc.objects[camera] = nil
        doc.objectOrder = [object.id]
        XCTAssertEqual(InsideOutCheck.findings(for: [object.id], in: doc).count, 1)
    }

    func testALargeMeshIsQuick() throws {
        let ball = MeshHandle.uvSphere(radius: 1, segments: 1000, rings: 500)
        let start = Date()
        _ = ball.insideOutParts
        print("INSET inside out, \(ball.faceCount) faces: \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        XCTAssertNotNil(ball.insideOutPartsIfReady)
    }
}
