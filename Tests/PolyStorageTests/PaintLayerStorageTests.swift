import PolyCore
@testable import PolyStorage
import XCTest
import simd

final class PaintLayerStorageTests: XCTestCase {
    /// The default scene with paint, a mask and bumps on its cube.
    private func painted() throws -> (plain: DocumentSnapshot, scene: DocumentSnapshot, id: MaterialID) {
        var plain = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(plain.objectOrder.first { plain.objects[$0]?.kind.meshData != nil })
        var data = try XCTUnwrap(plain.objects[owner]?.kind.meshData)
        let mesh = try XCTUnwrap(plain.meshes[data.meshID]).uvSmartUnwrap().get().mesh
        plain.meshes[data.meshID] = mesh
        let material = MaterialResource(name: "Clay", baseColorFactor: [0.5, 0.2, 0.1, 1])
        data.materialSlots = [material.id]
        plain.materials[material.id] = material
        plain.objects[owner]?.kind = .mesh(data)
        let low = PaintLayer(name: "Rust", opacity: 0.4, blend: .multiply, hasMask: true), high = PaintLayer(name: "Dots")
        var stack = try PaintStack.start(for: material, images: [:], renderUVLayer: 0, tiles: [1001], size: 256).applying(.add(low)).applying(.add(high))
        let surface = try PaintSurface(mesh: mesh, transform: matrix_identity_double4x4, width: 256, height: 256, isTiled: false), compositor = PaintCompositor(images: [:])
        let face = try XCTUnwrap(surface.hit(origin: [0, 5, 0], direction: [0, -1, 0]))
        stack = try stack.filling(.object, layer: low.id, values: .init(color: [1, 0.3, 0], roughness: 0.9), surface: surface, slot: 0, compositor: compositor)
        stack = try stack.filling(.island(face), layer: high.id, values: .init(color: [0, 0, 1], height: 0.8), surface: surface, slot: 0, compositor: compositor)
        stack = try stack.filling(.faces([face.faceID]), layer: low.id, values: .init(), mask: 0.25, surface: surface, slot: 0, compositor: compositor)
        let change = try compositor.change("Paint", materialID: material.id, name: "Clay", from: nil, to: stack, images: [:])
        return (plain, try DocumentReducer.apply(command: .setPaintLayers(change), to: plain, selection: .init()).get().snapshot, material.id)
    }

    func testLayersStayEditableAfterSaveAndOrdinaryPackagesKeepTheirBytes() throws {
        let (plain, scene, id) = try painted()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("a.macpoly")
        var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("paint-layers.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.14.0")
        XCTAssertTrue(manifest.inventory.contains { $0.path == "paint/\(id.uuidString).mppaint" })
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.paintStacks, scene.paintStacks)
        XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
        // Going back after a round trip gives the document from before.
        let removal = PaintLayersChange.remove(try XCTUnwrap(opened.paintStacks[id]), from: id, keepingMaps: false)
        let back = try DocumentReducer.apply(command: .setPaintLayers(removal), to: opened, selection: .init()).get().snapshot
        XCTAssertEqual(back.semanticHash(), plain.semanticHash())
        let clean = try PackageWriter().write(snapshot: back, to: folder.appendingPathComponent("b.macpoly")).manifest
        XCTAssertFalse(clean.requiredFeatures.contains("paint-layers.v1"))
        XCTAssertFalse(clean.inventory.contains { $0.path.hasPrefix("paint/") })
        manifest.requiredFeatures.removeAll { $0 == "paint-layers.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
    }

    func testDamagedLayersAreRefusedWithAReason() throws {
        let (_, scene, id) = try painted()
        let data = try XCTUnwrap(scene.paintStacks[id]).encoded(), path = PaintMember.path(id)
        XCTAssertEqual(try PaintMember.decode(data, path: path), scene.paintStacks[id])
        XCTAssertThrowsError(try PaintMember.decode(data.dropLast(3), path: path)) { XCTAssertTrue("\($0)".contains("damaged"), "\($0)") }
        XCTAssertNil(PaintMember.materialID("paint/../\(id.uuidString).mppaint"))
        XCTAssertNil(PaintMember.materialID("paint/x.mppaint"))
        var broken = scene
        broken.materials[id]?.baseColorTexture = nil
        XCTAssertThrowsError(try PackageFeature.requirements(for: broken, limits: .default))
    }

    func testRecoveryKeepsLayers() async throws {
        let (_, scene, id) = try painted()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = RecoveryManager(baseDirectory: folder)
        _ = try await manager.writeCheckpoint(for: scene, isUntitled: true)
        let candidates = try await manager.discoverRecoverableDocuments()
        let opened = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first)).snapshot
        XCTAssertEqual(opened.paintStacks[id], scene.paintStacks[id])
        XCTAssertEqual(opened.materials[id], scene.materials[id])
    }

    /// A lost bake takes no paint with it, and one undo step pays for both.
    func testPaintAndBakedSmokeLiveTogether() async throws {
        let (plain, scene, id) = try painted(), stack = try XCTUnwrap(scene.paintStacks[id])
        func smoke(_ density: Double) throws -> VolumeBake { try .synthetic(dimensions: [16, 16, 16], frameCount: 2) { _, _ in (density, 0, 0) } }
        let first = try smoke(1), second = try smoke(2)
        let plume = SceneObject(name: "Plume", collectionID: scene.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .smoke))
        func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> TransactionOutcome {
            try DocumentReducer.apply(command: command, to: doc, selection: .init()).get()
        }
        func smoking(_ doc: DocumentSnapshot) throws -> DocumentSnapshot {
            let added = try run(doc, .addObject(object: plume, mesh: nil)).snapshot
            return try run(added, .setVolumeBake(objectID: plume.id, first)).snapshot
        }
        let both = try smoking(scene)
        let paint = try PaintCompositor(images: [:]).change("Paint", materialID: id, name: "Clay", from: nil, to: stack, images: [:])
        let step = try run(smoking(plain), .batch(commands: [.setPaintLayers(paint), .setVolumeBake(objectID: plume.id, second)], label: "Both"))
        XCTAssertEqual(step.snapshot.paintStacks[id], paint.after)
        XCTAssertEqual(step.snapshot.paintStacks[id]?.layers, stack.layers)
        XCTAssertEqual(step.snapshot.volumeBakes[plume.id], second)
        XCTAssertGreaterThanOrEqual(step.estimatedDeltaBytes, stack.storedBytes + second.byteCount)
        let paintOnly = try run(smoking(plain), .setPaintLayers(paint)).estimatedDeltaBytes
        XCTAssertLessThan(step.estimatedDeltaBytes, paintOnly + first.byteCount + second.byteCount, "Only the larger bake counts.")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("both.macpoly")
        let manifest = try PackageWriter().write(snapshot: both, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("paint-layers.v1") && manifest.requiredFeatures.contains("scene-volumes.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.16.0")
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.semanticHash(), both.semanticHash())
        try Data([1, 2, 3]).write(to: url.appendingPathComponent(VolumeMember.path(for: plume.id)))
        let opened = try PackageReader().read(at: url)
        XCTAssertEqual(opened.diagnostics.map(\.code), ["STORAGE_VOLUME_DAMAGED"])
        XCTAssertTrue(opened.snapshot.volumeBakes.isEmpty)
        XCTAssertEqual(opened.snapshot.paintStacks, scene.paintStacks)

        let manager = RecoveryManager(baseDirectory: folder.appendingPathComponent("Recovery"))
        _ = try await manager.writeCheckpoint(for: both, isUntitled: true)
        let candidates = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first)).snapshot
        XCTAssertEqual(recovered.paintStacks, scene.paintStacks)
        XCTAssertEqual(recovered.volumeBakes, both.volumeBakes)
    }

    func testPaintAndPackagesAgreeOnTheSizeOfAProject() {
        XCTAssertEqual(UInt64(PaintStack.maximumDocumentBytes), StorageLimits().maxDecodedTextureBytes)
    }
}
