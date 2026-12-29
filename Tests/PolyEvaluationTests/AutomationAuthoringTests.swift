import Foundation
import XCTest
@testable import PolyCore
@testable import PolyAutomation
import PolyEvaluation
import simd

final class AutomationAuthoringTests: XCTestCase {
    private typealias Command = [String: Any]
    private let scene = DocumentSnapshot.makeDefault()
    private var cube: ObjectID { scene.objectOrder[0] }

    private func plan(_ commands: [Command], _ document: DocumentSnapshot? = nil, selection: SelectionState = .init(),
                      services: AutomationServices = .evaluated()) throws -> AutomationPlan {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "label": "Author", "commands": commands])
        return try AutomationRegistry.prepare(data, snapshot: document ?? scene, selection: selection, services: services)
    }

    private func results(_ plan: AutomationPlan) throws -> [Command] {
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? Command)
        return try XCTUnwrap(reply["results"] as? [Command])
    }

    /// Commits as one step, checks undo and redo, and returns the edited scene.
    @discardableResult
    private func commit(_ commands: [Command], services: AutomationServices = .evaluated(),
                        file: StaticString = #filePath, line: UInt = #line) throws -> DocumentSnapshot {
        let history = TransactionHistory(initialSnapshot: scene)
        let plan = try plan(commands, services: services)
        let response = history.commit(command: try XCTUnwrap(plan.command))
        XCTAssertTrue(response.isCommitted, "\(response)", file: file, line: line)
        let edited = history.currentSnapshot
        XCTAssertEqual(history.undoCount, 1, file: file, line: line)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), file: file, line: line)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), edited.semanticHash(), file: file, line: line)
        return edited
    }

    private func assertRefused(_ commands: [Command], _ text: String, services: AutomationServices = .evaluated(),
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try plan(commands, services: services), file: file, line: line) {
            XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription, file: file, line: line)
        }
    }

    private func blob<T>(_ values: [T]) -> String { values.withUnsafeBytes { Data($0).base64EncodedString() } }

    private func quad(_ op: String, _ extra: Command = [:]) -> Command {
        ["op": op, "id": cube.uuidString, "positions": blob([Double]([0,0,0, 1,0,0, 1,1,0, 0,1,0])),
         "counts": blob([UInt32]([4])), "indices": blob([UInt32]([0,1,2,3]))].merging(extra) { $1 }
    }

    /// A skirt lies over the legs also when a script moves a foot, even if it added the skirt in the same step.
    func testASkirtFollowsAFootThatAScriptMoves() throws {
        let hero = ObjectID(), id = ObjectID()
        func apply(_ commands: [Command], _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: XCTUnwrap(plan(commands, scene).command), to: scene, selection: .init()).get().snapshot
        }
        let bare = try apply([["op": "character.add", "id": hero.uuidString, "skeletonID": SkeletonID().uuidString, "name": "Hero", "moves": ["walk"]]], scene), rig = try XCTUnwrap(bare.skeletons.values.first)
        let goal = try XCTUnwrap(rig.ikConstraints.first { $0.name.contains("Foot") && $0.name.hasSuffix(".L") }?.targetObjectID.flatMap { bare.objects[$0] })
        let to = goal.transform.translation + [0, 0.3, 0] + simd_normalize(try HumanBones(rig).forward) * 0.5
        let skirt: Command = ["op": "character.ruffle", "id": id.uuidString, "skeletonID": rig.id.uuidString, "place": "waist", "settings": ["swing": 0.7]]
        let move: Command = ["op": "object.transform", "id": goal.id.uuidString, "translation": [to.x, to.y, to.z]]
        func cloth(_ scene: DocumentSnapshot) -> [JointID: Transform] {
            let rig = scene.skeletons[rig.id]!, own = Set(rig.joints.filter { $0.name.hasPrefix("Cloth ") }.map(\.id))
            XCTAssertFalse(own.isEmpty)
            return rig.poseOverrides.filter { own.contains($0.key) }
        }
        let dressed = try apply([skirt], bare)
        XCTAssertNotEqual(cloth(try apply([move], dressed)), cloth(dressed), "the skirt goes along")
        XCTAssertFalse(cloth(try apply([skirt, move], bare)).isEmpty, "also in one step")
    }

    func testMeshBuffersRoundTripAndRejectHostileData() throws {
        let id = ObjectID(), mesh = MeshID()
        let uvs = blob([Float]([0,0, 1,0, 1,1, 0,1])), colors = blob([Float](repeating: 0.25, count: 16))
        let add = quad("mesh.add", ["id": id.uuidString, "meshID": mesh.uuidString, "name": "Card",
                                    "uvs": uvs, "colors": colors, "materials": blob([UInt32]([2]))])
        let read = try XCTUnwrap(results(plan([add, ["op": "mesh.read", "id": id.uuidString,
                                                     "include": ["uvs", "colors", "materials", "edges", "edgeFlags"]]])).last)
        XCTAssertEqual(read["uvs"] as? String, uvs)
        XCTAssertEqual(read["colors"] as? String, colors)
        XCTAssertEqual(read["materials"] as? String, blob([UInt32]([2])))
        XCTAssertEqual(try commit([add]).objects[id]?.kind.meshData?.materialSlots.count, 3)

        XCTAssertEqual(try commit([quad("mesh.replace", ["uvs": uvs])]).meshes.values.first?.vertexCount, 4)
        let bad: [(Command, String)] = [
            (["uvs": blob([Float]([0,0,1]))], "uvs"), (["uvs": blob([Float]([0,0, 1,0, .nan,1, 0,1]))], "uvs"),
            (["colors": blob([Float](repeating: .infinity, count: 16))], "colors"),
            (["materials": blob([UInt32]([1]))], "materials"), (["materials": blob([UInt32]([0, 0]))], "materials"),
            (["indices": blob([UInt32]([0,1,2,4]))], "outside"), (["counts": blob([UInt32]([3]))], "counts"),
            (["counts": blob([UInt32]([2]))], "corners"), (["indices": blob([UInt32]([0,1,2,.max]))], "outside"),
            (["positions": blob([Double]([0,0,0, .nan,0,0, 1,1,0, 0,1,0]))], "position")
        ]
        for slot in [UInt32(64), .max] {
            assertRefused([add.merging(["materials": blob([slot])]) { $1 }], "slot below 64")
        }
        for (fields, message) in bad { assertRefused([quad("mesh.replace", fields)], message) }
    }

    func testMeshEditsChainThroughTheirResult() throws {
        func edit(_ operation: String, _ fields: Command) -> Command {
            ["op": "mesh.edit", "id": cube.uuidString, "operation": operation].merging(fields) { $1 }
        }
        let edited = try commit([
            edit("inset", ["faces": [0], "settings": ["thickness": 0.2]]),
            edit("extrude", ["target": "result", "settings": ["distance": -0.1]]),
            edit("uvProject", ["target": "all", "settings": ["method": "planar", "axis": "z"]]),
            edit("markSharp", ["edges": [0, 1]]), edit("shadeSmooth", ["target": "all"])
        ])
        let mesh = try XCTUnwrap(edited.meshes.values.first)
        XCTAssertEqual(mesh.faceCount, 14)
        XCTAssertTrue(mesh.validate().isValid)

        for (command, message) in [
            (edit("extrude", ["faces": [6], "settings": ["distance": 1]]), "from 0 to 5"),
            (edit("extrude", ["faces": [-1], "settings": ["distance": 1]]), "from 0 to 5"),
            (edit("extrude", ["faces": [0, 0], "settings": ["distance": 1]]), "unique"),
            (edit("extrude", ["faces": [0]]), "'distance' is required"),
            (edit("extrude", ["target": "all", "faces": [0], "settings": ["distance": 1]]), "exactly one"),
            (edit("extrude", ["edges": [0], "settings": ["distance": 1]]), "needs face"),
            (edit("extrude", ["target": "result", "settings": ["distance": 1]]), "no earlier"),
            (edit("extrude", ["faces": [0], "settings": ["distance": 1, "distnace": 2]]), "unknown setting 'distnace'"),
            (edit("subdivide", ["target": "all", "settings": ["cuts": 5]]), "whole number from 1 to 4"),
            (edit("subdivide", ["target": "all", "settings": ["cuts": 1.5]]), "whole number"),
            (edit("explode", ["target": "all"]), "unknown operation")
        ] { assertRefused([command], message) }
    }

    /// Points on the top of the cube, given as x and z.
    private func top(_ list: [Double]) -> [Double] {
        let y = scene.meshes.values.first!.bounds.max.y
        return stride(from: 0, to: list.count, by: 2).flatMap { [list[$0], y, list[$0 + 1]] }
    }

    func testCutFollowsPointsAndSelectsTheNewEdges() throws {
        func cut(_ settings: Command) -> Command {
            ["op": "mesh.edit", "id": cube.uuidString, "operation": "cut", "target": "all", "settings": settings]
        }
        let mesh = try XCTUnwrap(scene.meshes.values.first), low = mesh.bounds.min, high = mesh.bounds.max
        let across = top([low.x, 0, high.x, 0])
        let marked = try commit([cut(["points": across]),
                                 ["op": "mesh.edit", "id": cube.uuidString, "operation": "markSharp", "target": "result"]])
        let result = try XCTUnwrap(marked.meshes.values.first)
        XCTAssertEqual(result.faceCount, 7)
        XCTAssertEqual(result.edges.filter { $0.flags & 1 != 0 }.count, 1, "Only the cut is the result")
        XCTAssertEqual(try commit([cut(["points": top([-0.1, -0.1, 0.1, -0.1, 0, 0.1]), "closed": true])]).meshes.values.first?.faceCount, 8)
        XCTAssertEqual(try commit([cut(["points": across, "through": true, "direction": [0, -1, 0]])]).meshes.values.first?.faceCount, 10)
        for (settings, message) in [([:], "'points' is required"), (["points": [0, 1]], "one list of numbers"),
                                    (["points": top([0, 0])], "one list of numbers"), (["points": top([0, 0]) + [50, 50, 50]], "point 2"),
                                    (["points": across, "closed": true], "three points"), (["points": across, "depth": 1], "unknown setting 'depth'")] as [(Command, String)] {
            assertRefused([cut(settings)], message)
        }
    }

    func testEveryMeshOperationRunsOrExplainsItself() throws {
        let settings: [String: Command] = ["extrude": ["distance": 0.1], "inset": ["thickness": 0.1], "bevel": ["width": 0.1],
            "cut": ["points": top([-0.2, 0, 0.2, 0])],
            "shrinkFatten": ["distance": 0.1], "translate": ["offset": [0, 1, 0]], "rotate": ["degrees": 45], "scale": ["factors": [1, 2, 1]]]
        // A closed cube has no perimeter or loose parts for these with "all".
        var refused = Set<String>()
        for name in AutomationAuthoring.meshOperations {
            var command: Command = ["op": "mesh.edit", "id": cube.uuidString, "operation": name, "target": "all"]
            command["settings"] = settings[name]
            do {
                let plan = try plan([command])
                XCTAssertTrue(TransactionHistory(initialSnapshot: scene).commit(command: try XCTUnwrap(plan.command)).isCommitted, name)
            } catch {
                refused.insert(name)
                XCTAssertTrue(error.localizedDescription.contains(name), error.localizedDescription)
            }
        }
        XCTAssertEqual(refused, ["bridge", "dissolve", "dissolveVertices", "extrude", "fill", "gridFill", "inset", "weld",
                                 // A cube has no triangles, flat areas, subdivision or crossing faces, and all of it cannot shrink to a point or be deleted.
                                 "collapse", "deleteLoop", "dissolveFlat", "intersect", "reduceSubdivision", "rip", "trianglesToQuads"])
    }

    func testGridFillValidatesSettingsAndBoundaryBeforeCommit() throws {
        func fill(_ settings: Command, _ edges: [Int] = [0,1,2,3]) -> Command {
            ["op": "mesh.edit", "id": cube.uuidString, "operation": "gridFill", "edges": edges, "settings": settings]
        }
        assertRefused([fill([:])], "opening")
        for (settings, reason) in [(["span": -1], "whole number"), (["span": 1.5], "whole number"),
                                   (["span": 2], "less than half"), (["offset": 2147483648], "whole number"),
                                   (["simple": 1], "true or false"), (["smooth": true], "unknown setting")] as [(Command, String)] {
            assertRefused([fill(settings)], reason)
        }
        // A tube has an actual opening. Filling the perimeter of a single
        // quad would duplicate the face and must be rejected.
        assertRefused([quad("mesh.replace"), fill([:])], "same vertices")
        let tube = quad("mesh.replace", [
            "positions": blob([Double]([-1,-1,1, 1,-1,1, 1,1,1, -1,1,1, -1,-1,-1, 1,-1,-1, 1,1,-1, -1,1,-1])),
            "counts": blob([UInt32](repeating: 4, count: 4)),
            "indices": blob([UInt32]([0,4,5,1, 1,5,6,2, 2,6,7,3, 3,7,4,0]))])
        let automatic = try commit([tube, fill([:], [3,6,9,11])])
        XCTAssertEqual(automatic.meshes.values.first?.faceCount, 5)
        let explicit = try commit([tube, fill(["offset": Int32.min, "simple": true, "span": 1], [11,9,6,3])])
        XCTAssertEqual(automatic.meshes, explicit.meshes)
    }

    func testTransformsUseWorldSpaceAroundTheObjectOrigin() throws {
        let object = cube.uuidString
        let edited = try commit([
            ["op": "object.transform", "id": object, "translation": [5, 0, 0], "scale": [2, 1, 1]],
            ["op": "mesh.edit", "id": object, "operation": "scale", "target": "all", "settings": ["factors": [2, 2, 2]]],
            ["op": "mesh.edit", "id": object, "operation": "translate", "target": "all", "settings": ["offset": [2, 0, 0]]]
        ])
        let before = try XCTUnwrap(scene.meshes.values.first).bounds, after = try XCTUnwrap(edited.meshes.values.first).bounds
        // Two metres in the world is one unit of an object scaled by two.
        XCTAssertEqual(after.max.x, before.max.x * 2 + 1, accuracy: 1e-9)
        XCTAssertEqual(after.min.x, before.min.x * 2 + 1, accuracy: 1e-9)
        XCTAssertEqual(after.max.y, before.max.y * 2, accuracy: 1e-9)
    }

    func testEditingSessionLosesStaleComponents() throws {
        let editing = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: [cube], activeObjectID: cube, selectedFaceIDs: [1])
        let plan = try plan([quad("mesh.replace")], selection: editing)
        XCTAssertEqual(plan.selection.mode, .object)
        XCTAssertEqual(plan.selection.selectedObjectIDs, [cube])
    }

    func testLargeGridFillDistinguishesInvalidRimsFromGrowthLimits() throws {
        let tube = MeshHandle.cylinder(segments: 3000, capEnds: false)
        let duct = SceneObject(name: "Duct", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: tube.meshID)))
        let base = try DocumentReducer.apply(command: .addObject(object: duct, mesh: tube), to: scene, selection: .init()).get().snapshot
        let top = Set(tube.vertices.filter { $0.position.y > 0 }.map(\.id))
        let rim = tube.edges.enumerated().compactMap { i, edge in top.contains(edge.v0) && top.contains(edge.v1) ? i : nil }
        XCTAssertEqual(rim.count, 3000)
        func fill(_ edges: [Int], _ span: Int) throws -> AutomationPlan {
            try plan([["op": "mesh.edit", "id": duct.id.uuidString, "operation": "gridFill",
                       "edges": edges, "settings": ["span": span]]], base)
        }
        // Omitting one edge cannot produce a rectangular patch at any span.
        // An over-budget estimate must not hide the invalid selection.
        for span in [0, 1, 750] {
            XCTAssertThrowsError(try fill(Array(rim.dropLast()), span)) {
                XCTAssertEqual(($0 as? AutomationError)?.code, .invalid)
                XCTAssertTrue($0.localizedDescription.contains("even loop"), $0.localizedDescription)
            }
        }
        for span in [0, 750] {
            XCTAssertThrowsError(try fill(rim, span)) {
                XCTAssertEqual(($0 as? AutomationError)?.code, .limit)
            }
        }
        for span in [1, 1499] {
            let command = try XCTUnwrap(fill(rim, span).command)
            let result = try DocumentReducer.apply(command: command, to: base, selection: .init()).get().snapshot
            let filled = try XCTUnwrap(result.meshes[tube.meshID])
            XCTAssertEqual(filled.faceCount, tube.faceCount + 1499)
            XCTAssertEqual(filled.vertexCount, tube.vertexCount)
            XCTAssertTrue(filled.validate().isValid)
        }
    }

    func testGrowthIsBoundedBeforeWorkStarts() throws {
        // A 3,000-edge border could add 562,500 quads, even on a thin strip.
        let strip = MeshHandle.plane(segX: 1499)
        let sheet = SceneObject(name: "Strip", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: strip.meshID)))
        let base = try DocumentReducer.apply(command: .addObject(object: sheet, mesh: strip), to: scene, selection: .init()).get().snapshot
        let positions = Dictionary(uniqueKeysWithValues: strip.vertices.map { ($0.id, $0.position) })
        let boundary = strip.edges.enumerated().compactMap { index, edge -> Int? in
            guard let a = positions[edge.v0], let b = positions[edge.v1] else { return nil }
            return a.z == b.z || abs(a.x) == 1 ? index : nil
        }
        XCTAssertEqual(boundary.count, 3000)
        for span in [0, 750] {
            XCTAssertThrowsError(try plan([["op": "mesh.edit", "id": sheet.id.uuidString, "operation": "gridFill",
                                            "edges": boundary, "settings": ["span": span]]], base)) {
                XCTAssertEqual(($0 as? AutomationError)?.code, .limit)
            }
        }
        let dense = MeshHandle.plane(id: MeshID(), segX: 300, segZ: 300)
        let object = SceneObject(name: "Dense", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: dense.meshID)))
        let large = try DocumentReducer.apply(command: .addObject(object: object, mesh: dense), to: scene, selection: .init()).get().snapshot
        XCTAssertThrowsError(try plan([["op": "mesh.edit", "id": object.id.uuidString, "operation": "subdivide", "target": "all",
                                        "settings": ["cuts": 4]]], large)) {
            XCTAssertTrue($0.localizedDescription.contains("could exceed"), $0.localizedDescription)
        }
        // A stack asking for four billion copies fails in the evaluator's preflight.
        let modifier = ModifierID().uuidString
        XCTAssertThrowsError(try plan([
            ["op": "modifier.add", "id": object.id.uuidString, "modifierID": modifier, "kind": "array", "settings": ["count": 4_000_000_000]],
            ["op": "modifier.apply", "id": object.id.uuidString, "modifierID": modifier]], large))
    }

    func testMaterialsAndTextures() throws {
        let id = MaterialID(), object = cube.uuidString
        let image = ImageResource(name: "grain.png", format: .png, width: 1, height: 1, encodedBytes: Data([1]))
        let services = AutomationServices.evaluated(images: [image.id: image])
        let add: Command = ["op": "material.add", "materialID": id.uuidString, "name": "Brass",
                            "settings": ["baseColor": [0.8, 0.6, 0.2, 1], "metallic": 1, "alphaMode": "mask", "alphaCutoff": 0.25]]
        let texture: Command = ["op": "material.texture", "materialID": id.uuidString, "channel": "normal",
                                "imageID": image.id.uuidString, "settings": ["wrap": "clampToEdge"]]
        let edited = try commit([add, ["op": "material.assign", "id": object, "materialID": id.uuidString, "slot": 1], texture,
                                 ["op": "material.set", "materialID": id.uuidString, "settings": ["roughness": 0.2]]], services: services)
        let material = try XCTUnwrap(edited.materials[id])
        XCTAssertEqual(material.metallicFactor, 1)
        XCTAssertEqual(material.roughnessFactor, 0.2)
        XCTAssertEqual(material.alphaMode, .mask(cutoff: 0.25))
        XCTAssertEqual(material.normalTexture?.wrapS, .clampToEdge)
        XCTAssertEqual(edited.images[image.id], image)
        XCTAssertEqual(edited.objects[cube]?.kind.meshData?.materialSlots.last, id)

        let list = try XCTUnwrap(results(plan([add, texture, ["op": "materials.list"], ["op": "images.list"]], services: services)).dropLast().last)
        let item = try XCTUnwrap((list["materials"] as? [Command])?.first { $0["id"] as? String == id.uuidString })
        XCTAssertEqual(item["textures"] as? [String: String], ["normal": image.id.uuidString])
        // Every described setting is accepted back.
        XCTAssertNoThrow(try plan([add, ["op": "material.set", "materialID": id.uuidString, "settings": try XCTUnwrap(item["settings"])]]))
        XCTAssertNil(try commit([add]).images[image.id], "An unused image stays out of the document")
        // A color without opacity is opaque.
        let white = try commit([["op": "material.add", "materialID": id.uuidString, "name": "White", "settings": ["baseColor": [1, 1, 1]]]])
        XCTAssertEqual(white.materials[id]?.baseColorFactor, [1, 1, 1, 1])

        assertRefused([add, texture], "'imageID'")
        for (settings, message) in [(["metallic": 2], "'metallic' must be a number from 0 to 1"), (["metallic": "1"], "'metallic'"),
                                    (["baseColor": [1, 1]], "red, green, blue"), (["alphaCutoff": 0.5], "alphaCutoff"),
                                    (["shaderGraph": "x"], "unknown setting"), (["surfacePattern": "gold"], "surfacePattern")] as [(Command, String)] {
            assertRefused([["op": "material.add", "materialID": id.uuidString, "name": "Bad", "settings": settings]], message)
        }
        assertRefused([["op": "material.assign", "id": object, "materialID": id.uuidString]], "existing material")
        assertRefused([add, ["op": "material.assign", "id": object, "materialID": id.uuidString, "slot": 4096]], "'slot'")
    }

    func testModifierLifecycle() throws {
        let object = cube.uuidString, bevel = ModifierID(), array = ModifierID()
        let add: [Command] = [
            ["op": "modifier.add", "id": object, "modifierID": bevel.uuidString, "kind": "bevel", "settings": ["width": 0.1, "filter": "all"]],
            ["op": "modifier.add", "id": object, "modifierID": array.uuidString, "kind": "array", "index": 0, "settings": ["count": 2]]
        ]
        let stacked = try commit(add + [["op": "modifier.set", "id": object, "modifierID": bevel.uuidString, "enabled": false, "settings": ["segments": 3]]])
        let stack = try XCTUnwrap(stacked.objects[cube]?.kind.meshData?.modifiers)
        XCTAssertEqual(stack.map(\.id), [array, bevel])
        XCTAssertEqual(stack[1].kind, .bevel(width: 0.1, segments: 3, filter: .all, angleDegrees: 30))
        XCTAssertFalse(stack[1].enabled)
        XCTAssertEqual(try commit(add + [["op": "modifier.move", "id": object, "modifierID": array.uuidString, "index": 1]])
            .objects[cube]?.kind.meshData?.modifiers.map(\.id), [bevel, array])
        XCTAssertEqual(try commit(add + [["op": "modifier.remove", "id": object, "modifierID": array.uuidString]])
            .objects[cube]?.kind.meshData?.modifiers.map(\.id), [bevel])

        // Later commands can edit the mesh that apply created, in the same step.
        let applied = try commit(add + [["op": "modifier.apply", "id": object, "modifierID": array.uuidString],
            ["op": "mesh.edit", "id": object, "operation": "triangulate", "target": "all"]])
        let data = try XCTUnwrap(applied.objects[cube]?.kind.meshData)
        XCTAssertEqual(data.modifiers.map(\.id), [bevel])
        XCTAssertEqual(applied.meshes[data.meshID]?.faceCount, 24)

        assertRefused(add + [["op": "modifier.apply", "id": object, "modifierID": array.uuidString]], "cannot evaluate", services: .init())
        assertRefused(add + [["op": "modifier.move", "id": object, "modifierID": array.uuidString, "index": 2]], "'index'")
        assertRefused([add[0], add[0]], "new UUID")
        for (kind, settings, message) in [("bevel", ["width": -1], "'width'"), ("boolean", [:], "'targetObject' is required"),
                                          ("boolean", ["targetObject": object], "another mesh"), ("lattice", [:], "unknown modifier kind"),
                                          ("array", ["count": 0], "'count'"), ("mirror", ["axis": "w"], "x, y, z")] as [(String, Command, String)] {
            assertRefused([["op": "modifier.add", "id": object, "modifierID": bevel.uuidString, "kind": kind, "settings": settings]], message)
        }
    }

    func testTexturesAreCombinedAndBaked() throws {
        let low = cube.uuidString, high = UUID().uuidString, red = UUID().uuidString
        let shape: [Command] = [
            ["op": "object.add", "id": high, "meshID": UUID().uuidString, "name": "Fine", "primitive": "cube"],
            ["op": "material.add", "materialID": red, "name": "Red", "settings": ["baseColor": [1, 0, 0, 1], "metallic": 1]],
            ["op": "material.assign", "id": high, "materialID": red]
        ]
        let one = try commit(shape + [["op": "textures.combine", "ids": [low, high], "name": "Set", "settings": ["size": 128, "padding": 2]]])
        let slots = one.objects[cube]?.kind.meshData?.materialSlots
        XCTAssertEqual(slots?.first.flatMap { $0 }.flatMap { one.materials[$0]?.name }, "Set")
        XCTAssertEqual(slots, ObjectID(uuidString: high).flatMap { one.objects[$0]?.kind.meshData?.materialSlots })

        let bake: Command = ["op": "textures.bake", "pairs": [["low": low, "high": [high]]], "maps": ["color", "metal", "height"], "settings": ["size": 128, "padding": 2, "pack": true]]
        let baked = try commit(shape + [bake])
        XCTAssertEqual(baked.images.count, scene.images.count + 3)
        let reply = try results(plan(shape + [bake]))[3]
        XCTAssertEqual((reply["images"] as? Command)?.keys.sorted(), ["color", "height", "surface"])

        assertRefused(shape + [bake], "cannot draw", services: .init())
        assertRefused([["op": "textures.combine", "ids": [low], "settings": ["size": 5]]], "'size'")
        assertRefused([["op": "textures.combine", "ids": [low], "settings": ["shine": 5]]], "shine")
        assertRefused(shape + [["op": "textures.bake", "pairs": [["low": low, "high": [high]]], "maps": ["smell"]]], "'maps'")
    }

    func testModifierDescriptionsRoundTrip() throws {
        let other = ObjectID()
        for kind in AutomationModifiers.kinds {
            let needsTarget = ["boolean", "shrinkwrap", "transfer", "curve", "curveArray"].contains(kind)
            let made = try AutomationModifiers.make(kind, settings: needsTarget ? ["targetObject": .text(other.uuidString)] : [:],
                                                    context: "test", target: { _ in other })
            let described = AutomationModifiers.describe(made)
            XCTAssertEqual(described.kind, kind)
            XCTAssertEqual(try AutomationModifiers.make(kind, settings: try XCTUnwrap(described.settings), context: "test", target: { _ in other }), made)
        }
        XCTAssertNil(AutomationModifiers.describe(.surface(.lattice(.init(source: try LatticeSource.fitting(.cube()).lattice, transform: .identity)))).settings)
    }
}
