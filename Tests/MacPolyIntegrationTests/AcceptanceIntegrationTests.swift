import XCTest
import CoreGraphics
import Darwin
import ImageIO
import Metal
import simd
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyExchange
import PolyGeometry
import PolyJobs
import PolyMetal
import PolyStorage

final class AcceptanceIntegrationTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDirectory(name: String = #function) throws -> URL {
        let sanitized = name
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: " ", with: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPolyInteg-\(sanitized)-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func projectRootURL() -> URL {
        // #filePath -> <root>/Tests/MacPolyIntegrationTests/AcceptanceIntegrationTests.swift
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func locateCLIExecutable() -> URL? {
        let productsDir = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let direct = productsDir.appendingPathComponent("macpoly", isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: direct.path) {
            return direct
        }
        let embedded = productsDir.appendingPathComponent("MacPoly.app/Contents/Helpers/macpoly", isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: embedded.path) {
            return embedded
        }
        return nil
    }

    private struct CLIInvocationResult {
        let exitCode: Int32
        let stdout: Data
        let stderr: Data

        var stdoutString: String { String(decoding: stdout, as: UTF8.self) }
        var stderrString: String { String(decoding: stderr, as: UTF8.self) }
    }

    private func runCLI(
        executable: URL,
        arguments: [String],
        environmentOverrides: [String: String] = [:],
        workingDirectory: URL? = nil
    ) throws -> CLIInvocationResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
        var env = ProcessInfo.processInfo.environment
        for (k, v) in environmentOverrides {
            env[k] = v
        }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()

        // Drain pipes asynchronously to prevent pipe-buffer deadlocks on verbose output
        let outGroup = DispatchGroup()
        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let errBox = DataBox()

        outGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            outGroup.leave()
        }
        outGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            outGroup.leave()
        }

        process.waitUntilExit()
        outGroup.wait()

        return CLIInvocationResult(
            exitCode: process.terminationStatus,
            stdout: outBox.data,
            stderr: errBox.data
        )
    }

    private func parseCLIJSON(
        _ data: Data,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [String: Any] {
        let raw = try JSONSerialization.jsonObject(with: data, options: [])
        guard let dict = raw as? [String: Any] else {
            XCTFail("CLI stdout was not a JSON object: \(String(decoding: data, as: UTF8.self))", file: file, line: line)
            throw NSError(domain: "AcceptanceIntegrationTests", code: 1)
        }
        XCTAssertNotNil(dict["schemaVersion"], "Missing schemaVersion", file: file, line: line)
        XCTAssertNotNil(dict["status"], "Missing status", file: file, line: line)
        XCTAssertTrue(dict.keys.contains("documentHash"), "Missing documentHash key", file: file, line: line)
        XCTAssertTrue(dict["outputs"] is [Any], "Missing outputs array", file: file, line: line)
        XCTAssertTrue(dict["warnings"] is [Any], "Missing warnings array", file: file, line: line)
        XCTAssertTrue(dict["errors"] is [Any], "Missing errors array", file: file, line: line)
        XCTAssertTrue(dict.keys.contains("result"), "Missing result key", file: file, line: line)
        return dict
    }

    private func decodePNGMetadata(_ data: Data) -> (width: Int, height: Int, colorSpaceName: String?)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        return (cg.width, cg.height, cg.colorSpace?.name as String?)
    }

    // =========================================================================
    // MARK: - T00: M0 Platform Experiments (PLAT-01, ARCH-01, ARCH-02)
    // =========================================================================

    func testT00PlatformExperiments() async throws {
        // 1. Concurrent C++ immutable MeshHandle reads while background tasks create edited handles
        let baseCube = MeshHandle.cube(size: SIMD3<Double>(2.0, 2.0, 2.0))
        let expectedHash = baseCube.contentHashHex
        let expectedVertexPositions: [SIMD3<Double>] = baseCube.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        let expectedEncoded = try baseCube.encodeMPMesh().get()
        let topFaceID = try XCTUnwrap(WindmillBuilder.findFaceID(in: baseCube, matchingNormal: SIMD3<Double>(0, 1, 0)))

        try await withThrowingTaskGroup(of: Void.self) { group in
            // 1,000 concurrent read checks across worker tasks
            for worker in 0..<8 {
                group.addTask {
                    for iter in 0..<125 {
                        XCTAssertEqual(baseCube.vertexCount, 8)
                        XCTAssertEqual(baseCube.faceCount, 6)
                        if (worker + iter) % 25 == 0 {
                            XCTAssertEqual(baseCube.contentHashHex, expectedHash)
                            let bytes = try baseCube.encodeMPMesh().get()
                            XCTAssertEqual(bytes, expectedEncoded)
                        }
                        let positions = baseCube.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
                        XCTAssertEqual(positions, expectedVertexPositions)
                    }
                }
            }
            // Concurrent editing tasks deriving new handles from baseCube
            for writerIdx in 0..<4 {
                group.addTask {
                    for step in 0..<25 {
                        let dist = 0.25 + Double((writerIdx + step) % 5) * 0.1
                        let extruded = try baseCube.extrudeRegion(faceIDs: [topFaceID], distance: dist).get().mesh
                        XCTAssertEqual(extruded.faceCount, 10)
                        XCTAssertTrue(extruded.validate().isValid)
                        XCTAssertNotEqual(extruded.contentHashHex, expectedHash)
                    }
                }
            }
            try await group.waitForAll()
        }
        XCTAssertEqual(baseCube.contentHashHex, expectedHash)
        XCTAssertEqual(try baseCube.encodeMPMesh().get(), expectedEncoded)

        // 2. Staged save interruption yielding complete old or new generation
        let dir = try makeTempDirectory(name: "T00_StagedSave")
        let pkgURL = dir.appendingPathComponent("PlatformTest.macpoly", isDirectory: true)
        let reader = PackageReader()

        let gen1Snapshot = DocumentSnapshot.makeDefault(name: "Gen1")
        let gen1Write = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: gen1Snapshot, to: pkgURL)
        XCTAssertEqual(gen1Write.generation, 1)
        let gen1Hash = gen1Snapshot.semanticHash()

        // Create Gen2 modification
        let hist = TransactionHistory(initialSnapshot: try reader.read(at: pkgURL).snapshot)
        let addRes = hist.commit(command: .addPrimitive(name: "SecondCube", kind: .cube(size: SIMD3<Double>(1, 1, 1))))
        XCTAssertTrue(addRes.isCommitted)
        let gen2Snapshot = hist.committedSnapshot
        let gen2Hash = gen2Snapshot.semanticHash()
        XCTAssertNotEqual(gen1Hash, gen2Hash)

        // Pre-replacement faults MUST leave complete Generation 1 intact
        for fault in [StorageFault.failBeforeStaging, .failMidMember(pathSubstring: "scene.json"), .failBeforeReplacement] {
            let faultFS = FaultInjectingFileSystem(base: TestLocalFileSystem(), faults: [fault])
            let writer = PackageWriter(fileSystem: faultFS)
            XCTAssertThrowsError(try writer.write(snapshot: gen2Snapshot, to: pkgURL))
            let reopened = try reader.read(at: pkgURL)
            XCTAssertEqual(reopened.manifest.generation, 1)
            XCTAssertEqual(reopened.snapshot.semanticHash(), gen1Hash)

            let leftovers = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix(".macpoly-staging-") }
            XCTAssertTrue(leftovers.isEmpty, "Leftover staging dir after \(fault)")
        }

        // Post-replacement crash MUST yield complete Generation 2
        let afterFS = FaultInjectingFileSystem(base: TestLocalFileSystem(), faults: [.failAfterReplacement])
        XCTAssertThrowsError(try PackageWriter(fileSystem: afterFS).write(snapshot: gen2Snapshot, to: pkgURL))
        let reopenedAfter = try reader.read(at: pkgURL)
        XCTAssertEqual(reopenedAfter.manifest.generation, 2)
        XCTAssertEqual(reopenedAfter.snapshot.semanticHash(), gen2Hash)

        // 3. Tiny asymmetric textured triangle GLB export + structural check
        let triSnapshot = try makeAsymmetricTexturedTriangleSnapshot()
        let (glbData, exportReport) = try GLBExporter.exportGLB(
            snapshot: triSnapshot,
            options: GLBExportOptions(approvedLosses: [.lighting])
        )
        XCTAssertFalse(exportReport.isBlocked)
        XCTAssertGreaterThanOrEqual(glbData.count, 28)
        XCTAssertEqual(glbData.count % 4, 0, "GLB must be 4-byte aligned")
        let magic = glbData.withUnsafeBytes { $0.load(fromByteOffset: 0, as: UInt32.self).littleEndian }
        let version = glbData.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).littleEndian }
        let totalLen = glbData.withUnsafeBytes { $0.load(fromByteOffset: 8, as: UInt32.self).littleEndian }
        XCTAssertEqual(magic, GLBExporter.glbMagic)
        XCTAssertEqual(version, 2)
        XCTAssertEqual(Int(totalLen), glbData.count)

        let importedTri = try GLBImporter.importGLB(data: glbData, name: "TriangleCheck")
        XCTAssertEqual(importedTri.snapshot.meshes.count, 1)
        XCTAssertEqual(importedTri.snapshot.images.count, 1)
        let importedMesh = try XCTUnwrap(importedTri.snapshot.meshes.values.first)
        XCTAssertEqual(importedMesh.faceCount, 1)
        XCTAssertEqual(importedMesh.vertexCount, 3)

        // 4. CPU vs Metal projection & readback parity at 1x and 2x (when Metal device present)
        if let device = MTLCreateSystemDefaultDevice() {
            let offscreen = try OffscreenRenderer(device: device)
            let scene = DocumentSnapshot.makeDefault(name: "Parity")
            let cubeObj = try XCTUnwrap(scene.objects.values.first(where: { $0.name == "Cube" }))
            let evaluator = SceneEvaluator()

            for scale in [1, 2] {
                let logicalW = 320.0
                let logicalH = 200.0
                let viewport = ViewportMetrics(
                    boundsWidth: logicalW,
                    boundsHeight: logicalH,
                    drawableWidth: Int(logicalW) * scale,
                    drawableHeight: Int(logicalH) * scale,
                    origin: .topLeft
                )
                let packet = evaluator.evaluate(
                    snapshot: scene,
                    frame: 0,
                    quality: .viewport,
                    aspectRatio: logicalW / logicalH
                )
                let gpuPick = try offscreen.renderObjectPickIDBuffer(packet: packet, viewport: viewport)

                // Project origin (cube center) and a front-face point on CPU and compare with GPU pick readback within <= 1 px
                let testWorldPoints: [SIMD3<Double>] = [
                    SIMD3<Double>(0.0, 0.0, 1.0),
                    SIMD3<Double>(0.4, 0.3, 1.0),
                    SIMD3<Double>(-0.3, -0.2, 1.0)
                ]
                let vp = packet.activeCamera.viewProjMatrix
                for worldPt in testWorldPoints {
                    let proj = try XCTUnwrap(CameraMath.project(
                        worldPoint: worldPt,
                        viewProjection: vp,
                        viewportSize: viewport.logicalSize
                    ))
                    let logicalPt = SIMD2<Double>(proj.x, proj.y)
                    let cpuPick = PickService.pickObject(at: logicalPt, viewport: viewport, packet: packet)
                    guard case .hit(let cpuHit) = cpuPick else {
                        XCTFail("CPU pick missed projected cube face point at scale \(scale)x")
                        continue
                    }
                    XCTAssertEqual(cpuHit.objectID, cubeObj.id)

                    let px = try XCTUnwrap(viewport.toDrawablePixel(logicalPt))
                    // Check exact pixel or 1-pixel neighborhood matches GPU pick ID
                    var foundMatch = false
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let pid = gpuPick.readID(pixelX: px.x + dx, pixelY: px.y + dy)
                            if pid != 0 && packet.objectID(forPickID: pid) == cubeObj.id {
                                foundMatch = true
                            }
                        }
                    }
                    XCTAssertTrue(foundMatch, "Metal GPU pick ID disagreed with CPU projection by > 1 pixel at \(scale)x")
                }
            }
        }
    }

    // =========================================================================
    // MARK: - T01: Editor Multi-Document & History (PLAT-02, EDIT-01, UI-01)
    // =========================================================================

    func testT01EditorMultiDocumentAndHistory() throws {
        let defaultSnap = DocumentSnapshot.makeDefault(name: "DefaultDoc")
        let emptySnap = DocumentSnapshot.makeEmpty(name: "EmptyDoc")

        let docA = TransactionHistory(initialSnapshot: defaultSnap)
        let docB = TransactionHistory(initialSnapshot: emptySnap)

        let initialHashA = docA.committedSnapshot.semanticHash()
        let initialSelA = docA.currentSelection
        let initialHashB = docB.committedSnapshot.semanticHash()
        let initialSelB = docB.currentSelection

        XCTAssertFalse(docA.isDirty)
        XCTAssertFalse(docB.isDirty)
        XCTAssertEqual(TransactionHistory.defaultBudgetBytes, 512 * 1024 * 1024)

        let cubeA = try XCTUnwrap(docA.committedSnapshot.objects.values.first(where: { $0.name == "Cube" })?.id)

        // Add one seed object in docB so we can interleave transforms & renames on both documents
        let seedCubeBID = ObjectID()
        XCTAssertTrue(docB.commit(command: .addPrimitive(
            name: "SeedB",
            kind: .cube(size: SIMD3<Double>(1, 1, 1)),
            objectID: seedCubeBID
        )).isCommitted)
        XCTAssertFalse(docA.isDirty, "Editing docB must not dirty docA")
        XCTAssertTrue(docB.isDirty)

        // Interleave 100 named transforms & renames (50 on docA, 50 on docB)
        for i in 1...50 {
            if i % 2 == 1 {
                let tA = Transform(translation: SIMD3<Double>(Double(i) * 0.1, 0.0, 0.0))
                XCTAssertTrue(docA.commit(command: .setTransform(objectID: cubeA, transform: tA)).isCommitted)
                XCTAssertTrue(docB.commit(command: .renameObject(objectID: seedCubeBID, newName: "B_Item_\(i)")).isCommitted)
            } else {
                XCTAssertTrue(docA.commit(command: .renameObject(objectID: cubeA, newName: "A_Cube_\(i)")).isCommitted)
                let tB = Transform(translation: SIMD3<Double>(0.0, Double(i) * 0.05, 0.0))
                XCTAssertTrue(docB.commit(command: .setTransform(objectID: seedCubeBID, transform: tB)).isCommitted)
            }
        }

        let prePreviewHashA = docA.committedSnapshot.semanticHash()
        let prePreviewSelA = docA.currentSelection
        let prePreviewRevA = docA.committedSnapshot.revision
        let prePreviewHashB = docB.committedSnapshot.semanticHash()

        // Preview lifecycle + cancel restores exact revision, hash, selection, and dirty state
        try docA.beginPreview(label: "Live Move").get()
        XCTAssertTrue(docA.hasActivePreview)
        let previewRes = docA.updatePreview(command: .setTransform(
            objectID: cubeA,
            transform: Transform(translation: SIMD3<Double>(99, 99, 99))
        ))
        XCTAssertNotNil(try? previewRes.get())
        // Committed snapshot must NOT include uncommitted preview!
        XCTAssertEqual(docA.committedSnapshot.semanticHash(), prePreviewHashA)
        XCTAssertNotEqual(docA.effectiveSnapshot.semanticHash(), prePreviewHashA)

        // Conflicting commit while preview active must fail cleanly
        if case .failed(.invalidPreviewState) = docA.commit(command: .renameObject(objectID: cubeA, newName: "Blocked")) {
            // Expected
        } else {
            XCTFail("Expected invalidPreviewState when committing during an active preview")
        }

        docA.cancelPreview()
        XCTAssertFalse(docA.hasActivePreview)
        XCTAssertEqual(docA.committedSnapshot.revision, prePreviewRevA)
        XCTAssertEqual(docA.committedSnapshot.semanticHash(), prePreviewHashA)
        XCTAssertEqual(docA.currentSelection, prePreviewSelA)
        XCTAssertEqual(docB.committedSnapshot.semanticHash(), prePreviewHashB)

        // Independent dirty flags & non-dirty selection updates
        docA.markSaved(revision: docA.committedSnapshot.revision, newGeneration: 1)
        XCTAssertFalse(docA.isDirty)
        XCTAssertTrue(docB.isDirty)
        var newSel = docA.currentSelection
        newSel.selectedObjectIDs = []
        newSel.activeObjectID = nil
        docA.updateSelection(newSel)
        XCTAssertFalse(docA.isDirty, "Selection-only changes must not mark a clean document dirty")
        docA.updateSelection(prePreviewSelA)

        let finalHashA = docA.committedSnapshot.semanticHash()
        let finalSelA = docA.currentSelection
        let finalHashB = docB.committedSnapshot.semanticHash()
        let finalSelB = docB.currentSelection

        // Full undo on docA (50 steps) & docB (51 steps) restores exact initial hashes & selections
        for _ in 0..<50 {
            _ = try docA.undo().get()
        }
        XCTAssertFalse(docA.canUndo)
        XCTAssertEqual(docA.committedSnapshot.semanticHash(), initialHashA)
        XCTAssertEqual(docA.currentSelection, initialSelA)

        for _ in 0..<51 {
            _ = try docB.undo().get()
        }
        XCTAssertFalse(docB.canUndo)
        XCTAssertEqual(docB.committedSnapshot.semanticHash(), initialHashB)
        XCTAssertEqual(docB.currentSelection, initialSelB)

        // Full redo reproduces exact final hashes & selections
        for _ in 0..<50 {
            _ = try docA.redo().get()
        }
        XCTAssertEqual(docA.committedSnapshot.semanticHash(), finalHashA)
        XCTAssertEqual(docA.currentSelection, finalSelA)

        for _ in 0..<51 {
            _ = try docB.redo().get()
        }
        XCTAssertEqual(docB.committedSnapshot.semanticHash(), finalHashB)
        XCTAssertEqual(docB.currentSelection, finalSelB)

        // History budget limit: oversized edit warning & cancel path + Save Copy and Continue path
        let tightHistory = TransactionHistory(
            initialSnapshot: DocumentSnapshot.makeEmpty(name: "BudgetTest"),
            budgetBytes: 2048
        )
        let denseSphere = MeshHandle.uvSphere(radius: 1.0, segments: 64, rings: 32)
        let denseObj = SceneObject(
            name: "DenseSphere",
            collectionID: tightHistory.committedSnapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: denseSphere.meshID))
        )
        let warnResult = tightHistory.commit(
            command: .addObject(object: denseObj, mesh: denseSphere, meshName: "DenseSphere"),
            policy: .warn
        )
        switch warnResult {
        case .requiresConfirmation(let warning):
            XCTAssertGreaterThan(warning.estimatedBytes, warning.budgetBytes)
            XCTAssertTrue(warning.message.contains("Cancel"))
        default:
            XCTFail("Expected requiresConfirmation warning for oversized edit exceeding budget")
        }
        // Cancel path: document stays unmodified
        XCTAssertTrue(tightHistory.committedSnapshot.objects.isEmpty)

        // Explicit "Save Copy and Continue" (.allowWithoutUndo) commits and clears history cleanly
        let overrideResult = tightHistory.commit(
            command: .addObject(object: denseObj, mesh: denseSphere, meshName: "DenseSphere"),
            policy: .allowWithoutUndo
        )
        XCTAssertTrue(overrideResult.isCommitted)
        XCTAssertEqual(tightHistory.committedSnapshot.objects.count, 1)
        XCTAssertFalse(tightHistory.canUndo)
    }

    // =========================================================================
    // MARK: - Reference Windmill Full End-to-End Walkthrough (ACCEPTANCE.md §1)
    // =========================================================================

    func testWindmillFullEndToEndWalkthrough() async throws {
        let built = try WindmillBuilder.buildAndVerify(textureSize: 512)
        XCTAssertGreaterThanOrEqual(built.commandLog.count, 25, "Windmill must be authored via real editor commands")

        // Verify all required nodes & linked mesh sharing
        let snap = built.snapshot
        XCTAssertNotNil(snap.objects[built.towerID])
        XCTAssertNotNil(snap.objects[built.roofID])
        XCTAssertNotNil(snap.objects[built.stoneBaseID])
        XCTAssertNotNil(snap.objects[built.rotorID])
        XCTAssertNotNil(snap.objects[built.hubID])
        XCTAssertEqual(built.bladeIDs.count, 4)
        XCTAssertEqual(snap.meshInstanceCount(meshID: built.bladeMeshID), 4)
        XCTAssertEqual(snap.objects[built.tipID]?.parentID, built.rotorID)
        XCTAssertEqual(snap.objects[built.tipMarkerID]?.parentID, built.rotorID)
        XCTAssertEqual(snap.clips[built.turnClipID]?.name, "Turn")
        XCTAssertEqual(snap.clips[built.turnClipID]?.fps, 24)
        XCTAssertEqual(snap.clips[built.turnClipID]?.startFrame, 0)
        XCTAssertEqual(snap.clips[built.turnClipID]?.endFrame, 47)
        XCTAssertEqual(snap.clips[built.turnClipID]?.terminalKeyFrame, 48)

        // Save -> Relocate to fresh directory with no external files -> Remove original -> Reopen
        let dirA = try makeTempDirectory(name: "WindmillSaveA")
        let dirB = try makeTempDirectory(name: "WindmillRelocatedB")
        let pkgA = dirA.appendingPathComponent("Windmill.macpoly", isDirectory: true)
        let pkgB = dirB.appendingPathComponent("Windmill.macpoly", isDirectory: true)

        _ = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: snap, to: pkgA)
        try FileManager.default.moveItem(at: pkgA, to: pkgB)
        try FileManager.default.removeItem(at: dirA)

        let reloaded = try PackageReader().read(at: pkgB)
        XCTAssertFalse(reloaded.requiresRepair)
        XCTAssertEqual(reloaded.snapshot.semanticHash(), snap.semanticHash())

        // Verify all 4 linked blades still share ONE MeshID after relocation & reopen
        let reloadedBlades = reloaded.snapshot.objects.values.filter { $0.name.hasPrefix("Blade_") }
        XCTAssertEqual(reloadedBlades.count, 4)
        let sharedMeshIDs = Set(reloadedBlades.compactMap { $0.kind.meshData?.meshID })
        XCTAssertEqual(sharedMeshIDs.count, 1)
        let sharedBladeMeshID = try XCTUnwrap(sharedMeshIDs.first)

        // Post-reopen shared profile revision (ACCEPTANCE.md §1 step 5) + undo
        let postReopenHist = TransactionHistory(initialSnapshot: reloaded.snapshot)
        let origBladeMesh = try XCTUnwrap(postReopenHist.committedSnapshot.meshes[sharedBladeMeshID])
        let revisedBlade = try origBladeMesh.transformVertices(
            vertexIDs: origBladeMesh.vertices.map(\.id),
            transform: WindmillBuilder.makeScaleMatrix(SIMD3<Double>(1.08, 1.0, 1.0)),
            pivot: SIMD3<Double>(0, 1.25, 0)
        ).get().mesh
        XCTAssertTrue(postReopenHist.commit(command: .replaceMesh(
            meshID: sharedBladeMeshID,
            newMesh: revisedBlade,
            label: "Post-Reopen Common Blade Revision"
        )).isCommitted)
        XCTAssertEqual(postReopenHist.committedSnapshot.meshInstanceCount(meshID: sharedBladeMeshID), 4)
        _ = try postReopenHist.undo().get()
        XCTAssertEqual(postReopenHist.committedSnapshot.semanticHash(), snap.semanticHash())

        // Verify Tip world origin & Rotor rotation at ALL 9 frames (0, 6, 12, 18, 24, 30, 36, 42, 48)
        try WindmillBuilder.verifyWindmillAnimationOracle(snapshot: reloaded.snapshot)

        // Export Windmill.glb: must refuse without lighting loss approval, succeed with [.lighting]
        let exportDir = try makeTempDirectory(name: "WindmillExports")
        let glbURL = exportDir.appendingPathComponent("Windmill.glb", isDirectory: false)
        do {
            _ = try GLBExporter.exportGLB(snapshot: reloaded.snapshot, to: glbURL, options: GLBExportOptions(approvedLosses: []))
            XCTFail("Expected unapprovedLosses(.lighting) when exporting Windmill.glb without lighting approval")
        } catch ExchangeError.unapprovedLosses(let missing, _) {
            XCTAssertTrue(missing.contains(.lighting))
            XCTAssertFalse(FileManager.default.fileExists(atPath: glbURL.path))
        }

        let glbReport = try GLBExporter.exportGLB(
            snapshot: reloaded.snapshot,
            to: glbURL,
            options: GLBExportOptions(approvedLosses: [.lighting])
        )
        XCTAssertFalse(glbReport.isBlocked)
        XCTAssertTrue(FileManager.default.fileExists(atPath: glbURL.path))

        // Re-import exported GLB and check the 9-frame Windmill animation oracle!
        let importedGLB = try GLBImporter.importGLB(from: glbURL)
        try WindmillBuilder.verifyWindmillAnimationOracle(snapshot: importedGLB.snapshot)
        XCTAssertEqual(importedGLB.snapshot.images.count, 1)

        // Export Tower alone to OBJ and verify exact 2m x 4m x 2m meter dimensions & positive signed volume
        let towerOBJURL = exportDir.appendingPathComponent("Tower.obj", isDirectory: false)
        let reloadedTowerID = try XCTUnwrap(reloaded.snapshot.objects.values.first(where: { $0.name == "Tower" })?.id)
        _ = try OBJExchange.exportOBJ(
            snapshot: reloaded.snapshot,
            to: towerOBJURL,
            options: OBJExportOptions(
                selectedObjectIDs: [reloadedTowerID],
                approvedLosses: [.materials, .lighting, .optics, .animation, .hierarchy]
            )
        )
        let importedTower = try OBJExchange.importOBJ(from: towerOBJURL)
        let towerBounds = importedTower.bounds
        XCTAssertTrue(towerBounds.isValid)
        XCTAssertEqual(towerBounds.extents.x, 2.0, accuracy: 1e-3)
        XCTAssertEqual(towerBounds.extents.y, 4.0, accuracy: 1e-3)
        XCTAssertEqual(towerBounds.extents.z, 2.0, accuracy: 1e-3)
        XCTAssertEqual(towerBounds.min.y, 0.0, accuracy: 1e-3)
        XCTAssertEqual(towerBounds.max.y, 4.0, accuracy: 1e-3)
        let importedTowerMesh = try XCTUnwrap(importedTower.snapshot.meshes.values.first)
        XCTAssertGreaterThan(importedTowerMesh.signedVolume, 0.0)

        // Render 48 frames (0...47) at fast test resolution via RenderJobQueue
        let framesDir = exportDir.appendingPathComponent("Frames48", isDirectory: true)
        let backend: any FrameRenderBackend
        if MTLCreateSystemDefaultDevice() != nil {
            backend = try MetalFrameRenderBackend()
        } else {
            backend = MockFrameRenderBackend()
        }
        let queue = RenderJobQueue(backend: backend)
        let fastSettings = RenderSettings(
            width: 160,
            height: 90,
            samplesPerPixel: 1,
            transparentBackground: false,
            activeCameraID: reloaded.snapshot.renderSettings.activeCameraID,
            activeClipID: reloaded.snapshot.renderSettings.activeClipID
        )
        let jobID = try await queue.submit(RenderJobRequest(
            snapshot: reloaded.snapshot,
            settings: fastSettings,
            target: .sequence(startFrame: 0, endFrame: 47, outputDirectory: framesDir, filenamePrefix: "Turn"),
            collisionPolicy: .refuseExisting
        ))
        let finalProgress = await queue.waitForJob(jobID)
        XCTAssertEqual(finalProgress.state, .completed)
        XCTAssertEqual(finalProgress.completedFrames, 48)
        XCTAssertEqual(finalProgress.writtenFiles.count, 48)

        let leftoverTmps = try FileManager.default.contentsOfDirectory(at: framesDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(".tmp.") }
        XCTAssertTrue(leftoverTmps.isEmpty)

        // Verify 1920x1080 full-HD color-tagged sRGB single-frame PNG when Metal GPU is available
        if let device = MTLCreateSystemDefaultDevice() {
            let offscreen = try OffscreenRenderer(device: device)
            let evaluator = SceneEvaluator()
            let hdPacket = evaluator.evaluate(
                snapshot: reloaded.snapshot,
                clipID: reloaded.snapshot.renderSettings.activeClipID,
                frame: 12,
                quality: .full,
                cameraObjectID: reloaded.snapshot.renderSettings.activeCameraID,
                aspectRatio: 16.0 / 9.0
            )
            XCTAssertFalse(hdPacket.hasBlockingErrors)
            let hdOutput = try offscreen.renderFrame(
                packet: hdPacket,
                settings: RenderSettings(
                    width: 1920,
                    height: 1080,
                    samplesPerPixel: 1,
                    transparentBackground: false,
                    activeCameraID: reloaded.snapshot.renderSettings.activeCameraID,
                    activeClipID: reloaded.snapshot.renderSettings.activeClipID
                ),
                rejectBlockingErrors: true
            )
            let meta = try XCTUnwrap(decodePNGMetadata(hdOutput.pngData))
            XCTAssertEqual(meta.width, 1920)
            XCTAssertEqual(meta.height, 1080)
            XCTAssertEqual(meta.colorSpaceName, CGColorSpace.sRGB as String)
        }

        // Write refreshed canonical artifacts into <repo>/Examples/ & <repo>/Fixtures/ when requested or missing
        let repoRoot = projectRootURL()
        let examplesDir = repoRoot.appendingPathComponent("Examples", isDirectory: true)
        let fixturesDir = repoRoot.appendingPathComponent("Fixtures", isDirectory: true)
        let canonicalWindmillPkg = examplesDir.appendingPathComponent("Windmill.macpoly", isDirectory: true)
        let shouldUpdate = ProcessInfo.processInfo.environment["MACPOLY_UPDATE_EXAMPLES"] == "1"
            || !FileManager.default.fileExists(atPath: canonicalWindmillPkg.path)
        if shouldUpdate {
            _ = try WindmillBuilder.exportReferenceArtifacts(
                to: examplesDir,
                fixturesDir: fixturesDir,
                windmill: built
            )
        }
    }

    // =========================================================================
    // MARK: - T17: CLI Automation End-to-End (AUTO-01, ARCH-01)
    // =========================================================================

    func testCLIValidatesJointTargetsAgainstSkeletons() throws {
        guard let cli = locateCLIExecutable() else {
            throw XCTSkip("macpoly CLI executable not built alongside test bundle.")
        }
        let package = try makeTempDirectory().appendingPathComponent("Rig.macpoly")
        let base = DocumentSnapshot.makeEmpty()
        let rig = try CharacterRigBuilder.makeAtomicCommand(for: base)
        let scene = try DocumentReducer.apply(command: rig.command, to: base, selection: .init()).get().snapshot
        let track = try XCTUnwrap(rig.plan.clip?.tracks.first)
        XCTAssertNil(scene.objects[track.target.objectID])
        _ = try PackageWriter().write(snapshot: scene, to: package)
        let run = try runCLI(executable: cli, arguments: ["validate", package.path, "--json"])
        let json = try parseCLIJSON(run.stdout)
        XCTAssertEqual(run.exitCode, 0, String(describing: json["errors"]))
        XCTAssertEqual(json["documentHash"] as? String, scene.semanticHash())
    }

    func testCLIImportsFBXAndBinaryUSD() throws {
        guard let cli = locateCLIExecutable() else {
            throw XCTSkip("macpoly CLI executable not built alongside test bundle.")
        }
        let folder = try makeTempDirectory(), fixtures = projectRootURL().appendingPathComponent("Fixtures/Parity")
        func run(_ file: String, _ name: String, _ options: String...) throws -> (code: Int32, snapshot: DocumentSnapshot?) {
            let output = folder.appendingPathComponent(name + ".macpoly")
            let result = try runCLI(executable: cli, arguments: ["exchange", "import", fixtures.appendingPathComponent(file).path, "--output", output.path] + options + ["--json"])
            return (result.exitCode, result.exitCode == 0 ? try PackageReader().read(at: output).snapshot : nil)
        }
        let rig = try XCTUnwrap(run("fbx/rig.fbx", "Rig").snapshot)
        XCTAssertEqual(rig.skeletons.count, 1)
        XCTAssertFalse(rig.clips.isEmpty)
        let still = try XCTUnwrap(run("fbx/rig.fbx", "Still", "--static").snapshot)
        XCTAssertTrue(still.skeletons.isEmpty && still.clips.isEmpty)
        XCTAssertFalse(still.meshes.isEmpty)
        XCTAssertEqual(try run("usd/layers.usdz", "Layers").snapshot?.objects.values.count { $0.kind.meshData != nil }, 9, "Eight meshes and a built-in sphere.")
        XCTAssertEqual(try run("usd/layers.usdz", "Motionless", "--static").snapshot?.clips.isEmpty, true)
        XCTAssertNotEqual(try run("usd/layers.usdz", "Wrong", "--unit", "meters").code, 0, "Only Alembic files leave their unit open.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Wrong.macpoly").path))
    }

    func testCLIAuthorsAndExportsGameAssets() throws {
        guard let cli = locateCLIExecutable() else {
            throw XCTSkip("macpoly CLI executable not built alongside test bundle.")
        }
        let folder = try makeTempDirectory()
        let source = folder.appendingPathComponent("Crate.macpoly"), authored = folder.appendingPathComponent("Asset.macpoly")
        let document = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(document.objects.values.first { $0.kind.meshData != nil })
        _ = try PackageWriter().write(snapshot: document, to: source)
        func run(_ arguments: String...) throws -> (code: Int32, json: [String: Any]) {
            let result = try runCLI(executable: cli, arguments: ["exchange"] + arguments + ["--json"])
            return (result.exitCode, (try? JSONSerialization.jsonObject(with: result.stdout)) as? [String: Any] ?? [:])
        }

        let made = try run("game-asset", source.path, "--object", cube.name, "--output", authored.path,
                           "--lods", "0.5", "--screen", "0.3", "--cull", "0.02", "--collision", "box,convex")
        XCTAssertEqual(made.code, 0, String(describing: made.json["errors"]))
        let spec = try XCTUnwrap(PackageReader().read(at: authored).snapshot.objects[cube.id]?.gameAsset)
        XCTAssertEqual(spec.levels.map(\.screenCoverage), [0.3])
        XCTAssertEqual(spec.cullCoverage, 0.02)
        XCTAssertEqual(spec.collisions.count, 2)

        let fbx = folder.appendingPathComponent("Asset.fbx")
        let sent = try run("export", authored.path, "--format", "fbx", "--engine", "unreal", "--output", fbx.path,
                           "--allow-loss", "lighting,optics,materials,animation,hierarchy")
        XCTAssertEqual(sent.code, 0, String(describing: sent.json["errors"]))
        let bytes = try Data(contentsOf: fbx)
        for name in ["\(cube.name)_LOD1", "UBX_\(cube.name)_LOD0_00", "UCX_\(cube.name)_LOD0_01"] {
            XCTAssertNotNil(bytes.range(of: Data(name.utf8)), name)
        }

        // Existing packages stay, unknown objects and impossible pairs are refused.
        XCTAssertNotEqual(try run("game-asset", source.path, "--object", cube.name, "--output", authored.path, "--collision", "box").code, 0)
        XCTAssertNotEqual(try run("game-asset", source.path, "--object", "Nope", "--output", folder.path + "/x.macpoly", "--collision", "box").code, 0)
        XCTAssertNotEqual(try run("preflight", authored.path, "--format", "fbx", "--engine", "gltf").code, 0)
        XCTAssertNotEqual(try run("preflight", authored.path, "--format", "obj", "--engine", "unity").code, 0)
        XCTAssertNotEqual(try run("game-asset", source.path, "--object", cube.name, "--output", folder.path + "/y.macpoly",
                                  "--lods", "0.5,0.2", "--screen", "0.3").code, 0)
    }

    func testCLIRendersWithTheProjectGraphAndTheShutter() throws {
        guard let cli = locateCLIExecutable() else {
            throw XCTSkip("macpoly CLI executable not built alongside test bundle.")
        }
        let folder = try makeTempDirectory()
        var document = DocumentSnapshot.makeDefault()
        let render = CompositeNode(.input(.init("Render"))), darker = CompositeNode(.exposure(stops: -2))
        var graph = CompositeGraph(canvas: .init(width: 64, height: 48), nodes: [render, darker], links: [render.link(to: darker)], outputs: [.init("Output", node: darker.id)])
        func picture(_ name: String, _ arguments: String...) throws -> (code: Int32, data: Data?, message: String) {
            let package = folder.appendingPathComponent("\(name).macpoly"), target = folder.appendingPathComponent("\(name).png")
            _ = try PackageWriter().write(snapshot: document, to: package)
            let result = try runCLI(executable: cli, arguments: ["render", package.path, "--frame", "0", "--width", "64", "--height", "48", "--output", target.path] + arguments)
            return (result.exitCode, try? Data(contentsOf: target), String(decoding: result.stderr, as: UTF8.self))
        }
        let plain = try picture("Plain")
        XCTAssertEqual(plain.code, 0, plain.message)
        document.compositeGraph = graph
        XCTAssertEqual(try picture("Off").data, try XCTUnwrap(plain.data))
        graph.isActive = true
        document.compositeGraph = graph
        let graded = try picture("On")
        XCTAssertEqual(graded.code, 0, graded.message)
        XCTAssertNotEqual(try XCTUnwrap(graded.data), plain.data)

        let part = try picture("Part", "--region", "0.25,0.25,0.5,0.5")
        XCTAssertEqual(part.code, 0, part.message)
        XCTAssertNotEqual(try XCTUnwrap(part.data), graded.data)
        for wrong in ["0.5,0,0.6,1", "a,0,1,1", "0,0,1", "0,0,0,1"] { XCTAssertNotEqual(try picture("Wrong", "--region", wrong).code, 0, wrong) }

        let quick = try picture("Quick", "--shutter", "0.5")
        XCTAssertNotEqual(quick.code, 0)
        XCTAssertTrue(quick.message.contains("Choose Realistic"), quick.message)
        XCTAssertNotEqual(try picture("Short", "--engine", "pathtracer", "--shutter", "0.05").code, 0)
        guard MTLCreateSystemDefaultDevice()?.supportsRaytracing == true else { return }
        let blurred = try picture("Blurred", "--engine", "pathtracer", "--spp", "2", "--shutter", "0.5")
        XCTAssertEqual(blurred.code, 0, blurred.message)
        XCTAssertNotNil(blurred.data)
    }

    func testCLIPhysicsArgumentsAndStatus() throws {
        guard let cli = locateCLIExecutable() else {
            throw XCTSkip("macpoly CLI executable not built alongside test bundle.")
        }
        let folder = try makeTempDirectory(), source = folder.appendingPathComponent("Plain.macpoly"), output = folder.appendingPathComponent("New.macpoly")
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: source)
        func run(_ arguments: String...) throws -> (code: Int32, json: [String: Any]) {
            let result = try runCLI(executable: cli, arguments: ["physics"] + arguments + ["--json"])
            return (result.exitCode, try parseCLIJSON(result.stdout))
        }
        let state = try run(source.path, "status")
        XCTAssertEqual(state.code, 0)
        XCTAssertEqual(state.json["command"] as? String, "physics")
        let report = try XCTUnwrap(state.json["result"] as? [String: Any])
        XCTAssertEqual(report["status"] as? String, "empty")
        XCTAssertEqual(report["endFrame"] as? Int, 119)

        for arguments in [["run"], ["run", "--output", output.path, "--frames", "9:3"], ["status", "--output", output.path],
                          ["remove", "--output", output.path, "--clip", "Walk"], ["bake", "--output", output.path], ["run", "--output", folder.path + "/x.glb"]] {
            let result = try runCLI(executable: cli, arguments: ["physics", source.path] + arguments + ["--json"])
            XCTAssertEqual(result.exitCode, 2, arguments.joined(separator: " "))
        }
        XCTAssertEqual(try run(source.path, "run", "--output", output.path).code, 3, "Nothing can move.")
        XCTAssertEqual(try run(source.path, "remove", "--output", output.path).code, 3, "There is no result.")
        XCTAssertEqual(try run(source.path, "run", "--output", source.path).code, 5, "The output exists.")
        XCTAssertEqual(try run(folder.path + "/Missing.macpoly", "status").code, 5, "As for the other commands.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertTrue(try runCLI(executable: cli, arguments: ["physics", "--help"]).stdoutString.contains("remove"))
    }

    func testCLISimulatesAndSaves() throws {
        guard let cli = locateCLIExecutable() else {
            throw XCTSkip("macpoly CLI executable not built alongside test bundle.")
        }
        let folder = try makeTempDirectory(), source = folder.appendingPathComponent("Drop.macpoly"), output = folder.appendingPathComponent("Solved.macpoly")
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        scene.objects[cube]?.physics = ObjectPhysics()
        _ = try PackageWriter().write(snapshot: scene, to: source)
        let ran = try runCLI(executable: cli, arguments: ["physics", source.path, "run", "--output", output.path, "--frames", "0:24", "--json"])
        XCTAssertEqual(ran.exitCode, 0, ran.stdoutString)
        XCTAssertTrue(ran.stderrString.contains("Simulating 100%"))
        XCTAssertEqual((try parseCLIJSON(ran.stdout)["result"] as? [String: Any])?["status"] as? String, "current")
        XCTAssertEqual(try PackageReader().read(at: output).snapshot.physics?.world.endFrame, 24)
        let removed = try runCLI(executable: cli, arguments: ["physics", output.path, "remove", "--output", folder.path + "/Plain.macpoly", "--json"])
        XCTAssertEqual(removed.exitCode, 0, removed.stdoutString)
    }

    func testT17CLIAutomationEndToEnd() throws {
        guard let cliURL = locateCLIExecutable() else {
            throw XCTSkip("macpoly CLI executable not built alongside test bundle.")
        }

        let workDir = try makeTempDirectory(name: "T17_CLI")
        let built = try WindmillBuilder.buildAndVerify(textureSize: 256)

        // Use a compact 160x90 1x Windmill package for fast CLI render/resume tests
        let cliHist = TransactionHistory(initialSnapshot: built.snapshot)
        var fastRender = built.snapshot.renderSettings
        fastRender.width = 160
        fastRender.height = 90
        fastRender.samplesPerPixel = 1
        XCTAssertTrue(cliHist.commit(command: .updateRenderSettings(fastRender)).isCommitted)

        let windmillPkg = workDir.appendingPathComponent("Windmill.macpoly", isDirectory: true)
        _ = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: cliHist.committedSnapshot, to: windmillPkg)

        // 1. validate --json (exit 0)
        let valRun = try runCLI(executable: cliURL, arguments: ["validate", windmillPkg.path, "--json"])
        XCTAssertEqual(valRun.exitCode, 0, "validate stderr: \(valRun.stderrString)")
        let valJSON = try parseCLIJSON(valRun.stdout)
        XCTAssertEqual(valJSON["status"] as? String, "ok")
        XCTAssertEqual(valJSON["documentHash"] as? String, cliHist.committedSnapshot.semanticHash())

        // 2. inspect --json (exit 0)
        let inspRun = try runCLI(executable: cliURL, arguments: ["inspect", windmillPkg.path, "--json"])
        XCTAssertEqual(inspRun.exitCode, 0, "inspect stderr: \(inspRun.stderrString)")
        let inspJSON = try parseCLIJSON(inspRun.stdout)
        XCTAssertEqual(inspJSON["status"] as? String, "ok")
        XCTAssertEqual(inspJSON["documentHash"] as? String, cliHist.committedSnapshot.semanticHash())
        XCTAssertNotNil(inspJSON["result"] as? [String: Any])

        // 3. export glb --allow-loss lighting --json (exit 0) + compare GUI vs CLI decoded GLB semantics
        let cliGLB = workDir.appendingPathComponent("WindmillCLI.glb", isDirectory: false)
        let expGLBRun = try runCLI(executable: cliURL, arguments: [
            "export", windmillPkg.path,
            "--format", "glb",
            "--output", cliGLB.path,
            "--allow-loss", "lighting",
            "--json"
        ])
        XCTAssertEqual(expGLBRun.exitCode, 0, "export glb stderr: \(expGLBRun.stderrString)")
        let expGLBJSON = try parseCLIJSON(expGLBRun.stdout)
        XCTAssertEqual(expGLBJSON["status"] as? String, "ok")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cliGLB.path))

        let (guiGLBData, _) = try GLBExporter.exportGLB(
            snapshot: cliHist.committedSnapshot,
            options: GLBExportOptions(approvedLosses: [.lighting])
        )
        let decodedGUI = try GLBImporter.importGLB(data: guiGLBData, name: "GUI")
        let decodedCLI = try GLBImporter.importGLB(from: cliGLB)
        XCTAssertEqual(
            decodedGUI.snapshot.objectOrder.compactMap { decodedGUI.snapshot.objects[$0]?.name },
            decodedCLI.snapshot.objectOrder.compactMap { decodedCLI.snapshot.objects[$0]?.name }
        )
        XCTAssertEqual(decodedGUI.snapshot.meshes.count, decodedCLI.snapshot.meshes.count)
        XCTAssertEqual(decodedGUI.snapshot.materials.count, decodedCLI.snapshot.materials.count)
        XCTAssertEqual(decodedGUI.snapshot.images.count, decodedCLI.snapshot.images.count)
        XCTAssertEqual(decodedGUI.snapshot.clips.count, decodedCLI.snapshot.clips.count)
        XCTAssertEqual(decodedGUI.bounds.min.x, decodedCLI.bounds.min.x, accuracy: 1e-5)
        XCTAssertEqual(decodedGUI.bounds.max.y, decodedCLI.bounds.max.y, accuracy: 1e-5)
        try WindmillBuilder.verifyWindmillAnimationOracle(snapshot: decodedCLI.snapshot)

        // 4. export obj --json (exit 0 with approved loss codes)
        let cliOBJ = workDir.appendingPathComponent("WindmillCLI.obj", isDirectory: false)
        let expOBJRun = try runCLI(executable: cliURL, arguments: [
            "export", windmillPkg.path,
            "--format", "obj",
            "--output", cliOBJ.path,
            "--allow-loss", "lighting",
            "--allow-loss", "materials",
            "--allow-loss", "optics",
            "--allow-loss", "animation",
            "--allow-loss", "hierarchy",
            "--json"
        ])
        XCTAssertEqual(expOBJRun.exitCode, 0, "export obj stderr: \(expOBJRun.stderrString)")
        let expOBJJSON = try parseCLIJSON(expOBJRun.stdout)
        XCTAssertEqual(expOBJJSON["status"] as? String, "ok")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cliOBJ.path))

        // 5. render --frame & render --range --resume (when Metal device present)
        if MTLCreateSystemDefaultDevice() != nil {
            let singleFrameURL = workDir.appendingPathComponent("Turn-0012.png", isDirectory: false)
            let renderFrameRun = try runCLI(executable: cliURL, arguments: [
                "render", windmillPkg.path,
                "--clip", "Turn",
                "--frame", "12",
                "--output", singleFrameURL.path,
                "--json"
            ])
            XCTAssertEqual(renderFrameRun.exitCode, 0, "render frame stderr: \(renderFrameRun.stderrString)")
            let renderFrameJSON = try parseCLIJSON(renderFrameRun.stdout)
            XCTAssertEqual(renderFrameJSON["status"] as? String, "ok")
            let pngBytes = try Data(contentsOf: singleFrameURL)
            let pngMeta = try XCTUnwrap(decodePNGMetadata(pngBytes))
            XCTAssertEqual(pngMeta.width, 160)
            XCTAssertEqual(pngMeta.height, 90)
            XCTAssertEqual(pngMeta.colorSpaceName, CGColorSpace.sRGB as String)

            // Sequence render + verified resume (same range after removing frames 2..3, plus stale-range refusal)
            let seqDir = workDir.appendingPathComponent("SeqFrames", isDirectory: true)
            let part1 = try runCLI(executable: cliURL, arguments: [
                "render", windmillPkg.path,
                "--clip", "Turn",
                "--range", "0:3",
                "--width", "160",
                "--height", "90",
                "--output", seqDir.path,
                "--json"
            ])
            XCTAssertEqual(part1.exitCode, 0, "render part1 stderr: \(part1.stderrString)")
            _ = try parseCLIJSON(part1.stdout)

            // Simulate incomplete sequence (remove frames 2 and 3) and resume with exact same settings
            try FileManager.default.removeItem(at: seqDir.appendingPathComponent("Turn-0002.png"))
            try FileManager.default.removeItem(at: seqDir.appendingPathComponent("Turn-0003.png"))

            let resumed = try runCLI(executable: cliURL, arguments: [
                "render", windmillPkg.path,
                "--clip", "Turn",
                "--range", "0:3",
                "--width", "160",
                "--height", "90",
                "--output", seqDir.path,
                "--resume",
                "--json"
            ])
            XCTAssertEqual(resumed.exitCode, 0, "render resume stderr: \(resumed.stderrString)")
            let resumedJSON = try parseCLIJSON(resumed.stdout)
            XCTAssertEqual(resumedJSON["status"] as? String, "ok")
            if let resObj = resumedJSON["result"] as? [String: Any] {
                XCTAssertEqual(resObj["framesReused"] as? Int, 2)
                XCTAssertEqual(resObj["framesRendered"] as? Int, 2)
            }

            // Changing frame range on --resume must refuse stale manifest (REND-03)
            let staleResume = try runCLI(executable: cliURL, arguments: [
                "render", windmillPkg.path,
                "--clip", "Turn",
                "--range", "0:5",
                "--width", "160",
                "--height", "90",
                "--output", seqDir.path,
                "--resume",
                "--json"
            ])
            XCTAssertNotEqual(staleResume.exitCode, 0)
        }

        // --- Exact Exit Code Enforcement (AUTO-01) ---

        // Exit 2: Invalid arguments & mutually exclusive --resume --overwrite
        let badArgsRun = try runCLI(executable: cliURL, arguments: ["nonexistent-subcommand", "--json"])
        XCTAssertEqual(badArgsRun.exitCode, 2)

        let mutexRun = try runCLI(executable: cliURL, arguments: [
            "render", windmillPkg.path,
            "--clip", "Turn",
            "--range", "0:2",
            "--output", workDir.appendingPathComponent("MutexOut").path,
            "--resume",
            "--overwrite",
            "--json"
        ])
        XCTAssertEqual(mutexRun.exitCode, 2)
        let mutexJSON = try parseCLIJSON(mutexRun.stdout)
        XCTAssertEqual(mutexJSON["status"] as? String, "error")

        // Exit 3: Corrupt .macpoly package & ambiguous --camera name
        let corruptPkg = workDir.appendingPathComponent("Corrupt.macpoly", isDirectory: true)
        try FileManager.default.createDirectory(at: corruptPkg, withIntermediateDirectories: true)
        try Data("{corrupt json".utf8).write(to: corruptPkg.appendingPathComponent("manifest.json"))
        let corruptRun = try runCLI(executable: cliURL, arguments: ["validate", corruptPkg.path, "--json"])
        XCTAssertEqual(corruptRun.exitCode, 3)
        let corruptJSON = try parseCLIJSON(corruptRun.stdout)
        XCTAssertEqual(corruptJSON["status"] as? String, "error")

        let ambigHist = TransactionHistory(initialSnapshot: cliHist.committedSnapshot)
        for _ in 0..<2 {
            let dupCam = SceneObject(
                name: "DupCam",
                collectionID: ambigHist.committedSnapshot.rootCollectionID,
                kind: .camera(CameraData())
            )
            XCTAssertTrue(ambigHist.commit(command: .addObject(object: dupCam)).isCommitted)
        }
        let ambigPkg = workDir.appendingPathComponent("AmbiguousCam.macpoly", isDirectory: true)
        _ = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: ambigHist.committedSnapshot, to: ambigPkg)
        let ambigRun = try runCLI(executable: cliURL, arguments: [
            "render", ambigPkg.path,
            "--camera", "DupCam",
            "--frame", "0",
            "--output", workDir.appendingPathComponent("AmbigOut.png").path,
            "--json"
        ])
        XCTAssertEqual(ambigRun.exitCode, 3)
        _ = try parseCLIJSON(ambigRun.stdout)

        // Exit 4: Unapproved loss code on export MUST NOT write or overwrite output file
        let sentinelGLB = workDir.appendingPathComponent("Sentinel.glb", isDirectory: false)
        let sentinelBytes = Data("DO_NOT_OVERWRITE_SENTINEL".utf8)
        try sentinelBytes.write(to: sentinelGLB)
        let unapprovedRun = try runCLI(executable: cliURL, arguments: [
            "export", windmillPkg.path,
            "--format", "glb",
            "--output", sentinelGLB.path,
            "--overwrite",
            "--json"
        ])
        XCTAssertEqual(unapprovedRun.exitCode, 4)
        _ = try parseCLIJSON(unapprovedRun.stdout)
        XCTAssertEqual(try Data(contentsOf: sentinelGLB), sentinelBytes, "Unapproved loss must never overwrite target file")

        let freshUnapproved = workDir.appendingPathComponent("ShouldNotExist.glb", isDirectory: false)
        let unapprovedFreshRun = try runCLI(executable: cliURL, arguments: [
            "export", windmillPkg.path,
            "--format", "glb",
            "--output", freshUnapproved.path,
            "--json"
        ])
        XCTAssertEqual(unapprovedFreshRun.exitCode, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: freshUnapproved.path))

        // Exit 5: Target file collision without --overwrite & nonexistent input file
        let collisionRun = try runCLI(executable: cliURL, arguments: [
            "export", windmillPkg.path,
            "--format", "glb",
            "--output", cliGLB.path,
            "--allow-loss", "lighting",
            "--json"
        ])
        XCTAssertEqual(collisionRun.exitCode, 5)
        _ = try parseCLIJSON(collisionRun.stdout)

        let missingInputRun = try runCLI(executable: cliURL, arguments: [
            "inspect", workDir.appendingPathComponent("DoesNotExist.macpoly").path, "--json"
        ])
        XCTAssertEqual(missingInputRun.exitCode, 5)
        _ = try parseCLIJSON(missingInputRun.stdout)

        // Exit 6: render with MACPOLY_FORCE_NO_METAL=1 fails with exit 6, while inspect STILL exits 0
        let noMetalRender = try runCLI(
            executable: cliURL,
            arguments: [
                "render", windmillPkg.path,
                "--clip", "Turn",
                "--frame", "0",
                "--output", workDir.appendingPathComponent("NoMetal.png").path,
                "--json"
            ],
            environmentOverrides: ["MACPOLY_FORCE_NO_METAL": "1"]
        )
        XCTAssertEqual(noMetalRender.exitCode, 6)
        _ = try parseCLIJSON(noMetalRender.stdout)

        let noMetalInspect = try runCLI(
            executable: cliURL,
            arguments: ["inspect", windmillPkg.path, "--json"],
            environmentOverrides: ["MACPOLY_FORCE_NO_METAL": "1"]
        )
        XCTAssertEqual(noMetalInspect.exitCode, 0)
        _ = try parseCLIJSON(noMetalInspect.stdout)

        // Exit 130: SIGINT must leave unrelated files and other writers’ partials intact.
        if MTLCreateSystemDefaultDevice() != nil {
            let hdPkg = workDir.appendingPathComponent("WindmillHD.macpoly", isDirectory: true)
            _ = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: built.snapshot, to: hdPkg)
            let sigintDir = workDir.appendingPathComponent("SigintFrames", isDirectory: true)
            try FileManager.default.createDirectory(at: sigintDir, withIntermediateDirectories: true)
            let siblings = [".notes.tmp.keep", ".Turn-0000.png.tmp.\(UUID().uuidString.lowercased())"]
            for name in siblings {
                try Data(name.utf8).write(to: sigintDir.appendingPathComponent(name), options: .withoutOverwriting)
            }

            let proc = Process()
            proc.executableURL = cliURL
            proc.arguments = [
                "render", hdPkg.path,
                "--clip", "Turn",
                "--range", "0:47",
                "--output", sigintDir.path
            ]
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            try proc.run()

            // Wait for the job's own manifest, not the pre-existing siblings.
            let manifest = sigintDir.appendingPathComponent(RenderSequenceManifest.defaultFilename)
            let deadline = Date().addingTimeInterval(3.0)
            while proc.isRunning && Date() < deadline {
                if FileManager.default.fileExists(atPath: manifest.path) { break }
                Thread.sleep(forTimeInterval: 0.025)
            }
            if proc.isRunning {
                Darwin.kill(proc.processIdentifier, SIGINT)
            }
            proc.waitUntilExit()

            // Either SIGINT was handled gracefully (exit 130) or render finished rapidly on fast GPU
            if proc.terminationStatus != 0 {
                XCTAssertEqual(proc.terminationStatus, 130, "Interrupted CLI render must exit with code 130")
            }
            let entries = try FileManager.default.contentsOfDirectory(atPath: sigintDir.path)
            XCTAssertEqual(Set(entries.filter { $0.contains(".tmp.") }), Set(siblings))
            for name in siblings {
                XCTAssertEqual(try Data(contentsOf: sigintDir.appendingPathComponent(name)), Data(name.utf8))
            }
        }
    }

    // =========================================================================
    // MARK: - T18: Experience, Accessibility & Novice Error Recovery (UI-01..04)
    // =========================================================================

    func testT18ExperienceAccessibilityAndNoviceRecovery() throws {
        let registry = CommandRegistry.makeStandard()
        let requiredCommandIDs = [
            "app.commandPalette", "edit.undo", "edit.redo",
            "viewport.frameSelection", "viewport.frameScene",
            "mode.toggleEdit",
            "edit.domain.vertex", "edit.domain.edge", "edit.domain.face",
            "transform.move", "transform.rotate", "transform.scale",
            "model.extrude", "model.inset", "model.bevel",
            "animate.playPause", "animate.insertKey",
            "render.currentFrame"
        ]

        // 1. Every required UI-02 shortcut exists, has non-empty label/tooltip, and requires NO numpad or middle mouse
        for id in requiredCommandIDs {
            let desc = try XCTUnwrap(registry.descriptor(for: id), "Missing required command '\(id)'")
            XCTAssertFalse(desc.title.isEmpty)
            XCTAssertFalse(desc.tooltip.isEmpty)
            if let sc = desc.defaultShortcut {
                XCTAssertFalse(sc.key.lowercased().contains("numpad"), "Command '\(id)' must not require numpad")
                XCTAssertFalse(sc.key.lowercased().contains("middle"), "Command '\(id)' must not require middle mouse")
            }
        }
        XCTAssertEqual(registry.descriptor(for: "app.commandPalette")?.defaultShortcut, KeyShortcut(key: "p", modifiers: [.command, .shift]))
        XCTAssertFalse(registry.search(query: "extrude").isEmpty)
        XCTAssertFalse(registry.search(query: "palette").isEmpty)

        // 2. Duplicate keymap rejection in same scope + resetToDefaults
        var keymap = Keymap.makeDefault(from: registry)
        XCTAssertThrowsError(try keymap.bind(
            commandID: "transform.rotate",
            shortcut: KeyShortcut(key: "g"),
            in: .viewport
        )) { err in
            guard case PolyCoreError.duplicateShortcut = err else {
                XCTFail("Expected duplicateShortcut, got \(err)")
                return
            }
        }
        // Focused text field suppresses non-global shortcuts while keeping global shortcuts enabled
        let textFocusCtx = CommandContext(mode: .edit, canUndo: true, isTextFieldFocused: true)
        XCTAssertFalse(registry.evaluateAvailability(commandID: "transform.move", context: textFocusCtx).isEnabled)
        XCTAssertTrue(registry.evaluateAvailability(commandID: "edit.undo", context: textFocusCtx).isEnabled)
        keymap.resetToDefaults(using: registry)
        XCTAssertEqual(keymap.shortcut(for: "transform.move"), KeyShortcut(key: "g"))

        // 3. Searchable component list by persistent ID (UI-03)
        let cube = MeshHandle.cube(size: SIMD3<Double>(2, 2, 2))
        let vID = cube.vertices[0].id
        let eID = cube.edges[0].id
        let fID = cube.faces[0].id
        XCTAssertEqual(cube.findVertex(id: vID)?.id, vID)
        XCTAssertEqual(cube.findEdge(id: eID)?.id, eID)
        XCTAssertEqual(cube.findFace(id: fID)?.id, fID)
        XCTAssertNil(cube.findFace(id: 999_999_999))

        // 4a. Novice recovery: selecting a generated face on a modified mesh -> Apply Through Here (GEO-03 / UI-04)
        let hist = TransactionHistory(initialSnapshot: DocumentSnapshot.makeDefault(name: "NoviceStack"))
        let cubeObjID = try XCTUnwrap(hist.committedSnapshot.objects.values.first(where: { $0.name == "Cube" })?.id)
        let subMod = ModifierSpec(name: "Subdivide", kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
        XCTAssertTrue(hist.commit(command: .addModifier(objectID: cubeObjID, modifier: subMod)).isCommitted)
        let baseMeshID = try XCTUnwrap(hist.committedSnapshot.objects[cubeObjID]?.kind.meshData?.meshID)
        let baseMesh = try XCTUnwrap(hist.committedSnapshot.meshes[baseMeshID])
        let evaluated = ModifierStackEvaluator.evaluate(baseMesh: baseMesh, modifiers: [subMod], quality: .full)
        XCTAssertTrue(evaluated.isValid)
        XCTAssertGreaterThan(evaluated.mesh.faceCount, baseMesh.faceCount)
        let baseFaceIDs = Set(baseMesh.faces.map(\.id))
        let generatedFaces = evaluated.mesh.faces.map(\.id).filter { !baseFaceIDs.contains($0) }
        XCTAssertFalse(generatedFaces.isEmpty, "Subdivide must generate faces not present in base edit cage")

        let applied = try ModifierStackEvaluator.applyThrough(
            modifierID: subMod.id,
            in: [subMod],
            baseMesh: baseMesh
        )
        XCTAssertTrue(hist.commit(command: .applyModifiersThrough(
            objectID: cubeObjID,
            modifierID: subMod.id,
            evaluatedMesh: applied.mesh
        )).isCommitted)
        let bakedMeshID = try XCTUnwrap(hist.committedSnapshot.objects[cubeObjID]?.kind.meshData?.meshID)
        XCTAssertNotEqual(bakedMeshID, baseMeshID)
        XCTAssertEqual(hist.committedSnapshot.meshes[bakedMeshID]?.faceCount, 24)
        _ = try hist.undo().get()
        XCTAssertEqual(hist.committedSnapshot.objects[cubeObjID]?.kind.meshData?.meshID, baseMeshID)

        // 4b. Novice recovery: corrupt texture opens in explicit repair mode and recovers via Relink (DOC-02 / UI-04)
        let repairDir = try makeTempDirectory(name: "T18_CorruptTexture")
        let repairPkg = repairDir.appendingPathComponent("RepairScene.macpoly", isDirectory: true)
        let texGen = try FourQuadrantTextureGenerator.generatePNG(size: 64)
        let imgID = ImageID()
        let imgRes = ImageResource(id: imgID, name: "albedo.png", format: .png, width: 64, height: 64, encodedBytes: texGen.pngData)
        let repairHist = TransactionHistory(initialSnapshot: DocumentSnapshot.makeDefault(name: "RepairScene"))
        XCTAssertTrue(repairHist.commit(command: .addImage(image: imgRes)).isCommitted)
        let matID = try XCTUnwrap(repairHist.committedSnapshot.materials.keys.first)
        var mat = try XCTUnwrap(repairHist.committedSnapshot.materials[matID])
        mat.baseColorTexture = TextureBinding(imageID: imgID)
        XCTAssertTrue(repairHist.commit(command: .updateMaterial(material: mat)).isCommitted)
        _ = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: repairHist.committedSnapshot, to: repairPkg)

        // Corrupt image file bytes on disk
        let imgFile = repairPkg.appendingPathComponent("images/\(imgRes.sha256).png")
        try Data("CORRUPT_PNG_BYTES".utf8).write(to: imgFile)

        let repairLoad = try PackageReader().read(at: repairPkg)
        XCTAssertTrue(repairLoad.requiresRepair)
        XCTAssertFalse(repairLoad.snapshot.repairIssues.isEmpty)
        XCTAssertTrue(repairLoad.snapshot.repairIssues.first?.suggestedAction?.localizedCaseInsensitiveContains("relink") == true)
        // Normal save blocked until repaired
        XCTAssertThrowsError(try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: repairLoad.snapshot, to: repairPkg)) { err in
            guard case StorageError.repairRequired = err else {
                XCTFail("Expected repairRequired, got \(err)")
                return
            }
        }
        // Relink resolves repair mode cleanly and allows save
        let fixHist = TransactionHistory(initialSnapshot: repairLoad.snapshot)
        XCTAssertTrue(fixHist.commit(command: .relinkImage(imageID: imgID, newImage: imgRes)).isCommitted)
        XCTAssertTrue(fixHist.committedSnapshot.repairIssues.isEmpty)
        XCTAssertFalse(try XCTUnwrap(fixHist.committedSnapshot.images[imgID]).isMissingOrCorrupt)
        _ = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: fixHist.committedSnapshot, to: repairPkg)

        // 4c. Novice recovery: an edge on an open border returns a diagnostic ID & preserves the original mesh
        let subCube = try cube.deleteElements(domain: .face, elementIDs: [cube.faces[0].id]).get().mesh
        let hashBeforeBevel = subCube.contentHashHex
        let borderEdge = try XCTUnwrap(subCube.inspect().get().boundaryEdges.first)
        switch subCube.bevelEdges(edgeIDs: [borderEdge], width: 0.05, segments: 1) {
        case .success:
            XCTFail("Expected unsupportedJunction error when beveling a border edge")
        case .failure(.geometryFailure(let status, _, let diags)):
            XCTAssertEqual(status, .unsupportedJunction)
            XCTAssertFalse(diags.isEmpty)
            XCTAssertNotNil(diags.first?.targetEntity)
        case .failure(let other):
            XCTFail("Unexpected error for a border edge: \(other)")
        }
        XCTAssertEqual(subCube.contentHashHex, hashBeforeBevel)
    }

    // =========================================================================
    // MARK: - T19: 10,000+ Mutation Fuzzing & Reliability (DOC-02..04, ARCH-04)
    // =========================================================================

    func testT19FuzzingTenThousandMutationsAndReliability() async throws {
        var rng = SplitMix64(seed: 0x4D41_4350_4F4C_5919)

        // --- 1. 2,500 mutated .mpmesh binary buffers ---
        let validMesh = MeshHandle.cube(size: SIMD3<Double>(2, 2, 2))
        let validMPMesh = try validMesh.encodeMPMesh().get()
        var mpmeshRejected = 0

        for i in 0..<2_500 {
            let mutated: Data
            switch i % 10 {
            case 0:
                // Bad magic
                var d = validMPMesh
                d[0] = 0xFF; d[1] = 0x00
                mutated = d
            case 1:
                // Truncation
                let len = Int(rng.next() % UInt64(max(1, validMPMesh.count)))
                mutated = Data(validMPMesh.prefix(len))
            case 2:
                // Huge count / overflow injection in section directory
                var d = validMPMesh
                if d.count >= 48 {
                    let off = 24 + Int(rng.next() % UInt64(d.count - 32))
                    for k in 0..<8 { d[off + k] = 0xFF }
                }
                mutated = d
            case 3:
                // Random garbage buffer
                let len = Int(rng.next() % 256)
                mutated = rng.randomData(count: len)
            default:
                // Bit flips in valid buffer
                mutated = rng.flipRandomBits(in: validMPMesh, flipCount: 1 + Int(rng.next() % 8))
            }

            let res = MeshHandle.decodeMPMesh(data: mutated, allowReadOnlyFallback: (i % 2 == 0))
            if case .failure = res {
                mpmeshRejected += 1
            } else if case .success(let decoded) = res {
                // If an accidental mutation still formed a valid mesh, ensure bounds & validation don't crash
                _ = decoded.mesh.bounds
                _ = decoded.mesh.validate()
            }
        }
        XCTAssertGreaterThan(mpmeshRejected, 1_500, "Most mutated .mpmesh buffers should be cleanly rejected")

        // --- 2. 2,500 mutated .glb binary buffers ---
        let triSnap = try makeAsymmetricTexturedTriangleSnapshot()
        let (validGLB, _) = try GLBExporter.exportGLB(snapshot: triSnap, options: GLBExportOptions(approvedLosses: [.lighting]))
        var glbRejected = 0

        let hostileGLBs: [Data] = [
            makeRawGLB(json: #"{"asset":{"version":"2.0"},"buffers":[{"byteLength":16,"uri":"file:///etc/passwd"}]}"#, bin: Data(repeating: 0, count: 16)),
            makeRawGLB(json: #"{"asset":{"version":"2.0"},"buffers":[{"byteLength":16,"uri":"../../../etc/passwd"}]}"#, bin: Data(repeating: 0, count: 16)),
            makeRawGLB(json: #"{"asset":{"version":"2.0"},"asset":{"version":"2.0"}}"#, bin: nil),
            makeRawGLB(json: #"{"asset":{"version":"2.0"},"extensionsRequired":["KHR_draco_mesh_compression"]}"#, bin: nil),
            makeRawGLB(json: #"{"asset":{"version":"2.0"},"buffers":[{"byteLength":16}],"bufferViews":[{"buffer":0,"byteLength":16,"byteStride":3}],"accessors":[{"bufferView":0,"componentType":5126,"count":1,"type":"VEC3"}]}"#, bin: Data(repeating: 0, count: 16)),
            makeRawGLB(json: #"{"asset":{"version":"2.0"},"buffers":[{"byteLength":16}],"bufferViews":[{"buffer":0,"byteLength":16}],"accessors":[{"bufferView":0,"componentType":5126,"count":1,"type":"SCALAR","sparse":{"count":1}}]}"#, bin: Data(repeating: 0, count: 16)),
            makeRawGLB(json: #"{"asset":{"version":"2.0"},"skins":[{"joints":[0]}]}"#, bin: nil)
        ]
        for hostile in hostileGLBs {
            XCTAssertThrowsError(try GLBImporter.importGLB(data: hostile))
        }

        for i in 0..<2_500 {
            let mutated: Data
            switch i % 10 {
            case 0:
                mutated = hostileGLBs[i % hostileGLBs.count]
            case 1:
                var d = validGLB
                d[0] ^= 0x55
                mutated = d
            case 2:
                let len = Int(rng.next() % UInt64(max(1, validGLB.count)))
                mutated = Data(validGLB.prefix(len))
            case 3:
                // Corrupt declared chunk length to overflow
                var d = validGLB
                if d.count >= 20 {
                    d[12] = 0xFC; d[13] = 0xFF; d[14] = 0xFF; d[15] = 0x7F
                }
                mutated = d
            case 4:
                mutated = rng.randomData(count: Int(rng.next() % 192))
            default:
                mutated = rng.flipRandomBits(in: validGLB, flipCount: 1 + Int(rng.next() % 6))
            }

            do {
                let imported = try GLBImporter.importGLB(data: mutated)
                _ = imported.bounds
            } catch {
                glbRejected += 1
            }
        }
        XCTAssertGreaterThan(glbRejected, 1_500, "Most mutated .glb buffers should be cleanly rejected")

        // --- 3. 2,500 mutated .obj text inputs ---
        let validOBJText = """
        g Box
        v 0 0 0
        v 1 0 0
        v 1 1 0
        v 0 1 0
        vt 0 0
        vt 1 0
        vt 1 1
        vt 0 1
        f 1/1 2/2 3/3 4/4
        """
        let validOBJData = Data(validOBJText.utf8)
        let hostileOBJs: [Data] = [
            Data("mtllib ../../../etc/passwd\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8),
            Data("mtllib /etc/passwd\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8),
            Data("v NaN 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8),
            Data("v Inf 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8),
            Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 999999999\n".utf8),
            Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf -999 -1 -2\n".utf8),
            Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 1 2\n".utf8),
            Data([0xFF, 0xFE, 0x00, 0x80, 0xC0])
        ]

        // Verify mtllib traversal never reads external files and records OBJ_MTLLIB_IGNORED warning
        let mtlImport = try OBJExchange.importOBJ(data: hostileOBJs[0])
        XCTAssertTrue(mtlImport.report.warnings.contains(where: { $0.code == "OBJ_MTLLIB_IGNORED" }))

        var objHandled = 0
        for i in 0..<2_500 {
            let mutated: Data
            switch i % 8 {
            case 0:
                mutated = hostileOBJs[i % hostileOBJs.count]
            case 1:
                let idx = Int64(bitPattern: rng.next())
                mutated = Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 \(idx)\n".utf8)
            case 2:
                let len = Int(rng.next() % UInt64(validOBJData.count))
                mutated = Data(validOBJData.prefix(len))
            case 3:
                mutated = rng.randomData(count: Int(rng.next() % 128))
            default:
                mutated = rng.flipRandomBits(in: validOBJData, flipCount: 1 + Int(rng.next() % 6))
            }

            do {
                let res = try OBJExchange.importOBJ(data: mutated)
                _ = res.bounds
            } catch {
                // Expected safe rejection
            }
            objHandled += 1
        }
        XCTAssertEqual(objHandled, 2_500)

        // --- 4. 2,500 mutated .macpoly JSON / path / image headers + symlink rejection ---
        let validPNG = try FourQuadrantTextureGenerator.generatePNG(size: 64).pngData
        // Synthesize 99999x99999 PNG IHDR (must fail early before any bitmap allocation)
        var giantPNG = validPNG
        giantPNG[16] = 0x00; giantPNG[17] = 0x01; giantPNG[18] = 0x86; giantPNG[19] = 0x9F // 99999
        giantPNG[20] = 0x00; giantPNG[21] = 0x01; giantPNG[22] = 0x86; giantPNG[23] = 0x9F // 99999
        XCTAssertThrowsError(try ImageHeaderInspector.inspect(data: giantPNG, expectedFormat: .png, memberName: "images/giant.png"))

        // Synthesize 99999-class JPEG SOF0 header (65000 x 65000 > 8192 limit)
        let giantJPEG = Data([
            0xFF, 0xD8,
            0xFF, 0xC0, 0x00, 0x0B, 0x08,
            0xFD, 0xE8, // height = 65000
            0xFD, 0xE8, // width = 65000
            0x03, 0x01, 0x11, 0x00,
            0xFF, 0xD9
        ])
        XCTAssertThrowsError(try ImageHeaderInspector.inspect(data: giantJPEG, expectedFormat: .jpeg, memberName: "images/giant.jpg"))

        let deepJSON = Data((String(repeating: "{\"a\":", count: 300) + "1" + String(repeating: "}", count: 300)).utf8)
        let dupKeyJSON = Data(#"{"format":"com.macpoly.scene","format":"com.macpoly.scene"}"#.utf8)
        let invalidUTF8JSON = Data([0x7B, 0x22, 0xFF, 0xFE, 0x22, 0x3A, 0x31, 0x7D])
        let traversalPaths = ["../manifest.json", "meshes/../../etc/passwd", "/etc/passwd", "~/secret", "a\\b.json", "meshes/\0bad.mpmesh"]
        for badPath in traversalPaths {
            XCTAssertThrowsError(try PackagePathValidator.validateRelativeMemberPath(badPath))
        }

        var pkgFuzzCount = 0
        // Run deep-recursion JSON fuzzing on MainActor (8 MiB stack) so Debug -Onone 256-level nesting never hits the 512 KiB cooperative pool stack.
        let stage4RNG = rng
        let (finalStage4Count, updatedRNG) = await MainActor.run { () -> (Int, SplitMix64) in
            var localRNG = stage4RNG
            var count = 0
            for i in 0..<2_500 {
                switch i % 5 {
                case 0:
                    let sample = (i % 15 == 0) ? deepJSON : ((i % 10 == 0) ? dupKeyJSON : invalidUTF8JSON)
                    do {
                        _ = try CanonicalJSONParser.parse(data: sample, memberName: "fuzz.json")
                        XCTFail("Expected invalid JSON sample at iteration \(i) to throw")
                    } catch {
                        // Expected safe rejection
                    }
                case 1:
                    let raw = localRNG.flipRandomBits(in: Data(#"{"format":"com.macpoly.scene","major":1,"minor":0}"#.utf8), flipCount: 1 + Int(localRNG.next() % 5))
                    _ = try? CanonicalJSONParser.parse(data: raw, memberName: "fuzz.json")
                case 2:
                    let mutatedPNG = (i % 10 == 2) ? giantPNG : localRNG.flipRandomBits(in: validPNG, flipCount: 1 + Int(localRNG.next() % 6))
                    _ = try? ImageHeaderInspector.inspect(data: mutatedPNG, expectedFormat: .png, memberName: "images/fuzz.png")
                case 3:
                    let mutatedJPEG = (i % 10 == 3) ? giantJPEG : localRNG.flipRandomBits(in: giantJPEG, flipCount: 1 + Int(localRNG.next() % 4))
                    _ = try? ImageHeaderInspector.inspect(data: mutatedJPEG, expectedFormat: .jpeg, memberName: "images/fuzz.jpg")
                default:
                    let badPath = traversalPaths[i % traversalPaths.count] + "_\(localRNG.next() % 999)"
                    do {
                        try PackagePathValidator.validateRelativeMemberPath(badPath)
                        XCTFail("Expected traversal path '\(badPath)' to be rejected")
                    } catch {
                        // Expected safe rejection
                    }
                }
                count += 1
            }
            return (count, localRNG)
        }
        pkgFuzzCount = finalStage4Count
        rng = updatedRNG
        XCTAssertEqual(pkgFuzzCount, 2_500)

        // Real symlink inside package MUST be rejected with StorageError.symlinkRejected
        let symDir = try makeTempDirectory(name: "T19_Symlink")
        let symPkg = symDir.appendingPathComponent("SymlinkAttack.macpoly", isDirectory: true)
        _ = try PackageWriter(fileSystem: TestLocalFileSystem()).write(snapshot: DocumentSnapshot.makeDefault(name: "Sym"), to: symPkg)
        let outsideFile = symDir.appendingPathComponent("outside.txt")
        try Data("secret".utf8).write(to: outsideFile)
        try FileManager.default.createSymbolicLink(
            at: symPkg.appendingPathComponent("evil_link.json"),
            withDestinationURL: outsideFile
        )
        XCTAssertThrowsError(try PackageReader().read(at: symPkg)) { err in
            guard case StorageError.symlinkRejected = err else {
                XCTFail("Expected symlinkRejected, got \(err)")
                return
            }
        }

        // --- 5. 100 open/edit/save/close cycles with RecoveryManager ---
        let cycleDir = try makeTempDirectory(name: "T19_Cycles")
        let recoveryDir = cycleDir.appendingPathComponent("Recovery", isDirectory: true)
        let cyclePkg = cycleDir.appendingPathComponent("CycleDoc.macpoly", isDirectory: true)
        let recovery = RecoveryManager(baseDirectory: recoveryDir, fileSystem: TestLocalFileSystem())
        let writer = PackageWriter(fileSystem: TestLocalFileSystem())
        let reader = PackageReader()

        let initialCycle = DocumentSnapshot.makeDefault(name: "CycleDoc")
        var lastWrite = try writer.write(snapshot: initialCycle, to: cyclePkg)
        let cycleCubeID = try XCTUnwrap(initialCycle.objects.values.first(where: { $0.name == "Cube" })?.id)

        for cycle in 1...100 {
            let loaded = try reader.read(at: cyclePkg)
            XCTAssertEqual(loaded.manifest.generation, lastWrite.generation)

            let hist = TransactionHistory(initialSnapshot: loaded.snapshot)
            let newTransform = Transform(translation: SIMD3<Double>(Double(cycle) * 0.05, 0.0, 0.0))
            XCTAssertTrue(hist.commit(command: .setTransform(objectID: cycleCubeID, transform: newTransform)).isCommitted)

            // Write recovery checkpoint every 10th cycle and verify clean retirement on close
            if cycle % 10 == 0 {
                _ = try await recovery.writeCheckpoint(for: hist.committedSnapshot)
            }

            let writeRes = try writer.write(
                snapshot: hist.committedSnapshot,
                to: cyclePkg,
                options: PackageWriteOptions(
                    expectedGeneration: loaded.manifest.generation,
                    expectedFileIdentity: loaded.fileIdentity
                )
            )
            XCTAssertEqual(writeRes.generation, loaded.manifest.generation + 1)
            lastWrite = writeRes

            if cycle % 10 == 0 {
                try await recovery.retireCheckpoints(for: hist.committedSnapshot.documentID)
            }
        }

        let finalCycleLoad = try reader.read(at: cyclePkg)
        XCTAssertEqual(finalCycleLoad.manifest.generation, 101)
        let finalPos = try XCTUnwrap(finalCycleLoad.snapshot.objects[cycleCubeID]?.transform.translation)
        XCTAssertEqual(finalPos.x, 5.0, accuracy: 1e-6)
        let remainingRecoverables = try await recovery.discoverRecoverableDocuments()
        XCTAssertTrue(remainingRecoverables.isEmpty, "Clean close must retire all recovery checkpoints")
    }

    // =========================================================================
    // MARK: - T20: Deterministic Seed-421 Workload Smoke/Benchmark Check (PERF-01)
    // =========================================================================

    func testT20DeterministicSeed421WorkloadBenchmark() throws {
        // 50,000-triangle grid (250 x 100 quads * 2 triangles) with seed 421
        let fixedGridID = MeshID()
        let grid50kA = MeshHandle.sinusoidGrid(
            id: fixedGridID,
            quadsX: 250,
            quadsZ: 100,
            sizeX: 10.0,
            sizeZ: 4.0,
            amplitude: 0.05,
            seed: 421
        )
        let grid50kB = MeshHandle.sinusoidGrid(
            id: fixedGridID,
            quadsX: 250,
            quadsZ: 100,
            sizeX: 10.0,
            sizeZ: 4.0,
            amplitude: 0.05,
            seed: 421
        )
        XCTAssertEqual(grid50kA.faceCount, 50_000)
        XCTAssertEqual(ModifierStackEvaluator.derivedTriangleCount(of: grid50kA), 50_000)
        XCTAssertEqual(grid50kA.contentHashHex, grid50kB.contentHashHex, "Seed-421 grid must be deterministic")

        // 250,000-triangle grid (500 x 250 quads * 2 triangles) with seed 421
        let grid250k = MeshHandle.sinusoidGrid(
            quadsX: 500,
            quadsZ: 250,
            sizeX: 20.0,
            sizeZ: 10.0,
            amplitude: 0.08,
            seed: 421
        )
        XCTAssertEqual(grid250k.faceCount, 250_000)
        XCTAssertEqual(ModifierStackEvaluator.derivedTriangleCount(of: grid250k), 250_000)

        // Measure local proportional vertex edit + SceneEvaluator evaluation + display triangulation on 50k grid
        let centerVert = grid50kA.vertices[grid50kA.vertexCount / 2]
        let pivot = SIMD3<Double>(pgVec3d: centerVert.position)
        let moveMat = WindmillBuilder.makeTranslationMatrix(SIMD3<Double>(0.0, 0.12, 0.0))

        let editStart = CFAbsoluteTimeGetCurrent()
        let edited50k = try grid50kA.transformVertices(
            vertexIDs: [centerVert.id],
            transform: moveMat,
            pivot: pivot,
            proportional: true,
            proportionalRadius: 0.25,
            falloff: .smooth
        ).get().mesh
        let editElapsedMs = (CFAbsoluteTimeGetCurrent() - editStart) * 1000.0

        XCTAssertEqual(edited50k.faceCount, 50_000)
        XCTAssertNotEqual(edited50k.contentHashHex, grid50kA.contentHashHex)

        let rootCol = CollectionID()
        let objID = ObjectID()
        let benchSnap = DocumentSnapshot(
            name: "Bench50k",
            rootCollectionID: rootCol,
            collections: [rootCol: CollectionNode(id: rootCol, name: "Scene", objectIDs: [objID])],
            objects: [objID: SceneObject(id: objID, name: "Grid50k", collectionID: rootCol, kind: .mesh(MeshObjectData(meshID: edited50k.meshID)))],
            objectOrder: [objID],
            meshes: [edited50k.meshID: edited50k],
            meshNames: [edited50k.meshID: "Grid50k"]
        )
        let evaluator = SceneEvaluator()
        let evalStart = CFAbsoluteTimeGetCurrent()
        let packet = evaluator.evaluate(snapshot: benchSnap, frame: 0, quality: .viewport)
        let evalElapsedMs = (CFAbsoluteTimeGetCurrent() - evalStart) * 1000.0

        XCTAssertEqual(packet.stats.visibleTriangleCount, 50_000)
        XCTAssertEqual(packet.stats.displayTriangulations, 1)

        // Second evaluation with no mesh change must hit cache (zero new mesh evaluations/triangulations)
        let cachedPacket = evaluator.evaluate(snapshot: benchSnap, frame: 0, quality: .viewport)
        XCTAssertEqual(cachedPacket.stats.meshEvaluations, 0)
        XCTAssertEqual(cachedPacket.stats.displayTriangulations, 0)

        // Also triangulate the 250k grid once to verify clean display generation
        let tri250kStart = CFAbsoluteTimeGetCurrent()
        let dm250k = try grid250k.triangulateDisplay().get().displayMesh
        let tri250kMs = (CFAbsoluteTimeGetCurrent() - tri250kStart) * 1000.0
        XCTAssertEqual(dm250k.indexCount, 250_000 * 3)

        print(String(
            format: "[T20 Seed-421] 50k local proportional edit: %.2f ms | 50k eval+triangulate: %.2f ms | 250k triangulate: %.2f ms",
            editElapsedMs, evalElapsedMs, tri250kMs
        ))
    }

    // MARK: - Private Fixture Helpers

    private func makeAsymmetricTexturedTriangleSnapshot() throws -> DocumentSnapshot {
        let positions: [SIMD3<Double>] = [
            SIMD3<Double>(-0.9, -0.5, 0.0),
            SIMD3<Double>( 1.1, -0.3, 0.0),
            SIMD3<Double>( 0.2,  1.0, 0.0)
        ]
        let uvs: [SIMD2<Float>] = [
            SIMD2<Float>(0.0, 1.0),
            SIMD2<Float>(1.0, 1.0),
            SIMD2<Float>(0.5, 0.0)
        ]
        let meshID = MeshID()
        let triMesh = try MeshHandle.buildFromRaw(
            id: meshID,
            positions: positions,
            faceCornerCounts: [3],
            faceVertexIndices: [0, 1, 2],
            cornerUVs: uvs
        ).get().mesh

        let tex = try FourQuadrantTextureGenerator.generatePNG(size: 64)
        let img = ImageResource(name: "tri_quad.png", format: .png, width: tex.width, height: tex.height, encodedBytes: tex.pngData)
        let mat = MaterialResource(
            name: "TriMat",
            baseColorFactor: SIMD4<Double>(1, 1, 1, 1),
            baseColorTexture: TextureBinding(imageID: img.id)
        )

        let rootCol = CollectionID()
        let objID = ObjectID()
        return DocumentSnapshot(
            name: "AsymmetricTriangle",
            rootCollectionID: rootCol,
            collections: [rootCol: CollectionNode(id: rootCol, name: "Scene", objectIDs: [objID])],
            objects: [
                objID: SceneObject(
                    id: objID,
                    name: "Triangle",
                    collectionID: rootCol,
                    kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [mat.id]))
                )
            ],
            objectOrder: [objID],
            meshes: [meshID: triMesh],
            meshNames: [meshID: "Triangle"],
            materials: [mat.id: mat],
            images: [img.id: img]
        )
    }

    private func makeRawGLB(json: String, bin: Data?) -> Data {
        var jsonBytes = Data(json.utf8)
        while jsonBytes.count % 4 != 0 { jsonBytes.append(0x20) }

        var binBytes = bin ?? Data()
        while binBytes.count % 4 != 0 { binBytes.append(0x00) }

        var totalLen = 12 + 8 + jsonBytes.count
        if !binBytes.isEmpty {
            totalLen += 8 + binBytes.count
        }

        var out = Data()
        func appendLE(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        appendLE(GLBExporter.glbMagic)
        appendLE(2)
        appendLE(UInt32(totalLen))
        appendLE(UInt32(jsonBytes.count))
        appendLE(GLBExporter.chunkTypeJSON)
        out.append(jsonBytes)
        if !binBytes.isEmpty {
            appendLE(UInt32(binBytes.count))
            appendLE(GLBExporter.chunkTypeBIN)
            out.append(binBytes)
        }
        return out
    }
}

// MARK: - Deterministic Fuzzing PRNG

private struct SplitMix64: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func randomData(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            bytes[i] = UInt8(truncatingIfNeeded: next())
        }
        return Data(bytes)
    }

    mutating func flipRandomBits(in data: Data, flipCount: Int) -> Data {
        guard !data.isEmpty else { return data }
        var copy = data
        for _ in 0..<flipCount {
            let idx = Int(next() % UInt64(copy.count))
            let bit = UInt8(1 << (next() % 8))
            copy[idx] ^= bit
        }
        return copy
    }
}

extension AcceptanceIntegrationTests {
    func testQ08CreasedCageApplyUndoAndReopen() throws {
        var scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let meshID = try XCTUnwrap(object.kind.meshData?.meshID)
        let cage = try XCTUnwrap(scene.meshes[meshID])
        let crease = UInt32(PG_EDGE_CREASE.rawValue)
        let flagged = try cage.setEdgeFlags(edgeIDs: [cage.edges[0].id], setFlags: crease).get().mesh
        scene.meshes[meshID] = flagged.clone(withNewID: meshID)
        let history = TransactionHistory(initialSnapshot: scene)
        let refine = ModifierSpec(kind: .subdivide(levels: 4, viewportLevels: 1, preserveBoundaries: true,
                                                    pinBoundaryCorners: true))
        let array = ModifierSpec(kind: .array(count: 257, offset: SIMD3(2, 0, 0),
                                               rotationDegrees: .zero, scale: SIMD3(repeating: 1)))
        for stage in [refine, array] {
            XCTAssertTrue(history.commit(command: .addModifier(objectID: object.id, modifier: stage)).isCommitted)
        }
        let before = history.currentSnapshot
        let root = try makeTempDirectory()
        func check(_ name: String, _ snapshot: DocumentSnapshot) throws -> DocumentSnapshot {
            let url = root.appendingPathComponent(name + ".macpoly")
            let write = try PackageWriter().write(snapshot: snapshot, to: url)
            XCTAssertEqual(write.manifest.minimumReaderVersion, "1.2.0")
            XCTAssertEqual(write.manifest.requiredFeatures, ["extended-modifiers.v1"])
            let reopened = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(snapshot.semanticHash(), reopened.semanticHash())
            return reopened
        }
        let restored = try check("authored", before)
        let modifiers = try XCTUnwrap(restored.objects[object.id]?.kind.meshData?.modifiers)
        XCTAssertEqual(modifiers, [refine, array])
        let base = try XCTUnwrap(restored.meshes[meshID])
        XCTAssertNotEqual(base.edges[0].flags & crease, 0)
        let start = ContinuousClock.now
        let applied = try ModifierStackEvaluator.applyThrough(modifierID: refine.id, in: modifiers, baseMesh: base)
        XCTAssertEqual(applied.mesh.faceCount, 6 * 256)
        XCTAssertEqual(applied.mesh.edges.filter { $0.flags & crease != 0 }.count, 16)
        XCTAssertTrue(history.commit(command: .applyModifiersThrough(
            objectID: object.id, modifierID: refine.id, evaluatedMesh: applied.mesh)).isCommitted)
        let commit = ContinuousClock.now
        _ = try history.undo().get()
        XCTAssertEqual(before.semanticHash(), history.currentSnapshot.semanticHash())
        _ = try history.redo().get()
        let redo = ContinuousClock.now
        let baked = try check("applied", history.currentSnapshot)
        let end = ContinuousClock.now
        let result = try XCTUnwrap(baked.objects[object.id]?.kind.meshData)
        XCTAssertEqual(result.modifiers, [array])
        // Committing allocates a unique mesh ID. Normalize that one field
        // before comparing the full canonical hash, which includes the UUID.
        XCTAssertNotEqual(result.meshID, meshID)
        let expected = applied.mesh.clone(withNewID: result.meshID)
        XCTAssertEqual(baked.meshes[result.meshID]?.contentHashHex, expected.contentHashHex)
        print("Q08 apply and commit \(commit - start), undo and redo \(redo - commit), save and reopen \(end - redo)")
    }
}
