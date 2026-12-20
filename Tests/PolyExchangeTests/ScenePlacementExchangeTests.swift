import XCTest
import Foundation
import PolyCore
import PolyExchange

final class ScenePlacementExchangeTests: XCTestCase {
    func testUnrelatedMotionDoesNotBlockPlacementButHiddenMotionDependenciesDo() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let moving = SceneObject(name: "Other scene", collectionID: doc.rootCollectionID,
                                 renderVisible: false, kind: try XCTUnwrap(doc.objects[id]?.kind),
                                 constraints: [.init(kind: .orbitAround(targetObjectID: nil, radius: 1,
                                                                        speedDegreesPerSecond: 45, axis: .z,
                                                                        phaseDegrees: 0))])
        doc.objects[moving.id] = moving
        doc.objectOrder.append(moving.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(moving.id)
        var layout = doc.editableSceneLayout()
        layout.updateScene { $0.placements[doc.rootCollectionID] = Transform(translation: SIMD3(5, 0, 0)) }
        doc.sceneLayout = layout
        let samples = try ConstrainedMotion.sample(snapshot: doc, clip: nil, objectIDs: [id])
        XCTAssertEqual(samples[id]?.first?.transform.translation.x, 5)
        doc.objects[id]?.constraints = [.init(kind: .copyLocation(targetObjectID: moving.id, useX: true, useY: true,
                                                                 useZ: true, offset: .zero))]
        XCTAssertThrowsError(try ConstrainedMotion.sample(snapshot: doc, clip: nil, objectIDs: [id]))
    }

    func testGLBAndUSDApplyPlacementExactlyOnce() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Shared")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let mesh = MeshID()
        doc.meshes[mesh] = MeshHandle.cube(id: mesh, size: SIMD3(repeating: 2))
        let root = SceneObject(name: "Root", collectionID: doc.rootCollectionID,
                               transform: Transform(translation: SIMD3(2, 0, 0)), kind: .mesh(MeshObjectData(meshID: mesh)))
        let child = SceneObject(name: "Child", collectionID: doc.rootCollectionID, parentID: root.id,
                                transform: Transform(translation: SIMD3(1, 0, 0)), kind: root.kind)
        for obj in [root, child] {
            doc.objects[obj.id] = obj
            doc.objectOrder.append(obj.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
        }
        var layout = doc.editableSceneLayout()
        layout.updateScene { $0.placements[doc.rootCollectionID] = Transform(translation: SIMD3(5, 0, 0)) }
        doc.sceneLayout = layout
        for frame: Int? in [nil, 0] {
            let (glb, _) = try GLBExporter.exportGLB(snapshot: doc, options: GLBExportOptions(currentPoseFrame: frame))
            let size = glb.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self))) }
            let json = try JSONSerialization.jsonObject(with: glb.subdata(in: 20..<(20 + size))) as? [String: Any]
            let nodes = try XCTUnwrap(json?["nodes"] as? [[String: Any]])
            let translations = nodes.compactMap { ($0["translation"] as? [Double])?.first }
            XCTAssertEqual(translations.sorted(), [1, 7])
            let (usda, _, _) = try USDExporter.exportUSDA(snapshot: doc, options: USDExportOptions(currentPoseFrame: frame))
            XCTAssertTrue(usda.contains("xformOp:translate = (7, 0, 0)"))
            XCTAssertTrue(usda.contains("xformOp:translate = (1, 0, 0)"))
        }
    }
}
