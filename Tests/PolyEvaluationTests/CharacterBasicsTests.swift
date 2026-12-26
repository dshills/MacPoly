import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

/// What somebody meets who adds a character and copies it a few times.
final class CharacterBasicsTests: XCTestCase {
    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, selection: SelectionState) {
        let outcome = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get()
        return (outcome.snapshot, outcome.selection)
    }

    private func scene() throws -> (scene: DocumentSnapshot, hero: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        return (try apply(try empty.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Hero", objectID: id, at: .zero).command, to: empty).scene, id)
    }

    func testACharacterCountsAsOneThing() throws {
        let made = try scene()
        XCTAssertGreaterThan(made.scene.objects.count, 1)
        XCTAssertEqual(made.scene.countedObjects, 1)
        XCTAssertEqual(made.scene.selectableObjects, [made.hero])
        // A target with a name of its own is a thing that somebody made.
        let helper = try XCTUnwrap(made.scene.quietHelpers.keys.first)
        let named = try apply(.renameObject(objectID: helper, newName: "Ball"), to: made.scene).scene
        XCTAssertEqual(named.countedObjects, 2)
        XCTAssertTrue(named.selectableObjects.contains(helper))
    }

    func testCopiesOfCopiesCountOn() throws {
        var (scene, id) = try scene()
        for number in 1...3 {
            let next = try apply(.duplicateObjects(objectIDs: [id], linked: false, offset: [Double(number), 0, 0]), to: scene)
            scene = next.scene
            id = try XCTUnwrap(next.selection.activeObjectID)
            let name = "Hero.00\(number)", object = try XCTUnwrap(scene.objects[id])
            XCTAssertEqual(object.name, name)
            let rig = try XCTUnwrap(object.kind.meshData?.skinBinding.flatMap { scene.skeletons[$0.skeletonID] })
            XCTAssertTrue(rig.name.hasPrefix(name), rig.name)
            XCTAssertTrue(scene.clips.values.contains { $0.name == "\(name) Walk" })
        }
        XCTAssertEqual(scene.countedObjects, 4)
        XCTAssertFalse(scene.objects.values.contains { $0.name.contains(".001.") } || scene.skeletons.values.contains { $0.name.contains(".001.") })
    }

    func testAFlipNeedsRoomAboveTheHead() throws {
        let made = try scene(), rig = try XCTUnwrap(made.scene.skeletons.keys.first)
        // The character stands and walks already.
        let moves = try made.scene.humanMovesCommand(.init(moves: [.idle, .backFlip], replaces: true), skeletonID: rig), all = try apply(moves.command, to: made.scene).scene
        func top(_ move: HumanMove) throws -> (whole: Double, now: Double) {
            let reach = try XCTUnwrap(MotionReach.bones(of: rig, clip: try XCTUnwrap(moves.moves.first { $0.motion.move == move }).clipID, at: 0, in: all))
            return (reach.whole.max.y, reach.now.max.y)
        }
        let idle = try top(.idle), flip = try top(.backFlip)
        XCTAssertLessThan(idle.whole - idle.now, 0.05)
        // The balance point flies about half a meter high, but the body is curled up there, so the top gains much less.
        XCTAssertGreaterThan(flip.whole - flip.now, 0.1)
        // A few poses are enough to find the highest one. Here is every single frame.
        let clip = try XCTUnwrap(moves.moves.first { $0.motion.move == .backFlip }).clipID
        let every = try XCTUnwrap(MotionReach.bones(of: rig, clip: clip, at: 0, in: all, samples: 10_000)).whole.max.y
        XCTAssertLessThan(every - flip.whole, 0.05)
        XCTAssertNil(MotionReach.bones(of: SkeletonID(), clip: moves.moves[0].clipID, at: 0, in: all))
    }

    func testNumbersInNames() {
        XCTAssertEqual(NumberedName.unused("Cube", among: []), "Cube")
        XCTAssertEqual(NumberedName.unused("Cube.004", among: ["Cube"]), "Cube.004")
        XCTAssertEqual(NumberedName.unused("Cube.004", among: ["Cube", "Cube.004"]), "Cube.001")
        XCTAssertEqual(NumberedName.unused("Cube.001", among: ["Cube", "Cube.001", "Cube.002"]), "Cube.003")
        XCTAssertEqual(NumberedName.unused("Version 1.5", among: ["Version 1.5"]), "Version 1.5.001")
        XCTAssertEqual(NumberedName.unused(".001", among: [".001"]), ".001.001")
        XCTAssertEqual(NumberedName.counted("Hero", among: []), "Hero")
        XCTAssertEqual(NumberedName.counted("Hero", among: ["hero"]), "Hero 2")
        XCTAssertEqual(NumberedName.counted("Hero", among: ["Hero", "Hero 2"]), "Hero 3")
        XCTAssertEqual(NumberedName.counted("Hero 2", among: ["Hero 2"]), "Hero 3")
        XCTAssertEqual(NumberedName.counted("Hero.001", among: ["Hero.001"]), "Hero 2")
        XCTAssertEqual(NumberedName.counted("Hero 2", among: ["Hero"]), "Hero 2")
    }

    private func box(_ x: Double, _ width: Double = 1, height: Double = 1.8) -> BoundingBox3d { .init(min: [x - width / 2, 0, -0.2], max: [x + width / 2, height, 0.2]) }

    func testCopiesStandBesideTheFirstOnes() {
        // One after another, always from the first figure.
        var row = [box(0)]
        for _ in 1...9 { row.append(box(RestingPlace.aside([row[0]], among: row))) }
        for (i, a) in row.enumerated() { for b in row[(i + 1)...] { XCTAssertGreaterThanOrEqual(abs(a.center.x - b.center.x), 1) } }
        // All at once, five figures shoulder to shoulder.
        let five = (0..<5).map { box(Double($0) * 1.05) }, way = RestingPlace.aside(five, among: five)
        for a in five { for b in five { XCTAssertGreaterThanOrEqual(abs(a.center.x + way - b.center.x), 1) } }
        // By size: something small stays close, something large goes far.
        XCTAssertLessThan(RestingPlace.aside([box(0, 0.1)], among: [box(0, 0.1)]), 0.2)
        XCTAssertGreaterThan(RestingPlace.aside([box(0, 20)], among: [box(0, 20)]), 20)
    }

    func testFloorsRoomsAndLights() {
        let floor = BoundingBox3d(min: [-50, -0.1, -50], max: [50, 0.01, 50]), room = BoundingBox3d(min: [-50, -0.1, -50], max: [50, 5, 50])
        XCTAssertLessThan(RestingPlace.aside([box(0)], among: [box(0), floor, room]), 1.5)
        // A pillar where the copy would go.
        XCTAssertGreaterThan(RestingPlace.aside([box(0)], among: [box(0), floor, box(1.2, 0.4)]), 1.8)
        let light = BoundingBox3d(points: [[0, 3, 0]])
        XCTAssertEqual(RestingPlace.aside([light], among: [light, floor]), 0.5)
        XCTAssertEqual(RestingPlace.aside([], among: []), 0.5)
    }

    func testPastingStaysInPlaceUntilSomethingIsThere() {
        let other = box(0, 3, height: 0.4)
        XCTAssertEqual(RestingPlace.aside([box(0)], among: [], inPlace: true), 0)
        XCTAssertEqual(RestingPlace.aside([box(0)], among: [other], inPlace: true), 0)
        let second = RestingPlace.aside([box(0)], among: [box(0)], inPlace: true)
        XCTAssertGreaterThan(second, 1)
        XCTAssertGreaterThan(RestingPlace.aside([box(0)], among: [box(0), box(second)], inPlace: true), second + 1)
    }
}
