import simd
import XCTest
@testable import PolyCore

final class SceneArrangementTests: XCTestCase {
    private var scene = DocumentSnapshot.makeEmpty()
    private var ids: [String: ObjectID] = [:], folders: [String: CollectionID] = [:]

    override func setUp() {
        scene = .makeEmpty()
        ids = [:]
        folders = ["Root": scene.rootCollectionID]
        for (name, parent) in [("Props", "Root"), ("Lights", "Root"), ("Small", "Props")] {
            let node = CollectionNode(name: name, parentID: folders[parent])
            folders[name] = node.id
            scene.collections[node.id] = node
            scene.collections[folders[parent]!]?.childCollectionIDs.append(node.id)
        }
        add("A", "Root", at: [1, 0, 0]); add("B", "Root", at: [2, 0, 0]); add("C", "Root", at: [3, 0, 0])
        add("P", "Props", at: [0, 5, 0]); add("P1", "Props", under: "P", at: [1, 0, 0]); add("P2", "Props", under: "P", at: [2, 0, 0])
    }

    private func add(_ name: String, _ folder: String, under parent: String? = nil, at place: SIMD3<Double>) {
        var object = SceneObject(name: name, collectionID: folders[folder]!, parentID: parent.flatMap { ids[$0] }, childOrder: scene.objectOrder.count, kind: .empty)
        object.transform.translation = place
        object.transform.rotation = Quatd.fromEulerXYZDegrees([0, 30, 0])
        ids[name] = object.id
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[object.collectionID]?.objectIDs.append(object.id)
    }

    private func item(_ name: String) -> SceneListItem { folders[name].map { .collection($0) } ?? .object(ids[name]!) }
    private func names(_ list: [ObjectID]?) -> [String] { (list ?? []).compactMap { scene.objects[$0]?.name } }
    private func top(_ folder: String, in scene: DocumentSnapshot) -> [String] {
        names(scene.collections[folders[folder]!]?.objectIDs.filter { scene.listParent(of: $0) == nil })
    }

    /// Runs the command, and checks that nothing moved in the scene and that one undo takes it back.
    private func arrange(_ moved: [String], _ place: SceneListPlace) throws -> DocumentSnapshot {
        let history = TransactionHistory(initialSnapshot: scene)
        let result = history.commit(command: .arrangeScene(items: moved.map(item), place: place))
        guard result.isCommitted else { throw PolyCoreError.invalidOperation("\(result)") }
        let after = history.currentSnapshot
        for id in scene.objects.keys {
            let a = scene.worldMatrix(objectID: id), b = after.worldMatrix(objectID: id)
            for column in 0..<4 { XCTAssertLessThan(simd_distance(a[column], b[column]), 1e-9, "\(scene.objects[id]!.name) moved") }
            XCTAssertEqual(after.collections.values.filter { $0.objectIDs.contains(id) }.map(\.id), [after.objects[id]!.collectionID])
        }
        XCTAssertNoThrow(try history.undo().get())
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
        return after
    }

    func testOrderAmongObjects() throws {
        XCTAssertEqual(top("Root", in: try arrange(["C"], .before(item("A")))), ["C", "A", "B"])
        XCTAssertEqual(top("Root", in: try arrange(["A"], .after(item("C")))), ["B", "C", "A"])
        XCTAssertEqual(top("Root", in: try arrange(["C", "A"], .after(item("B")))), ["B", "C", "A"])
        XCTAssertEqual(top("Root", in: try arrange(["A", "B"], .after(item("A")))), ["A", "B", "C"], "next to itself")
        let children = try arrange(["P2"], .before(item("P1")))
        XCTAssertEqual(names(children.childObjectIDs(of: ids["P"]!)), ["P2", "P1"])
    }

    func testParentAndUnparent() throws {
        let under = try arrange(["A", "B"], .inside(item("P")))
        XCTAssertEqual(names(under.childObjectIDs(of: ids["P"]!)), ["P1", "P2", "A", "B"])
        XCTAssertEqual(under.objects[ids["A"]!]?.collectionID, folders["Props"])
        XCTAssertEqual(names(try arrange(["C"], .after(item("P1"))).childObjectIDs(of: ids["P"]!)), ["P1", "C", "P2"])
        let out = try arrange(["P1"], .before(item("B")))
        XCTAssertNil(out.objects[ids["P1"]!]?.parentID)
        XCTAssertEqual(top("Root", in: out), ["A", "P1", "B", "C"])
        XCTAssertNil(try arrange(["P1"], .inside(item("Props"))).objects[ids["P1"]!]?.parentID)
    }

    func testCollectionsTakeWholeFamilies() throws {
        let lights = try arrange(["P", "P1", "A"], .inside(item("Lights")))
        XCTAssertEqual(top("Lights", in: lights), ["P", "A"])
        XCTAssertEqual(lights.objects[ids["P2"]!]?.collectionID, folders["Lights"])
        XCTAssertEqual(lights.objects[ids["P2"]!]?.parentID, ids["P"])
        let order = try arrange(["Lights"], .before(item("Props")))
        XCTAssertEqual(order.collections[folders["Root"]!]?.childCollectionIDs, [folders["Lights"]!, folders["Props"]!])
        let nested = try arrange(["Lights", "A"], .inside(item("Small")))
        XCTAssertEqual(nested.collections[folders["Lights"]!]?.parentID, folders["Small"])
        XCTAssertEqual(top("Small", in: nested), ["A"])
        XCTAssertEqual(try arrange(["Small"], .after(item("Lights"))).collections[folders["Root"]!]?.childCollectionIDs, ["Props", "Lights", "Small"].map { folders[$0]! })
    }

    func testRefusals() throws {
        XCTAssertThrowsError(try scene.arranging([item("P")], at: .inside(item("P1"))))
        XCTAssertThrowsError(try scene.arranging([item("P")], at: .after(item("P2"))))
        XCTAssertThrowsError(try scene.arranging([item("Props")], at: .inside(item("Small"))))
        XCTAssertThrowsError(try scene.arranging([item("Props")], at: .inside(item("A"))))
        XCTAssertThrowsError(try scene.arranging([item("Root")], at: .inside(item("Small"))))
        XCTAssertThrowsError(try scene.arranging([item("A")], at: .before(item("Root"))))
        XCTAssertThrowsError(try scene.arranging([], at: .inside(item("Root"))))
        scene.collections[folders["Lights"]!]?.locked = true
        XCTAssertThrowsError(try scene.arranging([item("A")], at: .inside(item("Lights"))))
        scene.objects[ids["B"]!]?.locked = true
        XCTAssertThrowsError(try scene.arranging([item("B")], at: .before(item("A"))))
        // Keys hold the place below the old parent. Order alone is fine.
        let clip = AnimationClip(name: "Move", tracks: [AnimationTrack(target: .objectTranslation(ids["P1"]!), keyframes: [Keyframe(tick: 0, value: .vec3(.zero))])])
        scene.clips[clip.id] = clip
        XCTAssertThrowsError(try scene.arranging([item("P1")], at: .inside(item("Root"))))
        XCTAssertNoThrow(try scene.arranging([item("P1")], at: .after(item("P2"))))
    }

    /// Props also stands in a second scene, somewhere else than the rest.
    func testOtherScenesStayAsTheyAre() throws {
        let shop = CollectionNode(name: "Shop")
        scene.collections[shop.id] = shop
        folders["Shop"] = shop.id
        add("Till", "Shop", at: [4, 0, 0])
        add("Sign", "Shop", at: [5, 0, 0])
        var layout = SceneLayout(scene: SceneDefinition(name: "Street", placements: [scene.rootCollectionID: .identity, shop.id: Transform(translation: [10, 0, 0])]))
        scene.sceneLayout = layout
        let moved = try arrange(["Till"], .inside(item("Lights")))
        XCTAssertEqual(moved.objects[ids["Till"]!]?.transform.translation.x ?? 0, 14, accuracy: 1e-9)
        layout.scenes.append(SceneDefinition(name: "Inside", placements: [shop.id: .identity]))
        scene.sceneLayout = layout
        XCTAssertThrowsError(try scene.arranging([item("Till")], at: .inside(item("Lights")))) { XCTAssertTrue($0.localizedDescription.contains("Inside")) }
        XCTAssertEqual(top("Shop", in: try arrange(["Sign"], .before(item("Till")))), ["Sign", "Till"])
    }

    func testAThousandRowsStayQuick() throws {
        for index in 0..<1_000 { add("Rock \(index)", "Small", at: [Double(index), 0, 0]) }
        let half = (0..<500).map { item("Rock \($0 * 2)") }, clock = ContinuousClock()
        let time = try clock.measure { for _ in 0..<5 { _ = try scene.arranging(half, at: .before(item("Rock 501"))) } }
        XCTAssertLessThan(time, .seconds(2))
        XCTAssertEqual(top("Small", in: try scene.arranging(half, at: .inside(item("Lights")))).count, 500)
    }
}
