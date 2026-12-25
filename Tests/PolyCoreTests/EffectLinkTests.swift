import XCTest
@testable import PolyCore

/// Deleting an object that particles look like is told like every other lost link.
final class EffectLinkTests: XCTestCase {
    private func scene(_ names: [String]) throws -> (doc: DocumentSnapshot, ids: [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for name in names {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
            ids.append(object.id)
        }
        return (doc, ids)
    }

    func testParticlesSayWhichLookTheyLose() throws {
        var (doc, ids) = try scene(["Tree", "Leaf", "Seed", "Bush"])
        doc.objects[ids[0]]?.particles = ParticleEmitter(look: .objects([ids[1], ids[2]]))
        func delete(_ gone: [ObjectID]) throws -> TransactionOutcome {
            try DocumentReducer.apply(command: .deleteObjects(objectIDs: gone, keepChildren: false), to: doc, selection: SelectionState()).get()
        }
        XCTAssertEqual(doc.linksLost(deleting: [ids[1]]).map(\.kind), [.particleLook])
        let one = try delete([ids[1]])
        XCTAssertEqual(one.snapshot.objects[ids[0]]?.particles?.look, .objects([ids[2]]))
        XCTAssertEqual(one.diagnostics.map(\.message), ["The particles of ‘Tree’ no longer look like ‘Leaf’."])
        let both = try delete([ids[1], ids[2]])
        XCTAssertEqual(both.snapshot.objects[ids[0]]?.particles?.look, .ball)
        XCTAssertEqual(both.diagnostics.map(\.message), ["The particles of ‘Tree’ no longer look like ‘Leaf’ and ‘Seed’."])
        XCTAssertEqual(try delete([ids[0], ids[1]]).diagnostics, [])
        XCTAssertEqual(try delete([ids[3]]).diagnostics, [])

        doc.objects[ids[3]]?.particles = ParticleEmitter(look: .objects([ids[1]]))
        XCTAssertEqual(try delete([ids[1]]).diagnostics.map(\.message), ["The particles of 2 objects no longer look like ‘Leaf’."])
    }
}
