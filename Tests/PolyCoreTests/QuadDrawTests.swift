import XCTest
import simd
import PolyGeometry
@testable import PolyCore

/// Drives the quad draw tool the way the viewport does: with screen points.
final class QuadDrawTests: XCTestCase {
    private let sphere = MeshHandle.uvSphere(radius: 1, segments: 96, rings: 48)
    private let view = QuadDrawTests.camera(from: SIMD3(0, 0, 4))

    private static func camera(from eye: SIMD3<Double>, orthographic: Bool = false,
                               cageToWorld: simd_double4x4 = matrix_identity_double4x4) -> QuadDrawView {
        let size = SIMD2(1200.0, 800.0)
        let look = CameraMath.lookAt(eye: eye, target: .zero, up: SIMD3(0, 1, 0))
        let lens = orthographic
            ? CameraMath.orthographic(width: 4, aspectRatio: size.x / size.y, near: 0.1, far: 100)
            : CameraMath.perspective(focalLengthMM: 35, aspectRatio: size.x / size.y, near: 0.1, far: 100)
        return QuadDrawView(viewProjection: lens * look, cageToWorld: cageToWorld, viewport: size)
    }

    /// A mouse with a document behind it. Every action is one undo step.
    private struct Hand {
        var session: QuadDrawSession
        var view: QuadDrawView
        var history: [MeshHandle]
        var mesh: MeshHandle { history.last! }

        init(_ target: MeshHandle, view: QuadDrawView, cage: MeshHandle = .empty()) throws {
            session = QuadDrawSession(surface: try QuadDrawSurface(target), cage: cage)
            self.view = view
            history = [cage]
        }

        @discardableResult
        mutating func stroke(_ path: [SIMD2<Double>], _ intent: QuadDrawSession.Intent = .draw) throws -> QuadDrawAction? {
            var action = session.press(path[0], intent: intent, in: view)
            if action == nil {
                for p in path.dropFirst() { session.drag(p, in: view) }
                action = session.release(path.last!, in: view)
            }
            guard let action else { return nil }
            history.append(try action.apply(to: mesh))
            session.update(cage: mesh)
            XCTAssertTrue(mesh.validate().isValid)
            return action
        }

        @discardableResult
        mutating func click(_ p: SIMD2<Double>, _ intent: QuadDrawSession.Intent = .draw) throws -> QuadDrawAction? {
            try stroke([p], intent)
        }

        mutating func undo() { history.removeLast(); session.update(cage: mesh) }
        func at(_ id: UInt64) -> SIMD2<Double> { view.screen(session.cage.points[id]!)! }
        func point(near p: SIMD2<Double>) -> UInt64 {
            session.cage.ids.min { simd_distance(at($0), p) < simd_distance(at($1), p) }!
        }
        func middle(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> SIMD2<Double> {
            view.screen((session.cage.points[point(near: a)]! + session.cage.points[point(near: b)]!) / 2)!
        }
    }

    private let square = [SIMD2(560.0, 360), SIMD2(640, 360), SIMD2(640, 440), SIMD2(560, 440)]

    private func quad(_ target: MeshHandle? = nil, view: QuadDrawView? = nil) throws -> Hand {
        var hand = try Hand(target ?? sphere, view: view ?? self.view)
        for p in square { try hand.click(p) }
        try hand.click(SIMD2(600, 400), .fill)
        return hand
    }

    private func distanceToSphere(_ mesh: MeshHandle) throws -> Double {
        let index = try sphere.makeSurfaceIndex().get()
        return mesh.vertices.map { index.nearest(to: SIMD3(pgVec3d: $0.position))!.distance }.max() ?? 0
    }

    func testPlaceFourPointsAndFill() throws {
        var hand = try Hand(sphere, view: view)
        for p in square { guard case .place = try hand.click(p) else { return XCTFail("place") } }
        XCTAssertEqual(hand.mesh.vertexCount, 4)
        XCTAssertEqual(hand.mesh.faceCount, 0)
        XCTAssertNil(hand.session.fillLoop(at: SIMD2(700, 400), in: view), "Outside the four points")
        hand.session.hover(SIMD2(600, 400), intent: .fill, in: view)
        XCTAssertEqual(hand.session.preview.face.count, 4)
        guard case .fill = try hand.click(SIMD2(600, 400), .fill) else { return XCTFail("fill") }
        XCTAssertEqual(hand.mesh.faceCount, 1)
        XCTAssertGreaterThan(hand.mesh.faceNormal(faceID: hand.mesh.faces[0].id).z, 0.9, "Faces out of the sphere")
        XCTAssertLessThan(try distanceToSphere(hand.mesh), 1e-9)
        XCTAssertNil(try hand.click(SIMD2(600, 400), .fill), "Already filled")
        XCTAssertNil(try hand.click(SIMD2(600, 400)), "A click inside a face is not a new point")
        // Five actions, five undo steps.
        XCTAssertEqual(hand.history.count, 6)
        hand.undo()
        XCTAssertEqual(hand.mesh.faceCount, 0)
        XCTAssertEqual(hand.session.cage.points.count, 4)
    }

    func testClickOffTheObjectDoesNothing() throws {
        var hand = try Hand(sphere, view: view)
        XCTAssertNil(try hand.click(SIMD2(20, 20)))
        XCTAssertNil(try hand.click(SIMD2(20, 20), .fill))
        XCTAssertNil(try hand.click(SIMD2(20, 20), .delete))
    }

    func testExtendEdgeStaysOnSurfaceAndWelds() throws {
        var hand = try quad()
        let start = hand.middle(square[1], square[2])
        try hand.stroke([start, start + SIMD2(40, 0), start + SIMD2(80, 0)])
        XCTAssertEqual(hand.mesh.faceCount, 2)
        XCTAssertEqual(hand.mesh.vertexCount, 6)
        XCTAssertLessThan(try distanceToSphere(hand.mesh), 1e-9)
        // Up from the first quad, then up from the second: one corner welds to the first extension.
        for x in [0.0, 80] {
            let from = hand.middle(square[0] + SIMD2(x, 0), square[1] + SIMD2(x, 0))
            try hand.stroke([from, from + SIMD2(0, -80)])
        }
        XCTAssertEqual(hand.mesh.faceCount, 4)
        XCTAssertEqual(hand.mesh.vertexCount, 9, "A 2 by 2 patch shares its middle points")
        XCTAssertEqual(hand.session.cage.boundary.count, 8)
        for face in hand.mesh.faces { XCTAssertGreaterThan(hand.mesh.faceNormal(faceID: face.id).z, 0.8) }
    }

    func testShortDragOnEdgeIsNotAnExtension() throws {
        var hand = try quad()
        let start = hand.middle(square[1], square[2])
        XCTAssertNil(try hand.stroke([start, start + SIMD2(1, 1)]))
        XCTAssertNil(try hand.stroke([start, SIMD2(5000, 5000)]), "Never left a point on the surface")
        XCTAssertEqual(hand.mesh.faceCount, 1)
    }

    func testMoveKeepsPointsOnSurfaceAndDropWelds() throws {
        var hand = try quad()
        let corner = hand.point(near: square[2])
        XCTAssertNil(try hand.click(hand.at(corner)), "A plain click moves nothing")
        guard case .move(corner, _) = try hand.stroke([hand.at(corner), SIMD2(680, 470), SIMD2(720, 500)]) else {
            return XCTFail("move")
        }
        XCTAssertLessThan(simd_distance(hand.at(corner), SIMD2(720, 500)), 0.01)
        XCTAssertLessThan(try distanceToSphere(hand.mesh), 1e-9)
        try hand.click(SIMD2(760, 560))
        let loose = hand.point(near: SIMD2(760, 560))
        hand.session.update(cage: hand.mesh)
        XCTAssertNil(hand.session.press(hand.at(loose), intent: .draw, in: view))
        hand.session.drag(SIMD2(724, 504), in: view)
        XCTAssertEqual(hand.session.preview.weldTargets.count, 1)
        XCTAssertEqual(hand.session.release(SIMD2(724, 504), in: view), .weld(loose, into: corner))
        try hand.stroke([hand.at(loose), SIMD2(724, 504)])
        XCTAssertEqual(hand.mesh.vertexCount, 4)
        XCTAssertLessThan(simd_distance(hand.at(corner), SIMD2(720, 500)), 0.01, "The target stays put")
    }

    func testCancelLeavesNothingBehind() throws {
        var hand = try quad()
        let corner = hand.at(hand.point(near: square[2]))
        _ = hand.session.press(corner, intent: .draw, in: view)
        hand.session.drag(corner + SIMD2(50, 50), in: view)
        XCTAssertTrue(hand.session.isDragging)
        hand.session.cancel()
        XCTAssertNil(hand.session.release(corner + SIMD2(50, 50), in: view))
        XCTAssertEqual(hand.session.preview, QuadDrawPreview())
    }

    func testDeleteFaceAndPoint() throws {
        var hand = try quad()
        let start = hand.middle(square[1], square[2])
        try hand.stroke([start, start + SIMD2(80, 0)])
        // The shared edge cannot be pulled, and deleting right beside it still finds the face.
        XCTAssertNil(try hand.stroke([start, start + SIMD2(30, 0)]))
        XCTAssertEqual(hand.mesh.faceCount, 2)
        guard case .deleteFace = try hand.click(start - SIMD2(4, 0), .delete) else { return XCTFail("face") }
        XCTAssertEqual(hand.mesh.faceCount, 1)
        XCTAssertEqual(hand.mesh.vertexCount, 4)
        guard case .deletePoint = try hand.click(hand.at(hand.session.cage.ids[0]), .delete) else { return XCTFail("point") }
        XCTAssertEqual(hand.mesh.faceCount, 0)
        // The last point can go too, and drawing can start again.
        while let id = hand.session.cage.ids.first { try hand.click(hand.at(id), .delete) }
        try hand.click(SIMD2(600, 400))
        try hand.click(hand.at(hand.session.cage.ids[0]), .delete)
        XCTAssertEqual(hand.mesh.vertexCount, 0)
        try hand.click(SIMD2(600, 400))
        XCTAssertEqual(hand.mesh.vertexCount, 1)
    }

    func testFarSideIsOutOfReach() throws {
        var hand = try quad()
        hand.view = Self.camera(from: SIMD3(0, 0, -4))
        for id in hand.session.cage.ids { XCTAssertEqual(hand.session.target(at: hand.at(id), in: hand.view), .surface) }
        XCTAssertNil(hand.session.fillLoop(at: SIMD2(600, 400), in: hand.view))
        XCTAssertNil(try hand.click(SIMD2(600, 400), .delete))
        guard case .place = try hand.click(SIMD2(600, 400)) else { return XCTFail("place") }
    }

    func testFacesNeverMeetAtOnePoint() throws {
        var hand = try quad()
        // Three points diagonally off the corner of the first quad.
        let corner = square[2]
        for d in [SIMD2(80.0, 0), SIMD2(80, 80), SIMD2(0, 80)] { try hand.click(corner + d) }
        let block = [SIMD2(0.0, 0), SIMD2(80, 0), SIMD2(80, 80), SIMD2(0, 80)].map { hand.point(near: corner + $0) }
        XCTAssertEqual(Set(block).count, 4)
        for loop in [block, block.reversed()] { XCTAssertFalse(hand.session.cage.accepts(loop)) }
        XCTAssertNotNil(hand.session.fillLoop(at: corner + SIMD2(40, -20), in: view), "Next to the quad is fine")
        try hand.click(corner + SIMD2(80, -80))
        XCTAssertNotNil(try hand.click(corner + SIMD2(40, -40), .fill))
        XCTAssertNotNil(try hand.click(corner + SIMD2(40, 40), .fill), "Now it shares an edge")
        XCTAssertEqual(hand.mesh.faceCount, 3)
    }

    func testOrthographicAndTransformedTarget() throws {
        let ortho = Self.camera(from: SIMD3(0, 0, 4), orthographic: true)
        XCTAssertEqual(try quad(view: ortho).mesh.faceCount, 1)
        // The cage sits in a rotated, scaled object. The sphere stays at the world origin.
        let cage = Transform(translation: SIMD3(0.3, -0.2, 0.1), rotation: Quatd(axis: SIMD3(0, 1, 0), angleDegrees: 30),
                             scale: SIMD3(repeating: 2)).matrix
        let moved = Self.camera(from: SIMD3(0, 0, 4), cageToWorld: cage)
        var session = QuadDrawSession(surface: try QuadDrawSurface(sphere, targetToCage: cage.inverse), cage: .empty())
        _ = session.press(SIMD2(640, 380), intent: .draw, in: moved)
        guard case .place(let local) = session.release(SIMD2(640, 380), in: moved) else { return XCTFail("place") }
        XCTAssertEqual(simd_length(cage.transformPoint(local)), 1, accuracy: 0.002)
        let lifted = moved.lifted(local, by: 0.1)
        XCTAssertLessThan(simd_distance(moved.screen(lifted)!, moved.screen(local)!), 1e-6)
    }

    func testAddingFacesKeepsAttributes() throws {
        let plane = MeshHandle.plane(segX: 1, segZ: 1)
        let base = try plane.addingUVLayer(name: "Detail", coordinates: Array(repeating: SIMD2(0.25, 0.5), count: 4))
            .setFaceAttributes(faceIDs: [plane.faces[0].id], smooth: true, materialSlot: 2).get().mesh
        let edge = try XCTUnwrap(QuadDrawCage(base).boundary.first)
        let a = SIMD3(pgVec3d: base.findVertex(id: edge.a)!.position), b = SIMD3(pgVec3d: base.findVertex(id: edge.b)!.position)
        let out = simd_normalize((a + b) / 2)
        let mesh = try QuadDrawAction.extend(from: edge.b, to: edge.a, ends: [.new(b + out), .new(a + out)]).apply(to: base)
        XCTAssertTrue(mesh.validate().isValid)
        XCTAssertEqual(mesh.faces.map(\.materialSlot), [2, 2])
        XCTAssertEqual(mesh.faces[0].flags, mesh.faces[1].flags)
        XCTAssertEqual(mesh.corners.prefix(4).map(\.id), base.corners.map(\.id))
        let layer = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Detail" })
        XCTAssertEqual(mesh.uvCoordinates(layerID: layer.id).map { Array($0.prefix(4)) }, Array(repeating: SIMD2(0.25, 0.5), count: 4))
        XCTAssertThrowsError(try base.addingPolygons(faces: [[1, 2, 999_999]]))
        XCTAssertThrowsError(try base.addingPolygons(faces: [[edge.a, edge.b, mesh.vertices.last!.id]]))
        XCTAssertThrowsError(try base.addingPolygons())
    }

    func testExtendChecksCapacityOnlyForNewPointsAndRecovers() throws {
        let plane = MeshHandle.plane()
        let cage = QuadDrawCage(plane)
        let edge = try XCTUnwrap(cage.boundary.first)
        let a = try XCTUnwrap(cage.points[edge.a]), b = try XCTUnwrap(cage.points[edge.b])
        let out = simd_normalize((a + b) / 2)
        let weldA = try plane.addingPolygons(points: [a + out])
        let weldB = try plane.addingPolygons(points: [b + out])
        let both = try weldB.addingPolygons(points: [a + out])
        let cases: [(MeshHandle, [QuadDrawAction.End], UInt64)] = [
            (plane, [.new(b + out), .new(a + out)], 2),
            (weldA, [.new(b + out), .weld(plane.nextElementID)], 1),
            (weldB, [.weld(plane.nextElementID), .new(a + out)], 1),
            (both, [.weld(plane.nextElementID), .weld(weldB.nextElementID)], 0)
        ]
        for (base, ends, needed) in cases {
            let action = QuadDrawAction.extend(from: edge.b, to: edge.a, ends: ends)
            let original = try base.encodeMPMesh().get()
            let expected = try action.apply(to: base).encodeMPMesh().get()
            for available: UInt64 in 0...2 {
                // Only change the next unused ID in the mpmesh header.
                var bytes = original
                let nextID = UInt64.max - available
                withUnsafeBytes(of: nextID.littleEndian) { bytes.replaceSubrange(24..<32, with: $0) }
                let sparse = try MeshHandle.decodeMPMesh(data: bytes).get().mesh
                XCTAssertFalse(sparse.isReadOnlyPreview)
                XCTAssertThrowsError(try action.apply(to: sparse)) { error in
                    if available < needed {
                        guard case PolyCoreError.invalidOperation = error else { return XCTFail("\(error)") }
                    } else {
                        // The points fit exactly or have room to spare. Native code still needs
                        // IDs for the face, its corners and new edges, even for two welded ends.
                        guard case PolyCoreError.geometryFailure(.limitExceeded, _, let diagnostics) = error else {
                            return XCTFail("\(error)")
                        }
                        XCTAssertFalse(diagnostics.isEmpty)
                    }
                }
                XCTAssertEqual(try sparse.encodeMPMesh().get(), bytes)
            }
            let extended = try action.apply(to: base)
            XCTAssertTrue(extended.validate().isValid)
            XCTAssertEqual(try extended.encodeMPMesh().get(), expected)
            XCTAssertEqual(extended.vertexCount, 6)
            XCTAssertEqual(extended.faceCount, 2)
            XCTAssertEqual(extended.nextElementID, base.nextElementID + needed + 8) // 1 face, 3 edges, 4 corners
            XCTAssertEqual(try base.encodeMPMesh().get(), original)
        }
    }

    func testEachActionIsOneDocumentUndoStep() throws {
        let history = TransactionHistory(initialSnapshot: DocumentSnapshot.makeEmpty()), id = ObjectID()
        XCTAssertTrue(history.commit(command: .addPrimitive(name: "Sculpt", kind: .uvSphere(radius: 1, segments: 96, rings: 48),
                                                            objectID: id)).isCommitted)
        let start = history.committedSnapshot
        let binding = try QuadDrawBinding(selection: history.currentSelection, in: start)
        XCTAssertEqual(binding.targetID, id)
        var session = QuadDrawSession(surface: try QuadDrawSurface(sphere), cage: binding.cage(in: start))
        func act(_ p: SIMD2<Double>, _ intent: QuadDrawSession.Intent) throws {
            let action = try XCTUnwrap(session.press(p, intent: intent, in: view) ?? session.release(p, in: view))
            XCTAssertTrue(history.commit(command: try binding.command(for: action, in: history.committedSnapshot)).isCommitted)
            XCTAssertEqual(history.undoLabel, action.label)
            session.update(cage: binding.cage(in: history.committedSnapshot))
        }
        for p in square { try act(p, .draw) }
        try act(SIMD2(600, 400), .fill)
        XCTAssertEqual(history.committedSnapshot.objects[binding.cageID]?.name, "Sculpt Cage")
        XCTAssertEqual(binding.cage(in: history.committedSnapshot).faceCount, 1)
        for expected in [4, 3, 2, 1, 0] {
            _ = try history.undo().get()
            let cage = binding.cage(in: history.committedSnapshot)
            XCTAssertEqual(cage.vertexCount, expected)
            session.update(cage: cage)
        }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), start.semanticHash())
        for _ in 0..<5 { _ = try history.redo().get() }
        XCTAssertEqual(binding.cage(in: history.committedSnapshot).faceCount, 1)
        // Pick the cage up again later: sculpt first, cage last.
        var selection = SelectionState()
        selection.selectedObjectIDs = [id, binding.cageID]
        selection.activeObjectID = binding.cageID
        let again = try QuadDrawBinding(selection: selection, in: history.committedSnapshot)
        XCTAssertEqual(again.cageID, binding.cageID)
        XCTAssertEqual(again.targetID, id)
        XCTAssertThrowsError(try QuadDrawBinding(targetID: id, cageID: id, in: history.committedSnapshot))
        XCTAssertThrowsError(try QuadDrawBinding(selection: SelectionState(), in: history.committedSnapshot))
    }

    func testStaysInteractiveOnDenseSculpt() throws {
        let dense = MeshHandle.uvSphere(radius: 1, segments: 512, rings: 256)
        let cage = try dense.quadRemesh(QuadRemeshSettings(targetFaces: 5_000)).mesh
        let clock = ContinuousClock()
        var session = QuadDrawSession(surface: try QuadDrawSurface(dense), cage: cage)
        let large = MeshHandle.uvSphere(radius: 1, segments: 1024, rings: 512)
        let start = try clock.measure { _ = try QuadDrawSurface(large) }
        let began = clock.now
        for i in 0..<30 { session.hover(SIMD2(450 + Double(i) * 10, 390), intent: i % 2 == 0 ? .draw : .fill, in: view) }
        let hover = (clock.now - began) / 30
        let commit = try clock.measure {
            let mesh = try QuadDrawAction.move(cage.vertices[0].id, to: SIMD3(pgVec3d: cage.vertices[0].position) * 1.001).apply(to: cage)
            session.update(cage: mesh)
        }
        print("quad draw: start \(start) on \(large.faceCount) faces, hover \(hover), commit \(commit) on \(dense.faceCount) target faces, \(cage.faceCount) cage faces")
        XCTAssertLessThan(hover, .milliseconds(150)) // Debug build. Release is far quicker.
    }
}
