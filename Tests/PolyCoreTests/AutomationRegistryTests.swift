import Foundation
import simd
import XCTest
@testable import PolyCore
@testable import PolyAutomation

final class AutomationRegistryTests: XCTestCase {
    typealias Action = [String:Any]

    private func request(_ actions: [Action], version: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version":version, "commands":actions, "label":"Build panel"])
    }

    func testSharedPlanIsDeterministicUndoableAndReadOnlyUntilCommitted() throws {
        let original = DocumentSnapshot.makeEmpty()
        let id = ObjectID(), mesh = MeshID()
        let payload = try request([
            ["op":"object.add","id":id.uuidString,"meshID":mesh.uuidString,"name":"Rough","primitive":"cube"],
            ["op":"object.transform","id":id.uuidString,"translation":[1,2,3]],
            ["op":"property.set","id":id.uuidString,"property":"scale.z","value":0.2],
            ["op":"object.rename","id":id.uuidString,"name":"Pane"],
            ["op":"selection.set","ids":[id.uuidString]],
            ["op":"property.get","id":id.uuidString,"property":"translation.y"],
            ["op":"objects.list"]
        ])
        var results = Set<String>()
        for _ in 0..<3 {
            let history = TransactionHistory(initialSnapshot: original)
            let plan = try AutomationRegistry.prepare(payload, snapshot: original)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? Action)
            let entries = try XCTUnwrap(json["results"] as? [Action])
            XCTAssertEqual(entries[5]["value"] as? Double, 2)
            XCTAssertEqual(json["undoSteps"] as? Int, 1)
            XCTAssertTrue(history.currentSnapshot.objects.isEmpty)
            XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
            XCTAssertEqual(history.currentSnapshot.objects[id]?.transform.scale.z, 0.2)
            XCTAssertEqual(history.currentSnapshot.objects[id]?.name, "Pane")
            XCTAssertEqual(history.effectiveSelection.activeObjectID, id)
            XCTAssertEqual(history.undoCount, 1)
            XCTAssertEqual(history.undoLabel, "Build panel")
            let hash = history.currentSnapshot.semanticHash()
            results.insert(hash)
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), original.semanticHash())
            XCTAssertTrue(history.effectiveSelection.selectedObjectIDs.isEmpty)
            _ = try history.redo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
            XCTAssertEqual(history.effectiveSelection.activeObjectID, id)
        }
        XCTAssertEqual(results.count, 1)
    }

    func testRefusalsNameTheFieldAndWhatBelongsThere() throws {
        let doc = DocumentSnapshot.makeEmpty(), id = UUID().uuidString, material = UUID().uuidString
        let add: Action = ["op": "object.add", "id": id, "meshID": UUID().uuidString, "name": "Box", "primitive": "cube"]
        func refusal(_ action: Action, line: UInt = #line) throws -> String {
            var message = ""
            XCTAssertThrowsError(try AutomationRegistry.prepare(request([add, action]), snapshot: doc), line: line) { message = ($0 as? AutomationError)?.message ?? "\($0)" }
            return message
        }
        let cases: [(Action, [String])] = [
            (["op": "object.transform", "id": id, "translation": [1, 2]], ["object.transform", "'translation'", "x, y, z"]),
            (["op": "object.transform", "id": id, "rotation": [1, 2]], ["'rotation'", "degrees"]),
            (["op": "object.transform", "id": id, "rotation": [0, 90, 0], "degrees": [0, 90, 0]], ["'rotation' or 'degrees'", "not both"]),
            (["op": "object.transform", "id": id, "degrees": [90]], ["'degrees'"]),
            (["op": "object.transform", "id": id, "scale": 2], ["object.transform", "'scale'", "Three numbers"]),
            (["op": "object.transform", "id": id, "position": [1, 2, 3]], ["'position'", "translation"]),
            (["op": "object.transform", "id": material, "scale": [1, 1, 1]], [material.lowercased()]),
            (["op": "object.add", "id": material, "meshID": UUID().uuidString, "name": "B", "primitive": "box"], ["'primitive'", "cube"]),
            (["op": "material.add", "materialID": material, "name": "Red", "settings": ["baseColor": [255, 0, 0]]], ["'baseColor'", "0 to 1"]),
            (["op": "material.add", "materialID": material, "name": "Red", "settings": ["surfacePattern": "nothing"]], ["'surfacePattern'", ProceduralSurfacePattern.allCases[0].rawValue])
        ]
        for (action, words) in cases {
            let message = try refusal(action)
            for word in words { XCTAssertTrue(message.contains(word), "\(word) is missing in: \(message)") }
        }
    }

    func testNewThingsGetTheNextFreeNameAndSayIt() throws {
        XCTAssertEqual(freeName("Crate", among: ["Box", "Crate.001"]), "Crate")
        XCTAssertEqual(freeName("Crate", among: ["Crate", "Crate.001", "Crate.003", "Crate.red"]), "Crate.002")
        XCTAssertEqual(freeName("Crate.001", among: ["Crate", "Crate.001"]), "Crate.002", "Scripts and the app count on in the same way.")
        func new() -> String { UUID().uuidString }
        let plan = try AutomationRegistry.prepare(request([
            ["op": "object.add", "id": new(), "meshID": new(), "name": "Crate", "primitive": "cube"],
            ["op": "object.add", "id": new(), "meshID": new(), "name": "Crate", "primitive": "cube"],
            ["op": "material.add", "materialID": new(), "name": "Wood"], ["op": "material.add", "materialID": new(), "name": "Wood"],
            ["op": "collection.add", "collectionID": new(), "name": "Props"], ["op": "collection.add", "collectionID": new(), "name": "Props"]
        ]), snapshot: .makeEmpty())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? Action)
        XCTAssertEqual((json["results"] as? [Action])?.compactMap { $0["name"] as? String }, ["Crate", "Crate.001", "Wood", "Wood.001", "Props", "Props.001"])
    }

    func testShapesComeOutInTheSizeAskedFor() throws {
        func add(_ shape: String, _ size: [Double]?) throws -> (low: SIMD3<Double>, high: SIMD3<Double>, scale: SIMD3<Double>) {
            var action: Action = ["op": "object.add", "id": UUID().uuidString, "meshID": UUID().uuidString, "name": "A", "primitive": shape]
            action["size"] = size
            let scene = try AutomationRegistry.preview(request([action]), snapshot: .makeEmpty(), selection: .init(), cancelled: { false }).scene
            let object = try XCTUnwrap(scene.objects.values.first { $0.name == "A" })
            let box = try XCTUnwrap(object.kind.meshData.flatMap { scene.meshes[$0.meshID] }).bounds
            return (box.min, box.max, object.transform.scale)
        }
        for (shape, size) in [("cube", [1.0, 2, 3]), ("plane", [4, 0, 6]), ("sphere", [1, 1, 1]), ("cylinder", [0.36, 0.04, 0.36]),
                              ("cone", [0.5, 3, 0.5]), ("torus", [2, 0.4, 2]), ("circle", [3, 0, 3])] {
            let made = try add(shape, size)
            for axis in 0..<3 {
                XCTAssertEqual(made.high[axis] - made.low[axis], size[axis], accuracy: 1e-5, "\(shape) \(axis)")
                XCTAssertEqual(made.high[axis] + made.low[axis], 0, accuracy: 1e-5, "\(shape) \(axis)")
            }
            XCTAssertEqual(made.scale, [1, 1, 1])
        }
        let old = try add("cube", nil)
        XCTAssertEqual(old.high - old.low, [2, 2, 2])
        for (shape, size, reason) in [("cube", [1.0, 0, 1], "height"), ("plane", [1, 1, 1], "no height"), ("cylinder", [1, 1, 2], "same width"), ("sphere", [1, 2, 1], "three equal"),
                                      ("torus", [1, 0.6, 1], "twice as wide"), ("cube", [-1, 1, 1], "meters"), ("cube", [1, 1], "3 numbers")] {
            XCTAssertThrowsError(try add(shape, size)) { XCTAssertTrue("\($0)".contains(reason), "\($0)") }
        }
    }

    func testLightsAndCamerasAreObjects() throws {
        let (key, shot, group) = (ObjectID(), ObjectID(), ObjectID()), start = DocumentSnapshot.makeEmpty()
        func run(_ actions: [Action], on scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try AutomationRegistry.preview(request(actions), snapshot: scene, selection: .init(), cancelled: { false }).scene
        }
        /// How far the front of an object, -Z, points away from a place.
        func miss(_ id: ObjectID, _ target: SIMD3<Double>, in scene: DocumentSnapshot) -> Double {
            let world = scene.worldMatrix(objectID: id), eye = SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z)
            let front = simd_normalize(-SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
            return simd_length(simd_cross(front, simd_normalize(target - eye))) + (simd_dot(front, target - eye) > 0 ? 0 : 1)
        }
        var scene = try run([
            ["op": "light.add", "id": key.uuidString, "name": "Key", "kind": "area", "translation": [2, 3, 2], "lookAt": [0, 1, 0], "settings": ["intensity": 20, "width": 3]],
            ["op": "camera.add", "id": shot.uuidString, "name": "Shot", "settings": ["focalLength": 50]],
            ["op": "light.set", "id": key.uuidString, "settings": ["castsShadows": false]]
        ], on: start)
        guard case .light(let light)? = scene.objects[key]?.kind, let camera = scene.objects[shot]?.kind.cameraData else { return XCTFail() }
        XCTAssertEqual(light, LightData(kind: .area(width: 3, height: 1.5), intensity: 20, castsShadows: false))
        XCTAssertEqual(camera.projection, .perspective(focalLengthMM: 50))
        XCTAssertEqual(scene.renderSettings.activeCameraID, shot)
        XCTAssertEqual(miss(key, [0, 1, 0], in: scene), 0, accuracy: 1e-9)
        XCTAssertEqual(miss(shot, .zero, in: scene), 0, accuracy: 1e-9)

        // Under a parent that is moved, turned and stretched, it still points there.
        scene.objects[group] = SceneObject(id: group, name: "Group", collectionID: scene.rootCollectionID,
                                           transform: Transform(translation: [1, 2, 3], rotation: .fromEulerXYZDegrees([20, 50, 0]), scale: [1, 2, 3]), kind: .empty)
        scene.objects[key]?.parentID = group
        for target in [SIMD3<Double>(5, -1, 0.5), [2, 40, 2]] {
            let turned = try run([["op": "object.lookAt", "id": key.uuidString, "lookAt": [target.x, target.y, target.z]]], on: scene)
            XCTAssertEqual(miss(key, target, in: turned), 0, accuracy: 1e-7)
            XCTAssertEqual(turned.objects[key]?.transform.translation, scene.objects[key]?.transform.translation)
        }

        let flat = try run([["op": "camera.set", "id": shot.uuidString, "active": false, "settings": ["orthographicWidth": 4]]], on: scene)
        XCTAssertEqual(flat.objects[shot]?.kind.cameraData?.projection, .orthographic(width: 4))
        XCTAssertNil(flat.renderSettings.activeCameraID)
        for (action, reason) in [(["op": "light.set", "id": shot.uuidString, "settings": ["intensity": 1]] as Action, "is not a light"),
                                 (["op": "camera.set", "id": key.uuidString, "active": true], "is not a camera"),
                                 (["op": "light.add", "id": UUID().uuidString, "name": "A", "kind": "lamp"], "point, spot or area"),
                                 (["op": "light.add", "id": UUID().uuidString, "name": "A", "kind": "point", "settings": ["watts": 5]], "watts"),
                                 (["op": "camera.set", "id": shot.uuidString], "at least one")] {
            XCTAssertThrowsError(try run([action], on: scene)) { XCTAssertTrue("\($0)".contains(reason), "\($0)") }
        }
    }

    func testInsetsEveryFaceOfACubeOnItsOwn() throws {
        let doc = DocumentSnapshot.makeEmpty(), id = UUID().uuidString
        let add: Action = ["op": "object.add", "id": id, "meshID": UUID().uuidString, "name": "Crate", "primitive": "cube"]
        func inset(_ settings: Action) -> Action { ["op": "mesh.edit", "id": id, "operation": "inset", "target": "all", "settings": settings] }
        XCTAssertThrowsError(try AutomationRegistry.prepare(request([add, inset(["thickness": 0.1])]), snapshot: doc)) {
            XCTAssertTrue("\($0.localizedDescription)".contains("on its own"), $0.localizedDescription)
        }
        let plan = try AutomationRegistry.prepare(request([
            add, inset(["thickness": 0.1, "individual": true]),
            ["op": "mesh.edit", "id": id, "operation": "extrude", "target": "result", "settings": ["distance": -0.04, "individual": true]]
        ]), snapshot: doc)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? Action)
        let results = try XCTUnwrap(json["results"] as? [Action])
        // Six panels, each with a border of four faces, and then four sides around each sunken panel.
        XCTAssertEqual(results[1]["faceCount"] as? Int, 30)
        XCTAssertEqual(results[1]["resultCount"] as? Int, 6)
        XCTAssertEqual(results[2]["faceCount"] as? Int, 54)
    }

    func testTurnsInDegreesAndColorsWithoutOpacity() throws {
        let doc = DocumentSnapshot.makeEmpty(), id = ObjectID(), material = MaterialID()
        let plan = try AutomationRegistry.prepare(request([
            ["op": "object.add", "id": id.uuidString, "meshID": UUID().uuidString, "name": "Box", "primitive": "cube"],
            ["op": "object.transform", "id": id.uuidString, "rotation": [0, 90, 0]],
            ["op": "material.add", "materialID": material.uuidString, "name": "Red", "settings": ["baseColor": [0.8, 0.1, 0.1]]]
        ]), snapshot: doc)
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
        let turn = try XCTUnwrap(history.currentSnapshot.objects[id]?.transform.rotation)
        XCTAssertEqual(turn.y, 0.5.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(turn.w, 0.5.squareRoot(), accuracy: 1e-9)
        // The same by its own name, and read back.
        let same = try AutomationRegistry.preview(request([
            ["op": "object.transform", "id": id.uuidString, "degrees": [10, 20, 30]], ["op": "object.get", "id": id.uuidString]
        ]), snapshot: history.currentSnapshot, selection: .init(), cancelled: { false })
        XCTAssertEqual(same.scene.objects[id]?.transform.rotation, Quatd.fromEulerXYZDegrees([10, 20, 30]).normalized())
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: same.plan.reply) as? [String: Any])
        let read = try XCTUnwrap((reply["results"] as? [[String: Any]])?.last?["degrees"] as? [Double])
        for (read, given) in zip(read, [10.0, 20, 30]) { XCTAssertEqual(read, given, accuracy: 1e-9) }
        XCTAssertEqual(history.currentSnapshot.materials[material]?.baseColorFactor, SIMD4(0.8, 0.1, 0.1, 1))
    }

    func testBulkTriangleAndPositionReplacement() throws {
        let doc = DocumentSnapshot.makeEmpty()
        let id = ObjectID(), mid = MeshID()
        func blob<T>(_ values: [T]) -> String { values.withUnsafeBytes { Data($0).base64EncodedString() } }
        let points = [Double](arrayLiteral: 0,0,0, 1,0,0, 0,1,0)
        let faces: [UInt32] = [3], indices: [UInt32] = [0,1,2]
        let mesh: Action = ["op":"mesh.add","id":id.uuidString,"meshID":mid.uuidString,"name":"Imported",
                            "positions":blob(points),"counts":blob(faces),"indices":blob(indices)]
        let adjusted = points.map { $0 * 2 }
        let plan = try AutomationRegistry.prepare(request([mesh,
            ["op":"mesh.positions","id":id.uuidString,"positions":blob(adjusted)],
            ["op":"mesh.read","id":id.uuidString]]), snapshot: doc)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? Action)
        let result = try XCTUnwrap((json["results"] as? [Action])?.last)
        XCTAssertEqual(result["positions"] as? String, blob(adjusted))
        XCTAssertEqual(result["indices"] as? String, blob(indices))
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.meshes[mid]?.bounds.max, SIMD3(2,2,0))
        var invalid = mesh
        invalid["indices"] = blob([UInt32](arrayLiteral:0,1,4))
        XCTAssertThrowsError(try AutomationRegistry.prepare(request([invalid]), snapshot: doc))
        invalid["indices"] = blob(indices)
        invalid["positions"] = blob([Double](arrayLiteral:0,0,.infinity))
        XCTAssertThrowsError(try AutomationRegistry.prepare(request([invalid]), snapshot: doc))
    }

    func testFailedStepAndCancellationLeaveNoPartialEffects() throws {
        let scene = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: scene)
        let rename: Action = ["op":"object.rename","id":scene.objectOrder[0].uuidString,"name":"Renamed"]
        for bad in [["op":"file.open","path":"/"],["op":"network.fetch"],
                    ["op":"object.rename","id":"unknown"],["op":"selection.get","extra":"field"]] {
            XCTAssertThrowsError(try AutomationRegistry.prepare(request([rename,bad]), snapshot: scene))
        }
        var calls = 0
        let row = try request([rename,rename])
        XCTAssertThrowsError(try AutomationRegistry.prepare(row, snapshot: scene, cancelled: { calls += 1; return calls > 2 })) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertThrowsError(try AutomationRegistry.prepare(request([rename], version: 99), snapshot: scene))
        XCTAssertThrowsError(try AutomationRegistry.prepare(request(Array(repeating: rename, count: 513)), snapshot: scene))
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    func testSelectionAndCapabilityQueriesDoNotDirtyDocument() throws {
        let doc = DocumentSnapshot.makeDefault()
        let plan = try AutomationRegistry.prepare(request([
            ["op":"selection.set","ids":doc.objectOrder.map(\.uuidString)],
            ["op":"selection.get"],["op":"capabilities"]]), snapshot: doc)
        XCTAssertNil(plan.command)
        XCTAssertEqual(plan.selection.selectedObjectIDs, doc.objectOrder)
        XCTAssertTrue(AutomationRegistry.operations.contains("mesh.add"))
    }
}

extension AutomationRegistryTests {
    func testStaleCommandCannotApplyToNewerRevision() throws {
        let original = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: original)
        let id = original.objectOrder[0]
        let plan = try AutomationRegistry.prepare(request([["op":"object.rename","id":id.uuidString,"name":"Stale"]]), snapshot: original)
        XCTAssertTrue(history.commit(command: .renameObject(objectID: id, newName: "Current")).isCommitted)
        XCTAssertFalse(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.currentSnapshot.objects[id]?.name, "Current")
    }
}
