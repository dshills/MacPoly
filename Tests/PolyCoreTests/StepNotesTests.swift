import simd
import XCTest
@testable import PolyCore

final class StepNotesTests: XCTestCase {
    private func at(_ x: Double, _ y: Double, _ z: Double) -> simd_double4x4 {
        var m = matrix_identity_double4x4
        m.columns.3 = SIMD4(x, y, z, 1)
        return m
    }

    private func box(_ name: String, _ size: SIMD3<Double>, _ x: Double, _ y: Double, _ z: Double, isFree: Bool = false) -> StepPiece {
        StepPiece(id: ObjectID(), name: name, mesh: .cube(size: size), world: at(x, y, z), isFree: isFree)
    }

    private func check(_ pieces: [StepPiece], changed: [StepPiece]? = nil, before: [ObjectID: MeshHandle] = [:]) -> [StepNote] {
        StepCheck(pieces, changed: Set((changed ?? pieces).map(\.id)), before: before, within: .seconds(20)).notes
    }

    func testAHandleThatMissesItsMugIsToldWithTheDistanceAndTheWay() {
        let mug = StepPiece(id: ObjectID(), name: "Mug", mesh: .cylinder(radius: 0.04, height: 0.1), world: at(0, 0.05, 0))
        func handle(_ gap: Double) -> StepPiece { box("Handle", [0.02, 0.06, 0.01], 0.05 + gap, 0.05, 0) }
        let notes = check([mug, handle(0.002)])
        XCTAssertEqual(notes.map(\.kind), [.gap])
        XCTAssertEqual(notes.first?.plain, "Handle hangs 2 mm away from Mug")
        XCTAssertTrue(notes.first?.text.contains("[-0.002, 0, 0]") == true, notes.first?.text ?? "")
        XCTAssertEqual(check([mug, handle(0)]), [])
        XCTAssertEqual(check([mug, handle(-0.005)]), [], "Reaching into each other is how parts are joined")
        XCTAssertEqual(check([mug, handle(0.3)]), [], "Something far away is not a near miss")
    }

    func testOnlyWhatTheStepChangedIsLookedAt() {
        let floor = box("Floor", [4, 0.1, 4], 0, -0.05, 0), leg = box("Leg", [0.1, 0.7, 0.1], 0, 0.35, 0), top = box("Top", [1, 0.04, 1], 0, 0.75, 0)
        XCTAssertEqual(check([floor, leg, top]).map(\.kind), [.gap])
        XCTAssertEqual(check([floor, leg, top], changed: [leg]), [])
    }

    func testAGroupThatHangsTogetherIsToldOnce() {
        let column = box("Column", [0.1, 0.7, 0.1], 0, 0.35, 0), top = box("Top", [1, 0.04, 1], 0, 0.75, 0), cup = box("Cup", [0.1, 0.1, 0.1], 0.3, 0.82, 0)
        let notes = check([column, top, cup])
        XCTAssertEqual(notes.map(\.kind), [.gap])
        XCTAssertTrue(notes.first?.text.contains("and 1 more") == true)
        XCTAssertTrue(notes.first?.text.contains("3 cm away") == true, notes.first?.text ?? "")
    }

    func testBarsThatCrossTouchAlthoughNoCornerIsNear() {
        let post = box("Post", [0.1, 1, 0.1], 0, 0.5, 0), bar = box("Bar", [2, 0.05, 0.05], 0, 0.5, 0)
        XCTAssertEqual(check([post, bar]), [])
    }

    func testSomethingInsideAnotherShapeIsHeld() {
        XCTAssertEqual(check([box("Glass", [1, 1, 1], 0, 0.5, 0), box("Seed", [0.05, 0.05, 0.05], 0, 0.5, 0)]), [])
    }

    func testAWholeModelJustAboveTheGroundIsTold() {
        XCTAssertEqual(check([box("Crate", [1, 1, 1], 0, 0.6, 0)]).map(\.kind), [.floating])
        XCTAssertEqual(check([box("Crate", [1, 1, 1], 0, 0.5, 0)]), [])
        XCTAssertEqual(check([box("Balloon", [1, 1, 1], 0, 5, 0)]), [])
        let floor = box("Floating platform", [2, 0.5, 2], 0, 0.3, 0)
        let high = box("Cloud", [0.2, 0.2, 0.2], 0, 4, 0)
        XCTAssertEqual(check([floor, high], changed: [high]), [], "An existing floating model should not be attributed to another edit.")
        XCTAssertEqual(check([box("Dice", [1, 1, 1], 0, 0.6, 0, isFree: true)]), [], "Physics lets it fall")
    }

    func testAShapeCenteredOnTheGroundIsToldOnlyBesideOnesThatStand() {
        let ball = box("Barrel", [1, 1, 1], 0, 0, 0)
        XCTAssertEqual(check([ball, box("Post", [0.1, 1, 0.1], 3, 0.5, 0)], changed: [ball]).map(\.kind), [.sunk])
        XCTAssertEqual(check([ball]), [])
    }

    func testInsideOutAndPartlyFlippedShapes() throws {
        let cube = MeshHandle.cube(size: [1, 1, 1])
        func piece(_ mesh: MeshHandle) -> StepPiece { StepPiece(id: ObjectID(), name: "Block", mesh: mesh, world: at(0, 0.5, 0)) }
        XCTAssertEqual(check([piece(try cube.flipNormals().get().mesh)]).map(\.plain), ["Block is inside out"])
        // A single reversed face already fails mesh validation. Reverse one complete
        // shell beside a larger correct shell, so the overall signed volume stays positive.
        let points = cube.vertices.map { SIMD3(pgVec3d: $0.position) }
        let ids = Dictionary(uniqueKeysWithValues: cube.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let indices = cube.corners.map { ids[$0.vertexID]! }
        let pair = try MeshHandle.buildFromRaw(
            positions: points + points.map { $0 * 0.5 + SIMD3(2, 0, 0) },
            faceCornerCounts: Array(repeating: 4, count: 12),
            faceVertexIndices: indices + indices.reversed().map { $0 + 8 }).get().mesh
        XCTAssertGreaterThan(pair.signedVolume, 0)
        XCTAssertEqual(check([piece(pair)]).map(\.plain), ["Some faces of Block point inward"])
        let room = StepPiece(id: ObjectID(), name: "Sky", mesh: try MeshHandle.cube(size: [9, 9, 9]).flipNormals().get().mesh, world: at(0, 4.5, 0))
        XCTAssertEqual(check([room, piece(cube)]), [], "A room looks inward, around what stands in it")
    }

    /// A ball with some faces left out.
    private func ball(without faces: Set<Int>) throws -> MeshHandle {
        let whole = MeshHandle.uvSphere(radius: 0.5)
        let ids = Dictionary(uniqueKeysWithValues: whole.vertices.enumerated().map { ($1.id, UInt32($0)) })
        var counts = [UInt32](), indices = [UInt32]()
        for (i, face) in whole.faces.enumerated() where !faces.contains(i) {
            counts.append(face.cornerCount)
            indices += (0..<Int(face.cornerCount)).map { ids[whole.corners[Int(face.cornerStart) + $0].vertexID]! }
        }
        return try MeshHandle.buildFromRaw(positions: whole.vertices.map { SIMD3(pgVec3d: $0.position) }, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
    }

    func testASmallHoleIsALeakAndAnOpenShapeIsNot() throws {
        let holed = StepPiece(id: ObjectID(), name: "Ball", mesh: try ball(without: [200]), world: at(0, 0.5, 0))
        XCTAssertEqual(check([holed]).map(\.plain), ["Ball has a hole"])
        XCTAssertEqual(check([StepPiece(id: ObjectID(), name: "Ball", mesh: .uvSphere(radius: 0.5), world: at(0, 0.5, 0))]), [])
        XCTAssertEqual(check([StepPiece(id: ObjectID(), name: "Cloth", mesh: .plane(segX: 30, segZ: 30), world: at(0, 0, 0))]), [])
        XCTAssertEqual(check([StepPiece(id: ObjectID(), name: "Pipe", mesh: .cylinder(capEnds: false), world: at(0, 1, 0))]), [])
        let pipe = StepPiece(id: ObjectID(), name: "Pipe", mesh: .cylinder(capEnds: false), world: at(0, 1, 0))
        XCTAssertEqual(check([pipe], before: [pipe.id: .cylinder()]).map(\.kind), [.leak], "It was closed before")
        XCTAssertEqual(check([pipe], before: [pipe.id: pipe.mesh]), [])
    }

    func testCopiesInTheSamePlaceAndOddSizes() {
        let one = box("Rock", [1, 1, 1], 0, 0.5, 0), two = box("Rock copy", [1, 1, 1], 0, 0.5, 0)
        XCTAssertEqual(check([one, two]).map(\.kind), [.stacked])
        XCTAssertEqual(check([one, box("Rock copy", [1, 1, 1], 2, 0.5, 0)]), [])
        XCTAssertEqual(check([box("Bead", [0.0001, 0.0001, 0.0001], 0, 0.00005, 0)]).map(\.kind), [.tiny])
        let house = box("House", [900, 900, 900], 700, 450, 0)
        XCTAssertEqual(check([one, house], changed: [house]).map(\.kind), [.huge])
        let ground = box("Ground", [900, 1, 900], 0, -0.5, 0)
        XCTAssertEqual(check([one, ground], changed: [ground]), [])
    }

    func testACutThatDoesNotReachIsTold() throws {
        let block = MeshHandle.cube(size: [1, 1, 1]), drill = MeshHandle.cylinder(radius: 0.1, height: 0.5)
        func cut(_ y: Double) throws -> [StepNote] {
            let result = try block.boolean(with: drill, otherToSelf: at(0, y, 0), op: .difference).get()
            let cutter = StepPiece.Cutter(id: ObjectID(), name: "Drill", mesh: drill, world: at(0, y + 0.5, 0))
            return check([StepPiece(id: ObjectID(), name: "Block", mesh: result, world: at(0, 0.5, 0), cutters: [cutter])])
        }
        XCTAssertEqual(try cut(0.5), [], "Halfway in")
        XCTAssertEqual(try cut(0), [], "A closed hollow inside")
        let missed = try cut(0.85)
        XCTAssertEqual(missed.map(\.kind), [.cutNothing])
        XCTAssertTrue(missed.first?.text.contains("10 cm apart") == true, missed.first?.text ?? "")
        XCTAssertTrue(missed.first?.text.contains("[0, -0.1, 0]") == true, "The cutter needs to move DOWN to reach the block.")
    }

    func testANoteIsToldOnceUntilItIsRepaired() {
        let mug = box("Mug", [0.1, 0.1, 0.1], 0, 0.05, 0), id = ObjectID()
        func handle(_ gap: Double) -> StepPiece { StepPiece(id: id, name: "Handle", mesh: .cube(size: [0.02, 0.06, 0.01]), world: at(0.06 + gap, 0.05, 0)) }
        var book = StepNoteBook()
        func tell(_ gap: Double) -> Int { book.news(check([mug, handle(gap)], changed: [handle(gap)]), changed: [id]).count }
        XCTAssertEqual([tell(0.002), tell(0.003), tell(0), tell(0.002)], [1, 0, 0, 1])
        book.isMeant([id], [.gap])
        XCTAssertEqual([tell(0), tell(0.002)], [0, 0])
    }

    func testABigMeshIsNamedAndAStepStaysQuick() {
        let big = StepPiece(id: ObjectID(), name: "Hill", mesh: .plane(width: 50, depth: 50, segX: 300, segZ: 300), world: at(0, 0, 0))
        XCTAssertEqual(StepCheck([big], changed: [big.id]).skipped, ["Hill"])
        var many = (0..<1500).map { box("Brick \($0)", [0.2, 0.1, 0.1], Double($0 % 50) * 0.25, 0.05 + Double($0 / 50) * 0.1, 0) }
        many.append(box("Lamp", [0.1, 0.1, 0.1], 1, 9, 0))
        let clock = ContinuousClock(), time = clock.measure { _ = StepCheck(many, changed: [many[1450].id]) }
        print("STEPNOTES one of 1,501 objects: \(time)")
        XCTAssertLessThan(time, .milliseconds(200), "Far above the aim, because this also runs without optimization")
    }
}
