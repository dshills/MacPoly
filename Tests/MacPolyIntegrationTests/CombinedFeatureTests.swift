import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import XCTest

/// Features that were built apart, used together in one project.
final class CombinedFeatureTests: XCTestCase {
    private func apply(_ commands: [DocumentCommand], _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .batch(commands: commands, label: "Set up"), to: scene, selection: .init()).get().snapshot
    }

    private func reopen(_ scene: DocumentSnapshot) throws -> (DocumentSnapshot, PackageManifest) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        return (try PackageReader().read(at: url).snapshot, manifest)
    }

    private func picture() throws -> PolyCore.ImageResource {
        let pixels = Data([UInt8](repeating: 180, count: 16))
        return PolyCore.ImageResource(name: "Blueprint.png", format: .png, width: 2, height: 2,
                                      encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: 2, height: 2).get())
    }

    private var recipe: SurfaceWear.Recipe { SurfaceWearPreset.paintedMetal.recipe(size: 2, resolution: 256) }

    func testReferenceCurveArrayAndWearShareAProject() throws {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, renderVisible: false, kind: .mesh(.init(meshID: MeshID())))
        let curve = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [4, 0, 0]), CurvePoint([12, 4, 0], incoming: [8, 4, 0])], basis: .bezier)
        let image = try picture()
        let reference = ReferencePicture(name: "Blueprint", imageID: image.id, size: SIMD2(2, 2))
        let array = ModifierSpec(kind: .surface(.curveArray(.init(target: path.id, spacing: .count, count: 3))))
        let plain = try apply([.addGeometry(object: path, source: .curve(curve)), .addModifier(objectID: host, modifier: array),
                               .addImage(image: image), .setReferencePictures([reference])], start)

        let baked = try SurfaceWearBaker.bake(objects: [host], recipe: recipe, in: plain, unwrap: true)
        let worn = try apply([baked.command], plain)
        let (opened, manifest) = try reopen(worn)
        XCTAssertEqual(opened.semanticHash(), worn.semanticHash())
        XCTAssertTrue(Set(manifest.requiredFeatures).isSuperset(of: ["curve-modifiers.v1", "reference-pictures.v1", "surface-wear.v1"]))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.13.0")
        XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: host, in: opened).isCurrent)

        // The delivered file has the wear and not the blueprint.
        let options = GLBExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        let glb = try GLBExporter.exportGLB(snapshot: opened, options: options).data
        XCTAssertNil(glb.range(of: image.encodedBytes))
        let delivered = try GLBImporter.importGLB(data: glb).snapshot
        XCTAssertTrue(delivered.materials.values.contains { $0.baseColorTexture != nil && $0.metallicRoughnessTexture != nil })

        // Removing the wear and cleaning up leaves the blueprint and the curve array alone.
        let cleaned = try apply([SurfaceWearBaker.removal(of: [host]), .removeUnusedResources], opened)
        XCTAssertEqual(cleaned.referencePictures, [reference])
        XCTAssertNotNil(cleaned.images[image.id])
        XCTAssertEqual(cleaned.objects[host]?.kind.meshData?.modifiers, [array])
        XCTAssertEqual(cleaned.objects[host]?.kind.meshData?.materialSlots, plain.objects[host]?.kind.meshData?.materialSlots)
    }

    func testMovingTheCurveMakesWearOutOfDate() throws {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        let curve = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [2, 0, 0]), CurvePoint([6, 2, 0], incoming: [4, 2, 0])], basis: .bezier)
        let bend = ModifierSpec(kind: .surface(.curve(.init(target: path.id, stretch: true))))
        let bent = try apply([.addGeometry(object: path, source: .curve(curve)), .addModifier(objectID: host, modifier: bend)], start)
        var worn = try apply([try SurfaceWearBaker.bake(objects: [host], recipe: recipe, in: bent, unwrap: true).command], bent)
        XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: host, in: worn).isCurrent)
        worn.objects[path.id]?.transform.translation.z += 1.5
        XCTAssertFalse(try SurfaceWearBaker.inspect(objectID: host, in: worn).isCurrent)
    }

    func testWearOnAnImportedRigKeepsItsMotion() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let rig = try ExchangeRegistry.read(.fbx, from: root.appendingPathComponent("Fixtures/Parity/fbx/rig.fbx")).snapshot
        let body = try XCTUnwrap(rig.objectOrder.first { rig.objects[$0]?.kind.meshData != nil })
        let worn = try apply([try SurfaceWearBaker.bake(objects: [body], recipe: recipe, in: rig, unwrap: true).command], rig)
        let (opened, _) = try reopen(worn)
        XCTAssertEqual(opened.semanticHash(), worn.semanticHash())
        XCTAssertEqual(opened.clips.count, rig.clips.count)
        XCTAssertGreaterThan(opened.clips.count, 0)
        XCTAssertNotNil(opened.objects[body]?.surfaceWear)
    }
}
