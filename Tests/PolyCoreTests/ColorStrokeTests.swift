import PolyCore
import PolyAutomation
import XCTest
import simd

final class ColorStrokeTests: XCTestCase {
    private let red = SIMD3<Double>(1, 0, 0)
    private func plane() -> MeshHandle { .plane(width: 2, depth: 2, segX: 8, segZ: 8) }

    /// Colors of the corners at a place on the plane.
    private func colors(_ stroke: ColorStroke, at place: SIMD3<Double>) -> [SIMD4<Float>] {
        stroke.cornerPositions.indices.filter { simd_distance(stroke.cornerPositions[$0], place) < 1e-6 }.map { stroke.colors[$0] }
    }

    func testStrokeDoesNotDependOnHowTheMouseMoves() throws {
        let brush = ColorBrush(radius: 0.4, strength: 0.6, hardness: 0.2, color: red)
        let quick = try ColorStroke(mesh: plane(), world: matrix_identity_double4x4), slow = try ColorStroke(mesh: plane(), world: matrix_identity_double4x4)
        quick.begin()
        quick.move(to: [-0.8, 0, 0], brush: brush)
        quick.move(to: [0.8, 0, 0], brush: brush)
        slow.begin()
        for i in 0...40 { slow.move(to: [-0.8 + Double(i) * 0.04, 0, 0], brush: brush) }
        for (a, b) in zip(quick.colors, slow.colors) { XCTAssertLessThan(simd_distance(a, b), 1e-4) }
        // The middle takes the full strength once, however often the stroke passes.
        for color in colors(quick, at: [0, 0, 0]) { XCTAssertLessThan(simd_distance(color, [1, 0.4, 0.4, 1]), 1e-5) }
        XCTAssertEqual(colors(quick, at: [0, 0, 1]).first, .one)
        // Leaving the surface draws no line across the gap.
        let gap = try ColorStroke(mesh: plane(), world: matrix_identity_double4x4)
        gap.move(to: [-0.75, 0, 0], brush: ColorBrush(radius: 0.1, color: red))
        gap.lift()
        gap.move(to: [0.75, 0, 0], brush: ColorBrush(radius: 0.1, color: red))
        XCTAssertEqual(colors(gap, at: [0, 0, 0]).first, .one)
        XCTAssertEqual(colors(gap, at: [0.75, 0, 0]).first, [1, 0, 0, 1])
        // The next stroke adds to it.
        quick.begin()
        quick.move(to: [0, 0, 0], brush: brush)
        for color in colors(quick, at: [0, 0, 0]) { XCTAssertLessThan(simd_distance(color, [1, 0.16, 0.16, 1]), 1e-5) }
    }

    func testFirstStrokeAddsALayerThatIsShownAndSaved() throws {
        let stroke = try ColorStroke(mesh: plane(), world: matrix_identity_double4x4)
        stroke.begin()
        XCTAssertFalse(stroke.hasChanges)
        stroke.move(to: [0, 0, 0], brush: ColorBrush(radius: 0.3, color: red))
        XCTAssertTrue(stroke.hasChanges)
        let done = try stroke.finished()
        XCTAssertEqual(done.colorLayers.map(\.name), ["Color"])
        XCTAssertNotNil(done.activeColorLayerID)
        XCTAssertEqual(done.renderColorLayerID, done.activeColorLayerID)
        let copy = try MeshHandle.decodeMPMesh(data: done.encodeMPMesh().get()).get().mesh
        XCTAssertEqual(copy.cornerColors(), stroke.colors)
        // Later strokes stay in the layer that is being edited.
        let second = try done.addingColorLayer(name: "Dirt"), id = try XCTUnwrap(second.colorLayers.last?.id)
        let edited = try second.activatingColorLayer(id).fillingColor([0, 1, 0])
        XCTAssertEqual(edited.cornerColors(layerID: id)?.first, [0, 1, 0, 1])
        XCTAssertEqual(edited.cornerColors(), stroke.colors)
    }

    func testWholeFacesStayFlat() throws {
        // The brush is far smaller than a face and touches none of its points.
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2)), stroke = try ColorStroke(mesh: cube, world: matrix_identity_double4x4)
        XCTAssertTrue(stroke.move(to: [0.3, 1, 0.2], brush: ColorBrush(radius: 0.05, color: red)).isEmpty)
        stroke.begin()
        stroke.move(to: [0.3, 1, 0.2], brush: ColorBrush(radius: 0.05, color: red, wholeFaces: true))
        for (i, color) in stroke.colors.enumerated() {
            XCTAssertEqual(color, stroke.cornerNormals[i].y > 0.9 ? [1, 0, 0, 1] : .one)
        }
        XCTAssertGreaterThanOrEqual(stroke.pointSpacing, 2)
    }

    func testPaintStaysOnThisSideOfAThinWall() throws {
        let slab = MeshHandle.cube(size: [2, 0.02, 2]), brush = ColorBrush(radius: 3, hardness: 1, color: red)
        let front = try ColorStroke(mesh: slab, world: matrix_identity_double4x4), through = try ColorStroke(mesh: slab, world: matrix_identity_double4x4)
        front.move(to: [0, 0.01, 0], normal: [0, 1, 0], brush: brush)
        through.move(to: [0, 0.01, 0], brush: brush)
        for (i, normal) in front.cornerNormals.enumerated() { XCTAssertEqual(front.colors[i] == .one, normal.y < -0.9) }
        XCTAssertFalse(through.colors.contains(.one))
    }

    func testMirrorFollowsTheObject() throws {
        // Turned and moved, so the mirror is the object's own.
        var world = simd_double4x4(simd_quatd(angle: 0.7, axis: simd_normalize([0.2, 1, 0.1])))
        world.columns.3 = [3, 1, -2, 1]
        let stroke = try ColorStroke(mesh: plane(), world: world)
        func place(_ p: SIMD3<Double>) -> SIMD3<Double> { let q = world * SIMD4(p, 1); return [q.x, q.y, q.z] }
        stroke.move(to: place([0.5, 0, 0.25]), normal: simd_normalize(place([0, 1, 0]) - place(.zero)), brush: ColorBrush(radius: 0.1, color: red, mirrored: true))
        XCTAssertEqual(colors(stroke, at: place([0.5, 0, 0.25])).first, [1, 0, 0, 1])
        XCTAssertEqual(colors(stroke, at: place([-0.5, 0, 0.25])).first, [1, 0, 0, 1])
        XCTAssertEqual(colors(stroke, at: place([-0.5, 0, -0.25])).first, .one)
    }

    func testEraseSmoothAndSelectedFaces() throws {
        let red = try plane().fillingColor(red)
        let erased = try ColorStroke(mesh: red, world: matrix_identity_double4x4)
        erased.move(to: .zero, brush: ColorBrush(radius: 0.1, mode: .erase))
        XCTAssertEqual(colors(erased, at: .zero).first, .one)
        XCTAssertEqual(colors(erased, at: [0.25, 0, 0]).first, [1, 0, 0, 1])

        let smooth = try ColorStroke(mesh: erased.finished(), world: matrix_identity_double4x4)
        smooth.move(to: .zero, brush: ColorBrush(radius: 0.3, mode: .smooth))
        let middle = try XCTUnwrap(colors(smooth, at: .zero).first)
        XCTAssertTrue((0.01...0.9).contains(middle.y), "\(middle)")

        let mesh = plane(), only = try XCTUnwrap(mesh.faces.first?.id)
        let part = try ColorStroke(mesh: mesh, world: matrix_identity_double4x4, faces: [only])
        part.move(to: .zero, brush: ColorBrush(radius: 5, hardness: 1, color: [0, 0, 1]))
        XCTAssertEqual(part.colors.filter { $0 != .one }.count, 4)
        XCTAssertThrowsError(try mesh.fillingColor([0, 0, 1], faces: [999_999]))
        XCTAssertThrowsError(try mesh.fillingColor([0, 0, 2]))
    }

    /// The default cube, a linked copy of it, and a copy with a mesh of its own.
    private func scene() throws -> (TransactionHistory, [ObjectID]) {
        let start = DocumentSnapshot.makeDefault(), cube = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let history = TransactionHistory(initialSnapshot: start)
        var ids = [cube]
        for linked in [true, false] {
            guard case .committed(_, _, let made) = history.commit(command: .duplicateObjects(objectIDs: [cube], linked: linked, offset: [linked ? 40 : 4, 0, 0])) else {
                throw XCTSkip("The cube could not be copied.")
            }
            ids += made.createdObjectIDs
        }
        return (history, ids)
    }

    /// One stroke over two objects is one undo step. A mesh that two objects share changes once.
    func testSeveralObjectsAreOneUndoStep() throws {
        let (history, ids) = try scene(), scene = history.currentSnapshot, steps = history.undoCount
        let places = try ids.map { try XCTUnwrap(scene.objects[$0]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }) }
        let box = BoundingBox3d(points: places[0].vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) })
        let near = scene.worldMatrix(objectID: ids[0]).transformPoint(box.max), far = scene.worldMatrix(objectID: ids[2]).transformPoint(box.max)
        let made = try ColorPainting.stroke(ids, through: [near, far], brush: ColorBrush(radius: 0.1, color: red), in: scene)
        XCTAssertGreaterThan(made.corners, 0)
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        XCTAssertEqual(history.undoCount, steps + 1)
        XCTAssertEqual(history.currentSnapshot.meshes.values.filter { $0.colorLayers.count == 1 }.count, 2)
        _ = try history.undo().get()
        XCTAssertTrue(history.currentSnapshot.meshes.values.allSatisfy(\.colorLayers.isEmpty))
        XCTAssertThrowsError(try ColorPainting.stroke([ids[0]], through: [[0, 50, 0]], brush: ColorBrush(), in: scene))
        XCTAssertThrowsError(try ColorPainting.stroke([ids[0]], through: [near], brush: ColorBrush(radius: 0), in: scene))
    }

    func testScriptsPaintAndFill() throws {
        let (history, ids) = try scene(), scene = history.currentSnapshot, id = ids[0].uuidString
        let mesh = try XCTUnwrap(scene.objects[ids[0]]?.kind.meshData?.meshID)
        let box = BoundingBox3d(points: try XCTUnwrap(scene.meshes[mesh]).vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) })
        let corner = scene.worldMatrix(objectID: ids[0]).transformPoint(box.max)
        let places = [corner.x, corner.y, corner.z].reduce(into: Data()) { data, value in withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        func run(_ commands: [[String: Any]]) throws -> DocumentSnapshot {
            let plan = try AutomationRegistry.prepare(JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands] as [String: Any]), snapshot: scene)
            let next = TransactionHistory(initialSnapshot: scene)
            XCTAssertTrue(next.commit(command: try XCTUnwrap(plan.command)).isCommitted)
            XCTAssertEqual(next.undoCount, 1)
            return next.currentSnapshot
        }
        let done = try run([["op": "mesh.fillColors", "id": id, "color": [0, 0, 1]],
                            ["op": "mesh.paintColors", "id": id, "positions": places.base64EncodedString(), "radius": 0.05, "color": [1, 0, 0]]])
        let colors = try XCTUnwrap(done.meshes[mesh]?.cornerColors())
        XCTAssertEqual(Set(colors), [[0, 0, 1, 1], [1, 0, 0, 1]])
        for bad: [String: Any] in [["radius": 0.05], ["radius": 0, "color": [1, 0, 0]], ["radius": 0.05, "color": [1, 0]], ["radius": 0.05, "color": [1, 0, 0], "mode": "spray"]] {
            XCTAssertThrowsError(try run([bad.merging(["op": "mesh.paintColors", "id": id, "positions": places.base64EncodedString()]) { a, _ in a }]))
        }
    }
}
