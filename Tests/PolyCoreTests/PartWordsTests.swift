import XCTest
import simd
@testable import PolyCore
import PolyAutomation

/// Parts of a mesh in words, on shapes where the answer is known.
final class PartWordsTests: XCTestCase {
    private func scene(_ mesh: MeshHandle, name: String = "Thing", at place: SIMD3<Double> = .zero, in start: DocumentSnapshot = .makeEmpty(),
                       change: (inout MeshObjectData) -> Void = { _ in }) -> (DocumentSnapshot, SceneObject) {
        var doc = start, data = MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])
        change(&data)
        let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place), kind: .mesh(data))
        doc.meshes[mesh.meshID] = mesh
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return (doc, object)
    }

    private func count(_ text: String, _ mesh: MeshHandle, as kind: ComponentDomain? = nil, line: UInt = #line) throws -> Int {
        let (doc, object) = scene(mesh)
        return try PartWords(object, mesh: mesh, in: doc).find(text, as: kind).ids.count
    }

    private func refusal(_ text: String, _ mesh: MeshHandle, as kind: ComponentDomain? = nil, line: UInt = #line) -> PartWords.Unclear? {
        do {
            let found = try count(text, mesh, as: kind)
            XCTFail("'\(text)' picked \(found)", line: line)
        } catch let error as PartWords.Unclear { return error } catch { XCTFail("\(error)", line: line) }
        return nil
    }

    func testBox() throws {
        let box = MeshHandle.cube(size: [2, 4, 6])
        for (text, amount) in [("top", 1), ("the top", 1), ("sides", 4), ("top and bottom", 2), ("top, front and left", 3), ("all except top", 5), ("faces facing up", 1),
                               ("top rim", 4), ("rim of top", 4), ("vertical edges", 4), ("vertical edges on the left", 2), ("vertical edges on the left and top rim", 6),
                               ("horizontal edges", 8), ("sharp edges", 12), ("edges between top and sides", 4), ("edges between top and front", 1), ("edges", 12),
                               ("points of top", 4), ("points above 80%", 4), ("points above 1.5", 4), ("points in the upper half", 4), ("upper half points", 4), ("everything", 6),
                               ("all but the top", 5), ("everything but not top", 5), ("edges of top", 4), ("sharp edges of the top", 4)] {
            XCTAssertEqual(try count(text, box), amount, text)
        }
        let (doc, object) = scene(box), top = try PartWords(object, mesh: box, in: doc).find("top")
        XCTAssertEqual(box.faceNormal(faceID: top.ids[0]).y, 1, accuracy: 1e-9)
        // An operation says what it needs, and only a clear answer is turned into it.
        XCTAssertEqual(try count("top", box, as: .edge), 4)
        XCTAssertEqual(try count("top", box, as: .vertex), 4)
        XCTAssertEqual(try count("top rim", box, as: .vertex), 4)
    }

    func testCupTellsItsRimFromItsFloor() throws {
        let cup = try cup()
        XCTAssertEqual(try count("top", cup), 24)
        XCTAssertEqual(try count("faces facing up", cup), 25)
        XCTAssertEqual(try count("top rim", cup), 48)
        XCTAssertEqual(try count("outer top rim", cup), 24)
        XCTAssertEqual(try count("inner rim of top", cup), 24)
        let (doc, object) = scene(cup), words = PartWords(object, mesh: cup, in: doc)
        func width(_ text: String) throws -> Double {
            let ids = try words.find(text, as: .vertex).ids
            return ids.compactMap { cup.findVertex(id: $0) }.map { SIMD2($0.position.x, $0.position.z) }.map { simd_length($0) }.max() ?? 0
        }
        XCTAssertEqual(try width("outer top rim"), 1, accuracy: 1e-6)
        XCTAssertEqual(try width("inner top rim"), 0.8, accuracy: 1e-6)
        XCTAssertEqual(try count("bottom rim", cup), 24)
    }

    func testUnclearWordsAnswerWithChoices() throws {
        let box = MeshHandle.cube(size: [2, 2, 2]), cup = try cup()
        // The edges of a ring are its two rims and the lines across it.
        let edges = try XCTUnwrap(refusal("top edges", cup))
        XCTAssertEqual(edges.candidates, ["\"top rim\" (48 edges)", "\"all top edges\" (72 edges)"])
        XCTAssertEqual(try count("all top edges", cup), 72)
        XCTAssertEqual(try XCTUnwrap(refusal("edges of top", cup)).candidates, edges.candidates)
        XCTAssertEqual(try count("all edges of top", cup), 72)
        let round = try XCTUnwrap(refusal("vertical edges", MeshHandle.cylinder(radius: 1, height: 2, segments: 24)))
        XCTAssertEqual(round.candidates.first, "\"all vertical edges\" (24 edges)")
        XCTAssertTrue(try XCTUnwrap(refusal("rim", box)).candidates.contains("\"top rim\" (4 edges)"))
        XCTAssertTrue(try XCTUnwrap(refusal("verticle edges", box)).candidates.contains("\"vertical\""))
        XCTAssertTrue(try XCTUnwrap(refusal("lid", box)).candidates.contains("\"top\" (1 face)"))
        XCTAssertTrue(try XCTUnwrap(refusal("vertical edges", box, as: .face)).candidates.contains("\"sides\" (4 faces)"))
        XCTAssertTrue(try XCTUnwrap(refusal("top", MeshHandle.cone(radiusBottom: 1, radiusTop: 0, height: 4, segments: 16))).candidates.contains("\"top half\""))
        for text in ["", "top bottom", "between top", "above", "facing", "near", "top on", "result", "outer top", "top and", "and"] { _ = refusal(text, box) }
    }

    func testNames() throws {
        let box = MeshHandle.cube(size: [2, 2, 2]), topIDs = Set(try box.convertSelection(from: .face, ids: [box.faces.first { box.faceNormal(faceID: $0.id).y > 0.9 }!.id], to: .vertex).get())
        var start = DocumentSnapshot.makeEmpty()
        let oak = MaterialResource(id: MaterialID(), name: "Dark Oak")
        start.materials[oak.id] = oak
        let weights = VertexWeights(Dictionary(uniqueKeysWithValues: topIDs.map { ($0, Float(1)) }))
        let (doc, object) = scene(box, in: start) { data in
            data.materialSlots = [oak.id]
            data.vertexGroups = [VertexGroup(name: "Lid", weights: weights), VertexGroup(name: "Dark Oak", weights: weights)]
        }
        let words = PartWords(object, mesh: box, in: doc)
        XCTAssertEqual(try words.find("lid").ids.count, 1)
        XCTAssertEqual(try words.find("group Lid").ids.count, 1)
        XCTAssertEqual(try words.find("material dark oak except lid").ids.count, 5)
        XCTAssertEqual(try words.find("rim of lid").ids.count, 4)
        XCTAssertThrowsError(try words.find("dark oak")) { XCTAssertEqual(($0 as? PartWords.Unclear)?.candidates, ["\"material Dark Oak\"", "\"group Dark Oak\""]) }
        XCTAssertThrowsError(try words.find("material Pine")) { XCTAssertEqual(($0 as? PartWords.Unclear)?.candidates, ["\"material Dark Oak\""]) }
    }

    func testNearAnotherObject() throws {
        let wall = MeshHandle.cube(size: [4, 4, 0.2]), knob = MeshHandle.cube(size: [0.2, 0.2, 0.2])
        let first = scene(knob, name: "Door knob", at: [1, 0, 0.2]), (doc, object) = scene(wall, name: "Wall", in: first.0)
        let words = PartWords(object, mesh: wall, in: doc)
        // The knob touches the middle of a large face, far from its corners.
        let found = try words.find("near door knob within 0.01")
        XCTAssertEqual(found.ids.count, 1)
        XCTAssertEqual(wall.faceNormal(faceID: found.ids[0]).z, 1, accuracy: 1e-9)
        XCTAssertThrowsError(try words.find("near handle")) { XCTAssertEqual(($0 as? PartWords.Unclear)?.candidates, ["\"near Door knob\""]) }
    }

    /// The same words find the same part after the shape changed, where numbers would point elsewhere.
    func testWordsOutliveAChangeOfShape() throws {
        let id = ObjectID().uuidString
        func made(_ before: [[String: Any]]) throws -> (faces: Int, height: Double) {
            func edit(_ operation: String, _ settings: [String: Any], part: String? = nil) -> [String: Any] {
                ["op": "mesh.edit", "id": id, "operation": operation, "settings": settings].merging(part.map { ["part": $0] } ?? ["target": "result"]) { a, _ in a }
            }
            let commands: [[String: Any]] = [["op": "object.add", "id": id, "name": "Crate", "primitive": "cube", "meshID": UUID().uuidString]] + before
                + [edit("inset", ["thickness": 0.1], part: "top"), edit("extrude", ["distance": 0.5]), edit("bevel", ["width": 0.05], part: "top rim")]
            let scene = DocumentSnapshot.makeEmpty()
            let plan = try AutomationRegistry.prepare(JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands] as [String: Any]), snapshot: scene)
            let history = TransactionHistory(initialSnapshot: scene)
            XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
            let mesh = try XCTUnwrap(history.currentSnapshot.meshes.values.first)
            return (mesh.faceCount, mesh.bounds.max.y - mesh.bounds.min.y)
        }
        let plain = try made([]), cut = try made([["op": "mesh.edit", "id": id, "operation": "bevel", "part": "vertical edges", "settings": ["width": 0.2]]])
        XCTAssertEqual(plain.height, cut.height, accuracy: 1e-6)
        XCTAssertGreaterThan(cut.faces, plain.faces)
    }

    private func cup() throws -> MeshHandle {
        // Outer wall, rim, inner wall and floor, turned around the upright axis.
        let ring = 24, profile: [(Double, Double)] = [(1, 0), (1, 2), (0.8, 2), (0.8, 0.2)]
        var points = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32]()
        for (radius, height) in profile { for i in 0..<ring { let a = Double(i) / Double(ring) * 2 * .pi; points.append([radius * cos(a), height, radius * sin(a)]) } }
        for level in 0..<3 { for i in 0..<ring {
            let next = (i + 1) % ring
            counts.append(4)
            indices += [level * ring + i, (level + 1) * ring + i, (level + 1) * ring + next, level * ring + next].map(UInt32.init)
        } }
        counts += [UInt32(ring), UInt32(ring)]
        indices += (0..<ring).map(UInt32.init) + (0..<ring).reversed().map { UInt32(3 * ring + $0) }
        return try MeshHandle.buildFromRaw(id: MeshID(), positions: points, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
    }
}
