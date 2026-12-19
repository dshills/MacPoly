import XCTest
import CoreGraphics
import ImageIO
import Metal
import MetalKit
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry
import PolyMetal

final class PolyMetalTests: XCTestCase {

    // MARK: - Helpers

    private func makeSolidPNG(r: UInt8, g: UInt8, b: UInt8, a: UInt8, width: Int = 8, height: Int = 8) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = a
        }
        return try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: width, height: height, transparentBackground: true)
    }

    private func makeSplitAlphaPNG(width: Int = 16, height: Int = 16, leftAlpha: UInt8, rightAlpha: UInt8) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                bytes[idx] = 200
                bytes[idx + 1] = 200
                bytes[idx + 2] = 200
                bytes[idx + 3] = (x < width / 2) ? leftAlpha : rightAlpha
            }
        }
        return try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: width, height: height, transparentBackground: true)
    }

    private func makeQuadMesh(
        width: Double = 2.0,
        height: Double = 2.0,
        mirrorU: Bool = false
    ) throws -> MeshHandle {
        let hw = width * 0.5
        let hh = height * 0.5
        // Facing +Z, CCW winding
        let positions: [SIMD3<Double>] = [
            SIMD3<Double>(-hw, -hh, 0.0),
            SIMD3<Double>( hw, -hh, 0.0),
            SIMD3<Double>( hw,  hh, 0.0),
            SIMD3<Double>(-hw,  hh, 0.0)
        ]
        let uvs: [SIMD2<Float>] = mirrorU
            ? [SIMD2<Float>(1, 1), SIMD2<Float>(0, 1), SIMD2<Float>(0, 0), SIMD2<Float>(1, 0)]
            : [SIMD2<Float>(0, 1), SIMD2<Float>(1, 1), SIMD2<Float>(1, 0), SIMD2<Float>(0, 0)]

        let res = MeshHandle.buildFromRaw(
            positions: positions,
            faceCornerCounts: [4],
            faceVertexIndices: [0, 1, 2, 3],
            cornerUVs: uvs
        )
        return try res.get().mesh
    }

    private func makeAsymmetricTriangleMesh() throws -> MeshHandle {
        let positions: [SIMD3<Double>] = [
            SIMD3<Double>(-0.9, -0.5, 0.0),
            SIMD3<Double>( 1.1, -0.3, 0.0),
            SIMD3<Double>( 0.2,  1.0, 0.0)
        ]
        let res = MeshHandle.buildFromRaw(
            positions: positions,
            faceCornerCounts: [3],
            faceVertexIndices: [0, 1, 2],
            cornerUVs: [SIMD2<Float>(0, 1), SIMD2<Float>(1, 1), SIMD2<Float>(0.5, 0)]
        )
        return try res.get().mesh
    }

    private func decodePNGInfo(_ data: Data) throws -> (width: Int, height: Int, colorSpaceName: String?, rgba: [UInt8]) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw XCTSkip("Unable to decode PNG")
        }
        let csName = cg.colorSpace?.name as String?
        let w = cg.width
        let h = cg.height
        // Read straight bytes directly from CGImage data provider when 8-bit RGBA
        var out = [UInt8](repeating: 255, count: w * h * 4)
        if let provider = cg.dataProvider, let cfData = provider.data,
           let ptr = CFDataGetBytePtr(cfData), cg.bitsPerComponent == 8 {
            let bpr = cg.bytesPerRow
            if cg.bitsPerPixel == 32 {
                for y in 0..<h {
                    let row = ptr.advanced(by: y * bpr)
                    for x in 0..<w {
                        let d = (y * w + x) * 4
                        let s = x * 4
                        out[d] = row[s]
                        out[d + 1] = row[s + 1]
                        out[d + 2] = row[s + 2]
                        out[d + 3] = row[s + 3]
                    }
                }
            } else if cg.bitsPerPixel == 24 {
                for y in 0..<h {
                    let row = ptr.advanced(by: y * bpr)
                    for x in 0..<w {
                        let d = (y * w + x) * 4
                        let s = x * 3
                        out[d] = row[s]
                        out[d + 1] = row[s + 1]
                        out[d + 2] = row[s + 2]
                        out[d + 3] = 255
                    }
                }
            }
        }
        return (w, h, csName, out)
    }

    // MARK: - 1. Module Version, Struct Layouts & Shader Parity

    func testVersionAndStructLayouts() throws {
        XCTAssertEqual(PolyMetalModule.version, "1.0.0")
        XCTAssertEqual(MemoryLayout<PGDisplayVertex>.stride, 72)
        XCTAssertEqual(MemoryLayout<FrameUniforms>.stride, 288)
        XCTAssertEqual(MemoryLayout<InstanceUniforms>.stride, 144)
        XCTAssertEqual(MemoryLayout<MaterialUniforms>.stride, 64)
        XCTAssertEqual(MemoryLayout<LightUniform>.stride, 64)
        XCTAssertEqual(MemoryLayout<ResolveUniforms>.stride, 16)
        XCTAssertEqual(MemoryLayout<OverlayVertex>.stride, 32)
        XCTAssertFalse(ShaderSources.macPolyShadersMSL.isEmpty)

        // Verify canonical embedded MSL matches Sources/PolyMetal/Shaders/MacPolyShaders.metal on disk when running from repo
        let thisFile = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let metalFile = repoRoot.appendingPathComponent("Sources/PolyMetal/Shaders/MacPolyShaders.metal")
        if FileManager.default.fileExists(atPath: metalFile.path) {
            let diskSource = try String(contentsOf: metalFile, encoding: .utf8)
            XCTAssertEqual(
                diskSource.trimmingCharacters(in: .whitespacesAndNewlines),
                ShaderSources.macPolyShadersMSL.trimmingCharacters(in: .whitespacesAndNewlines),
                "ShaderSources.macPolyShadersMSL must remain identical to Sources/PolyMetal/Shaders/MacPolyShaders.metal"
            )
        }
    }

    // MARK: - 2. PLAT-01: Missing / Lost Metal Device Resilience

    @MainActor
    func testNoMetalDeviceGracefulHandling_PLAT01() {
        XCTAssertThrowsError(try OffscreenRenderer(device: nil)) { error in
            XCTAssertEqual(error as? PolyMetalError, .noMetalDevice)
        }

        let viewport = MetalViewportRenderer(device: nil)
        XCTAssertFalse(viewport.isDeviceAvailable)
        XCTAssertNotNil(viewport.deviceFailureMessage)

        let selObj = ObjectID()
        viewport.overlayContext.selection = SelectionState(selectedObjectIDs: [selObj], activeObjectID: selObj)

        // Simulated device loss preserves selection and reports recovery message
        viewport.handleDeviceLoss(reason: "Simulated GPU removal")
        XCTAssertFalse(viewport.isDeviceAvailable)
        XCTAssertEqual(viewport.overlayContext.selection.selectedObjectIDs, [selObj])
        XCTAssertEqual(viewport.overlayContext.selection.activeObjectID, selObj)
        XCTAssertTrue(viewport.deviceFailureMessage?.contains("recovery") == true)
    }

    // MARK: - 3. T04: CPU/Hybrid Picking, 6-pt Tolerance, Tie-Breaking, Box Select, X-Ray, Stale Rejection

    func testT04_PickingToleranceTieBreakingBoxSelectXRayAndStaleRejection() throws {
        // Build a scene with 3 cubes:
        // 1. Front cube at origin (visible, unlocked)
        // 2. Back cube behind it at Z = -4 (visible, unlocked)
        // 3. Locked cube to the right at X = +4
        // 4. Hidden cube to the left at X = -4
        let rootColID = CollectionID()
        let frontID = ObjectID()
        let backID = ObjectID()
        let lockedID = ObjectID()
        let hiddenID = ObjectID()
        let camID = ObjectID()
        let cubeMeshID = MeshID()
        let cubeMesh = MeshHandle.cube(id: cubeMeshID, size: SIMD3<Double>(2, 2, 2))

        let frontObj = SceneObject(id: frontID, name: "FrontCube", collectionID: rootColID, transform: .identity, kind: .mesh(MeshObjectData(meshID: cubeMeshID)))
        let backObj = SceneObject(id: backID, name: "BackCube", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(0, 0, -4)), kind: .mesh(MeshObjectData(meshID: cubeMeshID)))
        let lockedObj = SceneObject(id: lockedID, name: "LockedCube", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(4, 0, 0)), locked: true, kind: .mesh(MeshObjectData(meshID: cubeMeshID)))
        let hiddenObj = SceneObject(id: hiddenID, name: "HiddenCube", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(-4, 0, 0)), viewportVisible: false, kind: .mesh(MeshObjectData(meshID: cubeMeshID)))
        let camObj = SceneObject(
            id: camID,
            name: "Cam",
            collectionID: rootColID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 10), target: .zero),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36.0)))
        )

        let rootCol = CollectionNode(id: rootColID, name: "Scene", objectIDs: [frontID, backID, lockedID, hiddenID, camID])
        let snapshot = DocumentSnapshot(
            rootCollectionID: rootColID,
            collections: [rootColID: rootCol],
            objects: [frontID: frontObj, backID: backObj, lockedID: lockedObj, hiddenID: hiddenObj, camID: camObj],
            objectOrder: [frontID, backID, lockedID, hiddenID, camID],
            meshes: [cubeMeshID: cubeMesh]
        )

        let evaluator = SceneEvaluator()
        let viewport1x = ViewportMetrics(boundsWidth: 800, boundsHeight: 600, drawableWidth: 800, drawableHeight: 600, origin: .topLeft)
        let viewport2x = ViewportMetrics(boundsWidth: 800, boundsHeight: 600, drawableWidth: 1600, drawableHeight: 1200, origin: .bottomLeft)
        let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: 800.0 / 600.0)

        // Coordinate mapping check: bottom-left (400, 300) at 2x -> drawable pixel (800, 600)
        let px2x = viewport2x.toDrawablePixel(SIMD2<Double>(400, 300))
        XCTAssertEqual(px2x?.x, 800)
        XCTAssertEqual(px2x?.y, 600)

        // 1. Center click hits frontmost cube (not back cube)
        let centerOutcome = PickService.pickObject(at: SIMD2<Double>(400, 300), viewport: viewport1x, packet: packet)
        guard case .hit(let centerHit) = centerOutcome else {
            return XCTFail("Expected front cube hit at screen center")
        }
        XCTAssertEqual(centerHit.objectID, frontID)

        // 2. Clicking locked cube returns empty; clicking hidden cube returns empty
        let lockedProj = CameraMath.project(worldPoint: SIMD3<Double>(4, 0, 0), viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: viewport1x.logicalSize)!
        if case .hit = PickService.pickObject(at: SIMD2<Double>(lockedProj.x, lockedProj.y), viewport: viewport1x, packet: packet) {
            XCTFail("Locked object must not be pickable")
        }
        let hiddenProj = CameraMath.project(worldPoint: SIMD3<Double>(-4, 0, 0), viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: viewport1x.logicalSize)!
        if case .hit = PickService.pickObject(at: SIMD2<Double>(hiddenProj.x, hiddenProj.y), viewport: viewport1x, packet: packet) {
            XCTFail("Hidden object must not be pickable")
        }

        // 3. Component picking: 6-point logical tolerance inside & outside
        let frontVert = cubeMesh.vertices.first { $0.position.z > 0.5 && $0.position.x > 0.5 && $0.position.y > 0.5 }!
        let vProj = CameraMath.project(worldPoint: SIMD3<Double>(pgVec3d: frontVert.position), viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: viewport1x.logicalSize)!
        // Inside 6-pt tolerance (+5.0 pt offset)
        let insideOutcome = PickService.pickComponent(
            at: SIMD2<Double>(vProj.x + 5.0, vProj.y),
            viewport: viewport1x,
            packet: packet,
            activeObjectID: frontID,
            domain: .vertex,
            xRay: false
        )
        guard case .hit(let vHit) = insideOutcome else {
            return XCTFail("Expected vertex hit within 6-pt tolerance")
        }
        XCTAssertEqual(vHit.elementID, frontVert.id)

        // Outside 6-pt tolerance (+9.0 pt offset diagonally outward from corner)
        let outsideOutcome = PickService.pickComponent(
            at: SIMD2<Double>(vProj.x + 9.0, vProj.y - 9.0),
            viewport: viewport1x,
            packet: packet,
            activeObjectID: frontID,
            domain: .vertex,
            xRay: false
        )
        if case .hit = outsideOutcome {
            XCTFail("Should miss vertex outside 6-pt tolerance")
        }

        // 4. Tie-breaking by depth then persistent ID (ortho view looking straight down -Z so front & back vertices overlap!)
        let orthoCam = CameraOverride.lookAt(
            eye: SIMD3<Double>(0, 0, 10),
            target: .zero,
            projection: .orthographic(width: 6.0),
            aspectRatio: 800.0 / 600.0
        )
        let orthoPacket = evaluator.evaluate(snapshot: snapshot, cameraOverride: orthoCam, aspectRatio: 800.0 / 600.0)
        let backVert = cubeMesh.vertices.first { $0.position.z < -0.5 && $0.position.x > 0.5 && $0.position.y > 0.5 }!
        let orthoProj = CameraMath.project(worldPoint: SIMD3<Double>(pgVec3d: frontVert.position), viewProjection: orthoPacket.activeCamera.viewProjMatrix, viewportSize: viewport1x.logicalSize)!

        // Even with X-ray ON, overlapping vertices at identical screen coords break tie by depth -> frontVert wins!
        let tieDepthOutcome = PickService.pickComponent(
            at: SIMD2<Double>(orthoProj.x, orthoProj.y),
            viewport: viewport1x,
            packet: orthoPacket,
            activeObjectID: frontID,
            domain: .vertex,
            xRay: true
        )
        guard case .hit(let tieHit) = tieDepthOutcome else {
            return XCTFail("Expected overlapping vertex hit in ortho X-ray")
        }
        XCTAssertEqual(tieHit.elementID, frontVert.id, "Closer depth vertex must win tie over back vertex")
        XCTAssertNotEqual(tieHit.elementID, backVert.id)

        // Direct persistent ID tie-breaker verification
        let candLow = ComponentPickHit(objectID: frontID, domain: .vertex, elementID: 10, screenDistancePoints: 1.0, ndcDepth: 0.5, worldPoint: .zero)
        let candHigh = ComponentPickHit(objectID: frontID, domain: .vertex, elementID: 42, screenDistancePoints: 1.0, ndcDepth: 0.5, worldPoint: .zero)
        XCTAssertTrue(PickService.isBetterComponentHit(candLow, than: candHigh))
        XCTAssertFalse(PickService.isBetterComponentHit(candHigh, than: candLow))

        // 5. Box select & X-ray occlusion: front-only selects 4 front vertices; X-ray selects all 8!
        let fullBox = CGRect(x: 0, y: 0, width: 800, height: 600)
        guard case .hit(let nonXRayVerts) = PickService.boxSelectComponents(
            rect: fullBox,
            viewport: viewport1x,
            packet: orthoPacket,
            activeObjectID: frontID,
            domain: .vertex,
            xRay: false
        ) else {
            return XCTFail("Expected box select vertices")
        }
        guard case .hit(let xRayVerts) = PickService.boxSelectComponents(
            rect: fullBox,
            viewport: viewport1x,
            packet: orthoPacket,
            activeObjectID: frontID,
            domain: .vertex,
            xRay: true
        ) else {
            return XCTFail("Expected X-ray box select vertices")
        }
        XCTAssertEqual(nonXRayVerts.count, 4, "Non-X-ray ortho box select on cube should select only the 4 unoccluded front vertices")
        XCTAssertEqual(xRayVerts.count, 8, "X-ray box select on cube should select all 8 vertices including occluded back vertices")

        // 6. Stale pick rejection when camera moves or viewport resizes
        let oldToken = PickContextToken(packet: packet, viewport: viewport1x)
        let movedCam = CameraOverride.lookAt(eye: SIMD3<Double>(5, 2, 10), target: .zero, aspectRatio: 800.0 / 600.0)
        let movedPacket = evaluator.evaluate(snapshot: snapshot, cameraOverride: movedCam, aspectRatio: 800.0 / 600.0)
        let staleOutcome = PickService.pickObject(
            at: SIMD2<Double>(400, 300),
            viewport: viewport1x,
            packet: movedPacket,
            expectedContext: oldToken
        )
        guard case .stale = staleOutcome else {
            return XCTFail("Expected stale pick rejection after camera moved")
        }

        let resizedViewport = ViewportMetrics(boundsWidth: 1024, boundsHeight: 768, drawableWidth: 1024, drawableHeight: 768, origin: .topLeft)
        let resizedStale = PickService.pickObject(
            at: SIMD2<Double>(400, 300),
            viewport: resizedViewport,
            packet: packet,
            expectedContext: oldToken
        )
        guard case .stale = resizedStale else {
            return XCTFail("Expected stale pick rejection after viewport resize")
        }
    }

    // MARK: - 4. sRGB PNG Codec Verification (Runs Everywhere)

    func testSRGBPNGEncodingAndStraightAlphaCodec() throws {
        let w = 333
        let h = 217
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let idx = (y * w + x) * 4
                if x < 100 {
                    rgba[idx] = 0; rgba[idx + 1] = 0; rgba[idx + 2] = 0; rgba[idx + 3] = 0
                } else if x < 200 {
                    // Straight semi-transparent pixel
                    rgba[idx] = 240; rgba[idx + 1] = 120; rgba[idx + 2] = 60; rgba[idx + 3] = 128
                } else {
                    rgba[idx] = 180; rgba[idx + 1] = 90; rgba[idx + 2] = 45; rgba[idx + 3] = 255
                }
            }
        }
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: w, height: h, transparentBackground: true)
        let decoded = try decodePNGInfo(png)
        XCTAssertEqual(decoded.width, w)
        XCTAssertEqual(decoded.height, h)
        XCTAssertEqual(decoded.colorSpaceName, CGColorSpace.sRGB as String)

        // Check straight semi-transparent pixel preserved cleanly
        let midIdx = (100 * w + 150) * 4
        XCTAssertEqual(decoded.rgba[midIdx], 240)
        XCTAssertEqual(decoded.rgba[midIdx + 1], 120)
        XCTAssertEqual(decoded.rgba[midIdx + 2], 60)
        XCTAssertEqual(decoded.rgba[midIdx + 3], 128)
    }

    // MARK: - 5. T00 (GPU): Asymmetric Triangle & Cube Projection Parity at 1x & 2x + Nil Drawable

    @MainActor
    func testT00_MetalProjectionParity1xAnd2xAndDeviceResilience() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in sandboxed test environment")
        }

        let offscreen = try OffscreenRenderer(device: device)
        let triMeshID = MeshID()
        let triMesh = try makeAsymmetricTriangleMesh()
        let rootColID = CollectionID()
        let triObjID = ObjectID()
        let camID = ObjectID()

        let triObj = SceneObject(id: triObjID, name: "AsymTri", collectionID: rootColID, transform: .identity, kind: .mesh(MeshObjectData(meshID: triMeshID)))
        let camObj = SceneObject(
            id: camID,
            name: "Cam",
            collectionID: rootColID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0.2, 0.1, 4.5), target: .zero),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36.0)))
        )
        let snapshot = DocumentSnapshot(
            rootCollectionID: rootColID,
            collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [triObjID, camID])],
            objects: [triObjID: triObj, camID: camObj],
            objectOrder: [triObjID, camID],
            meshes: [triMeshID: triMesh]
        )

        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: 320.0 / 240.0)
        let expectedPickID = packet.instances.first!.pickID

        // Verify at both 1x (320x240) and 2x (640x480 over 320x240 logical points)
        for scale in [1, 2] {
            let vp = ViewportMetrics(
                boundsWidth: 320,
                boundsHeight: 240,
                drawableWidth: 320 * scale,
                drawableHeight: 240 * scale,
                origin: .topLeft
            )
            let gpuPick = try offscreen.renderObjectPickIDBuffer(packet: packet, viewport: vp)

            // Compute CPU projected bounding box and centroid in drawable pixels
            var cpuMinX = Double.infinity, cpuMaxX = -Double.infinity
            var cpuMinY = Double.infinity, cpuMaxY = -Double.infinity
            var centroid = SIMD2<Double>.zero
            for v in triMesh.vertices {
                let p = CameraMath.project(
                    worldPoint: SIMD3<Double>(pgVec3d: v.position),
                    viewProjection: packet.activeCamera.viewProjMatrix,
                    viewportSize: SIMD2<Double>(Double(vp.drawableWidth), Double(vp.drawableHeight))
                )!
                cpuMinX = min(cpuMinX, p.x); cpuMaxX = max(cpuMaxX, p.x)
                cpuMinY = min(cpuMinY, p.y); cpuMaxY = max(cpuMaxY, p.y)
                centroid += SIMD2<Double>(p.x, p.y)
            }
            centroid /= 3.0

            // Check centroid pixel is hit with exact pickID
            XCTAssertEqual(gpuPick.readID(pixelX: Int(centroid.x), pixelY: Int(centroid.y)), expectedPickID)

            // Compute GPU rendered centroid & silhouette bounds (pixel centers at x + 0.5, y + 0.5)
            var gpuMinX = vp.drawableWidth, gpuMaxX = -1
            var gpuMinY = vp.drawableHeight, gpuMaxY = -1
            var sumX = 0.0, sumY = 0.0, hitCount = 0
            for y in 0..<vp.drawableHeight {
                for x in 0..<vp.drawableWidth {
                    if gpuPick.readID(pixelX: x, pixelY: y) == expectedPickID {
                        gpuMinX = min(gpuMinX, x); gpuMaxX = max(gpuMaxX, x)
                        gpuMinY = min(gpuMinY, y); gpuMaxY = max(gpuMaxY, y)
                        sumX += Double(x) + 0.5
                        sumY += Double(y) + 0.5
                        hitCount += 1
                    }
                }
            }
            XCTAssertGreaterThan(hitCount, 100)
            let gpuCentroidX = sumX / Double(hitCount)
            let gpuCentroidY = sumY / Double(hitCount)
            XCTAssertLessThanOrEqual(abs(gpuCentroidX - centroid.x), 1.0, "Triangle centroid X must match CPU projection within 1px")
            XCTAssertLessThanOrEqual(abs(gpuCentroidY - centroid.y), 1.0, "Triangle centroid Y must match CPU projection within 1px")
            XCTAssertLessThanOrEqual(abs((Double(gpuMinX) + 0.5) - cpuMinX), 1.5, "1x/2x minX parity")
            XCTAssertLessThanOrEqual(abs((Double(gpuMaxX) + 0.5) - cpuMaxX), 1.5, "1x/2x maxX parity")
            XCTAssertLessThanOrEqual(abs((Double(gpuMinY) + 0.5) - cpuMinY), 1.5, "1x/2x minY parity")
            XCTAssertLessThanOrEqual(abs((Double(gpuMaxY) + 0.5) - cpuMaxY), 1.5, "1x/2x maxY parity")

            // Also verify exact cube silhouette bounds within 1.0 pixel at 1x and 2x
            let cubeSnap = DocumentSnapshot.makeDefault(name: "T00Cube")
            let cubePacket = evaluator.evaluate(snapshot: cubeSnap, aspectRatio: 320.0 / 240.0)
            let cubeInst = cubePacket.instances.first!
            let cubeMesh = cubePacket.meshes[cubeInst.contentKey]!.meshHandle
            let cubePick = try offscreen.renderObjectPickIDBuffer(packet: cubePacket, viewport: vp)
            var cMinX = Double.infinity, cMaxX = -Double.infinity
            var cMinY = Double.infinity, cMaxY = -Double.infinity
            for v in cubeMesh.vertices {
                let p = CameraMath.project(
                    worldPoint: cubeInst.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position)),
                    viewProjection: cubePacket.activeCamera.viewProjMatrix,
                    viewportSize: SIMD2<Double>(Double(vp.drawableWidth), Double(vp.drawableHeight))
                )!
                cMinX = min(cMinX, p.x); cMaxX = max(cMaxX, p.x)
                cMinY = min(cMinY, p.y); cMaxY = max(cMaxY, p.y)
            }
            var gMinX = vp.drawableWidth, gMaxX = -1, gMinY = vp.drawableHeight, gMaxY = -1
            for y in 0..<vp.drawableHeight {
                for x in 0..<vp.drawableWidth {
                    if cubePick.readID(pixelX: x, pixelY: y) == cubeInst.pickID {
                        gMinX = min(gMinX, x); gMaxX = max(gMaxX, x)
                        gMinY = min(gMinY, y); gMaxY = max(gMaxY, y)
                    }
                }
            }
            XCTAssertLessThanOrEqual(abs(Double(gMinX) - cMinX), 1.0, "Cube minX within 1px at \(scale)x")
            XCTAssertLessThanOrEqual(abs(Double(gMaxX + 1) - cMaxX), 1.0, "Cube maxX within 1px at \(scale)x")
            XCTAssertLessThanOrEqual(abs(Double(gMinY) - cMinY), 1.0, "Cube minY within 1px at \(scale)x")
            XCTAssertLessThanOrEqual(abs(Double(gMaxY + 1) - cMaxY), 1.0, "Cube maxY within 1px at \(scale)x")
        }

        // Detached MTKView nil-drawable & device-loss recovery resilience
        let viewport = MetalViewportRenderer(device: device)
        XCTAssertTrue(viewport.isDeviceAvailable)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), device: device)
        viewport.attach(to: view)
        viewport.currentPacket = packet
        viewport.overlayContext.selection.selectSingleObject(triObjID)
        // Draw on detached view (no window -> nil drawable) must not crash or clear selection
        viewport.draw(in: view)
        XCTAssertEqual(viewport.overlayContext.selection.activeObjectID, triObjID)

        // Simulated display swap / resize + device loss + recovery
        viewport.mtkView(view, drawableSizeWillChange: CGSize(width: 640, height: 480))
        viewport.handleDeviceLoss()
        XCTAssertFalse(viewport.isDeviceAvailable)
        XCTAssertEqual(viewport.overlayContext.selection.activeObjectID, triObjID)
        XCTAssertTrue(viewport.configureWithDevice(device))
        XCTAssertTrue(viewport.isDeviceAvailable)
        XCTAssertEqual(viewport.overlayContext.selection.activeObjectID, triObjID)
    }

    // MARK: - 5b. T04 (GPU): Offscreen R32Uint ID Pass Picking & Silhouette Box Select at 1x & 2x

    func testT04_GPUPickPassAndBoxSelectAt1xAnd2x() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in sandboxed test environment")
        }

        let offscreen = try OffscreenRenderer(device: device)
        let rootColID = CollectionID()
        let frontID = ObjectID(), sideID = ObjectID(), lockedID = ObjectID(), hiddenID = ObjectID(), camID = ObjectID()
        let cubeMeshID = MeshID()
        let cubeMesh = MeshHandle.cube(id: cubeMeshID, size: SIMD3<Double>(1.6, 1.6, 1.6))

        let snapshot = DocumentSnapshot(
            rootCollectionID: rootColID,
            collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [frontID, sideID, lockedID, hiddenID, camID])],
            objects: [
                frontID: SceneObject(id: frontID, name: "Front", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(-1.5, 0, 0)), kind: .mesh(MeshObjectData(meshID: cubeMeshID))),
                sideID: SceneObject(id: sideID, name: "Side", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(1.5, 0, 0)), kind: .mesh(MeshObjectData(meshID: cubeMeshID))),
                lockedID: SceneObject(id: lockedID, name: "Locked", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(0, 2.2, 0)), locked: true, kind: .mesh(MeshObjectData(meshID: cubeMeshID))),
                hiddenID: SceneObject(id: hiddenID, name: "Hidden", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(0, -2.2, 0)), viewportVisible: false, kind: .mesh(MeshObjectData(meshID: cubeMeshID))),
                camID: SceneObject(id: camID, name: "Cam", collectionID: rootColID, transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 10), target: .zero), kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36.0))))
            ],
            objectOrder: [frontID, sideID, lockedID, hiddenID, camID],
            meshes: [cubeMeshID: cubeMesh]
        )

        let packet = SceneEvaluator().evaluate(snapshot: snapshot, aspectRatio: 400.0 / 300.0)
        for scale in [1, 2] {
            let vp = ViewportMetrics(boundsWidth: 400, boundsHeight: 300, drawableWidth: 400 * scale, drawableHeight: 300 * scale, origin: .topLeft)
            let gpuPick = try offscreen.renderObjectPickIDBuffer(packet: packet, viewport: vp)

            let frontProj = CameraMath.project(worldPoint: SIMD3<Double>(-1.5, 0, 0), viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: vp.logicalSize)!
            let sideProj = CameraMath.project(worldPoint: SIMD3<Double>(1.5, 0, 0), viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: vp.logicalSize)!
            let lockedProj = CameraMath.project(worldPoint: SIMD3<Double>(0, 2.2, 0), viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: vp.logicalSize)!

            guard case .hit(let h1) = PickService.pickObject(at: SIMD2<Double>(frontProj.x, frontProj.y), viewport: vp, packet: packet, gpuPickBuffer: gpuPick) else {
                return XCTFail("Expected GPU pick hit on Front cube at \(scale)x")
            }
            XCTAssertEqual(h1.objectID, frontID)

            guard case .hit(let h2) = PickService.pickObject(at: SIMD2<Double>(sideProj.x, sideProj.y), viewport: vp, packet: packet, gpuPickBuffer: gpuPick) else {
                return XCTFail("Expected GPU pick hit on Side cube at \(scale)x")
            }
            XCTAssertEqual(h2.objectID, sideID)

            if case .hit = PickService.pickObject(at: SIMD2<Double>(lockedProj.x, lockedProj.y), viewport: vp, packet: packet, gpuPickBuffer: gpuPick) {
                XCTFail("Locked cube must not be rendered into GPU pick buffer")
            }

            // Full-screen GPU silhouette box select must return exactly [frontID, sideID]
            guard case .hit(let boxed) = PickService.boxSelectObjects(rect: CGRect(x: 0, y: 0, width: 400, height: 300), viewport: vp, packet: packet, gpuPickBuffer: gpuPick) else {
                return XCTFail("Expected GPU box select hit")
            }
            XCTAssertEqual(Set(boxed), Set([frontID, sideID]))
        }
    }

    // MARK: - 6. T13 (GPU): sRGB 0.5 -> ~0.214, Linear Data 0.5 -> 0.5, Mirrored UV Normals, Alpha Cutoff, Point & Spot Lights

    func testT13_MaterialsLinearityMirroredNormalsAlphaCutoffAndLights() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in sandboxed test environment")
        }

        let offscreen = try OffscreenRenderer(device: device)
        let evaluator = SceneEvaluator()

        // --- A. Unlit diagnostic patch: sRGB 0.5 -> linear ~0.214 (±0.002) & linear data 0.5 -> 0.5 (±0.002) ---
        do {
            // Byte 128/255 = 0.5019608 -> sRGB decode = 0.21586 (within 0.0019 of 0.214), linear = 0.50196 (within 0.002 of 0.5)
            let patchPNG = try makeSolidPNG(r: 128, g: 128, b: 128, a: 255)
            let baseImg = ImageResource(name: "sRGB05", format: .png, width: 8, height: 8, encodedBytes: patchPNG)
            let dataImg = ImageResource(name: "Linear05", format: .png, width: 8, height: 8, encodedBytes: patchPNG)

            let mat = MaterialResource(
                name: "DiagMat",
                baseColorFactor: SIMD4<Double>(1, 1, 1, 1),
                metallicFactor: 1.0,
                roughnessFactor: 1.0,
                occlusionStrength: 1.0,
                baseColorTexture: TextureBinding(imageID: baseImg.id, minFilter: .nearest, magFilter: .nearest),
                metallicRoughnessTexture: TextureBinding(imageID: dataImg.id, minFilter: .nearest, magFilter: .nearest),
                occlusionTexture: TextureBinding(imageID: dataImg.id, minFilter: .nearest, magFilter: .nearest)
            )
            let quadMesh = try makeQuadMesh(width: 4, height: 4)
            let rootColID = CollectionID()
            let objID = ObjectID()
            let camID = ObjectID()
            let snapshot = DocumentSnapshot(
                rootCollectionID: rootColID,
                collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [objID, camID])],
                objects: [
                    objID: SceneObject(id: objID, name: "Patch", collectionID: rootColID, kind: .mesh(MeshObjectData(meshID: quadMesh.meshID, materialSlots: [mat.id]))),
                    camID: SceneObject(id: camID, name: "Cam", collectionID: rootColID, transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 3), target: .zero), kind: .camera(CameraData(projection: .orthographic(width: 2.0))))
                ],
                objectOrder: [objID, camID],
                meshes: [quadMesh.meshID: quadMesh],
                materials: [mat.id: mat],
                images: [baseImg.id: baseImg, dataImg.id: dataImg]
            )
            let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: 1.0)

            let baseLinear = try offscreen.renderDiagnosticLinear(packet: packet, width: 64, height: 64, mode: .unlitBaseColor)
            let centerBase = baseLinear[32 * 64 + 32]
            XCTAssertEqual(centerBase.x, 0.214, accuracy: 0.002, "sRGB 0.5 must decode to linear ~0.214 within 0.002")
            XCTAssertEqual(centerBase.y, 0.214, accuracy: 0.002)
            XCTAssertEqual(centerBase.z, 0.214, accuracy: 0.002)

            let dataLinear = try offscreen.renderDiagnosticLinear(packet: packet, width: 64, height: 64, mode: .unlitLinearData)
            let centerData = dataLinear[32 * 64 + 32]
            XCTAssertEqual(centerData.x, 0.5, accuracy: 0.002, "Linear R (occlusion) 0.5 must stay 0.5 within 0.002")
            XCTAssertEqual(centerData.y, 0.5, accuracy: 0.002, "Linear G (roughness) 0.5 must stay 0.5 within 0.002")
            XCTAssertEqual(centerData.z, 0.5, accuracy: 0.002, "Linear B (metallic) 0.5 must stay 0.5 within 0.002")
        }

        // --- B. Mirrored UV normal map orientation ---
        do {
            // Tangent-space normal tilted strongly toward +U: R=215 (+X), G=128 (0), B=215 (+Z)
            let normalPNG = try makeSolidPNG(r: 215, g: 128, b: 215, a: 255)
            let normImg = ImageResource(name: "TiltedNormal", format: .png, width: 8, height: 8, encodedBytes: normalPNG)
            let mat = MaterialResource(name: "NormMat", normalScale: 1.0, normalTexture: TextureBinding(imageID: normImg.id))

            let stdMesh = try makeQuadMesh(width: 2, height: 2, mirrorU: false)
            let mirMesh = try makeQuadMesh(width: 2, height: 2, mirrorU: true)
            let rootColID = CollectionID()
            let stdID = ObjectID(), mirID = ObjectID(), camID = ObjectID()
            let snapshot = DocumentSnapshot(
                rootCollectionID: rootColID,
                collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [stdID, mirID, camID])],
                objects: [
                    stdID: SceneObject(id: stdID, name: "StdQuad", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(-1.5, 0, 0)), kind: .mesh(MeshObjectData(meshID: stdMesh.meshID, materialSlots: [mat.id]))),
                    mirID: SceneObject(id: mirID, name: "MirQuad", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>( 1.5, 0, 0)), kind: .mesh(MeshObjectData(meshID: mirMesh.meshID, materialSlots: [mat.id]))),
                    camID: SceneObject(id: camID, name: "Cam", collectionID: rootColID, transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 5), target: .zero), kind: .camera(CameraData(projection: .orthographic(width: 6.0))))
                ],
                objectOrder: [stdID, mirID, camID],
                meshes: [stdMesh.meshID: stdMesh, mirMesh.meshID: mirMesh],
                materials: [mat.id: mat],
                images: [normImg.id: normImg]
            )
            let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: 1.0)
            let normals = try offscreen.renderDiagnosticLinear(packet: packet, width: 128, height: 128, mode: .worldNormals)

            let leftEncoded = normals[64 * 128 + 32]   // StdQuad at x = -1.5
            let rightEncoded = normals[64 * 128 + 96]  // MirQuad at x = +1.5
            let nStd = SIMD3<Float>(leftEncoded.x, leftEncoded.y, leftEncoded.z) * 2.0 - 1.0
            let nMir = SIMD3<Float>(rightEncoded.x, rightEncoded.y, rightEncoded.z) * 2.0 - 1.0

            XCTAssertGreaterThan(nStd.x, 0.35, "Standard UV +U normal tilt must point toward +X")
            XCTAssertLessThan(nMir.x, -0.35, "Mirrored UV +U normal tilt must flip symmetrically toward -X")
            XCTAssertGreaterThan(nStd.z, 0.5, "Standard UV normal must point outward +Z")
            XCTAssertGreaterThan(nMir.z, 0.5, "Mirrored UV normal must remain outward +Z")
        }

        // --- C. Alpha mask cutoff ---
        do {
            let alphaPNG = try makeSplitAlphaPNG(leftAlpha: 50, rightAlpha: 210)
            let alphaImg = ImageResource(name: "Mask", format: .png, width: 16, height: 16, encodedBytes: alphaPNG)
            let mat = MaterialResource(
                name: "MaskMat",
                baseColorFactor: SIMD4<Double>(1, 1, 1, 1),
                alphaMode: .mask(cutoff: 0.5),
                baseColorTexture: TextureBinding(imageID: alphaImg.id, minFilter: .nearest, magFilter: .nearest)
            )
            let quad = try makeQuadMesh(width: 4, height: 4)
            let rootColID = CollectionID()
            let objID = ObjectID(), camID = ObjectID()
            let snapshot = DocumentSnapshot(
                rootCollectionID: rootColID,
                collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [objID, camID])],
                objects: [
                    objID: SceneObject(id: objID, name: "MaskedQuad", collectionID: rootColID, kind: .mesh(MeshObjectData(meshID: quad.meshID, materialSlots: [mat.id]))),
                    camID: SceneObject(id: camID, name: "Cam", collectionID: rootColID, transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 3), target: .zero), kind: .camera(CameraData(projection: .orthographic(width: 4.0))))
                ],
                objectOrder: [objID, camID],
                meshes: [quad.meshID: quad],
                materials: [mat.id: mat],
                images: [alphaImg.id: alphaImg]
            )
            let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: 1.0)
            let pickBuf = try offscreen.renderObjectPickIDBuffer(
                packet: packet,
                viewport: ViewportMetrics(boundsWidth: 64, boundsHeight: 64, drawableWidth: 64, drawableHeight: 64)
            )
            XCTAssertEqual(pickBuf.readID(pixelX: 16, pixelY: 32), 0, "Left half (alpha 0.2 < 0.5) must be discarded")
            XCTAssertNotEqual(pickBuf.readID(pixelX: 48, pixelY: 32), 0, "Right half (alpha 0.8 >= 0.5) must pass alpha mask")
        }

        // --- D. Point light inverse-square & range falloff + Spot light cone limits ---
        do {
            let wall = try makeQuadMesh(width: 8, height: 8)
            let mat = MaterialResource(name: "MatteWhite", baseColorFactor: SIMD4<Double>(0.8, 0.8, 0.8, 1.0), metallicFactor: 0.0, roughnessFactor: 1.0)
            let rootColID = CollectionID()
            let wallID = ObjectID(), camID = ObjectID(), spotID = ObjectID()

            // Spot light at (0, 0, 2) shining directly toward wall at z=0 (-Z), inner=10deg, outer=20deg
            let spotObj = SceneObject(
                id: spotID,
                name: "Spot",
                collectionID: rootColID,
                transform: Transform(translation: SIMD3<Double>(0, 0, 2.0)),
                kind: .light(LightData(kind: .spot(innerConeDegrees: 10.0, outerConeDegrees: 20.0), color: SIMD3<Double>(1, 1, 1), intensity: 20.0, range: 6.0, castsShadows: false))
            )
            let env = EnvironmentSettings(preset: .studio, backgroundColor: .zero, exposureStops: 0.0, ambientIntensity: 0.0)
            let snapshot = DocumentSnapshot(
                rootCollectionID: rootColID,
                collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [wallID, camID, spotID])],
                objects: [
                    wallID: SceneObject(id: wallID, name: "Wall", collectionID: rootColID, kind: .mesh(MeshObjectData(meshID: wall.meshID, materialSlots: [mat.id]))),
                    camID: SceneObject(id: camID, name: "Cam", collectionID: rootColID, transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 5), target: .zero), kind: .camera(CameraData(projection: .orthographic(width: 6.0)))),
                    spotID: spotObj
                ],
                objectOrder: [wallID, camID, spotID],
                meshes: [wall.meshID: wall],
                materials: [mat.id: mat],
                environment: env
            )
            let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: 1.0)
            let hdr = try offscreen.renderDiagnosticLinear(packet: packet, width: 128, height: 128, mode: .none, shadingMode: .sceneLit)

            // Center (x=0, angle=0deg) inside inner cone -> bright
            let centerLum = hdr[64 * 128 + 64].x
            // At x = 0.55m -> angle = atan(0.55/2) ≈ 15.4deg -> mid-transition between 10 and 20 deg
            let midX = Int((0.5 + 0.55 / 6.0) * 128.0)
            let midLum = hdr[64 * 128 + midX].x
            // At x = 1.5m -> angle = atan(1.5/2) ≈ 36.8deg > 20deg outer cone -> strictly 0!
            let outX = Int((0.5 + 1.5 / 6.0) * 128.0)
            let outLum = hdr[64 * 128 + outX].x

            XCTAssertGreaterThan(centerLum, 0.5, "Spot center inside inner cone must be brightly lit")
            XCTAssertGreaterThan(midLum, 0.01, "Spot transition zone must receive partial light")
            XCTAssertLessThan(midLum, centerLum, "Spot transition zone must be dimmer than center")
            XCTAssertEqual(outLum, 0.0, accuracy: 1e-4, "Outside spot outer cone must receive zero illumination")

            // Point light inverse-square check: identical normal incidence at distance 1m vs 2m (expect ~4x ratio)
            // plus range cutoff check (range = 1.5m at distance 2m -> strictly 0)
            func evalPointLightCenterLuminance(distance: Double, range: Double?) throws -> Float {
                let ptID = ObjectID()
                let snap = DocumentSnapshot(
                    rootCollectionID: rootColID,
                    collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [wallID, camID, ptID])],
                    objects: [
                        wallID: SceneObject(id: wallID, name: "Wall", collectionID: rootColID, kind: .mesh(MeshObjectData(meshID: wall.meshID, materialSlots: [mat.id]))),
                        camID: SceneObject(id: camID, name: "Cam", collectionID: rootColID, transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 5), target: .zero), kind: .camera(CameraData(projection: .orthographic(width: 4.0)))),
                        ptID: SceneObject(id: ptID, name: "Point", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(0, 0, distance)), kind: .light(LightData(kind: .point, color: SIMD3<Double>(1, 1, 1), intensity: 16.0, range: range, castsShadows: false)))
                    ],
                    objectOrder: [wallID, camID, ptID],
                    meshes: [wall.meshID: wall],
                    materials: [mat.id: mat],
                    environment: env
                )
                let pkt = evaluator.evaluate(snapshot: snap, aspectRatio: 1.0)
                let hdrBuf = try offscreen.renderDiagnosticLinear(packet: pkt, width: 64, height: 64, mode: .none, shadingMode: .sceneLit)
                return hdrBuf[32 * 64 + 32].x
            }

            let lum1m = try evalPointLightCenterLuminance(distance: 1.0, range: nil)
            let lum2m = try evalPointLightCenterLuminance(distance: 2.0, range: nil)
            let lumOutOfRange = try evalPointLightCenterLuminance(distance: 2.0, range: 1.5)
            XCTAssertGreaterThan(lum1m, 0.5)
            XCTAssertEqual(lum1m / max(lum2m, 1e-5), 4.0, accuracy: 0.15, "Point light must follow exact inverse-square falloff (4x at half distance)")
            XCTAssertEqual(lumOutOfRange, 0.0, accuracy: 1e-4, "Point light beyond finite range must contribute zero light")
        }

        // --- E. Corrupt / Missing Texture Fallback Checker ---
        do {
            let corruptImg = ImageResource(name: "Corrupt", format: .png, width: 4, height: 4, encodedBytes: Data([0xDE, 0xAD, 0xBE, 0xEF]), isMissingOrCorrupt: true)
            let mat = MaterialResource(name: "BrokenMat", baseColorTexture: TextureBinding(imageID: corruptImg.id))
            let quad = try makeQuadMesh(width: 4, height: 4)
            let rootColID = CollectionID()
            let objID = ObjectID(), camID = ObjectID()
            let snapshot = DocumentSnapshot(
                rootCollectionID: rootColID,
                collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [objID, camID])],
                objects: [
                    objID: SceneObject(id: objID, name: "BrokenQuad", collectionID: rootColID, kind: .mesh(MeshObjectData(meshID: quad.meshID, materialSlots: [mat.id]))),
                    camID: SceneObject(id: camID, name: "Cam", collectionID: rootColID, transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 3), target: .zero), kind: .camera(CameraData(projection: .orthographic(width: 4.0))))
                ],
                objectOrder: [objID, camID],
                meshes: [quad.meshID: quad],
                materials: [mat.id: mat],
                images: [corruptImg.id: corruptImg]
            )
            let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: 1.0)
            let checker = try offscreen.renderDiagnosticLinear(packet: packet, width: 64, height: 64, mode: .unlitBaseColor)
            let uniqueColors = Set(checker.map { Int(($0.x * 100).rounded()) })
            XCTAssertGreaterThanOrEqual(uniqueColors.count, 2, "Missing/corrupt texture must display two-tone fallback checkerboard")
        }
    }

    // MARK: - 7. T16 (GPU): 1x/4x Odd Dimensions, 4K, Straight Alpha Transparent Edges, Preview Parity

    @MainActor
    func testT16_OffscreenOdd4KTransparentAlphaAndPreviewParity() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in sandboxed test environment")
        }

        let snapshot = DocumentSnapshot.makeDefault(name: "T16Scene")
        let evaluator = SceneEvaluator()
        let offscreen = try OffscreenRenderer(device: device)

        // 1. Odd dimensions (333 x 217) at 1x and 4x with transparent background (straight alpha)
        let oddW = 333, oddH = 217
        let oddPacket = evaluator.evaluate(snapshot: snapshot, quality: .full, aspectRatio: Double(oddW) / Double(oddH))

        let out1x = try offscreen.renderFrame(
            packet: oddPacket,
            settings: RenderSettings(width: oddW, height: oddH, samplesPerPixel: 1, transparentBackground: true)
        )
        let dec1x = try decodePNGInfo(out1x.pngData)
        XCTAssertEqual(dec1x.width, oddW)
        XCTAssertEqual(dec1x.height, oddH)
        XCTAssertEqual(dec1x.colorSpaceName, CGColorSpace.sRGB as String)

        let out4x = try offscreen.renderFrame(
            packet: oddPacket,
            settings: RenderSettings(width: oddW, height: oddH, samplesPerPixel: 4, transparentBackground: true)
        )
        let dec4x = try decodePNGInfo(out4x.pngData)
        XCTAssertEqual(dec4x.width, oddW)
        XCTAssertEqual(dec4x.height, oddH)
        XCTAssertEqual(dec4x.colorSpaceName, CGColorSpace.sRGB as String)

        // Verify transparent corners (alpha == 0), opaque cube center (alpha == 255), and partial straight-alpha edges!
        XCTAssertEqual(dec4x.rgba[3], 0, "Top-left background pixel must have alpha == 0")
        let centerOffset = ((oddH / 2) * oddW + (oddW / 2)) * 4
        XCTAssertEqual(dec4x.rgba[centerOffset + 3], 255, "Cube center must have opaque alpha == 255")

        var partialAlphaCount = 0
        for i in stride(from: 3, to: dec4x.rgba.count, by: 4) {
            let a = dec4x.rgba[i]
            if a > 0 && a < 255 {
                partialAlphaCount += 1
            }
        }
        XCTAssertGreaterThan(partialAlphaCount, 20, "4x spatial supersampling must produce smooth straight-alpha antialiased edges")

        // 2. Full-quality viewport camera preview vs offscreen render parity (>= 99.5% within 2/255)
        let cmpW = 320, cmpH = 180
        let cmpPacket = evaluator.evaluate(snapshot: snapshot, quality: .full, aspectRatio: Double(cmpW) / Double(cmpH))
        let viewport = MetalViewportRenderer(device: device)
        let previewRGBA = try viewport.renderCameraPreviewRGBA8(packet: cmpPacket, width: cmpW, height: cmpH, transparentBackground: false)
        let finalOut = try offscreen.renderFrame(
            packet: cmpPacket,
            settings: RenderSettings(width: cmpW, height: cmpH, samplesPerPixel: 1, transparentBackground: false)
        )
        let comparison = OffscreenRenderer.compareSRGBImages(lhsRGBA8: previewRGBA, rhsRGBA8: finalOut.rgba8SRGBBytes, channelTolerance: 2)
        XCTAssertGreaterThanOrEqual(
            comparison.matchFraction,
            0.995,
            "Full-quality camera preview and offscreen final render must match >= 99.5% pixels within 2/255 (got \(comparison.matchFraction))"
        )

        // 3. 4K (3840 x 2160) render verification
        let packet4K = evaluator.evaluate(snapshot: snapshot, quality: .full, aspectRatio: 3840.0 / 2160.0)
        let out4K = try offscreen.renderFrame(
            packet: packet4K,
            settings: RenderSettings(width: 3840, height: 2160, samplesPerPixel: 1, transparentBackground: false)
        )
        let dec4K = try decodePNGInfo(out4K.pngData)
        XCTAssertEqual(dec4K.width, 3840)
        XCTAssertEqual(dec4K.height, 2160)
        XCTAssertEqual(dec4K.colorSpaceName, CGColorSpace.sRGB as String)

        // 4. Invalid dimensions and sample counts rejected cleanly
        XCTAssertThrowsError(try offscreen.renderFrame(packet: cmpPacket, settings: RenderSettings(width: 8, height: 100, samplesPerPixel: 1)))
        XCTAssertThrowsError(try offscreen.renderFrame(packet: cmpPacket, settings: RenderSettings(width: 5000, height: 100, samplesPerPixel: 1)))
        XCTAssertThrowsError(try offscreen.renderFrame(packet: cmpPacket, settings: RenderSettings(width: 100, height: 100, samplesPerPixel: 2)))
    }

    // MARK: - 8. GPUResourceCache Linked Instance Sharing & LRU Eviction

    func testGPUResourceCacheSharingAndLRUEviction() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in sandboxed test environment")
        }

        let cache = try GPUResourceCache(device: device, maxTextureCacheBytes: 2 * 1024 * 1024)
        let rootColID = CollectionID()
        let meshID = MeshID()
        let mesh = MeshHandle.cube(id: meshID)
        let obj1 = SceneObject(id: ObjectID(), name: "Blade1", collectionID: rootColID, transform: .identity, kind: .mesh(MeshObjectData(meshID: meshID)))
        let obj2 = SceneObject(id: ObjectID(), name: "Blade2", collectionID: rootColID, transform: Transform(translation: SIMD3<Double>(3, 0, 0)), kind: .mesh(MeshObjectData(meshID: meshID)))
        let snapshot = DocumentSnapshot(
            rootCollectionID: rootColID,
            collections: [rootColID: CollectionNode(id: rootColID, name: "Scene", objectIDs: [obj1.id, obj2.id])],
            objects: [obj1.id: obj1, obj2.id: obj2],
            objectOrder: [obj1.id, obj2.id],
            meshes: [meshID: mesh]
        )

        let packet = SceneEvaluator().evaluate(snapshot: snapshot)
        let inst1 = packet.instances[0]
        let inst2 = packet.instances[1]
        let buf1 = try XCTUnwrap(cache.meshBuffers(for: packet.meshes[inst1.contentKey]!))
        let buf2 = try XCTUnwrap(cache.meshBuffers(for: packet.meshes[inst2.contentKey]!))
        XCTAssertTrue(buf1 === buf2, "Linked instances must share the exact same resident GPU mesh buffers")

        let stats = cache.stats()
        XCTAssertEqual(stats.meshCacheMisses, 1)
        XCTAssertEqual(stats.meshCacheHits, 1)
        XCTAssertEqual(stats.cachedMeshCount, 1)
        XCTAssertGreaterThan(stats.residentMeshBufferBytes, 0)

        // Texture caching by (sha256, isSRGB)
        let png = try makeSolidPNG(r: 120, g: 180, b: 220, a: 255, width: 32, height: 32)
        let img = ImageResource(name: "TestTex", format: .png, width: 32, height: 32, encodedBytes: png)
        let t1 = cache.texture(for: img, isSRGB: true)
        let t2 = cache.texture(for: img, isSRGB: true)
        let tLin = cache.texture(for: img, isSRGB: false)
        XCTAssertFalse(t1.isMissing)
        XCTAssertTrue(t1.texture === t2.texture)
        XCTAssertFalse(t1.texture === tLin.texture)
        XCTAssertEqual(t1.texture.pixelFormat, .rgba8Unorm_srgb)
        XCTAssertEqual(tLin.texture.pixelFormat, .rgba8Unorm)
    }
}
