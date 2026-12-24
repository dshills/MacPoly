@testable import PolyCore
import XCTest
import simd

/// Particles, forces and shattered pieces in copy and paste, the asset library, deletion and the list of changes.
final class EffectCopyTests: XCTestCase {
    private struct Stage {
        var doc = DocumentSnapshot.makeEmpty()
        mutating func run(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot }
        @discardableResult
        mutating func box(_ name: String, in collection: CollectionID? = nil, physics: ObjectPhysics? = nil) throws -> ObjectID {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: collection ?? doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)), physics: physics)
            try run(.addObject(object: object, mesh: mesh))
            return object.id
        }
        /// Three pieces in a row, and the original that is hidden behind them.
        mutating func shatter(_ id: ObjectID) throws -> [ObjectID] {
            let meshes = (0..<3).map { _ in MeshHandle.cube() }, inside = MaterialResource(name: "Inside")
            let pieces = meshes.map { SceneObject(name: "Piece", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: $0.meshID, materialSlots: [inside.id])), physics: .init(startsAsleep: true)) }
            let group = ShatterGroup(original: id, bonds: [.init(a: pieces[0].id, b: pieces[1].id, area: 1), .init(a: pieces[1].id, b: pieces[2].id, area: 2)], strength: 777)
            try run(.shatter(.init(original: id, pieces: pieces, meshes: meshes, group: group, insideMaterial: inside)))
            return pieces.map(\.id)
        }
    }

    private func paste(_ ids: [ObjectID], from: Stage, into: Stage) throws -> (stage: Stage, pasted: [ObjectID]) {
        var stage = into
        let paste = try into.doc.paste(from.doc.copyObjects(ids))
        try stage.run(paste.command)
        return (stage, paste.objects)
    }

    func testAnEmitterBringsWhatItsParticlesLookLike() throws {
        var stage = Stage()
        let tap = try stage.box("Tap"), drop = try stage.box("Drop")
        try stage.run(.setParticles(settings: [tap: .init(look: .objects([drop]), rate: 12)]))

        let home = try paste([tap], from: stage, into: stage)
        let copy = try XCTUnwrap(home.pasted.compactMap { home.stage.doc.objects[$0] }.first { $0.particles != nil })
        XCTAssertEqual(copy.particles?.rate, 12)
        guard case .objects(let looks)? = copy.particles?.look else { return XCTFail("It lost its look.") }
        XCTAssertEqual(looks.count, 1)
        XCTAssertNotNil(home.stage.doc.objects[looks[0]])

        let away = try paste([tap], from: stage, into: Stage())
        guard case .objects(let brought)? = away.stage.doc.objects.values.first(where: { $0.particles != nil })?.particles?.look else { return XCTFail("It lost its look.") }
        XCTAssertEqual(brought.compactMap { away.stage.doc.objects[$0]?.name }, ["Drop"], "The look came along to another project.")
        try away.stage.doc.validateEffects()
    }

    func testAnEmitterBringsTheObjectsOfACollection() throws {
        var stage = Stage()
        let leaves = CollectionID()
        try stage.run(.createCollection(name: "Leaves", parentID: stage.doc.rootCollectionID, id: leaves))
        let tree = try stage.box("Tree")
        for name in ["Red Leaf", "Gold Leaf"] { try stage.box(name, in: leaves) }
        try stage.run(.setParticles(settings: [tree: .init(look: .collection(leaves))]))

        let home = try paste([tree], from: stage, into: stage)
        XCTAssertEqual(home.stage.doc.objects.values.filter { $0.particles != nil }.map(\.particles?.look), [.collection(leaves), .collection(leaves)])
        let away = try paste([tree], from: stage, into: Stage())
        guard case .objects(let brought)? = away.stage.doc.objects.values.first(where: { $0.particles != nil })?.particles?.look else { return XCTFail("It lost its look.") }
        XCTAssertEqual(Set(brought.compactMap { away.stage.doc.objects[$0]?.name }), ["Red Leaf", "Gold Leaf"])

        // More than particles can look like at once: the ball, and a note that says so.
        for number in 0..<ParticleEmitter.maximumSources { try stage.box("Leaf \(number)", in: leaves) }
        let everything = try Stage().doc.paste(stage.doc.copyObjects(stage.doc.objectOrder))
        var full = Stage()
        try full.run(everything.command)
        XCTAssertEqual(full.doc.objects.values.compactMap(\.particles?.look), [.ball])
        XCTAssertTrue(everything.notes.contains { $0.contains("Tree") }, "\(everything.notes)")
    }

    func testAForceIsPastedWithItsSettings() throws {
        var stage = Stage()
        let fan = SceneObject(name: "Fan", collectionID: stage.doc.rootCollectionID, kind: .empty, forceField: ForceField(kind: .wind, strength: 9))
        try stage.run(.addObject(object: fan))
        let away = try paste([fan.id], from: stage, into: Stage())
        XCTAssertEqual(away.stage.doc.objects[away.pasted[0]]?.forceField, fan.forceField)
    }

    func testAShatteredObjectKeepsItsBondsWhenItIsPasted() throws {
        var stage = Stage()
        let vase = try stage.box("Vase", physics: .init(mass: 7)), pieces = try stage.shatter(vase)
        for target in [stage, Stage()] {
            let whole = try paste([vase] + pieces, from: stage, into: target)
            let group = try XCTUnwrap(whole.stage.doc.shatterGroups.last)
            XCTAssertEqual(whole.stage.doc.shatterGroups.count, target.doc.shatterGroups.count + 1)
            XCTAssertEqual(group.bonds.map(\.area), [1, 2])
            XCTAssertEqual(group.strength, 777)
            XCTAssertTrue(Set(group.pieces).isSubset(of: whole.pasted))
            XCTAssertTrue(whole.pasted.contains(try XCTUnwrap(group.original)))
            XCTAssertEqual(group.before?.physics?.mass, 7)
            XCTAssertNotNil(group.before?.insideMaterial.flatMap { whole.stage.doc.materials[$0] })
            try whole.stage.doc.validateEffects()
        }
        // The pieces alone still belong to the original at home. Elsewhere there is nothing to put back.
        let home = try XCTUnwrap(paste(pieces, from: stage, into: stage).stage.doc.shatterGroups.last)
        XCTAssertEqual(home.original, vase)
        XCTAssertEqual(home.before?.physics?.mass, 7)
        let away = try XCTUnwrap(paste(pieces, from: stage, into: Stage()).stage.doc.shatterGroups.last)
        XCTAssertNil(away.original)
        XCTAssertNil(away.before)
        XCTAssertEqual(away.bonds.count, 2)
        // One piece has nobody to hold on to.
        XCTAssertTrue(try paste([pieces[0]], from: stage, into: Stage()).stage.doc.shatterGroups.isEmpty)
    }

    func testAnObjectCannotBeAForceAndSmokeAtOnce() throws {
        var stage = Stage()
        let empty = SceneObject(name: "Air", collectionID: stage.doc.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .fog))
        try stage.run(.addObject(object: empty))
        XCTAssertThrowsError(try stage.run(.setForceField(settings: [empty.id: .init()])))
    }

    func testTheListOfChangesNamesEffects() throws {
        var stage = Stage()
        let vase = try stage.box("Vase"), start = stage.doc
        try stage.run(.setParticles(settings: [vase: .init()]))
        XCTAssertTrue(SceneChanges(from: start, to: stage.doc).lines.contains { $0.contains("Vase") }, "\(SceneChanges(from: start, to: stage.doc).lines)")
        let before = stage.doc
        _ = try stage.shatter(vase)
        XCTAssertTrue(SceneChanges(from: before, to: stage.doc).lines.contains { $0.contains("Shattered") && $0.contains("Vase") })
        let broken = stage.doc
        try stage.run(.setShatterStrength(group: broken.shatterGroups[0].id, strength: 3))
        XCTAssertTrue(SceneChanges(from: broken, to: stage.doc).lines.contains { $0.contains("hold") })
    }
}
