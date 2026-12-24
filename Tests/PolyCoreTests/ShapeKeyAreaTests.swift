import PolyCore
import XCTest
import simd

final class ShapeKeyAreaTests: XCTestCase {
    private typealias V = SIMD3<Double>

    /// A ball whose key lifts every point by one, so what is left of the lift is the weight of the area.
    private func ball() throws -> (doc: DocumentSnapshot, id: ObjectID, mesh: MeshHandle, key: ShapeKeyID) {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 32, rings: 16), id = ObjectID()
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        doc.meshes[mesh.meshID] = mesh
        let key = ShapeKey(name: "Lift", vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(0, 1, 0)) }))
        doc.objects[id] = SceneObject(id: id, name: "Ball", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil], shapeKeys: [key])))
        doc.objectOrder = [id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [id]
        return (doc, id, mesh, key.id)
    }
    private func apply(_ command: DocumentCommand, _ doc: inout DocumentSnapshot) throws {
        doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
    }
    @discardableResult
    private func run(_ action: ShapeKeyAction, _ doc: inout DocumentSnapshot, _ id: ObjectID) throws -> ShapeKeyEdit {
        let edit = try doc.prepareShapeKeys(action, on: id)
        try apply(edit.command, &doc)
        return edit
    }
    private func data(_ doc: DocumentSnapshot, _ id: ObjectID) throws -> MeshObjectData { try XCTUnwrap(doc.objects[id]?.kind.meshData) }
    private func top(_ mesh: MeshHandle, above height: Double) -> [UInt64: Float] {
        Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.y > height }.map { ($0.id, 1) })
    }
    private func lift(_ doc: DocumentSnapshot, _ id: ObjectID, _ key: Int = 0) throws -> [UInt64: Double] { try data(doc, id).shownShapeKeys()[key].vertexDeltas.mapValues(\.y) }

    func testAKeyChangesOnlyItsAreaWithASoftEdge() throws {
        var (doc, id, mesh, key) = try ball()
        let chosen = top(mesh, above: 0.6)
        try run(.limit(key, to: .points(chosen)), &doc, id)
        let soft = try lift(doc, id), heights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.y) })
        XCTAssertTrue(chosen.keys.allSatisfy { soft[$0] == 1 }, "the chosen points move in full")
        XCTAssertTrue(soft.contains { $0.value > 0.01 && $0.value < 0.99 }, "the edge is soft")
        XCTAssertTrue(soft.keys.allSatisfy { heights[$0]! > 0 }, "the other half of the ball stays")
        for (id, value) in soft { for (other, less) in soft where heights[id]! > heights[other]! + 1e-6 { XCTAssertGreaterThanOrEqual(value, less - 1e-6) } }
        XCTAssertEqual(try data(doc, id).shapeKeys[0].vertexDeltas.count, mesh.vertexCount, "the key keeps its whole shape")
        XCTAssertEqual(try data(doc, id).vertexGroups.map(\.name), ["Lift"])

        let group = try XCTUnwrap(data(doc, id).shapeKeys[0].area?.group)
        try run(.limit(key, to: .group(group, inverted: true)), &doc, id)
        let rest = try lift(doc, id)
        for vertex in mesh.vertices { XCTAssertEqual((rest[vertex.id] ?? 0) + (soft[vertex.id] ?? 0), 1, accuracy: 1e-6) }
        try run(.limit(key, to: .everywhere), &doc, id)
        XCTAssertEqual(try lift(doc, id).count, mesh.vertexCount)
    }

    func testAHardEdgeStaysHardAndSofterWidensStepByStep() throws {
        let (_, _, mesh, _) = try ball(), hard = VertexWeights(top(mesh, above: 0.6))
        XCTAssertEqual(hard.softened(by: 0, on: mesh), hard)
        var last = hard
        for _ in 1...3 {
            let next = last.softer(on: mesh)
            XCTAssertGreaterThan(next.count, last.count)
            XCTAssertTrue(zip(last.ids, last.values).allSatisfy { next[$0] >= $1 }, "nothing that was covered gets weaker")
            last = next
        }
        XCTAssertTrue(VertexWeights.empty.softer(on: mesh).isEmpty)
        XCTAssertEqual(last.softened(by: 1e-6, on: mesh), last, "weights that are painted stay as they are")
    }

    func testTheGroupCannotGoWhileAKeyNeedsIt() throws {
        var (doc, id, mesh, key) = try ball()
        try run(.limit(key, to: .points(top(mesh, above: 0.6))), &doc, id)
        XCTAssertThrowsError(try apply(.setVertexGroups(objectID: id, groups: []), &doc))
        XCTAssertThrowsError(try run(.limit(key, to: .group(VertexGroupID())), &doc, id))
        let free = try XCTUnwrap(data(doc, id).shapeKeys(leaving: data(doc, id).vertexGroups[0].id))
        try apply(.batch(commands: [.setShapeKeys(objectID: id, keys: free, label: "Free"), .setVertexGroups(objectID: id, groups: [])], label: "Remove Group"), &doc)
        XCTAssertEqual(try lift(doc, id).count, mesh.vertexCount)
    }

    /// Results that leave the area behind look like the key did.
    func testMirrorCopyAndBlendTakeWhatShows() throws {
        var (doc, id, mesh, key) = try ball()
        let side = Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.x > 0.5 }.map { ($0.id, Float(1)) })
        try run(.limit(key, to: .points(side)), &doc, id)
        let before = try lift(doc, id).values.reduce(0, +)
        try run(.duplicate(key), &doc, id)
        XCTAssertEqual(try data(doc, id).shapeKeys[1].area, try data(doc, id).shapeKeys[0].area)
        let mirrored = try XCTUnwrap(run(.mirror(key), &doc, id).created.first), keys = try data(doc, id).shapeKeys
        let twin = try XCTUnwrap(keys.key(mirrored)), places = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.x) })
        XCTAssertNil(twin.area)
        XCTAssertTrue(twin.vertexDeltas.keys.allSatisfy { places[$0]! < 1e-6 })
        XCTAssertEqual(twin.vertexDeltas.values.reduce(0) { $0 + $1.y }, before, accuracy: 1e-5)

        let other = MeshHandle.uvSphere(radius: 1, segments: 32, rings: 16), target = ObjectID()
        doc.meshes[other.meshID] = other
        doc.objects[target] = SceneObject(id: target, name: "Other", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: other.meshID, materialSlots: [nil])))
        doc.objectOrder.append(target)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(target)
        try run(.copy([key], to: [target]), &doc, id)
        XCTAssertNil(try data(doc, target).shapeKeys[0].area)
        XCTAssertEqual(try lift(doc, target).values.reduce(0, +), before, accuracy: 1e-5)
    }

    /// While a key is shaped it shows whole, and a point that is dragged goes where the pointer is.
    func testShapingWorksOnTheWholeKey() throws {
        var (doc, id, mesh, key) = try ball()
        try run(.limit(key, to: .points(top(mesh, above: 0.6))), &doc, id)
        let stage = ShapeKeyStage(objectID: id, keyID: key), shown = try XCTUnwrap(stage.staging(doc)?.meshes[stage.meshID])
        let low = try XCTUnwrap(mesh.vertices.min { $0.position.y < $1.position.y }), lifted = try XCTUnwrap(shown.findVertex(id: low.id))
        XCTAssertEqual(lifted.position.y, low.position.y + 1, accuracy: 1e-9)
    }

    func testProjectsKeepTheAreaAndTellItsChanges() throws {
        var (doc, id, mesh, key) = try ball()
        let plain = try data(doc, id)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("\"area\""))
        try run(.limit(key, to: .points(top(mesh, above: 0.6))), &doc, id)
        let limited = try data(doc, id), read = try JSONDecoder().decode(MeshObjectData.self, from: JSONEncoder().encode(limited))
        XCTAssertEqual(read, limited)
        var painted = limited
        painted.vertexGroups[0].weights = painted.vertexGroups[0].weights.softer(on: mesh)
        XCTAssertEqual(painted.shapeKeys, limited.shapeKeys)
        XCTAssertNotEqual(painted.shapeAreaDigests, limited.shapeAreaDigests, "a picture on screen has to know that the area was painted")
    }
}
