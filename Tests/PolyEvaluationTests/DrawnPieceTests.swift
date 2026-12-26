import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

/// A shaky stroke becomes a rope, a vine or a fence that looks made by a calm hand.
final class DrawnPieceTests: XCTestCase {
    private func shaky(_ count: Int, by amount: Double, _ line: (Double) -> (SIMD3<Double>, SIMD3<Double>)) -> [DrawnStroke.Sample] {
        var seed = 12_345.0
        func next() -> Double { seed = (seed * 16_807).truncatingRemainder(dividingBy: 2_147_483_647); return seed / 2_147_483_647 - 0.5 }
        return (0...count).map { i in
            let (place, normal) = line(Double(i) / Double(count)), shake = SIMD3(next(), next(), next()) * amount
            return .init(place + shake - normal * simd_dot(shake, normal), normal: normal)
        }
    }

    private let wall: DrawnStroke.Surface = { p, _, _ in .init(point: [p.x, p.y, 0], normal: [0, 0, 1]) }

    private func piece(_ ready: GeometryReadyGroup, in snapshot: DocumentSnapshot = .makeDefault()) throws -> DrawnPiece {
        try XCTUnwrap(snapshot.drawnPieces().first { $0.ready == ready })
    }

    private func drawn(_ ready: GeometryReadyGroup, step: Int = 0, size: Double = 1, stand: Bool = false) throws -> (packet: RenderPacket, id: ObjectID, path: CurveSource) {
        let scene = DocumentSnapshot.makeDefault(), piece = try piece(ready, in: scene), id = ObjectID()
        let samples = stand ? shaky(200, by: 0.05) { ([$0 * 6, 0, 0.4 * sin($0 * 5)], [0, 1, 0]) } : shaky(200, by: 0.05) { ([$0 * 3, 1 + 0.3 * sin($0 * 6), 0], [0, 0, 1]) }
        let floor: DrawnStroke.Surface = { p, _, _ in .init(point: [p.x, 0, p.z], normal: [0, 1, 0]) }
        let path = try DrawnStroke.path(samples, grain: 0.004, settings: piece.stroke(calm: 0.5, size: size), surface: stand ? floor : wall)
        let next = try DocumentReducer.apply(command: scene.drawing(piece, along: path, size: size, step: step, as: id), to: scene, selection: .init()).get().snapshot
        return (SceneEvaluator().evaluate(snapshot: next, frame: 0, quality: .full), id, path)
    }

    private func triangles(_ made: (packet: RenderPacket, id: ObjectID, path: CurveSource)) -> Int {
        made.packet.triangleCount(of: made.id)
    }

    private func bounds(_ made: (packet: RenderPacket, id: ObjectID, path: CurveSource)) -> BoundingBox3d {
        let boxes = made.packet.instances.filter { $0.objectID == made.id }.map(\.worldBounds)
        return BoundingBox3d(points: boxes.flatMap { [$0.min, $0.max] })
    }

    func testEveryPieceTakesAPathAndKnowsHowItStands() throws {
        let pieces = DocumentSnapshot.makeDefault().drawnPieces()
        XCTAssertEqual(pieces.prefix(3).map(\.ready), [.rope, .vine, .woodFence])
        XCTAssertEqual(pieces.prefix(3).map(\.stands), [false, false, true])
        XCTAssertFalse(pieces.contains { $0.ready == .roof }, "a roof takes no path")
        XCTAssertThrowsError(try DrawnPiece(GeometryReadyGroup.roof.group(), from: []))
    }

    func testAShakyHandDrawsAQuietLineWithFewPoints() throws {
        let made = try drawn(.rope)
        XCTAssertLessThan(made.path.points.count, 20)
        XCTAssertLessThan(try made.path.measuredLength(), 3.6, "the shake is gone")
        for point in made.path.path() { XCTAssertEqual(point.y, 1 + 0.3 * sin(point.x * 2), accuracy: 0.05) }
    }

    func testTheRopeLiesOnTheWallAndTheLeavesTurnAway() throws {
        XCTAssertGreaterThan(bounds(try drawn(.rope)).min.z, -0.01)
        let vine = bounds(try drawn(.vine))
        XCTAssertGreaterThan(vine.min.z, -0.06)
        XCTAssertGreaterThan(vine.max.z, 0.04)
        let fence = bounds(try drawn(.woodFence, stand: true))
        XCTAssertEqual(fence.max.y, 1, accuracy: 0.15)
        XCTAssertLessThan(fence.min.y, 0, "the posts go into the ground")
    }

    func testTheNormalOfThePathIsTheNormalOfTheWall() throws {
        for frame in try drawn(.vine).path.frames(samplesPerSegment: 4) { XCTAssertGreaterThan(frame.normal.z, 0.95) }
    }

    func testPiecesStayLowPolyAndEachStepIsSimpler() throws {
        for (ready, most) in [(GeometryReadyGroup.rope, 900), (.vine, 900), (.woodFence, 700)] {
            let counts = try (0..<DrawnPiece.steps).map { triangles(try drawn(ready, step: $0, stand: ready == .woodFence)) }
            XCTAssertLessThan(counts[0], most, "\(ready)")
            XCTAssertGreaterThan(counts[2], 0, "\(ready)")
            XCTAssertTrue(counts[0] > counts[1] && counts[1] > counts[2], "\(ready): \(counts)")
        }
    }

    func testLeavesAndPostsArePartOfOneMesh() throws {
        for ready in [GeometryReadyGroup.vine, .woodFence] {
            let made = try drawn(ready, stand: ready == .woodFence)
            XCTAssertEqual(made.packet.instances.filter { $0.objectID == made.id }.count, 1, "\(ready)")
            XCTAssertFalse(made.packet.instanceBatches.contains { $0.prototype.objectID == made.id }, "\(ready)")
        }
        XCTAssertGreaterThan(triangles(try drawn(.vine)), 350, "the leaves count")
        XCTAssertGreaterThan(triangles(try drawn(.woodFence, stand: true)), 200, "the posts count")
    }

    func testALargerSizeGrowsEveryPart() throws {
        let small = bounds(try drawn(.woodFence, stand: true)), large = bounds(try drawn(.woodFence, size: 2, stand: true))
        XCTAssertEqual(large.max.y, small.max.y * 2, accuracy: 0.3)
    }

    func testOneStrokeIsOneStepAndSharesTheWhiteMaterial() throws {
        let scene = DocumentSnapshot.makeDefault(), rope = try piece(.rope, in: scene)
        let path = try DrawnStroke.path([.init([0, 0, 0], normal: [0, 0, 1]), .init([2, 0, 0], normal: [0, 0, 1])], settings: rope.stroke(calm: 0, size: 1), surface: wall)
        let first = try DocumentReducer.apply(command: scene.drawing(rope, along: path), to: scene, selection: .init()).get().snapshot
        let second = try DocumentReducer.apply(command: first.drawing(rope, along: path), to: first, selection: .init()).get().snapshot
        XCTAssertEqual(first.materials.count, scene.materials.count + 1)
        XCTAssertEqual(second.materials.count, first.materials.count)
        XCTAssertEqual(second.objects.count, scene.objects.count + 2)
        XCTAssertEqual(Set(second.objects.values.map(\.name)).count, second.objects.count, "every stroke has its own name")
        XCTAssertEqual(second.geometryGroups.count, first.geometryGroups.count, "both use one group")
    }

    func testAThingFromAnotherProjectComesAlongWithTheFirstStroke() throws {
        func line(_ piece: DrawnPiece) throws -> CurveSource {
            try DrawnStroke.path([.init([0, 0, 0], normal: [0, 0, 1]), .init([2, 0, 0], normal: [0, 0, 1])], settings: piece.stroke(calm: 0, size: 1), surface: wall)
        }
        func draw(_ piece: DrawnPiece, in scene: DocumentSnapshot, as id: ObjectID = .init()) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: scene.drawing(piece, along: line(piece), as: id), to: scene, selection: .init()).get().snapshot
        }
        // Another project has a rope of its own, under the identity of the ready one.
        let id = ObjectID(), rope = GeometryReadyGroup.rope.groupID
        var other = try draw(try piece(.rope), in: .makeDefault(), as: id)
        var graph = try XCTUnwrap(other.objects[id]?.kind.meshData?.geometryGraph)
        let i = try XCTUnwrap(graph.groups.firstIndex { $0.id == rope })
        graph.groups[i].name = "Ship Rope"
        other = try DocumentReducer.apply(command: .setGeometryGraph(objectID: id, graph: graph), to: other, selection: .init()).get().snapshot

        let empty = DocumentSnapshot.makeDefault(), guest = try empty.drawnPiece(rope, from: other)
        XCTAssertEqual(guest.name, "Ship Rope")
        let mine = ObjectID(), after = try draw(guest, in: empty, as: mine)
        XCTAssertTrue(after.geometryGroups.contains { $0.name == "Ship Rope" })
        XCTAssertGreaterThan(SceneEvaluator().evaluate(snapshot: after, frame: 0, quality: .full).triangleCount(of: mine), 50)
        XCTAssertEqual(try after.drawnPiece(rope, from: other).id, guest.id, "the second time it is here already")

        // Where the ready rope is in use, the other one gets an identity of its own.
        let used = try draw(try piece(.rope), in: empty), second = try used.drawnPiece(rope, from: other)
        XCTAssertNotEqual(second.id, rope)
        XCTAssertEqual(try draw(second, in: used).geometryGroups.count, used.geometryGroups.count + 1)
        XCTAssertThrowsError(try empty.drawnPiece(GeometryReadyGroup.roof.groupID, from: other)) { XCTAssertTrue($0.localizedDescription.contains("cannot be drawn")) }
    }

    func testAStrokeThatIsTooShortSaysWhatToDo() {
        XCTAssertThrowsError(try DrawnStroke.path([.init([0, 0, 0])], settings: .init(), surface: wall)) { XCTAssertTrue($0.localizedDescription.contains("longer")) }
    }

    func testSurfacesAnswerRaysAndPlaces() throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Box")
        let mesh = MeshHandle.cube()
        let object = SceneObject(name: "Box", collectionID: scene.rootCollectionID, transform: Transform(translation: [5, 0, 0]), kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        scene = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: scene, selection: .init()).get().snapshot
        let surfaces = DrawingSurfaces(SceneEvaluator().evaluate(snapshot: scene, frame: 0))
        let hit = try XCTUnwrap(surfaces.hit(from: [5, 0, 9], along: [0, 0, -1]))
        XCTAssertEqual(hit.point.z, 1, accuracy: 1e-6)
        XCTAssertEqual(hit.normal.z, 1, accuracy: 1e-6)
        XCTAssertNil(surfaces.hit(from: [0, 0, 9], along: [0, 0, -1]))
        XCTAssertEqual(try XCTUnwrap(surfaces.near([5, 0, 0.9], [0, 0, 1], 0.5)).point.z, 1, accuracy: 1e-6, "a place inside the wall comes out in front")
        let close = try XCTUnwrap(try surfaces.closest(to: [[5, 0, 0.9]])[0])
        XCTAssertEqual(close.normal.z, 1, accuracy: 1e-6)
        XCTAssertTrue(DrawingSurfaces(SceneEvaluator().evaluate(snapshot: scene, frame: 0), only: []).isEmpty)
    }
}
