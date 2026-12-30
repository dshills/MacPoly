import XCTest
import PolyCore
@testable import PolyEvaluation

func portraitHairFixture() throws -> (DocumentSnapshot, ObjectID, ObjectID, ObjectID) {
    let (original, head, body, shirt) = try portraitFitFixture()
    var scene = original
    let rig = try XCTUnwrap(scene.objects[body]?.kind.meshData?.skinBinding?.skeletonID)
    let skeleton = try XCTUnwrap(scene.skeletons[rig])
    let bone = try HumanBones(skeleton).head
    let index = try XCTUnwrap(skeleton.joints.firstIndex { $0.id == bone })
    let weight = VertexSkinInfluence(jointIndices: [UInt16(index), 0, 0, 0])
    for (i, name) in ["Hair • shadow", "Hair • body", "Hair • glints"].enumerated() {
        let id = ObjectID(), cube = MeshHandle.cube()
        let color = 0.03 + Double(i) * 0.04
        let material = MaterialResource(name: name, baseColorFactor: [color, 0.03, 0.01, 1], hairRoughness: 0.438)
        let weights = Dictionary(uniqueKeysWithValues: cube.vertices.map { ($0.id, weight) })
        let data = MeshObjectData(meshID: cube.meshID, materialSlots: [material.id],
                                  skinBinding: .init(skeletonID: rig, vertexWeights: weights))
        scene.objects[id] = SceneObject(id: id, name: name, collectionID: scene.rootCollectionID,
                                        parentID: body, kind: .mesh(data))
        scene.objectOrder.append(id)
        scene.meshes[cube.meshID] = cube
        scene.materials[material.id] = material
        let groom = try GroomResource.bind(to: cube, count: 4, length: 0.12, radius: 0.00005, seed: UInt64(i + 1))
        scene.grooms[id] = try groom.configured(children: 2, clump: 0.2, materialSlot: 0,
                                                shape: GroomShape(curl: 0.05, frizz: 0.17))
    }
    return (scene, head, body, shirt)
}

final class PortraitHairTests: XCTestCase {
    func testStylePreservesRootsTintCombingAnimationAndUndo() throws {
        let (scene, head, body, _) = try portraitHairFixture()
        let start = try XCTUnwrap(PortraitHair(in: scene, portrait: head))
        XCTAssertEqual(start.hosts.count, 3)
        XCTAssertNil(PortraitHair(in: scene, portrait: body))
        if case .batch(let edits, _) = try start.command(in: scene, portrait: head) {
            XCTAssertTrue(edits.isEmpty)
        } else { XCTFail("Unchanged hair should produce an empty batch.") }
        let clip = try XCTUnwrap(scene.renderSettings.activeClipID)
        XCTAssertNotNil(scene.clips[clip]?.terminalKeyFrame)
        var style = start
        style.children = 4
        style.clump = 0.64
        style.frizz = 0.11
        style.luster = 0.73
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: try style.command(in: scene, portrait: head)).isCommitted)
        let after = history.committedSnapshot
        XCTAssertEqual(after.objects, scene.objects)
        XCTAssertEqual(after.clips, scene.clips)
        XCTAssertEqual(after.skeletons, scene.skeletons)
        let read = try XCTUnwrap(PortraitHair(in: after, portrait: head))
        XCTAssertEqual(read.children, style.children)
        XCTAssertEqual(read.clump, style.clump, accuracy: 1e-7)
        XCTAssertEqual(read.frizz, style.frizz, accuracy: 1e-7)
        XCTAssertEqual(read.luster, style.luster, accuracy: 1e-12)
        for id in start.hosts {
            let before = try XCTUnwrap(scene.grooms[id]), groom = try XCTUnwrap(after.grooms[id])
            XCTAssertEqual(groom.guides, before.guides)
            XCTAssertEqual(groom.shape.curl, before.shape.curl)
            XCTAssertEqual(groom.shape.braid, before.shape.braid)
            XCTAssertEqual(groom.materialSlot, before.materialSlot)
            XCTAssertEqual(groom.segmentCount * 3, before.segmentCount * 5)
            let slot = try XCTUnwrap(after.objects[id]?.kind.meshData?.materialSlots[0])
            var expected = try XCTUnwrap(scene.materials[slot])
            expected.hairRoughness = 0.27
            XCTAssertEqual(after.materials[slot], expected)
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.grooms, scene.grooms)
        XCTAssertEqual(history.committedSnapshot.materials, scene.materials)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.grooms, after.grooms)
        XCTAssertTrue(history.commit(command: try start.command(in: after, portrait: head)).isCommitted)
        XCTAssertEqual(history.committedSnapshot.grooms, scene.grooms)
        XCTAssertEqual(history.committedSnapshot.materials, scene.materials)
    }

    func testFullLusterKeepsFibersAndUnsafeEditsAreRefused() throws {
        let (scene, head, body, shirt) = try portraitHairFixture()
        var style = try XCTUnwrap(PortraitHair(in: scene, portrait: head))
        let layer = try XCTUnwrap(style.hosts.last)
        let slot = try XCTUnwrap(scene.objects[layer]?.kind.meshData?.materialSlots[0])
        style.luster = 1
        let command = try style.command(in: scene, portrait: head)
        let bright = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(bright.grooms, scene.grooms)
        XCTAssertGreaterThan(try XCTUnwrap(bright.materials[slot]).hairRoughness, 0)
        XCTAssertEqual(PortraitHair(in: bright, portrait: head)?.luster, 1)
        style.luster = 0
        style.children = 0
        style.frizz = 0
        style.clump = 0
        let sparse = try DocumentReducer.apply(command: style.command(in: bright, portrait: head),
                                                to: bright, selection: .init()).get().snapshot
        XCTAssertEqual(PortraitHair(in: sparse, portrait: head), style)
        XCTAssertEqual(sparse.grooms[layer]?.guides, scene.grooms[layer]?.guides)
        var stale = scene
        let surface = try XCTUnwrap(scene.objects[layer]?.kind.meshData?.meshID)
        stale.meshes[surface] = .plane(id: surface)
        XCTAssertThrowsError(try style.command(in: stale, portrait: head))
        for id in [head, body, layer] {
            var locked = scene
            locked.objects[id]?.locked = true
            XCTAssertThrowsError(try style.command(in: locked, portrait: head))
        }
        var shared = scene, other = try XCTUnwrap(scene.objects[shirt]?.kind.meshData)
        other.materialSlots.append(slot)
        shared.objects[shirt]?.kind = .mesh(other)
        XCTAssertThrowsError(try style.command(in: shared, portrait: head))
        var missing = scene
        missing.grooms[layer] = nil
        XCTAssertThrowsError(try style.command(in: missing, portrait: head))
        var mixed = scene
        mixed.grooms[layer] = try scene.grooms[layer]?.configured(children: 1, clump: 0.4, materialSlot: 0)
        XCTAssertThrowsError(try style.command(in: mixed, portrait: head))
        for invalid in [-1.0, 1.001, .nan, .infinity] {
            for property in [\PortraitHair.clump, \.frizz, \.luster] {
                var bad = style
                bad[keyPath: property] = invalid
                XCTAssertThrowsError(try bad.command(in: scene, portrait: head))
            }
        }
        for count in [-1, 5] {
            style.children = count
            XCTAssertThrowsError(try style.command(in: scene, portrait: head))
        }
    }
}
