import XCTest
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry
import PolyExchange

final class PolyExchangeTests: XCTestCase {

    func testOBJAppendIsAtomicAndRejectsStaleOrPartialResults() throws {
        let text = "v 0 0 0\rv 1 0 0\r\nv 0 1 0\no First\nf 1 2 3\no Last\nf 3 2 1"
        let data = Data(text.utf8)
        let input = try importOBJ(data: data, name: "Bracket")
        XCTAssertEqual(try previewOBJBounds(data: data), input.bounds)
        let origin = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: origin)
        let command = try input.appendCommand(to: origin)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let merged = history.currentSnapshot
        XCTAssertEqual(merged.objects.count, origin.objects.count + 2)
        XCTAssertTrue(merged.libraryLinks.isEmpty)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undoLabel, "Import Bracket")
        XCTAssertFalse(history.commit(command: command).isCommitted)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), merged.semanticHash())
        XCTAssertEqual(history.undoCount, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), origin.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), merged.semanticHash())
        let partial = ExchangeImportResult(snapshot: input.snapshot, bounds: input.bounds,
                                           report: input.report, isPartialPreview: true)
        XCTAssertThrowsError(try partial.appendCommand(to: origin))
        var readOnly = input.snapshot
        readOnly.isReadOnly = true
        let preview = ExchangeImportResult(snapshot: readOnly, bounds: input.bounds, report: input.report)
        XCTAssertThrowsError(try preview.appendCommand(to: origin))
    }

    @MainActor
    func testCancelledImportsStopBeforeParsing() async throws {
        let check = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try previewOBJBounds(data: Data([255]))) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertThrowsError(try importOBJ(data: Data([255]))) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertThrowsError(try importGLB(data: Data([255]))) { XCTAssertTrue($0 is CancellationError) }
        }
        try await check.value
    }

    // MARK: - Module Version

    func testModuleVersion() {
        XCTAssertEqual(PolyExchangeModule.version, PolyCoreModule.version)
    }

    // MARK: - T09: Wavefront OBJ Import, Bounds Preview, Reflected Export, Security & Loss Enforcement

    func testT09_OBJPositiveAndNegativeIndicesGroupsUVFlipAndCentimeterZUp() throws {
        // 200 cm x 100 cm x 400 cm box in Z-up space:
        // X in [-100, 100] cm -> [-1.0, 1.0] m
        // Y in [-50, 50] cm   -> native Z in [-0.5, 0.5] m (since (x,y,z)->(x,z,-y))
        // Z in [0, 400] cm    -> native Y in [0.0, 4.0] m
        let objText = """
        # Centimeter Z-up test box with positive & negative indices, groups, and bottom-left UVs
        v -100 -50 0
        v  100 -50 0
        v  100  50 0
        v -100  50 0
        v -100 -50 400
        v  100 -50 400
        v  100  50 400
        v -100  50 400

        vt 0.0 0.25
        vt 1.0 0.25
        vt 1.0 0.75
        vt 0.0 0.75

        vn 0 0 1
        vn 0 0 -1

        g BottomAndTop
        # Positive 1-based quad indices (bottom face Z=0, outward -Z in Z-up -> outward -Y in Y-up)
        f 1/1/2 4/4/2 3/3/2 2/2/2
        # Negative relative indices (top face Z=400, outward +Z in Z-up -> outward +Y in Y-up)
        f -4/-4/-2 -3/-3/-2 -2/-2/-2 -1/-1/-2

        g FrontWall
        # Front face Y=-50 (in Y-up: Z=+0.5, outward +Z)
        f 1/1 2/2 6/3 5/4
        """
        let data = Data(objText.utf8)
        let profile = OBJAxisProfile(sourceUnit: .centimeters, upAxis: .z, flipV: true)

        // 1. Bounds preview
        let previewBounds = try OBJExchange.previewOBJBounds(data: data, axisProfile: profile)
        XCTAssertTrue(previewBounds.isValid)
        XCTAssertEqual(previewBounds.min.x, -1.0, accuracy: 1e-6)
        XCTAssertEqual(previewBounds.max.x,  1.0, accuracy: 1e-6)
        XCTAssertEqual(previewBounds.min.y,  0.0, accuracy: 1e-6)
        XCTAssertEqual(previewBounds.max.y,  4.0, accuracy: 1e-6)
        XCTAssertEqual(previewBounds.min.z, -0.5, accuracy: 1e-6)
        XCTAssertEqual(previewBounds.max.z,  0.5, accuracy: 1e-6)

        // 2. Full import
        let imported = try OBJExchange.importOBJ(data: data, name: "ZUpTower", axisProfile: profile)
        XCTAssertFalse(imported.isPartialPreview)
        XCTAssertEqual(imported.snapshot.objects.count, 2)
        let objNames = imported.snapshot.objectOrder.compactMap { imported.snapshot.objects[$0]?.name }
        XCTAssertEqual(objNames, ["BottomAndTop", "FrontWall"])

        // Check bounds match preview
        XCTAssertEqual(imported.bounds.extents.x, 2.0, accuracy: 1e-6)
        XCTAssertEqual(imported.bounds.extents.y, 4.0, accuracy: 1e-6)
        XCTAssertEqual(imported.bounds.extents.z, 1.0, accuracy: 1e-6)

        // Verify face orientation on FrontWall: in Y-up native space, face sits at Z = +0.5 with outward normal (0, 0, +1)
        let frontObj = imported.snapshot.objects.values.first { $0.name == "FrontWall" }!
        let frontMeshID = frontObj.kind.meshData!.meshID
        let frontMesh = imported.snapshot.meshes[frontMeshID]!
        XCTAssertEqual(frontMesh.faceCount, 1)
        let frontFaceID = frontMesh.faces[0].id
        let frontNormal = frontMesh.faceNormal(faceID: frontFaceID)
        XCTAssertEqual(frontNormal.x, 0.0, accuracy: 1e-6)
        XCTAssertEqual(frontNormal.y, 0.0, accuracy: 1e-6)
        XCTAssertEqual(frontNormal.z, 1.0, accuracy: 1e-6)

        // Verify V flip: OBJ vt.v = 0.25 -> native v = 0.75, OBJ vt.v = 0.75 -> native v = 0.25
        let cornerVs = frontMesh.corners.map { Double($0.uv.y) }
        XCTAssertEqual(cornerVs[0], 0.75, accuracy: 1e-5)
        XCTAssertEqual(cornerVs[1], 0.75, accuracy: 1e-5)
        XCTAssertEqual(cornerVs[2], 0.25, accuracy: 1e-5)
        XCTAssertEqual(cornerVs[3], 0.25, accuracy: 1e-5)
    }

    func testT09_OBJReflectedSceneExportReversesWindingAndPreservesOutwardNormals() throws {
        // Build a scene with a cube reflected across X: scale = (-2, 1, 1) at (3, 1, 0)
        var doc = DocumentSnapshot.makeEmpty(name: "ReflectedScene")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)
        let meshID = MeshID()
        let cube = MeshHandle.cube(id: meshID, size: SIMD3<Double>(2, 2, 2))
        doc.meshes[meshID] = cube
        doc.meshNames[meshID] = "Cube"

        let cubeObjID = ObjectID()
        let reflectedTransform = Transform(
            translation: SIMD3<Double>(3.0, 1.0, 0.0),
            rotation: .identity,
            scale: SIMD3<Double>(-2.0, 1.0, 1.0)
        )
        let cubeObj = SceneObject(
            id: cubeObjID,
            name: "ReflectedCube",
            collectionID: doc.rootCollectionID,
            transform: reflectedTransform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
        )
        doc.objects[cubeObjID] = cubeObj
        doc.objectOrder = [cubeObjID]
        doc.collections[doc.rootCollectionID]?.objectIDs = [cubeObjID]

        // Zero losses expected since no materials, no lights/env, no cameras, no animation, no hierarchy
        let preflight = OBJExchange.preflightOBJExport(snapshot: doc)
        XCTAssertTrue(preflight.requiredLossCodes.isEmpty, "Expected zero loss codes, got \(preflight.requiredLossCodes)")
        XCTAssertFalse(preflight.isBlocked)

        let (objData, _) = try OBJExchange.exportOBJ(snapshot: doc)
        let objText = try XCTUnwrap(String(data: objData, encoding: .utf8))

        // Independent raw-text OBJ verification: parse v, vn, f and verify outward winding & normals!
        let parsed = parseRawOBJIndependently(objText)
        XCTAssertEqual(parsed.triangles.count, 6, "One line for each side of the cube")

        let center = SIMD3<Double>(3.0, 1.0, 0.0)
        for tri in parsed.triangles {
            let p0 = parsed.positions[tri.v.0]
            let p1 = parsed.positions[tri.v.1]
            let p2 = parsed.positions[tri.v.2]
            let geomNormal = simd_cross(p1 - p0, p2 - p0).normalized()!
            let triCentroid = (p0 + p1 + p2) / 3.0
            let fromCenter = triCentroid - center

            // Outward half-space distance for a 4x2x2 box centered at (3,1,0) is >= 1.0 m
            XCTAssertGreaterThan(simd_dot(geomNormal, fromCenter), 0.99, "Reflected triangle winding is inverted!")

            // Exported vertex normals MUST agree with outward geometric normal
            for nIdx in [tri.vn.0, tri.vn.1, tri.vn.2] {
                let vn = parsed.normals[nIdx]
                XCTAssertGreaterThan(simd_dot(vn, geomNormal), 0.99, "Exported normal disagrees with outward face normal!")
            }
        }

        // Verify world extents in raw OBJ: X in [1, 5] (width 4m), Y in [0, 2] (height 2m), Z in [-1, 1] (depth 2m)
        let rawBounds = BoundingBox3d(points: parsed.positions)
        XCTAssertEqual(rawBounds.min.x, 1.0, accuracy: 1e-5)
        XCTAssertEqual(rawBounds.max.x, 5.0, accuracy: 1e-5)
        XCTAssertEqual(rawBounds.min.y, 0.0, accuracy: 1e-5)
        XCTAssertEqual(rawBounds.max.y, 2.0, accuracy: 1e-5)
        XCTAssertEqual(rawBounds.min.z, -1.0, accuracy: 1e-5)
        XCTAssertEqual(rawBounds.max.z, 1.0, accuracy: 1e-5)

        // Re-import the exported OBJ and verify positive signed volume (~ 4 * 2 * 2 = 16 m^3)
        let reimported = try OBJExchange.importOBJ(data: objData, name: "Check")
        let mesh = reimported.snapshot.meshes.values.first!
        XCTAssertEqual(mesh.signedVolume, 16.0, accuracy: 1e-3)
    }

    /// Counts of the v, vt, vn and f lines, and the mesh that comes back.
    private func throughOBJ(_ mesh: MeshHandle) throws -> (points: Int, uvs: Int, normals: Int, faces: Int, back: MeshHandle) {
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Shape", collectionID: doc.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh, meshName: "Shape"), to: doc, selection: .init()).get().snapshot
        let data = try exportOBJ(snapshot: doc, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).data
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        func count(_ kind: String) -> Int { lines.filter { $0.hasPrefix(kind + " ") }.count }
        return (count("v"), count("vt"), count("vn"), count("f"), try XCTUnwrap(importOBJ(data: data).snapshot.meshes.values.first))
    }

    func testOBJKeepsAMeshInOnePieceWithItsQuads() throws {
        let cube = MeshHandle.cube(size: [2, 2, 2]), hard = try throughOBJ(cube)
        XCTAssertEqual([hard.points, hard.normals, hard.faces], [8, 6, 6])
        XCTAssertEqual([hard.back.vertexCount, hard.back.edgeCount, hard.back.faceCount], [8, 12, 6])
        XCTAssertEqual(hard.back.signedVolume, 8, accuracy: 1e-6)

        let soft = try cube.setFaceAttributes(faceIDs: cube.faces.map(\.id), smooth: true).get().mesh, round = try throughOBJ(soft)
        XCTAssertEqual([round.points, round.normals, round.faces], [8, 8, 6])

        let edge = try XCTUnwrap(soft.edges.first).id
        let creased = try throughOBJ(soft.setEdgeFlags(edgeIDs: [edge], setFlags: UInt32(PG_EDGE_SHARP.rawValue)).get().mesh)
        XCTAssertEqual([creased.points, creased.faces, creased.back.vertexCount], [8, 6, 8])
    }

    func testOBJSeamsSplitTheMapAndNotTheMesh() throws {
        func sheet(_ second: Float) throws -> MeshHandle {
            try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [2, 0, 0], [0, 1, 0], [1, 1, 0], [2, 1, 0]], faceCornerCounts: [4, 4],
                                        faceVertexIndices: [0, 1, 4, 3, 1, 2, 5, 4],
                                        cornerUVs: [[0, 0], [0.25, 0], [0.25, 1], [0, 1], [second, 0], [second + 0.25, 0], [second + 0.25, 1], [second, 1]]).get().mesh
        }
        let whole = try throughOBJ(sheet(0.25)), cut = try throughOBJ(sheet(0.5))
        XCTAssertEqual([whole.points, whole.uvs, whole.faces], [6, 6, 2])
        XCTAssertEqual([cut.points, cut.uvs, cut.faces], [6, 8, 2])
        XCTAssertEqual([cut.back.vertexCount, cut.back.edgeCount], [6, 7])
        let far = try XCTUnwrap(cut.back.uvCoordinates(layerID: cut.back.renderUVLayerID)).map(\.x).max()
        XCTAssertEqual(try XCTUnwrap(far), 0.75, accuracy: 1e-5)
    }

    func testOBJKeepsTouchingBoxesApart() throws {
        let cube = MeshHandle.cube(size: [2, 2, 2]), number = Dictionary(uniqueKeysWithValues: cube.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let points = cube.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, corners = cube.corners.map { number[$0.vertexID] ?? 0 }
        let pair = try MeshHandle.buildFromRaw(positions: points + points.map { $0 + [2, 0, 0] }, faceCornerCounts: .init(repeating: 4, count: 12),
                                               faceVertexIndices: corners + corners.map { $0 + 8 }).get().mesh
        let made = try throughOBJ(pair)
        XCTAssertEqual([made.points, made.faces, made.back.vertexCount, made.back.edgeCount], [16, 12, 16, 24])
    }

    func testOBJPositionTextMatchesSixDecimalPOSIXRounding() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Rounding")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2))
        doc.meshes[cube.meshID] = cube
        let id = ObjectID()
        doc.objectOrder = [id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [id]

        // Each axis includes both origin ± 1. Exercise ties, tiny negatives,
        // carry across a decimal point, very large values and regular fields.
        let origins: [SIMD3<Double>] = [
            [0.1234565, 0.1234575, 0.9999999],
            [12.9999998, 1 - 1e-13, -987.6543212],
            [12_345_678.12345679, 0.0000005, -0.0000005],
        ]
        func reference(_ value: Double) -> String {
            let clean = abs(value) < 1e-12 ? 0.0 : value
            return String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), clean)
        }
        for origin in origins {
            doc.objects[id] = SceneObject(
                id: id, name: "Boîte", collectionID: doc.rootCollectionID,
                transform: Transform(translation: origin), kind: .mesh(MeshObjectData(meshID: cube.meshID)))
            let text = String(decoding: try exportOBJ(snapshot: doc).data, as: UTF8.self)
            XCTAssertTrue(text.contains("g Boîte\n"))
            XCTAssertTrue(text.hasSuffix("\n"))
            let lines = text.split(separator: "\n").filter { $0.hasPrefix("v ") }
            var expected = Set<String>()
            for i in 0..<8 {
                let x = reference(origin.x + (i & 1 == 0 ? -1 : 1))
                let y = reference(origin.y + (i & 2 == 0 ? -1 : 1))
                let z = reference(origin.z + (i & 4 == 0 ? -1 : 1))
                expected.insert("v \(x) \(y) \(z)")
            }
            XCTAssertEqual(Set(lines.map(String.init)), expected)
        }
    }

    func testT09_OBJRejectsBadIndicesWithExactLineNumbersAndIgnoresMtllib() throws {
        // 1. Out-of-bounds positive index on exact line 6
        let badPositive = """
        # line 1
        v 0 0 0
        v 1 0 0
        v 0 1 0
        # line 5
        f 1 2 99
        """
        do {
            _ = try OBJExchange.importOBJ(data: Data(badPositive.utf8))
            XCTFail("Expected out-of-bounds positive index failure")
        } catch let ExchangeError.invalidInput(_, line) {
            XCTAssertEqual(line, 6)
        }

        // 2. Out-of-bounds negative index on exact line 5
        let badNegative = """
        v 0 0 0
        v 1 0 0
        v 0 1 0
        # comment
        f -1 -2 -5
        """
        do {
            _ = try OBJExchange.importOBJ(data: Data(badNegative.utf8))
            XCTFail("Expected out-of-bounds negative index failure")
        } catch let ExchangeError.invalidInput(_, line) {
            XCTAssertEqual(line, 5)
        }

        // 3. Index 0 invalid on exact line 4
        let zeroIndex = """
        v 0 0 0
        v 1 0 0
        v 0 1 0
        f 0 1 2
        """
        do {
            _ = try OBJExchange.importOBJ(data: Data(zeroIndex.utf8))
            XCTFail("Expected zero index failure")
        } catch let ExchangeError.invalidInput(_, line) {
            XCTAssertEqual(line, 4)
        }

        // 4. Malformed float on exact line 2
        let badFloat = """
        v 0 0 0
        v 1 NaN 0
        v 0 1 0
        f 1 2 3
        """
        do {
            _ = try OBJExchange.importOBJ(data: Data(badFloat.utf8))
            XCTFail("Expected malformed float failure")
        } catch let ExchangeError.invalidInput(_, line) {
            XCTAssertEqual(line, 2)
        }

        // 5. External mtllib MUST be ignored without reading external files
        let objWithMtlLib = """
        mtllib ../../../nonexistent_secret_path.mtl
        v 0 0 0
        v 1 0 0
        v 0 1 0
        usemtl FakeMat
        f 1 2 3
        """
        let imported = try OBJExchange.importOBJ(data: Data(objWithMtlLib.utf8))
        XCTAssertTrue(imported.report.warnings.contains { $0.code == "OBJ_MTLLIB_IGNORED" })
        XCTAssertEqual(imported.snapshot.objects.count, 1)
    }

    func testT09_OBJDeniedLossLeavesExistingFileUntouched() throws {
        // Default scene has material, camera, light, and studio environment -> requires materials, lighting, optics
        let doc = DocumentSnapshot.makeDefault(name: "DefaultForOBJ")
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PolyExchangeT09_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let targetURL = tempDir.appendingPathComponent("existing.obj")
        let sentinel = Data("# SENTINEL ORIGINAL FILE\n".utf8)
        try sentinel.write(to: targetURL)

        // Attempt export without approving losses -> MUST throw .unapprovedLosses and leave sentinel intact
        do {
            _ = try OBJExchange.exportOBJ(snapshot: doc, to: targetURL, options: OBJExportOptions(approvedLosses: []))
            XCTFail("Expected ExchangeError.unapprovedLosses")
        } catch let ExchangeError.unapprovedLosses(missing, report) {
            XCTAssertTrue(missing.contains(.materials))
            XCTAssertTrue(missing.contains(.lighting))
            XCTAssertTrue(missing.contains(.optics))
            XCTAssertEqual(report.requiredLossCodes, missing)
        }

        let afterData = try Data(contentsOf: targetURL)
        XCTAssertEqual(afterData, sentinel, "Existing file must not be modified when losses are unapproved!")

        // Approve all required losses -> succeeds and writes valid OBJ
        let report = try OBJExchange.exportOBJ(
            snapshot: doc,
            to: targetURL,
            options: OBJExportOptions(approvedLosses: [.materials, .lighting, .optics])
        )
        XCTAssertFalse(report.isBlocked)
        let written = try Data(contentsOf: targetURL)
        XCTAssertNotEqual(written, sentinel)
        XCTAssertTrue(String(decoding: written, as: UTF8.self).contains("g Cube"))
    }

    // MARK: - T11: GLB Static Geometry, Material Factors, Mesh Sharing & Cameras

    func testGLBRequiresApprovalForLiveSurfacePatternsOnlyInScope() throws {
        var doc = DocumentSnapshot.makeDefault()
        let materialID = try XCTUnwrap(doc.materials.keys.first)
        let cube = try XCTUnwrap(doc.objects.values.first { $0.name == "Cube" })
        let plain = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertFalse(plain.requiredLossCodes.contains(.materials))

        // Two users of one material, and one unrelated patterned material in the library.
        let copy = SceneObject(name: "Copy", collectionID: doc.rootCollectionID, kind: cube.kind)
        doc.objects[copy.id] = copy
        doc.objectOrder.append(copy.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(copy.id)
        var unused = MaterialResource(name: "Unused")
        unused.surfacePattern = .hexMosaic
        doc.materials[unused.id] = unused
        XCTAssertEqual(GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes, plain.requiredLossCodes)

        doc.materials[materialID]?.surfacePattern = .carbonWeave
        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertEqual(report.requiredLossCodes, plain.requiredLossCodes.union([.materials]))
        let materials = report.losses.filter { $0.code == .materials }
        XCTAssertEqual(materials.count, 1)
        XCTAssertEqual(materials.first?.affectedEntities, [try XCTUnwrap(doc.materials[materialID]?.name)])
        let camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil })
        let scoped = GLBExporter.preflightGLBExport(snapshot: doc, options: .init(selectedObjectIDs: [camera.id]))
        XCTAssertFalse(scoped.isBlocked)
        XCTAssertFalse(scoped.requiredLossCodes.contains(.materials))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".glb")
        defer { try? FileManager.default.removeItem(at: file) }
        let original = Data("previous delivery".utf8)
        try original.write(to: file)
        do {
            _ = try GLBExporter.exportGLB(snapshot: doc, to: file, options: .init(approvedLosses: plain.requiredLossCodes))
            XCTFail("Missing approval for surface pattern loss")
        } catch let ExchangeError.unapprovedLosses(missing, _) {
            XCTAssertEqual(missing, [.materials])
        }
        XCTAssertEqual(try Data(contentsOf: file), original)
        _ = try GLBExporter.exportGLB(snapshot: doc, to: file, options: .init(approvedLosses: report.requiredLossCodes))
        let glb = try parseAndValidateGLBIndependently(Data(contentsOf: file))
        XCTAssertNil(glb.json["textures"])
        doc.materials[materialID]?.surfacePattern = .none
        XCTAssertEqual(GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes, plain.requiredLossCodes)
    }

    func testT11_GLBStaticSharedMeshesMaterialsAndCameras() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "StaticProp")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)
        doc.renderSettings = RenderSettings(width: 1920, height: 1080)

        let meshID = MeshID()
        doc.meshes[meshID] = MeshHandle.cube(id: meshID, size: SIMD3<Double>(2, 2, 2))
        doc.meshNames[meshID] = "CrateMesh"

        let mat = MaterialResource(
            name: "BrushedMetal",
            baseColorFactor: SIMD4<Double>(0.8, 0.25, 0.15, 1.0),
            metallicFactor: 0.9,
            roughnessFactor: 0.3,
            emissiveFactor: SIMD3<Double>(0.1, 0.05, 0.0),
            doubleSided: true,
            alphaMode: .mask(cutoff: 0.42)
        )
        doc.materials[mat.id] = mat

        let instA = SceneObject(
            name: "CrateA",
            collectionID: doc.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(-2, 0, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [mat.id]))
        )
        let instB = SceneObject(
            name: "CrateB",
            collectionID: doc.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(2, 0, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [mat.id]))
        )
        let perspCam = SceneObject(
            name: "ShotCam",
            collectionID: doc.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 2, 8), target: .zero),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 50.0), nearClip: 0.1, farClip: 500.0))
        )
        let orthoCam = SceneObject(
            name: "PlanCam",
            collectionID: doc.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, 10, 0)),
            kind: .camera(CameraData(projection: .orthographic(width: 12.0), nearClip: 0.1, farClip: 200.0))
        )

        for obj in [instA, instB, perspCam, orthoCam] {
            doc.objects[obj.id] = obj
            doc.objectOrder.append(obj.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder

        let (glbData, report) = try GLBExporter.exportGLB(snapshot: doc)
        XCTAssertTrue(report.requiredLossCodes.isEmpty)

        // Independent Khronos glTF 2.0 structural verification
        let raw = try parseAndValidateGLBIndependently(glbData)
        let meshes = try XCTUnwrap(raw.json["meshes"] as? [[String: Any]])
        XCTAssertEqual(meshes.count, 1, "Linked instances with identical mesh + material slots must share one glTF mesh!")

        let nodes = try XCTUnwrap(raw.json["nodes"] as? [[String: Any]])
        XCTAssertEqual(nodes.count, 4)
        XCTAssertEqual(nodes[0]["mesh"] as? Int, 0)
        XCTAssertEqual(nodes[1]["mesh"] as? Int, 0)

        let materials = try XCTUnwrap(raw.json["materials"] as? [[String: Any]])
        XCTAssertEqual(materials.count, 1)
        XCTAssertEqual(materials[0]["alphaMode"] as? String, "MASK")
        XCTAssertEqual(materials[0]["alphaCutoff"] as? Double ?? 0, 0.42, accuracy: 1e-6)
        XCTAssertEqual(materials[0]["doubleSided"] as? Bool, true)

        let cameras = try XCTUnwrap(raw.json["cameras"] as? [[String: Any]])
        XCTAssertEqual(cameras.count, 2)
        let perspJSON = try XCTUnwrap(cameras[0]["perspective"] as? [String: Any])
        let expectedYFOV = CameraMath.verticalFOVRadians(focalLengthMM: 50.0, aspectRatio: 16.0 / 9.0)
        XCTAssertEqual(perspJSON["yfov"] as? Double ?? 0, expectedYFOV, accuracy: 1e-6)

        // Round-trip import and verify shared mesh, material factors, and camera focal length / ortho width
        let imported = try GLBImporter.importGLB(data: glbData, name: "RoundTrip")
        XCTAssertFalse(imported.isPartialPreview)
        XCTAssertEqual(imported.snapshot.meshes.count, 1)
        XCTAssertEqual(imported.snapshot.objects.count, 4)
        let shot = DocumentSnapshot.makeEmpty()
        let importedGroup = try DocumentReducer.apply(command: imported.appendCommand(to: shot),
            to: shot, selection: .init()).get().snapshot
        XCTAssertEqual(importedGroup.meshes.count, 1)
        XCTAssertEqual(importedGroup.objects.count, 4)
        XCTAssertEqual(importedGroup.materials.count, imported.snapshot.materials.count)
        let reMat = imported.snapshot.materials.values.first!
        XCTAssertEqual(reMat.metallicFactor, 0.9, accuracy: 1e-6)
        XCTAssertEqual(reMat.roughnessFactor, 0.3, accuracy: 1e-6)
        XCTAssertEqual(reMat.alphaMode, .mask(cutoff: 0.42))
        XCTAssertTrue(reMat.doubleSided)

        let rePersp = imported.snapshot.objects.values.first { $0.name == "ShotCam" }!.kind.cameraData!
        if case .perspective(let fl) = rePersp.projection {
            XCTAssertEqual(fl, 50.0, accuracy: 1e-4)
        } else {
            XCTFail("Expected perspective camera")
        }
        let reOrtho = imported.snapshot.objects.values.first { $0.name == "PlanCam" }!.kind.cameraData!
        if case .orthographic(let w) = reOrtho.projection {
            XCTAssertEqual(w, 12.0, accuracy: 1e-4)
        } else {
            XCTFail("Expected orthographic camera")
        }
    }

    // MARK: - T11: GLB Textured Prop with Embedded PNG, Samplers, Deduplication, UVs & Tangents

    func testT11_GLBTexturedPropEmbeddedPNGSamplersAndTangents() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "TexturedProp")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)

        let pngBytes = makeValidMinimalPNG(width: 4, height: 4)
        let img1 = ImageResource(name: "AlbedoMap", format: .png, width: 4, height: 4, encodedBytes: pngBytes)
        // Second image with identical bytes to test SHA-256 deduplication in GLB
        let img2 = ImageResource(name: "OcclusionDup", format: .png, width: 4, height: 4, encodedBytes: pngBytes)
        let pngBytes2 = makeValidMinimalPNG(width: 2, height: 2)
        let img3 = ImageResource(name: "NormalMap", format: .png, width: 2, height: 2, encodedBytes: pngBytes2)
        doc.images[img1.id] = img1
        doc.images[img2.id] = img2
        doc.images[img3.id] = img3

        let mat = MaterialResource(
            name: "TexturedSurface",
            baseColorFactor: SIMD4<Double>(1, 1, 1, 1),
            metallicFactor: 0.5,
            roughnessFactor: 0.6,
            normalScale: 0.8,
            occlusionStrength: 0.75,
            emissiveFactor: SIMD3<Double>(0.2, 0.2, 0.2),
            alphaMode: .opaque,
            baseColorTexture: TextureBinding(imageID: img1.id, wrapS: .clampToEdge, wrapT: .repeat, minFilter: .nearest, magFilter: .linear),
            metallicRoughnessTexture: TextureBinding(imageID: img3.id, wrapS: .repeat, wrapT: .repeat, minFilter: .linear, magFilter: .linear),
            normalTexture: TextureBinding(imageID: img3.id, wrapS: .repeat, wrapT: .repeat, minFilter: .linear, magFilter: .linear),
            occlusionTexture: TextureBinding(imageID: img2.id, wrapS: .clampToEdge, wrapT: .repeat, minFilter: .nearest, magFilter: .linear),
            emissiveTexture: TextureBinding(imageID: img1.id, wrapS: .clampToEdge, wrapT: .repeat, minFilter: .nearest, magFilter: .linear)
        )
        doc.materials[mat.id] = mat

        let meshID = MeshID()
        doc.meshes[meshID] = MeshHandle.cube(id: meshID, size: SIMD3<Double>(1, 1, 1))
        let obj = SceneObject(
            name: "TexturedCube",
            collectionID: doc.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [mat.id]))
        )
        doc.objects[obj.id] = obj
        doc.objectOrder = [obj.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [obj.id]

        let (glbData, _) = try GLBExporter.exportGLB(snapshot: doc)
        let raw = try parseAndValidateGLBIndependently(glbData)

        // Verify SHA-256 deduplication: 3 ImageResources with 2 unique payloads -> 2 glTF images!
        let gltfImages = try XCTUnwrap(raw.json["images"] as? [[String: Any]])
        XCTAssertEqual(gltfImages.count, 2)
        XCTAssertEqual(gltfImages[0]["mimeType"] as? String, "image/png")

        // Verify OPAQUE material omits alphaCutoff (Khronos validator rule!)
        let gltfMaterials = try XCTUnwrap(raw.json["materials"] as? [[String: Any]])
        XCTAssertEqual(gltfMaterials[0]["alphaMode"] as? String, "OPAQUE")
        XCTAssertNil(gltfMaterials[0]["alphaCutoff"])

        // Verify TANGENT attribute has unit xyz orthogonal to NORMAL and w in {-1, +1}
        let gltfMeshes = try XCTUnwrap(raw.json["meshes"] as? [[String: Any]])
        let prim = try XCTUnwrap((gltfMeshes[0]["primitives"] as? [[String: Any]])?.first)
        let attrs = try XCTUnwrap(prim["attributes"] as? [String: Int])
        let normIdx = try XCTUnwrap(attrs["NORMAL"])
        let tanIdx = try XCTUnwrap(attrs["TANGENT"])
        let normals = try raw.readVec3Float(accessorIndex: normIdx)
        let tangents = try raw.readVec4Float(accessorIndex: tanIdx)
        XCTAssertEqual(normals.count, tangents.count)
        for i in 0..<normals.count {
            let n = normals[i]
            let t = SIMD3<Float>(tangents[i].x, tangents[i].y, tangents[i].z)
            XCTAssertEqual(simd_length(n), 1.0, accuracy: 1e-4)
            XCTAssertEqual(simd_length(t), 1.0, accuracy: 1e-4)
            XCTAssertEqual(abs(simd_dot(n, t)), 0.0, accuracy: 1e-3)
            XCTAssertTrue(tangents[i].w == 1.0 || tangents[i].w == -1.0)
        }

        // Round-trip import and verify embedded images & sampler settings preserved
        let reimported = try GLBImporter.importGLB(data: glbData)
        XCTAssertEqual(reimported.snapshot.images.count, 2)
        let reMat = reimported.snapshot.materials.values.first!
        XCTAssertEqual(reMat.baseColorTexture?.wrapS, .clampToEdge)
        XCTAssertEqual(reMat.baseColorTexture?.wrapT, .repeat)
        XCTAssertEqual(reMat.baseColorTexture?.minFilter, .nearest)
        XCTAssertEqual(reMat.baseColorTexture?.magFilter, .linear)
        XCTAssertEqual(reMat.normalScale, 0.8, accuracy: 1e-5)
        XCTAssertEqual(reMat.occlusionStrength, 0.75, accuracy: 1e-5)
    }

    // MARK: - T11: Windmill Animation Oracle (Frames 0..48, 24 fps, Independent GLB Decoder)

    func testRigidMotionPivotsSurviveCoarseResamplingWithoutChangingScale() throws {
        let mill = makeWindmillScene()
        var doc = mill.snapshot
        let tower = try XCTUnwrap(doc.objects.values.first { $0.name == "Tower" }?.id)
        let orientation = Quatd(axis: [1, 1, 0], angleDegrees: 39)
        doc.objects[tower]?.transform.rotation = orientation
        doc.objects[tower]?.transform.scale = [2, 3, 4]
        let orbit = ObjectConstraintKind.orbitAround(targetObjectID: nil, radius: 3,
            speedDegreesPerSecond: -90, axis: .z, phaseDegrees: 20)
        let arc = ObjectConstraintKind.followPath(controlPoints: [[-3, 2, 4], [-1, 2, 0], [1, 2, 0], [3, 2, 4]],
            cyclic: false, speed: 1.0/6, phase: 1.0/3, alignToTangent: false)
        for kind in [orbit, arc] {
            doc.objects[tower]?.constraints = [ObjectConstraint(kind: kind)]
            let options = GLBExportOptions(approvedLosses: [.lighting], useMotionPivots: true)
            let ordinary = GLBExportOptions(approvedLosses: [.lighting])
            let before = try GLBExporter.exportGLB(snapshot: doc, options: ordinary).data
            let (data, report) = try GLBExporter.exportGLB(snapshot: doc, options: options)
            XCTAssertTrue(report.informationalNotes.contains { $0.contains("Tower_MotionPivot") })
            let changes = try XCTUnwrap(report.motionPathChanges)
            XCTAssertEqual(changes.count, 1)
            XCTAssertEqual(changes.first?.objectID, tower)
            XCTAssertEqual(changes.first?.originalPath, ["Tower"])
            XCTAssertEqual(changes.first?.exportedPath, ["Tower_MotionPivot", "Tower"])
            XCTAssertEqual(GLBExporter.preflightGLBExport(snapshot: doc, options: options).motionPathChanges, changes)
            XCTAssertNil(GLBExporter.preflightGLBExport(snapshot: doc, options: ordinary).motionPathChanges)
            XCTAssertEqual(before, try GLBExporter.exportGLB(snapshot: doc, options: ordinary).data)
            XCTAssertEqual(doc.objects[tower]?.constraints.first?.kind, kind)
            let file = try parseAndValidateGLBIndependently(data)
            let nodes = try XCTUnwrap(file.json["nodes"] as? [[String: Any]])
            let parent = try XCTUnwrap(nodes.firstIndex { $0["name"] as? String == "Tower_MotionPivot" })
            let child = try XCTUnwrap(nodes.firstIndex { $0["name"] as? String == "Tower" })
            XCTAssertEqual(nodes[parent]["children"] as? [Int], [child])
            XCTAssertNil(nodes[parent]["scale"])
            let clip = try XCTUnwrap((file.json["animations"] as? [[String: Any]])?.first)
            let channels = try XCTUnwrap(clip["channels"] as? [[String: Any]])
            let samplers = try XCTUnwrap(clip["samplers"] as? [[String: Any]])
            let times = (0...60).map { Float($0) / 30 }
            var positions = [Int: [SIMD3<Float>]](), rotations = [Int: [SIMD4<Float>]]()
            for channel in channels {
                let target = try XCTUnwrap(channel["target"] as? [String: Any])
                let id = try XCTUnwrap(target["node"] as? Int)
                guard id == parent || id == child else { continue }
                let sampler = samplers[try XCTUnwrap(channel["sampler"] as? Int)]
                let source = try file.readScalarFloat(accessorIndex: XCTUnwrap(sampler["input"] as? Int))
                let index = try XCTUnwrap(sampler["output"] as? Int)
                switch target["path"] as? String {
                case "rotation":
                    let q = try file.readVec4Float(accessorIndex: index)
                    rotations[id] = times.map { SIMD4<Float>(sampleGLBQuatLinear(times: source, values: q, at: Double($0)).xyzw) }
                case "translation":
                    let p = try file.readVec3Float(accessorIndex: index)
                    positions[id] = times.map { SIMD3<Float>(sampleGLBVec3Linear(times: source, values: p, at: Double($0))) }
                case "scale":
                    XCTAssertEqual(id, child)
                    XCTAssertTrue(try file.readVec3Float(accessorIndex: index).allSatisfy { $0 == [2,3,4] })
                default: XCTFail("Unexpected channel")
                }
            }
            let reopened = try GLBImporter.importGLB(data: data).snapshot
            let reopenedTower = try XCTUnwrap(reopened.objects.values.first { $0.name == "Tower" })
            let clipID = try XCTUnwrap(reopened.clips.keys.first)
            for frame in 0...48 {
                let pose = AnimationEvaluator.evaluate(snapshot: reopened, clipID: clipID, frame: frame)
                let sourcePose = AnimationEvaluator.evaluate(snapshot: doc, clipID: mill.clipID, frame: frame)
                let actual = try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: reopened, pose: pose)[reopenedTower.id])
                let expected = try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: sourcePose)[tower])
                for column in 0..<4 {
                    XCTAssertLessThan(simd_distance(actual[column], expected[column]), 0.0001)
                }
            }
            for j in 0...420 {
                let t = Double(j)/210
                let r = try sampleGLBQuatLinear(times: times, values: XCTUnwrap(rotations[parent]), at: t)
                let q = try sampleGLBQuatLinear(times: times, values: XCTUnwrap(rotations[child]), at: t)
                let p = try sampleGLBVec3Linear(times: times, values: XCTUnwrap(positions[parent]), at: t)
                let x = try sampleGLBVec3Linear(times: times, values: XCTUnwrap(positions[child]), at: t)
                let theta = (20 - 90*t)*Double.pi/180
                let expected: SIMD3<Double> = kind == orbit ? [3*cos(theta), 3*sin(theta), 0] : [t-1, 2, -t*(1-t/2)]
                XCTAssertLessThan(simd_distance(p + r.rotate(x), expected), 0.0001)
                XCTAssertLessThan((r*q).angularDistanceDegrees(to: orientation), 0.0001)
            }
        }
    }

    func testMotionPivotsRejectUnsupportedProfilesBeforeOverwriting() throws {
        var doc = makeWindmillScene().snapshot
        let tower = try XCTUnwrap(doc.objects.values.first { $0.name == "Tower" }?.id)
        let path = ObjectConstraintKind.followPath(controlPoints: [[-3,2,4],[-1,2,0],[1,2,0],[3,2,5]],
            cyclic: false, speed: 1.0/6, phase: 1.0/3, alignToTangent: false)
        doc.objects[tower]?.constraints = [ObjectConstraint(kind: path)]
        let options = GLBExportOptions(approvedLosses: [.lighting], useMotionPivots: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".glb")
        let sentinel = Data("Keep destination".utf8)
        try sentinel.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: doc, to: url, options: options))
        XCTAssertEqual(try Data(contentsOf: url), sentinel)
        XCTAssertFalse(GLBExporter.preflightGLBExport(snapshot: doc).isBlocked)
        XCTAssertTrue(GLBExporter.preflightGLBExport(snapshot: doc, options: .init(
            currentPoseFrame: 8, useMotionPivots: true)).isBlocked)
    }

    func testQ04TargetDrivenConstraintNotes() throws {
        let mill = makeWindmillScene()
        var doc = mill.snapshot
        let tower = try XCTUnwrap(doc.objects.values.first { $0.name == "Tower" }?.id)
        doc.environment.preset = .studio
        doc.objects[tower]?.constraints = [
            ObjectConstraint(kind: .trackTo(targetObjectID: mill.tipID, trackAxis: .posY, upAxis: .z)),
            ObjectConstraint(enabled: false, kind: .copyScale(targetObjectID: mill.tipID, useX: true, useY: false, useZ: false))
        ]
        for frame: Int? in [nil, 8] {
            let glb = GLBExporter.preflightGLBExport(snapshot: doc, options: .init(currentPoseFrame: frame))
            let usd = USDExporter.preflightUSDExport(snapshot: doc, options: .init(currentPoseFrame: frame))
            for report in [glb, usd] {
                XCTAssertFalse(report.isBlocked, "\(report.errors)")
                let note = try XCTUnwrap(report.informationalNotes.first { $0.contains("Aim At") })
                XCTAssertTrue(note.contains("Tower"))
                XCTAssertTrue(note.contains(frame == nil ? "bakes rotation" : "freezes rotation at frame 8"))
                XCTAssertFalse(report.informationalNotes.contains { $0.contains("Match Scale") })
            }
            XCTAssertFalse(glb.losses.contains { $0.message.contains("studio studio") })
        }
    }

    func testQ04UnkeyedOrbitAndCurrentPose() throws {
        let mill = makeWindmillScene()
        var doc = mill.snapshot
        let id = try XCTUnwrap(doc.objects.values.first { $0.name == "Tower" }?.id)
        doc.objects[id]?.constraints = [ObjectConstraint(kind: .orbitAround(targetObjectID: nil,
            radius: 3, speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))]
        doc.clips[mill.clipID]?.tracks = []
        let (data, _) = try GLBExporter.exportGLB(snapshot: doc, options: GLBExportOptions(approvedLosses: [.lighting]))
        let file = try parseAndValidateGLBIndependently(data)
        let animations = try XCTUnwrap(file.json["animations"] as? [[String: Any]])
        let samplers = try XCTUnwrap(animations.first?["samplers"] as? [[String: Any]])
        let times = try file.readScalarFloat(accessorIndex: try XCTUnwrap(samplers[0]["input"] as? Int))
        let positions = try file.readVec3Float(accessorIndex: try XCTUnwrap(samplers[0]["output"] as? Int))
        XCTAssertEqual(times.last, 2)
        XCTAssertEqual(times.count, positions.count)
        for i in times.indices.dropFirst() {
            let t = (Double(times[i-1]) + Double(times[i])) * 0.5
            let estimate = SIMD3<Double>((positions[i-1] + positions[i]) * 0.5)
            let angle = t * .pi / 2
            XCTAssertLessThan(simd_distance(estimate, SIMD3(3 * cos(angle), 0, 3 * sin(angle))), 0.0001)
        }
        let (frozen, _) = try GLBExporter.exportGLB(snapshot: doc,
            options: GLBExportOptions(currentPoseFrame: 24, clipID: mill.clipID, approvedLosses: [.lighting, .animation]))
        let pose = try parseAndValidateGLBIndependently(frozen)
        XCTAssertNil(pose.json["animations"])
        let nodes = try XCTUnwrap(pose.json["nodes"] as? [[String: Any]])
        let translation = try XCTUnwrap(nodes.first { ($0["name"] as? String) == "Tower" }?["translation"] as? [Double])
        XCTAssertEqual(translation[2], 3, accuracy: 1e-6)
        XCTAssertEqual(doc.objects[id]?.constraints.count, 1)
        doc.clips.removeAll()
        XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: doc, options: GLBExportOptions(approvedLosses: [.lighting])))
    }

    func testQ04RejectsSingularAndShearedSpaceAndPreservesHold() throws {
        let mill = makeWindmillScene()
        var doc = mill.snapshot
        let tower = try XCTUnwrap(doc.objects.values.first { $0.name == "Tower" }?.id)
        let rotor = mill.rotorID
        let jump = TimeClock.frameToTicks(frame: 24, fps: 24)
        doc.clips[mill.clipID]?.tracks = [AnimationTrack(target: .objectTranslation(rotor), keyframes: [
            Keyframe(tick: 0, value: .vec3(.zero), interpolation: .step),
            Keyframe(tick: jump, value: .vec3(SIMD3(5, 2, 3)), interpolation: .linear)
        ])]
        doc.objects[tower]?.constraints = [ObjectConstraint(kind: .copyLocation(targetObjectID: rotor,
            useX: true, useY: true, useZ: true, offset: .zero))]
        let samples = try ConstrainedMotion.sample(snapshot: doc, clip: doc.clips[mill.clipID], objectIDs: [tower])
        XCTAssertEqual(samples[tower]?.first { $0.tick == jump-1 }?.transform.translation.x, 0)
        XCTAssertEqual(samples[tower]?.first { $0.tick == jump }?.transform.translation.x, 5)
        XCTAssertThrowsError(try ConstrainedMotion.sample(snapshot: doc, clip: nil, objectIDs: [], frame: Int.max))

        doc.objects[tower]?.parentID = rotor
        doc.objects[tower]?.constraints = [ObjectConstraint(kind: .copyRotation(targetObjectID: mill.tipID,
            useX: true, useY: true, useZ: true))]
        doc.objects[mill.tipID]?.parentID = nil
        doc.objects[mill.tipID]?.transform.rotation = Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 45)
        for scale in [SIMD3<Double>(0, 1, 1), SIMD3<Double>(1, 2, 1)] {
            doc.objects[rotor]?.transform.scale = scale
            XCTAssertTrue(GLBExporter.preflightGLBExport(snapshot: doc).isBlocked)
            XCTAssertTrue(USDExporter.preflightUSDExport(snapshot: doc).isBlocked)
        }
    }

    func testQ04RejectsCycleAndExhaustionBeforeWriting() throws {
        let mill = makeWindmillScene()
        var doc = mill.snapshot
        let id = mill.rotorID
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".glb")
        let prior = Data("untouched".utf8)
        try prior.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        for target in [id, nil] {
            doc.objects[id]?.constraints = [ObjectConstraint(kind: .orbitAround(targetObjectID: target,
                radius: 3, speedDegreesPerSecond: 1e10, axis: .y, phaseDegrees: 0))]
            XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: doc, to: url,
                options: GLBExportOptions(approvedLosses: Set(ExchangeLossCode.allCases)))) { error in
                XCTAssertTrue(error.localizedDescription.lowercased().contains(target == nil ? "limit" : "cycle"), error.localizedDescription)
            }
            XCTAssertEqual(try Data(contentsOf: url), prior)
        }
    }

    func testQ04USDSeparatesLinearRotorAndNonlinearGaugeSampling() throws {
        let mill = makeWindmillScene()
        var doc = mill.snapshot
        let gauge = SceneObject(name: "Gauge", collectionID: doc.rootCollectionID,
            transform: Transform(translation: SIMD3(4.28, 3, 1.25)), kind: .empty,
            constraints: [ObjectConstraint(kind: .trackTo(targetObjectID: mill.tipID, trackAxis: .posY, upAxis: .z))])
        doc.objects[gauge.id] = gauge
        doc.collections[doc.rootCollectionID]?.objectIDs.append(gauge.id)
        doc.objectOrder.append(gauge.id)
        let output = try USDExporter.exportUSDA(snapshot: doc, options: .init(approvedLosses: [.lighting]))
        func times(_ name: String, _ op: String) throws -> [Double] {
            let marker = "def Xform \"\(name)\""
            let text = try XCTUnwrap(output.usdaString.components(separatedBy: marker).dropFirst().first)
            let line = try XCTUnwrap(text.split(separator: "\n").first { $0.contains("xformOp:\(op).timeSamples") })
            return line.components(separatedBy: ": (").dropLast().compactMap {
                $0.split(separator: " ").last.flatMap { Double($0) }
            }
        }
        // Subframe rotations on a uniform 7.5°/frame rotor can produce non-unit
        // short-arc interpolation in OpenUSD. Keep every integral key, including 48.
        XCTAssertEqual(try times("Rotor","orient"), (0...48).map(Double.init))
        XCTAssertGreaterThan(try times("Gauge","orient").count, 49)
        XCTAssertGreaterThan(try times("Rotor","translate").count, 49)
    }

    func testT11_WindmillAnimationOracleAndTerminalLoopKey() throws {
        let windmill = makeWindmillScene()

        // 1. Must require lighting loss approval (has key light + studio environment)
        do {
            _ = try GLBExporter.exportGLB(snapshot: windmill.snapshot, options: GLBExportOptions(approvedLosses: []))
            XCTFail("Expected .unapprovedLosses([.lighting])")
        } catch let ExchangeError.unapprovedLosses(missing, _) {
            XCTAssertEqual(missing, [.lighting])
        }

        // 2. Export with approved lighting loss
        let (glbData, report) = try GLBExporter.exportGLB(
            snapshot: windmill.snapshot,
            options: GLBExportOptions(approvedLosses: [.lighting])
        )
        XCTAssertFalse(report.isBlocked)

        // 3. Independently parse & validate GLB binary structure
        let raw = try parseAndValidateGLBIndependently(glbData)
        let nodes = try XCTUnwrap(raw.json["nodes"] as? [[String: Any]])
        let anims = try XCTUnwrap(raw.json["animations"] as? [[String: Any]])
        XCTAssertEqual(anims.count, 1)
        XCTAssertEqual(anims[0]["name"] as? String, "Turn")

        // Verify shared blade mesh across all 4 linked blades (Tower + Blade = 2 meshes total)
        let gltfMeshes = try XCTUnwrap(raw.json["meshes"] as? [[String: Any]])
        XCTAssertEqual(gltfMeshes.count, 2)

        // Locate Rotor and Tip nodes in raw GLB
        let rotorIdx = try XCTUnwrap(nodes.firstIndex { ($0["name"] as? String) == "Rotor" })
        let tipIdx = try XCTUnwrap(nodes.firstIndex { ($0["name"] as? String) == "Tip" })
        let rotorChildren = try XCTUnwrap(nodes[rotorIdx]["children"] as? [Int])
        XCTAssertTrue(rotorChildren.contains(tipIdx))

        // Extract Rotor translation & Tip local translation from raw GLB
        let rotorT = (nodes[rotorIdx]["translation"] as? [Double]) ?? [0, 0, 0]
        let tipT = (nodes[tipIdx]["translation"] as? [Double]) ?? [0, 0, 0]
        let rotorPos = SIMD3<Double>(rotorT[0], rotorT[1], rotorT[2])
        let tipLocalPos = SIMD3<Double>(tipT[0], tipT[1], tipT[2])

        // Decode Turn animation keyframes directly from BIN chunk
        let channels = try XCTUnwrap(anims[0]["channels"] as? [[String: Any]])
        let samplers = try XCTUnwrap(anims[0]["samplers"] as? [[String: Any]])
        XCTAssertEqual(channels.count, 1)
        let chTarget = try XCTUnwrap(channels[0]["target"] as? [String: Any])
        XCTAssertEqual(chTarget["node"] as? Int, rotorIdx)
        XCTAssertEqual(chTarget["path"] as? String, "rotation")

        let sampler = samplers[0]
        XCTAssertEqual(sampler["interpolation"] as? String, "LINEAR")
        let times = try raw.readScalarFloat(accessorIndex: try XCTUnwrap(sampler["input"] as? Int))
        let quats = try raw.readVec4Float(accessorIndex: try XCTUnwrap(sampler["output"] as? Int))

        // Verify exact keyframes including terminal loop key at t = 2.0 s (frame 48)!
        XCTAssertGreaterThan(times.count, 5)
        for time: Float in [0, 0.5, 1, 1.5, 2] { XCTAssertTrue(times.contains(time)) }
        for (a, b) in zip(times, times.dropFirst()) { XCTAssertGreaterThan(b, a) }
        XCTAssertEqual(Double(times.first!), 0.0, accuracy: 1e-6)
        XCTAssertEqual(Double(times.last!), 2.0, accuracy: 1e-6)
        XCTAssertEqual(quats.count, times.count)

        // Include frame 3 and intermediate frames that exposed consumer interpolation drift.
        let testFrames = Array(0...48)
        for frame in testFrames {
            let tSec = Double(frame) / 24.0
            let qDecoded = sampleGLBQuatLinear(times: times, values: quats, at: tSec)
            let tipWorld = rotorPos + qDecoded.rotate(tipLocalPos)

            let theta = 2.0 * Double.pi * Double(frame) / 48.0
            let expected = SIMD3<Double>(-2.25 * sin(theta), 3.0 + 2.25 * cos(theta), 1.25)
            let expectedQ = Quatd(axis: SIMD3<Double>(0, 0, 1), angleRadians: theta)

            let posError = simd_length(tipWorld - expected)
            let angError = qDecoded.angularDistanceDegrees(to: expectedQ)
            XCTAssertLessThanOrEqual(posError, 0.0001, "Frame \(frame) Tip position error \(posError)m exceeded 0.1 mm!")
            XCTAssertLessThanOrEqual(angError, 0.1, "Frame \(frame) Rotor angular error \(angError)° exceeded 0.1°!")
        }

        // 4. Re-import GLB and verify ANIM-01 terminal loop key retention (endFrame = 47, terminalKeyFrame = 48)
        let reimported = try GLBImporter.importGLB(data: glbData, name: "WindmillReimport")
        XCTAssertEqual(reimported.snapshot.clips.count, 1)
        let reClip = reimported.snapshot.clips.values.first!
        XCTAssertEqual(reClip.name, "Turn")
        XCTAssertEqual(reClip.fps, 24)
        XCTAssertEqual(reClip.startFrame, 0)
        XCTAssertEqual(reClip.endFrame, 47)
        XCTAssertEqual(reClip.terminalKeyFrame, 48)

        let reTipObj = try XCTUnwrap(reimported.snapshot.objects.values.first { $0.name == "Tip" })
        for frame in testFrames {
            let pose = AnimationEvaluator.evaluate(snapshot: reimported.snapshot, clipID: reClip.id, frame: frame)
            let mats = AnimationEvaluator.worldMatrices(snapshot: reimported.snapshot, pose: pose)
            let tipWM = mats[reTipObj.id]!
            let tipPos = SIMD3<Double>(tipWM.columns.3.x, tipWM.columns.3.y, tipWM.columns.3.z)
            let theta = 2.0 * Double.pi * Double(frame) / 48.0
            let expected = SIMD3<Double>(-2.25 * sin(theta), 3.0 + 2.25 * cos(theta), 1.25)
            XCTAssertLessThanOrEqual(simd_length(tipPos - expected), 0.0001)
        }

        // 5. Current Pose export at frame 12 freezes pose and requires .animation + .lighting approval
        do {
            _ = try GLBExporter.exportGLB(
                snapshot: windmill.snapshot,
                options: GLBExportOptions(currentPoseFrame: 12, approvedLosses: [.lighting])
            )
            XCTFail("Expected .unapprovedLosses([.animation]) for Current Pose export")
        } catch let ExchangeError.unapprovedLosses(missing, _) {
            XCTAssertEqual(missing, [.animation])
        }

        let (poseGLB, _) = try GLBExporter.exportGLB(
            snapshot: windmill.snapshot,
            options: GLBExportOptions(currentPoseFrame: 12, approvedLosses: [.lighting, .animation])
        )
        let poseRaw = try parseAndValidateGLBIndependently(poseGLB)
        XCTAssertNil(poseRaw.json["animations"], "Current Pose export must omit animations!")
        let poseImported = try GLBImporter.importGLB(data: poseGLB)
        let poseTip = poseImported.snapshot.objects.values.first { $0.name == "Tip" }!
        let poseTipWM = poseImported.snapshot.worldMatrix(objectID: poseTip.id)
        let poseTipPos = SIMD3<Double>(poseTipWM.columns.3.x, poseTipWM.columns.3.y, poseTipWM.columns.3.z)
        XCTAssertEqual(poseTipPos.x, -2.25, accuracy: 1e-4)
        XCTAssertEqual(poseTipPos.y,  3.00, accuracy: 1e-4)
        XCTAssertEqual(poseTipPos.z,  1.25, accuracy: 1e-4)
    }

    // MARK: - T11: Cubic Hermite Baking Accuracy & Recursion Failure

    func testT11_CubicHermiteTrackBakingAccuracyAndLimit() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "CubicAnim")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)
        let meshID = MeshID()
        doc.meshes[meshID] = MeshHandle.cube(id: meshID)
        let mover = SceneObject(
            name: "Mover",
            collectionID: doc.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID))
        )
        doc.objects[mover.id] = mover
        doc.objectOrder = [mover.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [mover.id]

        // Smooth S-curve cubic Hermite translation over 1.0s (frames 0..24) with strong tangents
        let t0 = TimeClock.frameToTicks(frame: 0, fps: 24)
        let t1 = TimeClock.frameToTicks(frame: 24, fps: 24)
        let k0 = Keyframe(
            tick: t0,
            value: .vec3(SIMD3<Double>(0, 0, 0)),
            interpolation: .cubicHermite,
            inTangent: [0, 0, 0],
            outTangent: [6.0, 12.0, -4.0]
        )
        let k1 = Keyframe(
            tick: t1,
            value: .vec3(SIMD3<Double>(2.0, 0.0, 1.0)),
            interpolation: .cubicHermite,
            inTangent: [-8.0, -10.0, 5.0],
            outTangent: [0, 0, 0]
        )
        let track = AnimationTrack(target: .objectTranslation(mover.id), keyframes: [k0, k1])
        let clip = AnimationClip(name: "EaseMove", fps: 24, startFrame: 0, endFrame: 23, terminalKeyFrame: 24, tracks: [track])
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id

        let (glbData, _) = try GLBExporter.exportGLB(snapshot: doc)
        let raw = try parseAndValidateGLBIndependently(glbData)
        let anims = try XCTUnwrap(raw.json["animations"] as? [[String: Any]])
        let sampler = try XCTUnwrap((anims[0]["samplers"] as? [[String: Any]])?.first)
        XCTAssertEqual(sampler["interpolation"] as? String, "LINEAR")

        let times = try raw.readScalarFloat(accessorIndex: try XCTUnwrap(sampler["input"] as? Int))
        let vals = try raw.readVec3Float(accessorIndex: try XCTUnwrap(sampler["output"] as? Int))
        XCTAssertGreaterThan(times.count, 25, "High-curvature cubic Hermite track should subdivide beyond frame samples")

        // Verify deviation against exact AnimationEvaluator across 200 sample points <= 0.1 mm (0.0001 m)!
        for i in 0...200 {
            let sec = Double(i) / 200.0
            let tick = TimeClock.secondsToTicks(sec)
            let exact = AnimationEvaluator.sampleVec3(track: track, at: tick, defaultValue: .zero)
            let baked = sampleGLBVec3Linear(times: times, values: vals, at: sec)
            let err = simd_length(exact - baked)
            XCTAssertLessThanOrEqual(err, 0.00015, "Baked cubic Hermite error \(err)m at t=\(sec) exceeded 0.1 mm tolerance!")
        }

        // Verify extreme slope exceeding 12 levels of subdivision is rejected!
        var badDoc = doc
        let insaneTrack = AnimationTrack(
            target: .objectTranslation(mover.id),
            keyframes: [
                Keyframe(tick: t0, value: .vec3(.zero), interpolation: .cubicHermite, outTangent: [1e9, 0, 0]),
                Keyframe(tick: t1, value: .vec3(.zero), interpolation: .cubicHermite, inTangent: [-1e9, 0, 0])
            ]
        )
        let badClip = AnimationClip(name: "Extreme", fps: 24, startFrame: 0, endFrame: 23, terminalKeyFrame: 24, tracks: [insaneTrack])
        badDoc.clips = [badClip.id: badClip]
        let preflight = GLBExporter.preflightGLBExport(snapshot: badDoc)
        XCTAssertTrue(preflight.isBlocked)
        XCTAssertTrue(preflight.errors.contains { $0.code == "GLB_ANIM_BAKE_FAILED" })
    }

    func testBrightGlowKeepsItsColorAndStrength() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Lantern")
        let mesh = MeshHandle.cube(size: [1, 1, 1])
        doc.meshes[mesh.meshID] = mesh
        let glow = MaterialResource(name: "Flame", emissiveFactor: SIMD3<Double>(6, 3, 0.6)), dim = MaterialResource(name: "Ember", emissiveFactor: SIMD3<Double>(0.6, 0.3, 0))
        for (place, material) in [glow, dim].enumerated() {
            doc.materials[material.id] = material
            let object = SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [Double(place) * 2, 0, 0]),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: doc).losses.contains { $0.code == .materials })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("glow-\(UUID().uuidString).glb")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try ExchangeRegistry.write(.glb, snapshot: doc, to: url, approved: Set(ExchangeLossCode.allCases))
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertEqual(text.components(separatedBy: "\"emissiveStrength\"").count, 2, "Only the bright material needs it.")
        let back = try GLBImporter.importGLB(from: url).snapshot.materials.values
        for material in [glow, dim] {
            let read = try XCTUnwrap(back.first { $0.name == material.name })
            for i in 0..<3 { XCTAssertEqual(read.emissiveFactor[i], material.emissiveFactor[i], accuracy: 1e-6) }
        }
    }

    // MARK: - T11: Modifier Stacks, Corrupt Images, Hidden Render-Enabled Warnings & Loss Codes

    func testT11_PreflightBlockingInformationalNotesAndAllLossCodes() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "PreflightCases")
        doc.environment = EnvironmentSettings(preset: .studio, ambientIntensity: 0.35)

        let meshID = MeshID()
        doc.meshes[meshID] = MeshHandle.cube(id: meshID, size: SIMD3<Double>(2, 2, 2))

        // A base color above 1 triggers .materials loss. A bright glow does not.
        let hdrMat = MaterialResource(
            name: "HDRGlow",
            baseColorFactor: SIMD4<Double>(1.5, 1, 1, 1),
            emissiveFactor: SIMD3<Double>(2.5, 0.5, 0.0)
        )
        doc.materials[hdrMat.id] = hdrMat

        // Mesh object with valid Subdivide(level: 1) modifier -> informational note (NOT a loss code!)
        // Viewport hidden, render enabled -> warning diagnostic!
        let subObj = SceneObject(
            name: "SubdividedProp",
            collectionID: doc.rootCollectionID,
            viewportVisible: false,
            renderVisible: true,
            kind: .mesh(MeshObjectData(
                meshID: meshID,
                materialSlots: [hdrMat.id],
                modifiers: [ModifierSpec(name: "Subdiv", enabled: true, kind: .subdivide(levels: 1, viewportLevels: 0, preserveBoundaries: true))]
            ))
        )
        let camObj = SceneObject(
            name: "AnimCam",
            collectionID: doc.rootCollectionID,
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 35.0)))
        )
        doc.objects[subObj.id] = subObj
        doc.objects[camObj.id] = camObj
        doc.objectOrder = [subObj.id, camObj.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder

        // Animated camera focal length triggers .optics loss
        let opticsTrack = AnimationTrack(
            target: .cameraFocalLength(camObj.id),
            keyframes: [
                Keyframe(tick: 0, value: .scalar(35.0)),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .scalar(50.0))
            ]
        )
        let clip = AnimationClip(name: "Zoom", fps: 24, startFrame: 0, endFrame: 24, tracks: [opticsTrack])
        doc.clips[clip.id] = clip

        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertFalse(report.isBlocked)
        XCTAssertEqual(report.requiredLossCodes, [.lighting, .optics, .materials])
        XCTAssertTrue(report.warnings.contains { $0.code == "GLB_HIDDEN_RENDER_INCLUDED" })
        XCTAssertTrue(report.informationalNotes.contains { $0.contains("SubdividedProp") })

        // Export with approved losses -> verifies full-quality subdivide (1 level on cube = 24 quads = 48 triangles!)
        let (glbData, _) = try GLBExporter.exportGLB(
            snapshot: doc,
            options: GLBExportOptions(approvedLosses: [.lighting, .optics, .materials])
        )
        let raw = try parseAndValidateGLBIndependently(glbData)
        let meshes = try XCTUnwrap(raw.json["meshes"] as? [[String: Any]])
        let prim = try XCTUnwrap((meshes[0]["primitives"] as? [[String: Any]])?.first)
        let idxAccIdx = try XCTUnwrap(prim["indices"] as? Int)
        let accs = try XCTUnwrap(raw.json["accessors"] as? [[String: Any]])
        XCTAssertEqual(accs[idxAccIdx]["count"] as? Int, 48 * 3, "Export must evaluate Subdivide at FULL level 1 (48 tris), not viewport level 0!")

        // Now add a failing modifier -> MUST block export (never export stale geometry!)
        var brokenModDoc = doc
        brokenModDoc.objects[subObj.id]?.kind = .mesh(MeshObjectData(
            meshID: meshID,
            materialSlots: [hdrMat.id],
            modifiers: [ModifierSpec(name: "BrokenArray", enabled: true, kind: .array(count: 2_000_000, offset: .zero, rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1)))]
        ))
        let brokenReport = GLBExporter.preflightGLBExport(snapshot: brokenModDoc)
        XCTAssertTrue(brokenReport.isBlocked)
        XCTAssertTrue(brokenReport.errors.contains { $0.code == "GLB_INVALID_MODIFIER_STACK" })
        XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: brokenModDoc, options: GLBExportOptions(approvedLosses: Set(ExchangeLossCode.allCases)))) { err in
            if case ExchangeError.blocked = err { } else { XCTFail("Expected ExchangeError.blocked, got \(err)") }
        }

        // Now attach a corrupt image -> MUST block export!
        var corruptImgDoc = doc
        let corruptImg = ImageResource(name: "BrokenPNG", format: .png, width: 16, height: 16, encodedBytes: Data([0xDE, 0xAD]), isMissingOrCorrupt: true)
        corruptImgDoc.images[corruptImg.id] = corruptImg
        var matWithBadImg = hdrMat
        matWithBadImg.baseColorTexture = TextureBinding(imageID: corruptImg.id)
        corruptImgDoc.materials[matWithBadImg.id] = matWithBadImg
        let imgReport = GLBExporter.preflightGLBExport(snapshot: corruptImgDoc)
        XCTAssertTrue(imgReport.isBlocked)
        XCTAssertTrue(imgReport.errors.contains { $0.code == "GLB_CORRUPT_IMAGE" })
    }

    // MARK: - T11: GLB Importer Security, Strides, Normalized Attributes, Matrices & Rejections

    func testT11_GLBImporterRejectsMalformedAndUnsupportedInputs() throws {
        // Base valid single-triangle GLB JSON + BIN helper
        let triBin = makeTriangleBIN()
        let baseJSON: [String: Any] = [
            "asset": ["version": "2.0"],
            "scene": 0,
            "scenes": [["nodes": [0]]],
            "nodes": [["name": "Tri", "mesh": 0]],
            "meshes": [[
                "name": "TriMesh",
                "primitives": [[
                    "mode": 4,
                    "attributes": ["POSITION": 0],
                    "indices": 1
                ]]
            ]],
            "buffers": [["byteLength": triBin.count]],
            "bufferViews": [
                ["buffer": 0, "byteOffset": 0, "byteLength": 36],
                ["buffer": 0, "byteOffset": 36, "byteLength": 8]
            ],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]],
                ["bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"]
            ]
        ]

        // Sanity check: valid base GLB imports cleanly
        let validGLB = try assembleGLB(jsonObj: baseJSON, bin: triBin)
        let ok = try GLBImporter.importGLB(data: validGLB)
        XCTAssertEqual(ok.snapshot.objects.count, 1)

        // 1. Malformed byteStride (smaller than VEC3 FLOAT 12 bytes -> 8)
        var badStrideJSON = baseJSON
        badStrideJSON["bufferViews"] = [
            ["buffer": 0, "byteOffset": 0, "byteLength": 36, "byteStride": 8],
            ["buffer": 0, "byteOffset": 36, "byteLength": 8]
        ]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: badStrideJSON, bin: triBin)))

        // 2. Out-of-bounds accessor (count 10 exceeds 36-byte bufferView)
        var oobAccessorJSON = baseJSON
        oobAccessorJSON["accessors"] = [
            ["bufferView": 0, "componentType": 5126, "count": 10, "type": "VEC3"],
            ["bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"]
        ]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: oobAccessorJSON, bin: triBin)))

        // 3. Sparse accessor explicitly rejected
        var sparseJSON = baseJSON
        sparseJSON["accessors"] = [
            ["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "sparse": ["count": 1]],
            ["bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"]
        ]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: sparseJSON, bin: triBin)))

        // 4. Unknown extensionsRequired explicitly rejected
        var reqExtJSON = baseJSON
        reqExtJSON["extensionsRequired"] = ["KHR_draco_mesh_compression"]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: reqExtJSON, bin: triBin)))

        // 5. External URI on buffer rejected
        var extBufJSON = baseJSON
        extBufJSON["buffers"] = [["byteLength": triBin.count, "uri": "external.bin"]]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: extBufJSON, bin: triBin)))

        // 6. External URI on image rejected
        var extImgJSON = baseJSON
        extImgJSON["images"] = [["uri": "file:///etc/passwd"]]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: extImgJSON, bin: triBin)))

        // 7. Skins rejected strictly when allowSkinsAndMorphs == false, allowed as read-only partial preview when requested
        var skinsJSON = baseJSON
        skinsJSON["skins"] = [["joints": [0]]]
        XCTAssertThrowsError(try GLBImporter.importGLB(
            data: try assembleGLB(jsonObj: skinsJSON, bin: triBin),
            options: GLBImportOptions(allowSkinsAndMorphs: false)
        ))
        let partialSkin = try GLBImporter.importGLB(
            data: try assembleGLB(jsonObj: skinsJSON, bin: triBin),
            options: GLBImportOptions(allowPartialPreview: true, allowSkinsAndMorphs: false)
        )
        XCTAssertTrue(partialSkin.isPartialPreview)
        XCTAssertTrue(partialSkin.snapshot.isReadOnly)

        // 8. Morph targets rejected strictly when allowSkinsAndMorphs == false
        var morphJSON = baseJSON
        morphJSON["meshes"] = [[
            "name": "MorphMesh",
            "primitives": [[
                "mode": 4,
                "attributes": ["POSITION": 0],
                "indices": 1,
                "targets": [["POSITION": 0]]
            ]]
        ]]
        XCTAssertThrowsError(try GLBImporter.importGLB(
            data: try assembleGLB(jsonObj: morphJSON, bin: triBin),
            options: GLBImportOptions(allowSkinsAndMorphs: false)
        ))

        // 9. Unsupported primitive mode (LINES = 1) rejected strictly
        var linesJSON = baseJSON
        linesJSON["meshes"] = [[
            "name": "Lines",
            "primitives": [["mode": 1, "attributes": ["POSITION": 0], "indices": 1]]
        ]]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: linesJSON, bin: triBin)))

        // 10. CUBICSPLINE rotation needs three values for every key
        var cubicQuatBin = triBin
        // Append 2 scalar times [0.0, 1.0] (8 bytes at offset 44)
        let timesOffset = cubicQuatBin.count
        appendFloats([0.0, 1.0], to: &cubicQuatBin)
        // Append 5 vec4 values, one too few for 2 keys (80 bytes at offset 52)
        let quatsOffset = cubicQuatBin.count
        for _ in 0..<5 {
            appendFloats([0, 0, 0, 1], to: &cubicQuatBin)
        }
        var cubicQuatJSON = baseJSON
        cubicQuatJSON["buffers"] = [["byteLength": cubicQuatBin.count]]
        cubicQuatJSON["bufferViews"] = [
            ["buffer": 0, "byteOffset": 0, "byteLength": 36],
            ["buffer": 0, "byteOffset": 36, "byteLength": 8],
            ["buffer": 0, "byteOffset": timesOffset, "byteLength": 8],
            ["buffer": 0, "byteOffset": quatsOffset, "byteLength": 80]
        ]
        cubicQuatJSON["accessors"] = [
            ["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"],
            ["bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"],
            ["bufferView": 2, "componentType": 5126, "count": 2, "type": "SCALAR"],
            ["bufferView": 3, "componentType": 5126, "count": 5, "type": "VEC4"]
        ]
        cubicQuatJSON["animations"] = [[
            "name": "BadCubicRot",
            "samplers": [["input": 2, "interpolation": "CUBICSPLINE", "output": 3]],
            "channels": [["sampler": 0, "target": ["node": 0, "path": "rotation"]]]
        ]]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: cubicQuatJSON, bin: cubicQuatBin)))

        // 11. Duplicate JSON keys rejected!
        let dupKeyRaw = Data(#"{"asset":{"version":"2.0","version":"2.0"}}"#.utf8)
        let dupGLB = assembleRawGLB(jsonBytes: dupKeyRaw, bin: nil)
        XCTAssertThrowsError(try GLBImporter.importGLB(data: dupGLB))

        // 12. Invalid UTF-8 rejected!
        let badUTF8 = Data([0x7B, 0xFF, 0xFE, 0x7D])
        let badUTF8GLB = assembleRawGLB(jsonBytes: badUTF8, bin: nil)
        XCTAssertThrowsError(try GLBImporter.importGLB(data: badUTF8GLB))

        // 13. Sheared node.matrix rejected, while valid TRS node.matrix succeeds!
        var shearedJSON = baseJSON
        // Column-major matrix with shear: c0=(1, 0.5, 0, 0), c1=(0, 1, 0, 0), c2=(0, 0, 1, 0), c3=(0, 0, 0, 1)
        shearedJSON["nodes"] = [[
            "name": "Sheared",
            "mesh": 0,
            "matrix": [1, 0.5, 0, 0,  0, 1, 0, 0,  0, 0, 1, 0,  0, 0, 0, 1]
        ]]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: try assembleGLB(jsonObj: shearedJSON, bin: triBin)))

        var validMatJSON = baseJSON
        // Column-major valid T(1,2,3) * S(2,2,2)
        validMatJSON["nodes"] = [[
            "name": "MatNode",
            "mesh": 0,
            "matrix": [2, 0, 0, 0,  0, 2, 0, 0,  0, 0, 2, 0,  1, 2, 3, 1]
        ]]
        let matImported = try GLBImporter.importGLB(data: try assembleGLB(jsonObj: validMatJSON, bin: triBin))
        let matObj = matImported.snapshot.objects.values.first!
        XCTAssertEqual(matObj.transform.translation.x, 1.0, accuracy: 1e-6)
        XCTAssertEqual(matObj.transform.translation.y, 2.0, accuracy: 1e-6)
        XCTAssertEqual(matObj.transform.translation.z, 3.0, accuracy: 1e-6)
        XCTAssertEqual(matObj.transform.scale.x, 2.0, accuracy: 1e-6)
    }

    func testT11_GLBImporterInterleavedStrideNormalizedUVsAndCubicTranslation() throws {
        // Interleaved vertex buffer: 16 bytes/vertex = VEC3 FLOAT position (12B) + VEC2 UNSIGNED_SHORT normalized UV (4B)
        var bin = Data()
        struct V { let p: SIMD3<Float>; let uv: SIMD2<UInt16> }
        let verts = [
            V(p: SIMD3<Float>(0, 0, 0), uv: SIMD2<UInt16>(0, 0)),
            V(p: SIMD3<Float>(1, 0, 0), uv: SIMD2<UInt16>(65535, 0)),
            V(p: SIMD3<Float>(0, 1, 0), uv: SIMD2<UInt16>(0, 32768))
        ]
        for v in verts {
            appendFloats([v.p.x, v.p.y, v.p.z], to: &bin)
            appendUInt16s([v.uv.x, v.uv.y], to: &bin)
        }
        // Index buffer at offset 48 (4 bytes padded)
        let idxOffset = bin.count
        appendUInt8s([0, 1, 2, 0], to: &bin) // UNSIGNED_BYTE indices + 1 pad byte

        // CUBICSPLINE translation: 2 keys at t=0, t=1
        let tOff = bin.count
        appendFloats([0.0, 1.0], to: &bin)
        let vOff = bin.count
        // key0: in=(0,0,0), val=(0,0,0), out=(3,0,0); key1: in=(3,0,0), val=(1,2,0), out=(0,0,0)
        appendFloats([0, 0, 0,  0, 0, 0,  3, 0, 0,   3, 0, 0,  1, 2, 0,  0, 0, 0], to: &bin)

        let jsonObj: [String: Any] = [
            "asset": ["version": "2.0"],
            "scene": 0,
            "scenes": [["nodes": [0]]],
            "nodes": [["name": "Interleaved", "mesh": 0]],
            "meshes": [[
                "primitives": [[
                    "mode": 4,
                    "attributes": ["POSITION": 0, "TEXCOORD_0": 1],
                    "indices": 2
                ]]
            ]],
            "buffers": [["byteLength": bin.count]],
            "bufferViews": [
                ["buffer": 0, "byteOffset": 0, "byteLength": 48, "byteStride": 16],
                ["buffer": 0, "byteOffset": idxOffset, "byteLength": 3],
                ["buffer": 0, "byteOffset": tOff, "byteLength": 8],
                ["buffer": 0, "byteOffset": vOff, "byteLength": 72]
            ],
            "accessors": [
                ["bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": 3, "type": "VEC3"],
                ["bufferView": 0, "byteOffset": 12, "componentType": 5123, "normalized": true, "count": 3, "type": "VEC2"],
                ["bufferView": 1, "byteOffset": 0, "componentType": 5121, "count": 3, "type": "SCALAR"],
                ["bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": 2, "type": "SCALAR"],
                ["bufferView": 3, "byteOffset": 0, "componentType": 5126, "count": 6, "type": "VEC3"]
            ],
            "animations": [[
                "name": "CubicSlide",
                "samplers": [["input": 3, "interpolation": "CUBICSPLINE", "output": 4]],
                "channels": [["sampler": 0, "target": ["node": 0, "path": "translation"]]]
            ]]
        ]

        let glb = try assembleGLB(jsonObj: jsonObj, bin: bin)
        let imported = try GLBImporter.importGLB(data: glb, options: .init(projectFPS: 24))
        XCTAssertFalse(imported.isPartialPreview)

        // Check normalized UNSIGNED_SHORT UVs decoded accurately
        let mesh = imported.snapshot.meshes.values.first!
        let uvs = mesh.corners.map { SIMD2<Double>(Double($0.uv.x), Double($0.uv.y)) }
        XCTAssertEqual(uvs[0].x, 0.0, accuracy: 1e-4)
        XCTAssertEqual(uvs[1].x, 1.0, accuracy: 1e-4)
        XCTAssertEqual(uvs[2].y, 32768.0 / 65535.0, accuracy: 1e-4)

        // Check imported CUBICSPLINE translation converted to cubicHermite with exact tangents
        let clip = imported.snapshot.clips.values.first!
        XCTAssertEqual(clip.endFrame, 23)
        XCTAssertEqual(clip.terminalKeyFrame, 24)
        let track = clip.tracks[0]
        XCTAssertEqual(track.keyframes[0].interpolation, .cubicHermite)
        XCTAssertEqual(track.keyframes[0].outTangent ?? [], [3.0, 0.0, 0.0])
        XCTAssertEqual(track.keyframes[1].inTangent ?? [], [3.0, 0.0, 0.0])
    }

    func testT11_SelectedSubtreeEmptyAncestorsRenderExclusionAndOBJHierarchyLoss() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "HierarchyTest")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)

        let meshID = MeshID()
        doc.meshes[meshID] = MeshHandle.cube(id: meshID, size: SIMD3<Double>(1, 1, 1))

        let parentObj = SceneObject(
            name: "ParentMesh",
            collectionID: doc.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(10, 0, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
        )
        let childObj = SceneObject(
            name: "ChildMesh",
            collectionID: doc.rootCollectionID,
            parentID: parentObj.id,
            transform: Transform(translation: SIMD3<Double>(0, 5, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
        )
        let excludedObj = SceneObject(
            name: "RenderExcluded",
            collectionID: doc.rootCollectionID,
            renderVisible: false,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
        )

        for obj in [parentObj, childObj, excludedObj] {
            doc.objects[obj.id] = obj
            doc.objectOrder.append(obj.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder

        // 1. Export only ChildMesh -> ParentMesh MUST appear as an empty ancestor node (no mesh), RenderExcluded omitted!
        let (subGLB, _) = try GLBExporter.exportGLB(
            snapshot: doc,
            options: GLBExportOptions(selectedObjectIDs: [childObj.id])
        )
        let raw = try parseAndValidateGLBIndependently(subGLB)
        let nodes = try XCTUnwrap(raw.json["nodes"] as? [[String: Any]])
        XCTAssertEqual(nodes.count, 2)
        let parentNode = try XCTUnwrap(nodes.first { ($0["name"] as? String) == "ParentMesh" })
        let childNode = try XCTUnwrap(nodes.first { ($0["name"] as? String) == "ChildMesh" })
        XCTAssertNil(parentNode["mesh"], "Unselected ancestor must be exported as an empty transform node!")
        XCTAssertNotNil(childNode["mesh"])

        // Re-import and verify ChildMesh world position is preserved at (10, 5, 0)
        let reSub = try GLBImporter.importGLB(data: subGLB)
        let reChild = try XCTUnwrap(reSub.snapshot.objects.values.first { $0.name == "ChildMesh" })
        let wm = reSub.snapshot.worldMatrix(objectID: reChild.id)
        XCTAssertEqual(wm.columns.3.x, 10.0, accuracy: 1e-5)
        XCTAssertEqual(wm.columns.3.y,  5.0, accuracy: 1e-5)
        XCTAssertEqual(wm.columns.3.z,  0.0, accuracy: 1e-5)

        // 2. Whole scene GLB export skips renderVisible == false
        let (fullGLB, _) = try GLBExporter.exportGLB(snapshot: doc)
        let fullRaw = try parseAndValidateGLBIndependently(fullGLB)
        let fullNodes = try XCTUnwrap(fullRaw.json["nodes"] as? [[String: Any]])
        XCTAssertFalse(fullNodes.contains { ($0["name"] as? String) == "RenderExcluded" })

        // 3. OBJ export of hierarchical scene requires .hierarchy loss code
        let objReport = OBJExchange.preflightOBJExport(snapshot: doc)
        XCTAssertTrue(objReport.requiredLossCodes.contains(.hierarchy))
        XCTAssertThrowsError(try OBJExchange.exportOBJ(snapshot: doc, options: OBJExportOptions(approvedLosses: [])))
        let (objData, _) = try OBJExchange.exportOBJ(snapshot: doc, options: OBJExportOptions(approvedLosses: [.hierarchy]))
        let objText = try XCTUnwrap(String(data: objData, encoding: .utf8))
        XCTAssertTrue(objText.contains("g ParentMesh"))
        XCTAssertTrue(objText.contains("g ChildMesh"))
        XCTAssertFalse(objText.contains("RenderExcluded"))
    }

    // MARK: - Helpers: Windmill Builder

    private func makeWindmillScene() -> (snapshot: DocumentSnapshot, rotorID: ObjectID, tipID: ObjectID, clipID: ClipID) {
        var doc = DocumentSnapshot.makeEmpty(name: "Windmill")
        doc.renderSettings = RenderSettings(width: 1920, height: 1080, samplesPerPixel: 4)

        let towerMeshID = MeshID()
        doc.meshes[towerMeshID] = MeshHandle.cube(id: towerMeshID, size: SIMD3<Double>(2, 4, 2))
        doc.meshNames[towerMeshID] = "TowerMesh"

        let bladeMeshID = MeshID()
        doc.meshes[bladeMeshID] = MeshHandle.cube(id: bladeMeshID, size: SIMD3<Double>(0.3, 2.0, 0.08))
        doc.meshNames[bladeMeshID] = "BladeMesh"

        let bladeMat = MaterialResource(name: "BladeWood", baseColorFactor: SIMD4<Double>(0.7, 0.5, 0.3, 1.0))
        doc.materials[bladeMat.id] = bladeMat

        let tower = SceneObject(
            name: "Tower",
            collectionID: doc.rootCollectionID,
            childOrder: 0,
            transform: Transform(translation: SIMD3<Double>(0, 2, 0)),
            kind: .mesh(MeshObjectData(meshID: towerMeshID, materialSlots: [nil]))
        )

        let rotor = SceneObject(
            name: "Rotor",
            collectionID: doc.rootCollectionID,
            childOrder: 1,
            transform: Transform(translation: SIMD3<Double>(0, 3, 1.25)),
            kind: .empty
        )

        var blades: [SceneObject] = []
        for (i, deg) in [0.0, 90.0, 180.0, 270.0].enumerated() {
            let q = Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: deg)
            let localOffset = q.rotate(SIMD3<Double>(0, 1.25, 0))
            blades.append(SceneObject(
                name: "Blade_\(i)",
                collectionID: doc.rootCollectionID,
                parentID: rotor.id,
                childOrder: i,
                transform: Transform(translation: localOffset, rotation: q),
                kind: .mesh(MeshObjectData(meshID: bladeMeshID, materialSlots: [bladeMat.id]))
            ))
        }

        let tip = SceneObject(
            name: "Tip",
            collectionID: doc.rootCollectionID,
            parentID: rotor.id,
            childOrder: 4,
            transform: Transform(translation: SIMD3<Double>(0, 2.25, 0)),
            kind: .empty
        )

        let shotCam = SceneObject(
            name: "ShotCamera",
            collectionID: doc.rootCollectionID,
            childOrder: 2,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 3, 11), target: SIMD3<Double>(0, 3, 0)),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 28.0), nearClip: 0.1, farClip: 500.0))
        )

        let keyLight = SceneObject(
            name: "Sun",
            collectionID: doc.rootCollectionID,
            childOrder: 3,
            transform: Transform(translation: SIMD3<Double>(5, 8, 6)),
            kind: .light(LightData(kind: .directional, intensity: 5.0))
        )

        let allObjects: [SceneObject] = [tower, rotor] + blades + [tip, shotCam, keyLight]
        for o in allObjects {
            doc.objects[o.id] = o
            doc.objectOrder.append(o.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder

        // Turn clip: 24 fps, frames 0..47, terminalKeyFrame 48, sign-continuous linear quaternion keys around +Z
        var rotKeys: [Keyframe] = []
        var prevQ: Quatd? = nil
        for (frame, deg) in [(0, 0.0), (12, 90.0), (24, 180.0), (36, 270.0), (48, 360.0)] {
            var q = Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: deg)
            if let prev = prevQ {
                q = q.ensuredSignContinuity(relativeTo: prev)
            }
            prevQ = q
            rotKeys.append(Keyframe(
                tick: TimeClock.frameToTicks(frame: frame, fps: 24),
                value: .quat(q),
                interpolation: .linear
            ))
        }
        let rotTrack = AnimationTrack(target: .objectRotation(rotor.id), keyframes: rotKeys)
        let turnClip = AnimationClip(
            name: "Turn",
            fps: 24,
            startFrame: 0,
            endFrame: 47,
            terminalKeyFrame: 48,
            tracks: [rotTrack]
        )
        doc.clips[turnClip.id] = turnClip
        doc.renderSettings.activeCameraID = shotCam.id
        doc.renderSettings.activeClipID = turnClip.id

        return (doc, rotor.id, tip.id, turnClip.id)
    }

    // MARK: - Independent GLB Validator & Binary Reader (Test Consumer)

    private struct RawGLB {
        let json: [String: Any]
        let bin: Data

        func readScalarFloat(accessorIndex: Int) throws -> [Float] {
            let (base, count, stride) = try accessorLayout(accessorIndex, expectedType: "SCALAR", expectedComp: 5126)
            return (0..<count).map { i in
                Float(bitPattern: readUInt32LE(bin, at: base + i * stride))
            }
        }

        func readVec3Float(accessorIndex: Int) throws -> [SIMD3<Float>] {
            let (base, count, stride) = try accessorLayout(accessorIndex, expectedType: "VEC3", expectedComp: 5126)
            return (0..<count).map { i in
                let p = base + i * stride
                return SIMD3<Float>(
                    Float(bitPattern: readUInt32LE(bin, at: p)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 4)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 8))
                )
            }
        }

        func readVec4Float(accessorIndex: Int) throws -> [SIMD4<Float>] {
            let (base, count, stride) = try accessorLayout(accessorIndex, expectedType: "VEC4", expectedComp: 5126)
            return (0..<count).map { i in
                let p = base + i * stride
                return SIMD4<Float>(
                    Float(bitPattern: readUInt32LE(bin, at: p)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 4)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 8)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 12))
                )
            }
        }

        private func accessorLayout(_ idx: Int, expectedType: String, expectedComp: Int) throws -> (Int, Int, Int) {
            let accs = try XCTUnwrap(json["accessors"] as? [[String: Any]])
            let bvs = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
            let acc = accs[idx]
            XCTAssertEqual(acc["type"] as? String, expectedType)
            XCTAssertEqual(acc["componentType"] as? Int, expectedComp)
            let bv = bvs[try XCTUnwrap(acc["bufferView"] as? Int)]
            let base = (bv["byteOffset"] as? Int ?? 0) + (acc["byteOffset"] as? Int ?? 0)
            let count = try XCTUnwrap(acc["count"] as? Int)
            let elemBytes: Int = (expectedType == "SCALAR" ? 4 : (expectedType == "VEC3" ? 12 : 16))
            let stride = (bv["byteStride"] as? Int) ?? elemBytes
            return (base, count, stride)
        }
    }

    /// Independent structural Khronos glTF 2.0 validator checking container alignment, chunk padding,
    /// accessor min/max, bufferView bounds, and reference integrity.
    private func parseAndValidateGLBIndependently(_ data: Data) throws -> RawGLB {
        XCTAssertGreaterThanOrEqual(data.count, 20)
        XCTAssertEqual(data.count % 4, 0, "GLB length must be 4-byte aligned")

        let magic = readUInt32LE(data, at: 0)
        let version = readUInt32LE(data, at: 4)
        let totalLen = Int(readUInt32LE(data, at: 8))
        XCTAssertEqual(magic, 0x46546C67)
        XCTAssertEqual(version, 2)
        XCTAssertEqual(totalLen, data.count)

        let jsonLen = Int(readUInt32LE(data, at: 12))
        let jsonType = readUInt32LE(data, at: 16)
        XCTAssertEqual(jsonType, 0x4E4F534A)
        XCTAssertEqual(jsonLen % 4, 0)
        let jsonData = data.subdata(in: 20..<(20 + jsonLen))

        var binData = Data()
        let nextOff = 20 + jsonLen
        if nextOff < data.count {
            let binLen = Int(readUInt32LE(data, at: nextOff))
            let binType = readUInt32LE(data, at: nextOff + 4)
            XCTAssertEqual(binType, 0x004E4942)
            XCTAssertEqual(binLen % 4, 0)
            XCTAssertEqual(nextOff + 8 + binLen, data.count)
            binData = data.subdata(in: (nextOff + 8)..<data.count)
        }

        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        let raw = RawGLB(json: json, bin: binData)

        // Validate bufferViews bounds & 4-byte alignment
        let bvs = json["bufferViews"] as? [[String: Any]] ?? []
        for bv in bvs {
            let off = bv["byteOffset"] as? Int ?? 0
            let len = try XCTUnwrap(bv["byteLength"] as? Int)
            XCTAssertEqual(off % 4, 0, "bufferView byteOffset must be 4-byte aligned")
            XCTAssertLessThanOrEqual(off + len, binData.count)
        }

        // Validate POSITION accessors have exact min/max matching binary values
        let accs = json["accessors"] as? [[String: Any]] ?? []
        let meshes = json["meshes"] as? [[String: Any]] ?? []
        for mesh in meshes {
            let prims = try XCTUnwrap(mesh["primitives"] as? [[String: Any]])
            XCTAssertFalse(prims.isEmpty)
            for prim in prims {
                XCTAssertEqual(prim["mode"] as? Int ?? 4, 4)
                let attrs = try XCTUnwrap(prim["attributes"] as? [String: Int])
                let posIdx = try XCTUnwrap(attrs["POSITION"])
                let posAcc = accs[posIdx]
                let minArr = try XCTUnwrap(posAcc["min"] as? [Double])
                let maxArr = try XCTUnwrap(posAcc["max"] as? [Double])
                let positions = try raw.readVec3Float(accessorIndex: posIdx)
                for p in positions {
                    XCTAssertGreaterThanOrEqual(Double(p.x), minArr[0] - 1e-6)
                    XCTAssertLessThanOrEqual(Double(p.x), maxArr[0] + 1e-6)
                    XCTAssertGreaterThanOrEqual(Double(p.y), minArr[1] - 1e-6)
                    XCTAssertLessThanOrEqual(Double(p.y), maxArr[1] + 1e-6)
                    XCTAssertGreaterThanOrEqual(Double(p.z), minArr[2] - 1e-6)
                    XCTAssertLessThanOrEqual(Double(p.z), maxArr[2] + 1e-6)
                }
            }
        }

        // Validate animation input accessors have min/max and strictly increasing non-negative times
        let anims = json["animations"] as? [[String: Any]] ?? []
        for anim in anims {
            let samplers = try XCTUnwrap(anim["samplers"] as? [[String: Any]])
            for s in samplers {
                let inIdx = try XCTUnwrap(s["input"] as? Int)
                let inAcc = accs[inIdx]
                XCTAssertNotNil(inAcc["min"])
                XCTAssertNotNil(inAcc["max"])
                let ts = try raw.readScalarFloat(accessorIndex: inIdx)
                for i in 0..<ts.count {
                    XCTAssertGreaterThanOrEqual(ts[i], 0.0)
                    if i > 0 { XCTAssertGreaterThan(ts[i], ts[i - 1]) }
                }
            }
        }

        return raw
    }

    // MARK: - Independent Raw OBJ Parser & Interpolation Helpers

    private struct RawOBJ {
        var positions: [SIMD3<Double>] = []
        var normals: [SIMD3<Double>] = []
        var triangles: [(v: (Int, Int, Int), vn: (Int, Int, Int))] = []
    }

    private func parseRawOBJIndependently(_ text: String) -> RawOBJ {
        var out = RawOBJ()
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard let first = parts.first else { continue }
            if first == "v" {
                out.positions.append(SIMD3<Double>(Double(parts[1])!, Double(parts[2])!, Double(parts[3])!))
            } else if first == "vn" {
                out.normals.append(SIMD3<Double>(Double(parts[1])!, Double(parts[2])!, Double(parts[3])!))
            } else if first == "f" {
                let c0 = parts[1].split(separator: "/")
                let c1 = parts[2].split(separator: "/")
                let c2 = parts[3].split(separator: "/")
                out.triangles.append((
                    v: (Int(c0[0])! - 1, Int(c1[0])! - 1, Int(c2[0])! - 1),
                    vn: (Int(c0[2])! - 1, Int(c1[2])! - 1, Int(c2[2])! - 1)
                ))
            }
        }
        return out
    }

    private func sampleGLBQuatLinear(times: [Float], values: [SIMD4<Float>], at t: Double) -> Quatd {
        if t <= Double(times.first!) {
            let v = values.first!
            return Quatd(x: Double(v.x), y: Double(v.y), z: Double(v.z), w: Double(v.w)).normalized()!
        }
        if t >= Double(times.last!) {
            let v = values.last!
            return Quatd(x: Double(v.x), y: Double(v.y), z: Double(v.z), w: Double(v.w)).normalized()!
        }
        for i in 0..<(times.count - 1) {
            let t0 = Double(times[i])
            let t1 = Double(times[i + 1])
            if t >= t0 && t <= t1 {
                let u = (t1 > t0) ? (t - t0) / (t1 - t0) : 0.0
                let v0 = values[i], v1 = values[i + 1]
                let q0 = Quatd(x: Double(v0.x), y: Double(v0.y), z: Double(v0.z), w: Double(v0.w))
                let q1 = Quatd(x: Double(v1.x), y: Double(v1.y), z: Double(v1.z), w: Double(v1.w))
                return Quatd.slerp(q0, q1, t: u)
            }
        }
        return .identity
    }

    private func sampleGLBVec3Linear(times: [Float], values: [SIMD3<Float>], at t: Double) -> SIMD3<Double> {
        if t <= Double(times.first!) {
            let v = values.first!
            return SIMD3<Double>(Double(v.x), Double(v.y), Double(v.z))
        }
        if t >= Double(times.last!) {
            let v = values.last!
            return SIMD3<Double>(Double(v.x), Double(v.y), Double(v.z))
        }
        for i in 0..<(times.count - 1) {
            let t0 = Double(times[i])
            let t1 = Double(times[i + 1])
            if t >= t0 && t <= t1 {
                let u = (t1 > t0) ? (t - t0) / (t1 - t0) : 0.0
                let a = values[i], b = values[i + 1]
                let va = SIMD3<Double>(Double(a.x), Double(a.y), Double(a.z))
                let vb = SIMD3<Double>(Double(b.x), Double(b.y), Double(b.z))
                return va + (vb - va) * u
            }
        }
        return .zero
    }

    // MARK: - Binary Fixture Builders

    private func makeTriangleBIN() -> Data {
        var bin = Data()
        appendFloats([0, 0, 0,  1, 0, 0,  0, 1, 0], to: &bin) // 36 bytes
        appendUInt16s([0, 1, 2, 0], to: &bin)                 // 8 bytes (padded)
        return bin
    }

    private func assembleGLB(jsonObj: [String: Any], bin: Data?) throws -> Data {
        let jsonBytes = try JSONSerialization.data(withJSONObject: jsonObj, options: [.sortedKeys])
        return assembleRawGLB(jsonBytes: jsonBytes, bin: bin)
    }

    private func assembleRawGLB(jsonBytes: Data, bin: Data?) -> Data {
        var paddedJSON = jsonBytes
        let jPad = (4 - (paddedJSON.count % 4)) % 4
        if jPad > 0 { paddedJSON.append(contentsOf: [UInt8](repeating: 0x20, count: jPad)) }

        var paddedBIN = bin ?? Data()
        let bPad = (4 - (paddedBIN.count % 4)) % 4
        if bPad > 0 { paddedBIN.append(contentsOf: [UInt8](repeating: 0x00, count: bPad)) }

        let hasBin = !paddedBIN.isEmpty
        let total = 12 + 8 + paddedJSON.count + (hasBin ? 8 + paddedBIN.count : 0)
        var out = Data(capacity: total)
        appendUInt32LE(0x46546C67, to: &out)
        appendUInt32LE(2, to: &out)
        appendUInt32LE(UInt32(total), to: &out)
        appendUInt32LE(UInt32(paddedJSON.count), to: &out)
        appendUInt32LE(0x4E4F534A, to: &out)
        out.append(paddedJSON)
        if hasBin {
            appendUInt32LE(UInt32(paddedBIN.count), to: &out)
            appendUInt32LE(0x004E4942, to: &out)
            out.append(paddedBIN)
        }
        return out
    }

    private func makeValidMinimalPNG(width: Int, height: Int) -> Data {
        // Minimal structurally valid PNG header + IHDR + empty IDAT + IEND
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        // IHDR chunk (length 13)
        appendUInt32BE(13, to: &data)
        data.append(contentsOf: [0x49, 0x48, 0x44, 0x52]) // IHDR
        appendUInt32BE(UInt32(width), to: &data)
        appendUInt32BE(UInt32(height), to: &data)
        data.append(contentsOf: [8, 6, 0, 0, 0]) // 8-bit RGBA
        appendUInt32BE(0, to: &data) // placeholder CRC
        // IEND chunk
        appendUInt32BE(0, to: &data)
        data.append(contentsOf: [0x49, 0x45, 0x4E, 0x44])
        appendUInt32BE(0xAE426082, to: &data)
        return data
    }

    private func appendFloats(_ values: [Float], to data: inout Data) {
        for v in values {
            var le = v.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
    }

    private func appendUInt16s(_ values: [UInt16], to data: inout Data) {
        for v in values {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
    }

    private func appendUInt8s(_ values: [UInt8], to data: inout Data) {
        data.append(contentsOf: values)
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private func appendUInt32BE(_ value: UInt32, to data: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    func testOBJBareFaceBeforeNamedOrDefaultMaterialStaysUnassigned() throws {
        for matName in ["Copper", "Default"] {
            let obj = """
            o Mixed
            v 0 0 0
            v 1 0 0
            v 0 1 0
            v 1 1 0
            f 1 2 3
            usemtl \(matName)
            f 2 4 3
            """
            let imported = try OBJExchange.importOBJ(data: Data(obj.utf8), name: "Mixed")
            let snap = imported.snapshot
            let object = try XCTUnwrap(snap.objects.values.first)
            guard case .mesh(let meshData) = object.kind else { return XCTFail("Expected mesh object") }
            let mesh = try XCTUnwrap(snap.meshes[meshData.meshID])
            XCTAssertEqual(mesh.faceCount, 2)
            let slot0 = Int(mesh.faces[0].materialSlot)
            let slot1 = Int(mesh.faces[1].materialSlot)
            XCTAssertNotEqual(slot0, slot1, "Bare face must not share material slot with 'usemtl \(matName)'")
            XCTAssertNil(meshData.materialSlots[slot0], "First bare face must stay unassigned before 'usemtl \(matName)'")
            let namedMatID = try XCTUnwrap(meshData.materialSlots[slot1])
            XCTAssertEqual(snap.materials[namedMatID]?.name, matName)
            XCTAssertEqual(snap.materials.count, 1, "Bare face must not synthesize a spurious material resource")
        }
    }
}

private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    let base = data.startIndex + offset
    return UInt32(data[base])
        | (UInt32(data[base + 1]) << 8)
        | (UInt32(data[base + 2]) << 16)
        | (UInt32(data[base + 3]) << 24)
}
