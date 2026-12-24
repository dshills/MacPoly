import XCTest
import PolyCore

final class ModifierCopyTests: XCTestCase {
    private func scene() -> (DocumentSnapshot, source: ObjectID, twin: ObjectID, other: ObjectID) {
        var scene = DocumentSnapshot.makeDefault()
        var ids = [ObjectID]()
        let first = MeshID(), second = MeshID()
        scene.meshes[first] = MeshHandle.cube().clone(withNewID: first)
        scene.meshes[second] = MeshHandle.cube().clone(withNewID: second)
        let mesh = scene.meshes[first]!
        for (name, meshID) in [("Source", first), ("Twin", first), ("Other", second)] {
            var data = MeshObjectData(meshID: meshID)
            if name == "Source" {
                let group = VertexGroup(name: "Top", weights: VertexWeights([mesh.vertices[0].id: 1]))
                data.vertexGroups = [group]
                data.modifiers = [ModifierSpec(kind: .smooth(factor: 0.5, iterations: 2), reach: .init(.group(group.id))),
                                  ModifierSpec(kind: .shape(.triangulate), hiddenIn: .canvas)]
            }
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(data))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            ids.append(object.id)
        }
        return (scene, ids[0], ids[1], ids[2])
    }

    private func run(_ copy: ModifierCopy, on scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: XCTUnwrap(copy.command), to: scene, selection: .init()).get().snapshot
    }

    func testCopiesTheStackAndTheGroupsItNeeds() throws {
        let (scene, source, twin, other) = scene()
        let copy = try ModifierCopy(from: source, to: [source, twin, other], in: scene)
        XCTAssertEqual(copy.changed, [twin, other])
        XCTAssertEqual(copy.notes.count, 1)
        XCTAssertTrue(copy.notes[0].contains("\"Top\""), copy.notes[0])
        let next = try run(copy, on: scene)
        let old = try XCTUnwrap(next.objects[source]?.kind.meshData), a = try XCTUnwrap(next.objects[twin]?.kind.meshData)
        let b = try XCTUnwrap(next.objects[other]?.kind.meshData)
        XCTAssertEqual(old, scene.objects[source]?.kind.meshData)
        XCTAssertEqual(a.modifiers.map(\.kind), old.modifiers.map(\.kind))
        XCTAssertEqual(a.modifiers.map(\.hiddenIn), old.modifiers.map(\.hiddenIn))
        XCTAssertTrue(Set(a.modifiers.map(\.id)).isDisjoint(with: old.modifiers.map(\.id)))
        XCTAssertEqual(a.vertexGroups.first?.weights, old.vertexGroups.first?.weights)
        XCTAssertEqual(a.modifiers.first?.reach?.source, a.vertexGroups.first.map { .group($0.id) })
        XCTAssertNil(b.modifiers.first?.reach)
    }

    func testUsesAGroupOfTheSameNameAndCanReplace() throws {
        var (scene, source, _, other) = scene()
        let group = VertexGroup(name: "Top")
        guard case .mesh(var data)? = scene.objects[other]?.kind else { return XCTFail() }
        data.vertexGroups = [group]
        data.modifiers = [ModifierSpec(kind: .shape(.triangulate))]
        scene.objects[other]?.kind = .mesh(data)
        let smooth = try XCTUnwrap(scene.objects[source]?.kind.meshData?.modifiers.first)
        let added = try run(ModifierCopy(from: source, modifiers: [smooth.id], to: [other], in: scene), on: scene)
        XCTAssertEqual(added.objects[other]?.kind.meshData?.modifiers.count, 2)
        let replaced = try run(ModifierCopy(from: source, modifiers: [smooth.id], to: [other], replacing: true, in: scene), on: scene)
        XCTAssertEqual(replaced.objects[other]?.kind.meshData?.modifiers.map(\.kind), [smooth.kind])
        XCTAssertEqual(replaced.objects[other]?.kind.meshData?.modifiers.first?.reach?.source, .group(group.id))
    }

    func testLeavesOutAModifierThatUsesTheObjectItself() throws {
        var (scene, source, twin, other) = scene()
        guard case .mesh(var data)? = scene.objects[source]?.kind else { return XCTFail() }
        data.modifiers = [ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: other))]
        scene.objects[source]?.kind = .mesh(data)
        let copy = try ModifierCopy(from: source, to: [twin, other], in: scene)
        XCTAssertEqual(copy.changed, [twin])
        XCTAssertEqual(copy.notes.count, 1)
        XCTAssertNil(try ModifierCopy(from: source, to: [other], in: scene).command)
        XCTAssertThrowsError(try ModifierCopy(from: other, to: [source], in: scene))
    }
}
