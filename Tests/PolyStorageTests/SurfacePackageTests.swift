import XCTest
import PolyCore
import PolyStorage

final class SurfacePackageTests: XCTestCase {
    func testWeightedCreasesRequireFeatureOnlyForFractionalValues() throws {
        var scene = DocumentSnapshot.makeDefault()
        let mesh = try XCTUnwrap(scene.meshes.values.first)
        for weight: Float in [0, 1, 0.65] {
            let edited = try mesh.settingCreases(edgeIDs: [mesh.edges[0].id], weights: [weight])
            scene.meshes[mesh.meshID] = edited
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            let saved = try PackageWriter().write(snapshot: scene, to: url)
            XCTAssertEqual(saved.manifest.requiredFeatures.contains("weighted-creases.v1"), weight > 0 && weight < 1)
            let restored = try XCTUnwrap(PackageReader().read(at: url).snapshot.meshes[mesh.meshID])
            XCTAssertEqual(restored.edges[0].flags, edited.edges[0].flags)
        }
    }

    func testQ11SurfaceSettingsRoundTripAndReaderFence() throws {
        var scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(object.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var fit = try LatticeSource.fitting(mesh, resolutionU: 4)
        fit.lattice.offsets[1] = SIMD3(0.1, 0.2, -0.4)
        let target = ObjectID()
        let ops: [SurfaceModifier] = [
            .lattice(.init(source: fit.lattice, transform: fit.transform, strength: 0.45)),
            .weightedNormal(.init(mode: .faceAreaAndAngle)),
            .weld(.init(distance: 0.004, connectedOnly: true)),
            .transfer(.init(target: target, channels: [.uv, .normal, .mask])),
            .shrinkwrap(.init(target: target, projectionAxis: .x, negativeDirection: true, offset: -0.01))
        ]
        data.modifiers = ops.map { ModifierSpec(enabled: false, kind: .surface($0)) }
        scene.objects[object.id]?.kind = .mesh(data)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.3.0")
        XCTAssertTrue(saved.manifest.requiredFeatures.contains("surface-modifiers.v1"))
        let result = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(result.isReadOnly)
        XCTAssertEqual(result.objects[object.id]?.kind.meshData?.modifiers, data.modifiers)
    }
}

final class QuadSplitPackageTests: XCTestCase {
    private func split(_ mesh: MeshHandle) throws -> MeshHandle {
        let move = Transform(translation: [0.1, 0.2, 0.3]).matrix
        let result = try mesh.transformVertices(vertexIDs: [mesh.vertices[0].id], transform: move, pivot: .zero).get().mesh
        XCTAssertTrue(result.hasQuadSplits)
        return result
    }

    func testReplacingAndUndoingSplitRestoresLegacyPackageBytes() throws {
        for layered in [false, true] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            var scene = DocumentSnapshot.makeDefault()
            let cube = try XCTUnwrap(scene.meshes.values.first)
            let base = layered ? try cube.addingUVLayer(name: "Detail") : cube
            scene.meshes[cube.meshID] = base
            let history = TransactionHistory(initialSnapshot: scene)
            let meshURL = url.appendingPathComponent("meshes/\(cube.meshID.uuidString).mpmesh")
            let manifestURL = url.appendingPathComponent("manifest.json")
            var generation: UInt64 = 0
            func save(_ scene: DocumentSnapshot, split: Bool) throws -> MeshHandle {
                var scene = scene
                scene.generation = generation
                let written = try PackageWriter().write(snapshot: scene, to: url)
                generation += 1
                XCTAssertEqual(written.generation, generation)
                let features = (split ? ["quad-splits.v1"] : []) + (layered ? ["surface-layers.v1"] : [])
                XCTAssertEqual(written.manifest.requiredFeatures, features)
                XCTAssertEqual(written.manifest.minimumReaderVersion, split ? "1.17.0" : (layered ? "1.5.0" : "1.0.0"))
                let bytes = try Data(contentsOf: meshURL)
                XCTAssertEqual(Array(bytes[4..<8]), [split ? 3 : (layered ? 2 : 1), 0, 0, 0])
                let opened = try PackageReader().read(at: url).snapshot
                let mesh = try XCTUnwrap(opened.meshes[cube.meshID])
                XCTAssertEqual(mesh.hasQuadSplits, split)
                XCTAssertEqual(mesh.hasCustomLayers, layered)
                XCTAssertEqual(try mesh.encodeMPMesh().get(), bytes)
                XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
                return mesh
            }
            _ = try save(scene, split: false)
            let original = try Data(contentsOf: meshURL)
            let changed = try split(base)
            guard case .committed = history.commit(command: .replaceMesh(meshID: cube.meshID, newMesh: changed, label: "Move")) else {
                return XCTFail("Could not move the point")
            }
            _ = try save(history.currentSnapshot, split: true)
            _ = try history.undo().get()
            _ = try save(history.currentSnapshot, split: false)
            XCTAssertEqual(try Data(contentsOf: meshURL), original)
            let control = url.appendingPathExtension("control")
            defer { try? FileManager.default.removeItem(at: control) }
            scene.generation = generation - 1
            _ = try PackageWriter().write(snapshot: scene, to: control)
            XCTAssertEqual(try Data(contentsOf: manifestURL), try Data(contentsOf: control.appendingPathComponent("manifest.json")))
            _ = try history.redo().get()
            let reopened = try save(history.currentSnapshot, split: true)
            scene.meshes[cube.meshID] = try reopened.commitTriangulate().get().mesh
            _ = try save(scene, split: false)
        }
    }

    func testUnusedMeshRequiresHistoryAndManifestMustMatch() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.meshes.values.first)
        let unused = try split(cube.clone(withNewID: MeshID()))
        scene.meshes[unused.meshID] = unused
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = url.appendingPathComponent("manifest.json")
        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(saved.manifest.requiredFeatures, ["quad-splits.v1"])
        let loaded = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(loaded.meshes[unused.meshID]?.hasQuadSplits, true)
        XCTAssertEqual(loaded.meshes[cube.meshID]?.hasQuadSplits, false)
        func reject(_ manifest: PackageManifest) throws {
            try PackageCodec.encodeManifest(manifest).write(to: file)
            XCTAssertThrowsError(try PackageReader().read(at: url)) { error in
                guard case StorageError.schemaValidationFailed(member: "manifest.json", detail: _) = error else {
                    return XCTFail("Unexpected failure \(error)")
                }
            }
        }
        var missing = saved.manifest
        missing.requiredFeatures = []
        try reject(missing)
        var tooLow = saved.manifest
        tooLow.minimumReaderVersion = "1.16.0"
        try reject(tooLow)
        try PackageCodec.encodeManifest(saved.manifest).write(to: file)
        scene.meshes[unused.meshID] = nil
        scene.generation = saved.generation
        var spurious = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(spurious.requiredFeatures, [])
        spurious.requiredFeatures = ["quad-splits.v1"]
        spurious.minimumReaderVersion = "1.17.0"
        try reject(spurious)
    }

    func testUnknownHistoryRefusedBeforeMeshReadAndReplacement() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.meshes.values.first)
        scene.meshes[cube.meshID] = try split(cube)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["quad-splits.v1"])
        manifest.requiredFeatures = ["quad-splits.v9"]
        let file = url.appendingPathComponent("manifest.json")
        let unknown = try PackageCodec.encodeManifest(manifest)
        try unknown.write(to: file)
        // An unreadable member must not turn an unsupported project into a corrupt one.
        try Data().write(to: url.appendingPathComponent("meshes/\(cube.meshID.uuidString).mpmesh"))
        let expected = StorageError.unsupportedRequiredFeatures(["quad-splits.v9"])
        XCTAssertThrowsError(try PackageReader().read(at: url)) { XCTAssertEqual($0 as? StorageError, expected) }
        scene.generation = manifest.generation
        XCTAssertThrowsError(try PackageWriter().write(snapshot: scene, to: url)) { XCTAssertEqual($0 as? StorageError, expected) }
        XCTAssertEqual(try Data(contentsOf: file), unknown)
    }

    func testCheckpointReopensAndPruningProtectsUnknownHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = RecoveryManager(baseDirectory: root)
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.meshes.values.first)
        scene.revision = 1
        _ = try await manager.writeCheckpoint(for: scene)
        scene.meshes[cube.meshID] = try split(cube)
        scene.revision = 2
        await manager.scheduleCheckpoint(for: scene, isUntitled: true)
        await manager.waitForIdle(documentID: scene.documentID)
        let discovered = try await manager.discoverRecoverableDocuments()
        let info = try XCTUnwrap(discovered.first)
        XCTAssertEqual(info.revision, 2)
        let copy = try await manager.openRecoveredCopy(from: info)
        XCTAssertEqual(copy.manifest.requiredFeatures, ["quad-splits.v1"])
        XCTAssertEqual(copy.manifest.minimumReaderVersion, "1.17.0")
        XCTAssertEqual(copy.snapshot.meshes[cube.meshID]?.hasQuadSplits, true)
        XCTAssertNotEqual(copy.snapshot.documentID, scene.documentID)

        let file = info.checkpointURL.appendingPathComponent("manifest.json")
        let data = try Data(contentsOf: file)
        let json = try CanonicalJSONParser.parseObject(data: data, memberName: "manifest.json")
        var extra: [String: Data] = [:]
        var manifest = try PackageCodec.decodeManifest(from: json, unknownOptionalJSON: &extra).manifest
        manifest.requiredFeatures = []
        try PackageCodec.encodeManifest(manifest).write(to: file)
        do {
            _ = try await manager.openRecoveredCopy(from: info)
            XCTFail("Recovered a mesh with undeclared split history")
        } catch StorageError.schemaValidationFailed(member: "manifest.json", detail: _) {}

        // Simulate a reader with the same version number that does not know this feature.
        manifest.requiredFeatures = ["quad-splits.v9"]
        let unknown = try PackageCodec.encodeManifest(manifest)
        try unknown.write(to: file)
        let fallback = try await manager.discoverRecoverableDocuments()
        XCTAssertEqual(fallback.first?.revision, 1)
        scene.meshes[cube.meshID] = cube
        for revision in 3...5 {
            scene.revision = UInt64(revision)
            _ = try await manager.writeCheckpoint(for: scene)
        }
        XCTAssertEqual(try Data(contentsOf: file), unknown)
        try data.write(to: file)
        let restored = try await manager.openRecoveredCopy(from: info)
        XCTAssertEqual(restored.snapshot.meshes[cube.meshID]?.hasQuadSplits, true)
        let latest = try await manager.discoverRecoverableDocuments()
        let plain = try await manager.openRecoveredCopy(from: XCTUnwrap(latest.first))
        XCTAssertEqual(plain.manifest.requiredFeatures, [])
        XCTAssertEqual(plain.manifest.minimumReaderVersion, "1.0.0")
    }
}
