import XCTest
import CoreGraphics
import ImageIO
import Metal
import MetalKit
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry
@testable import PolyMetal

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
        XCTAssertEqual(PolyMetalModule.version, PolyCoreModule.version)
        XCTAssertEqual(MemoryLayout<PGDisplayVertex>.stride, 72)
        XCTAssertEqual(MemoryLayout<FrameUniforms>.offset(of: \.waterLight), 448)
        XCTAssertEqual(MemoryLayout<FrameUniforms>.stride, 464)
        XCTAssertEqual(MemoryLayout<MaterialUniforms>.offset(of: \.edgeTint), 112)
        XCTAssertEqual(MemoryLayout<InstanceUniforms>.stride, 144)
        XCTAssertEqual(MemoryLayout<MaterialUniforms>.stride, 128)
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

    /// A corner view shortens the edges a lot, which used to hide their middles behind the cube itself.
    func testEveryPartOfAVisibleEdgeCanBePicked() throws {
        let rootID = CollectionID(), cubeID = ObjectID(), cameraID = ObjectID(), meshID = MeshID()
        let mesh = MeshHandle.cube(id: meshID, size: SIMD3(2, 2, 2))
        let eye = SIMD3<Double>(3, 2.5, 4)
        let snapshot = DocumentSnapshot(
            rootCollectionID: rootID,
            collections: [rootID: CollectionNode(id: rootID, name: "Scene", objectIDs: [cubeID, cameraID])],
            objects: [
                cubeID: SceneObject(id: cubeID, name: "Cube", collectionID: rootID, transform: .identity, kind: .mesh(MeshObjectData(meshID: meshID))),
                cameraID: SceneObject(id: cameraID, name: "Camera", collectionID: rootID, transform: CameraMath.cameraWorldTransform(eye: eye, target: .zero),
                                      kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36))))
            ],
            objectOrder: [cubeID, cameraID], meshes: [meshID: mesh])
        let viewport = ViewportMetrics(boundsWidth: 800, boundsHeight: 600, drawableWidth: 800, drawableHeight: 600, origin: .topLeft)
        let packet = SceneEvaluator().evaluate(snapshot: snapshot, aspectRatio: 800.0 / 600.0)
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        var visible = 0
        for edge in mesh.edges {
            let a = try XCTUnwrap(points[edge.v0]), b = try XCTUnwrap(points[edge.v1])
            // The eye looks at the corner (1, 1, 1), so only the edges of the opposite corner are hidden.
            let hidden = a == SIMD3(repeating: -1) || b == SIMD3(repeating: -1)
            if !hidden { visible += 1 }
            for share in stride(from: 0.1, through: 0.9, by: 0.05) {
                let point = a + (b - a) * share
                let spot = try XCTUnwrap(CameraMath.project(worldPoint: point, viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: viewport.logicalSize))
                let outcome = PickService.pickComponent(at: SIMD2(spot.x, spot.y), viewport: viewport, packet: packet, activeObjectID: cubeID, domain: .edge)
                if hidden {
                    if case .hit(let hit) = outcome { XCTAssertNotEqual(hit.elementID, edge.id, "Hidden edge \(a) to \(b) at \(share)") }
                } else if case .hit(let hit) = outcome {
                    XCTAssertEqual(hit.elementID, edge.id, "Edge \(a) to \(b) at \(share)")
                    XCTAssertLessThan(simd_distance(hit.worldPoint, point), 1e-6, "Edge \(a) to \(b) at \(share)")
                } else {
                    XCTFail("Nothing picked on edge \(a) to \(b) at \(share)")
                }
            }
        }
        XCTAssertEqual(visible, 9)
    }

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

    func testOrbitSignChangesAreDistinct() {
        let scene = DocumentSnapshot.makeDefault()
        let evaluator = SceneEvaluator()
        var signatures = Set<UInt64>()
        for step in 0..<60 {
            let angle = Double(step) * 2 * .pi / 60
            let eye = SIMD3(sin(angle) * 20, 14, cos(angle) * 20)
            let view = CameraOverride.lookAt(eye: eye, target: .zero)
            let packet = evaluator.evaluate(snapshot: scene, frame: 0, cameraOverride: view, aspectRatio: 16.0/9)
            XCTAssertTrue(signatures.insert(PickContextToken.hashCamera(packet.activeCamera)).inserted)
        }
    }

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
            let point = SIMD2(frontProj.x, frontProj.y)
            guard case .hit(let visible) = PickService.visibleObjectID(at: point, viewport: vp, packet: packet, buffer: gpuPick) else {
                return XCTFail("Expected the visible object without a geometric raycast")
            }
            XCTAssertEqual(visible, frontID)
            let next = SceneEvaluator().evaluate(snapshot: snapshot, aspectRatio: 400.0 / 300.0)
            guard case .stale = PickService.visibleObjectID(at: point, viewport: vp, packet: next, buffer: gpuPick) else {
                return XCTFail("Another packet's IDs must not be reused")
            }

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
            let metrics = ViewportMetrics(boundsWidth: 64, boundsHeight: 64, drawableWidth: 64, drawableHeight: 64)
            let sample = GPUPickBufferSnapshot(sample: SIMD2(16, 32), context: pickBuf.context, id: 0)
            for gpu in [pickBuf, sample] {
                guard case .empty = PickService.pickObject(at: SIMD2(16, 32), viewport: metrics,
                                                          packet: packet, gpuPickBuffer: gpu) else {
                    return XCTFail("CPU fallback selected a discarded pixel")
                }
            }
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

    // MARK: - 9. V1.1: Radiance .hdr Decode, Procedural HDRI Domes, Skybox & Extended PBR 2.0 Render

    func testRadianceHDRDecodeAndProceduralHDRIRender() throws {
        // 1. Synthetic Radiance .hdr RLE + uncompressed roundtrip verification
        let hdrW = 32
        let hdrH = 16
        var srcFloat = [Float](repeating: 0, count: hdrW * hdrH * 4)
        for y in 0..<hdrH {
            for x in 0..<hdrW {
                let idx = (y * hdrW + x) * 4
                if y < 4 {
                    // Bright HDR overhead softbox region (> 1.0 linear HDR)
                    srcFloat[idx] = 12.0
                    srcFloat[idx + 1] = 8.0
                    srcFloat[idx + 2] = 4.0
                    srcFloat[idx + 3] = 1.0
                } else if x < 16 {
                    // Exact power-of-two linear values
                    srcFloat[idx] = 0.5
                    srcFloat[idx + 1] = 1.0
                    srcFloat[idx + 2] = 2.0
                    srcFloat[idx + 3] = 1.0
                } else {
                    // Zero / dark ground
                    srcFloat[idx] = 0.0
                    srcFloat[idx + 1] = 0.25
                    srcFloat[idx + 2] = 0.0
                    srcFloat[idx + 3] = 1.0
                }
            }
        }

        for useRLE in [true, false] {
            let encoded = try HDRILoader.encodeRadianceHDR(width: hdrW, height: hdrH, float32RGBA: srcFloat, useRLE: useRLE)
            let decoded = try HDRILoader.decodeRadianceHDR(data: encoded)
            XCTAssertEqual(decoded.width, hdrW)
            XCTAssertEqual(decoded.height, hdrH)
            XCTAssertEqual(decoded.float32RGBA.count, hdrW * hdrH * 4)
            XCTAssertEqual(decoded.float16RGBA.count, hdrW * hdrH * 4)

            // Spot-check bright HDR pixel (row 1, col 5)
            let brightIdx = (1 * hdrW + 5) * 4
            XCTAssertEqual(decoded.float32RGBA[brightIdx], 12.0, accuracy: 0.15)
            XCTAssertEqual(decoded.float32RGBA[brightIdx + 1], 8.0, accuracy: 0.15)
            XCTAssertEqual(decoded.float32RGBA[brightIdx + 2], 4.0, accuracy: 0.10)

            // Spot-check mid pixel (row 8, col 4)
            let midIdx = (8 * hdrW + 4) * 4
            XCTAssertEqual(decoded.float32RGBA[midIdx], 0.5, accuracy: 0.02)
            XCTAssertEqual(decoded.float32RGBA[midIdx + 1], 1.0, accuracy: 0.02)
            XCTAssertEqual(decoded.float32RGBA[midIdx + 2], 2.0, accuracy: 0.04)

            // Spot-check dark pixel with exact zero channels (row 12, col 24)
            let darkIdx = (12 * hdrW + 24) * 4
            XCTAssertEqual(decoded.float32RGBA[darkIdx], 0.0, accuracy: 1e-4)
            XCTAssertEqual(decoded.float32RGBA[darkIdx + 1], 0.25, accuracy: 0.01)
            XCTAssertEqual(decoded.float32RGBA[darkIdx + 2], 0.0, accuracy: 1e-4)
        }

        // 2. Malformed & overflow .hdr headers rejected cleanly
        XCTAssertThrowsError(try HDRILoader.decodeRadianceHDR(data: Data("NOT_A_HEADER\n".utf8)))
        let oversized = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 100 +X 9000\n".utf8)
        XCTAssertThrowsError(try HDRILoader.decodeRadianceHDR(data: oversized))
        let truncated = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 8 +X 16\n\u{02}\u{02}\u{00}\u{10}".utf8)
        XCTAssertThrowsError(try HDRILoader.decodeRadianceHDR(data: truncated))

        // 3. Procedural HDRI domes (256x128 linear Float16 RGBA with peak HDR > 1.0)
        for preset in [EnvironmentPreset.studio, .daylight, .sunset, .courtyard, .keyFillRim] {
            let dome = HDRILoader.generateProceduralHDRI(preset: preset, width: 256, height: 128)
            XCTAssertEqual(dome.width, 256)
            XCTAssertEqual(dome.height, 128)
            XCTAssertEqual(dome.float16RGBA.count, 256 * 128 * 4)
            var peak: Float = 0.0
            for i in stride(from: 0, to: dome.float32RGBA.count, by: 4) {
                peak = max(peak, max(dome.float32RGBA[i], max(dome.float32RGBA[i + 1], dome.float32RGBA[i + 2])))
            }
            XCTAssertGreaterThan(peak, 2.0, "Procedural HDRI \(preset.rawValue) must contain genuine HDR (>2.0) light sources")
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in sandboxed test environment")
        }

        // 4. GPUResourceCache caches both .hdr ImageResource and procedural preset as rgba16Float
        let cache = try GPUResourceCache(device: device)
        let rleBytes = try HDRILoader.encodeRadianceHDR(width: hdrW, height: hdrH, float32RGBA: srcFloat, useRLE: true)
        let hdrImg = ImageResource(name: "SynthDome.hdr", format: .hdr, width: hdrW, height: hdrH, encodedBytes: rleBytes)
        let texA = try XCTUnwrap(cache.hdriTexture(for: hdrImg))
        let texB = try XCTUnwrap(cache.hdriTexture(for: hdrImg))
        XCTAssertTrue(texA === texB, "HDRI texture must be cached by image SHA-256")
        XCTAssertEqual(texA.pixelFormat, .rgba16Float)

        let pTexA = cache.proceduralHDRITexture(preset: .daylight)
        let pTexB = cache.proceduralHDRITexture(preset: .daylight)
        XCTAssertTrue(pTexA === pTexB, "Procedural HDRI must be cached by preset rawValue")
        XCTAssertEqual(pTexA.pixelFormat, .rgba16Float)

        // 5. GPU Render: Chrome clearcoat sphere + transmissive glass sphere under HDRI skybox (0 scene lights -> 100% HDRI IBL!)
        let offscreen = try OffscreenRenderer(device: device)
        let evaluator = SceneEvaluator()
        let rootColID = CollectionID()
        let sphereMeshID = MeshID()
        let sphereMesh = MeshHandle.uvSphere(id: sphereMeshID, radius: 1.0, segments: 32, rings: 16)

        let chromeClearcoatMat = MaterialResource(
            name: "ChromeClearcoat",
            baseColorFactor: SIMD4<Double>(0.92, 0.94, 0.98, 1.0),
            metallicFactor: 1.0,
            roughnessFactor: 0.08,
            clearcoatFactor: 1.0,
            clearcoatRoughness: 0.05
        )
        let glassMat = MaterialResource(
            name: "Glass",
            baseColorFactor: SIMD4<Double>(0.94, 0.98, 1.0, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.05,
            clearcoatFactor: 0.2,
            clearcoatRoughness: 0.05,
            transmissionFactor: 0.95,
            ior: 1.52
        )

        let chromeID = ObjectID()
        let glassID = ObjectID()
        let camID = ObjectID()

        let env = EnvironmentSettings(
            preset: .daylight,
            backgroundColor: SIMD3<Double>(0.02, 0.02, 0.02),
            exposureStops: 0.0,
            ambientIntensity: 0.85,
            studioPreviewOverride: false,
            hdriImageID: nil,
            hdriRotationDegrees: 0.0,
            hdriBackgroundBlur: 0.05,
            hdriVisibleInBackground: true
        )

        let snapshot = DocumentSnapshot(
            rootCollectionID: rootColID,
            collections: [rootColID: CollectionNode(id: rootColID, name: "LookDev", objectIDs: [chromeID, glassID, camID])],
            objects: [
                chromeID: SceneObject(
                    id: chromeID,
                    name: "ChromeSphere",
                    collectionID: rootColID,
                    transform: Transform(translation: SIMD3<Double>(-1.35, 0, 0)),
                    kind: .mesh(MeshObjectData(meshID: sphereMeshID, materialSlots: [chromeClearcoatMat.id]))
                ),
                glassID: SceneObject(
                    id: glassID,
                    name: "GlassSphere",
                    collectionID: rootColID,
                    transform: Transform(translation: SIMD3<Double>(1.35, 0, 0)),
                    kind: .mesh(MeshObjectData(meshID: sphereMeshID, materialSlots: [glassMat.id]))
                ),
                camID: SceneObject(
                    id: camID,
                    name: "Cam",
                    collectionID: rootColID,
                    transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0.2, 6.2), target: .zero),
                    kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36.0)))
                )
            ],
            objectOrder: [chromeID, glassID, camID],
            meshes: [sphereMeshID: sphereMesh],
            materials: [chromeClearcoatMat.id: chromeClearcoatMat, glassMat.id: glassMat],
            environment: env
        )

        let w = 160, h = 100
        let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: Double(w) / Double(h))
        let hdrPixels = try offscreen.renderDiagnosticLinear(packet: packet, width: w, height: h, mode: .none, shadingMode: .sceneLit)

        // Verify HDRI skybox background renders non-uniform sky (top brighter/bluer than bottom ground)
        let topBg = hdrPixels[4 * w + (w / 2)]
        let botBg = hdrPixels[(h - 5) * w + (w / 2)]
        XCTAssertGreaterThan(topBg.z, 0.3, "Daylight HDRI skybox upper background must show luminous blue sky")
        XCTAssertGreaterThan(abs(topBg.z - botBg.z), 0.15, "HDRI skybox must vary between sky zenith and ground nadir")

        // Inspect chrome clearcoat sphere pixels via pick buffer mask
        let vp = ViewportMetrics(boundsWidth: Double(w), boundsHeight: Double(h), drawableWidth: w, drawableHeight: h)
        let pickBuf = try offscreen.renderObjectPickIDBuffer(packet: packet, viewport: vp)
        let chromePickID = try XCTUnwrap(packet.instances.first(where: { $0.objectID == chromeID })?.pickID)
        let glassPickID = try XCTUnwrap(packet.instances.first(where: { $0.objectID == glassID })?.pickID)

        var chromeMinLum: Float = .infinity
        var chromeMaxLum: Float = 0.0
        var chromeCount = 0
        var glassMaxLum: Float = 0.0
        var glassMinLum: Float = .infinity
        var glassCount = 0

        for y in 0..<h {
            for x in 0..<w {
                let pid = pickBuf.readID(pixelX: x, pixelY: y)
                let px = hdrPixels[y * w + x]
                let lum = 0.2126 * px.x + 0.7152 * px.y + 0.0722 * px.z
                if pid == chromePickID {
                    chromeMinLum = min(chromeMinLum, lum)
                    chromeMaxLum = max(chromeMaxLum, lum)
                    chromeCount += 1
                } else if pid == glassPickID {
                    glassMinLum = min(glassMinLum, lum)
                    glassMaxLum = max(glassMaxLum, lum)
                    glassCount += 1
                }
            }
        }

        XCTAssertGreaterThan(chromeCount, 200)
        XCTAssertGreaterThan(glassCount, 200)
        XCTAssertGreaterThan(chromeMaxLum, 0.85, "Chrome clearcoat sphere under HDRI must exhibit bright specular reflections")
        XCTAssertGreaterThan(chromeMaxLum - chromeMinLum, 0.45, "Chrome sphere must reflect non-uniform directional HDRI lighting")
        XCTAssertGreaterThan(glassMaxLum, 0.35, "Glass sphere must transmit and reflect HDRI environment")
        XCTAssertGreaterThan(glassMaxLum - glassMinLum, 0.15, "Refracted HDRI inside glass sphere must show non-uniform environment detail")

        // Verify HDRI azimuth rotation visibly shifts the rendered image
        var rotatedSnap = snapshot
        rotatedSnap.environment.hdriRotationDegrees = 140.0
        let rotatedPacket = evaluator.evaluate(snapshot: rotatedSnap, aspectRatio: Double(w) / Double(h))
        let out0 = try offscreen.renderRGBA8SRGB(packet: packet, width: w, height: h, samplesPerPixel: 1)
        let outRot = try offscreen.renderRGBA8SRGB(packet: rotatedPacket, width: w, height: h, samplesPerPixel: 1)
        let cmp = OffscreenRenderer.compareSRGBImages(lhsRGBA8: out0, rhsRGBA8: outRot, channelTolerance: 3)
        XCTAssertLessThan(cmp.matchFraction, 0.85, "Rotating HDRI dome must visibly change skybox and reflections")
    }

    // MARK: - 10. V1.1: Interactive 3D Gizmo Hit-Testing & Drag Math (1x & 2x Retina + Snap)

    func testGizmoHitTestAndDragMath() throws {
        let rootColID = CollectionID()
        let camID = ObjectID()
        let cubeMeshID = MeshID()
        let cubeMesh = MeshHandle.cube(id: cubeMeshID)
        let cubeID = ObjectID()
        let snapshot = DocumentSnapshot(
            rootCollectionID: rootColID,
            collections: [rootColID: CollectionNode(id: rootColID, name: "GizmoTest", objectIDs: [cubeID, camID])],
            objects: [
                cubeID: SceneObject(id: cubeID, name: "Cube", collectionID: rootColID, kind: .mesh(MeshObjectData(meshID: cubeMeshID))),
                camID: SceneObject(
                    id: camID,
                    name: "Cam",
                    collectionID: rootColID,
                    transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(4.0, 3.2, 5.5), target: .zero),
                    kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36.0)))
                )
            ],
            objectOrder: [cubeID, camID],
            meshes: [cubeMeshID: cubeMesh]
        )

        let evaluator = SceneEvaluator()
        let logicalSize = SIMD2<Double>(800, 600)
        let aspect = logicalSize.x / logicalSize.y
        let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: aspect)
        let camNear = packet.activeCamera

        // 1. Constant ~95 logical-pt screen size across camera distances (near vs far)
        let farOverride = CameraOverride.lookAt(
            eye: SIMD3<Double>(20.0, 16.0, 27.5),
            target: .zero,
            projection: .perspective(focalLengthMM: 36.0),
            aspectRatio: aspect
        )
        let camFar = evaluator.evaluate(snapshot: snapshot, cameraOverride: farOverride, aspectRatio: aspect).activeCamera

        let pivot = SIMD3<Double>(0, 0, 0)
        let scaleNear = GizmoController.gizmoWorldScale(pivotWorld: pivot, camera: camNear, viewportSizePoints: logicalSize)
        let scaleFar = GizmoController.gizmoWorldScale(pivotWorld: pivot, camera: camFar, viewportSizePoints: logicalSize)
        XCTAssertGreaterThan(scaleFar, scaleNear * 4.5, "World scale must grow proportionally with camera distance")

        // Verify projected screen length along camera-right vector is ~95 logical points at BOTH distances
        for (label, cam, worldScale) in [("near", camNear, scaleNear), ("far", camFar, scaleFar)] {
            let camRight = simd_cross(cam.forward, cam.up).normalized()!
            let p0 = try XCTUnwrap(CameraMath.project(worldPoint: pivot, viewProjection: cam.viewProjMatrix, viewportSize: logicalSize))
            let p1 = try XCTUnwrap(CameraMath.project(worldPoint: pivot + camRight * worldScale, viewProjection: cam.viewProjMatrix, viewportSize: logicalSize))
            let screenLen = simd_distance(SIMD2<Double>(p0.x, p0.y), SIMD2<Double>(p1.x, p1.y))
            XCTAssertEqual(screenLen, GizmoController.targetScreenSizePoints, accuracy: 1.5, "Gizmo screen size at \(label) distance must stay ~95 pts")
        }

        // 2. Hit-testing X/Y/Z axes, XY/XZ/YZ planar handles, scale uniform cube, and rotation rings at 1x & 2x Retina
        let viewports = [
            ViewportMetrics(boundsWidth: 800, boundsHeight: 600, drawableWidth: 800, drawableHeight: 600, origin: .topLeft),
            ViewportMetrics(boundsWidth: 800, boundsHeight: 600, drawableWidth: 1600, drawableHeight: 1200, origin: .bottomLeft)
        ]

        let worldFrame = matrix_identity_double3x3
        for vp in viewports {
            let vpSize = vp.logicalSize
            let s = GizmoController.gizmoWorldScale(pivotWorld: pivot, camera: camNear, viewportSizePoints: vpSize)

            func toViewAndBackTopLeft(_ worldPt: SIMD3<Double>) -> SIMD2<Double> {
                let p = CameraMath.project(worldPoint: worldPt, viewProjection: camNear.viewProjMatrix, viewportSize: vpSize)!
                let topLeft = SIMD2<Double>(p.x, p.y)
                // Simulate AppKit bottomLeft <-> topLeft roundtrip on 2x Retina
                let viewPt = (vp.origin == .bottomLeft) ? SIMD2<Double>(topLeft.x, vp.boundsHeight - topLeft.y) : topLeft
                return vp.toTopLeftLogical(viewPt)
            }

            // Translate axes (sample at 75% along each shaft)
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(SIMD3<Double>(0.75 * s, 0, 0)), viewportSizePoints: vpSize, camera: camNear, tool: .translate, pivotWorld: pivot, axisFrame: worldFrame),
                .xAxis
            )
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(SIMD3<Double>(0, 0.75 * s, 0)), viewportSizePoints: vpSize, camera: camNear, tool: .translate, pivotWorld: pivot, axisFrame: worldFrame),
                .yAxis
            )
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(SIMD3<Double>(0, 0, 0.75 * s)), viewportSizePoints: vpSize, camera: camNear, tool: .translate, pivotWorld: pivot, axisFrame: worldFrame),
                .zAxis
            )

            // Translate planar handles (center of each [0.24..0.50] quad = 0.37)
            let pMid = 0.37 * s
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(SIMD3<Double>(pMid, pMid, 0)), viewportSizePoints: vpSize, camera: camNear, tool: .translate, pivotWorld: pivot, axisFrame: worldFrame),
                .xyPlane
            )
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(SIMD3<Double>(pMid, 0, pMid)), viewportSizePoints: vpSize, camera: camNear, tool: .translate, pivotWorld: pivot, axisFrame: worldFrame),
                .xzPlane
            )
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(SIMD3<Double>(0, pMid, pMid)), viewportSizePoints: vpSize, camera: camNear, tool: .translate, pivotWorld: pivot, axisFrame: worldFrame),
                .yzPlane
            )

            // Scale center uniform cube
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(pivot), viewportSizePoints: vpSize, camera: camNear, tool: .scale, pivotWorld: pivot, axisFrame: worldFrame),
                .uniform
            )

            // Rotate Y ring (point on XZ circle at radius s, e.g. angle where it's far from X/Z rings)
            let yRingPt = SIMD3<Double>(cos(0.7) * s, 0.0, sin(0.7) * s)
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(yRingPt), viewportSizePoints: vpSize, camera: camNear, tool: .rotate, pivotWorld: pivot, axisFrame: worldFrame),
                .yAxis
            )
            // Rotate X ring (point on YZ circle far from Y/Z rings)
            let xRingPt = SIMD3<Double>(0.0, cos(0.75) * s, sin(0.75) * s)
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(xRingPt), viewportSizePoints: vpSize, camera: camNear, tool: .rotate, pivotWorld: pivot, axisFrame: worldFrame),
                .xAxis
            )
            // Rotate Z ring (point on XY circle far from X/Y rings)
            let zRingPt = SIMD3<Double>(cos(0.75) * s, sin(0.75) * s, 0.0)
            XCTAssertEqual(
                GizmoController.hitTest(screenPointTopLeft: toViewAndBackTopLeft(zRingPt), viewportSizePoints: vpSize, camera: camNear, tool: .rotate, pivotWorld: pivot, axisFrame: worldFrame),
                .zAxis
            )
            // Empty corner misses
            XCTAssertNil(
                GizmoController.hitTest(screenPointTopLeft: SIMD2<Double>(15, 15), viewportSizePoints: vpSize, camera: camNear, tool: .translate, pivotWorld: pivot, axisFrame: worldFrame)
            )
        }

        // 3. Exact drag math: world & local axis translate, planar translate, rotation, and scale (with & without snapping)
        func proj2D(_ worldPt: SIMD3<Double>) -> SIMD2<Double> {
            let p = CameraMath.project(worldPoint: worldPt, viewProjection: camNear.viewProjMatrix, viewportSize: logicalSize)!
            return SIMD2<Double>(p.x, p.y)
        }

        // 3a. World X-axis translate: drag from (1, 0, 0) to (2.37, 0, 0) -> delta = (+1.37, 0, 0) unsnapped, (+1.4, 0, 0) snapped (0.1m)
        let tStart = proj2D(SIMD3<Double>(1.0, 0, 0))
        let tEnd = proj2D(SIMD3<Double>(2.37, 0, 0))
        let tSession = try XCTUnwrap(GizmoController.beginDrag(
            screenPointTopLeft: tStart,
            viewportSizePoints: logicalSize,
            camera: camNear,
            tool: .translate,
            handle: .xAxis,
            space: .world,
            pivotWorld: pivot,
            axisFrame: worldFrame
        ))
        let tDeltaRaw = GizmoController.updateDrag(
            session: tSession,
            screenPointTopLeft: tEnd,
            viewportSizePoints: logicalSize,
            camera: camNear,
            snapSettings: SnapSettings(enabled: false)
        )
        XCTAssertEqual(tDeltaRaw.translationDelta.x, 1.37, accuracy: 1e-4)
        XCTAssertEqual(tDeltaRaw.translationDelta.y, 0.0, accuracy: 1e-6)
        XCTAssertEqual(tDeltaRaw.translationDelta.z, 0.0, accuracy: 1e-6)
        XCTAssertFalse(tDeltaRaw.readoutLabel.isEmpty)

        let tDeltaSnap = GizmoController.updateDrag(
            session: tSession,
            screenPointTopLeft: tEnd,
            viewportSizePoints: logicalSize,
            camera: camNear,
            snapSettings: SnapSettings(enabled: true, gridIncrementMeters: 0.1)
        )
        XCTAssertEqual(tDeltaSnap.translationDelta.x, 1.4, accuracy: 1e-6)

        // 3b. Local rotated frame translate: 45 deg around Y
        let localFrame = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: 45.0).toMatrix3x3()
        let localX = localFrame.columns.0
        let ltSession = try XCTUnwrap(GizmoController.beginDrag(
            screenPointTopLeft: proj2D(localX * 0.5),
            viewportSizePoints: logicalSize,
            camera: camNear,
            tool: .translate,
            handle: .xAxis,
            space: .local,
            pivotWorld: pivot,
            axisFrame: localFrame
        ))
        let ltDelta = GizmoController.updateDrag(
            session: ltSession,
            screenPointTopLeft: proj2D(localX * 2.0),
            viewportSizePoints: logicalSize,
            camera: camNear
        )
        XCTAssertEqual(simd_dot(ltDelta.translationDelta, localX), 1.5, accuracy: 1e-4)
        XCTAssertEqual(simd_length(ltDelta.translationDelta - localX * 1.5), 0.0, accuracy: 1e-4)

        // 3c. Planar XZ translate: drag from (0.5, 0, 0.5) to (1.75, 0, -0.25) -> delta = (+1.25, 0, -0.75)
        let pSession = try XCTUnwrap(GizmoController.beginDrag(
            screenPointTopLeft: proj2D(SIMD3<Double>(0.5, 0, 0.5)),
            viewportSizePoints: logicalSize,
            camera: camNear,
            tool: .translate,
            handle: .xzPlane,
            space: .world,
            pivotWorld: pivot,
            axisFrame: worldFrame
        ))
        let pDelta = GizmoController.updateDrag(
            session: pSession,
            screenPointTopLeft: proj2D(SIMD3<Double>(1.75, 0, -0.25)),
            viewportSizePoints: logicalSize,
            camera: camNear
        )
        XCTAssertEqual(pDelta.translationDelta.x, 1.25, accuracy: 1e-4)
        XCTAssertEqual(pDelta.translationDelta.y, 0.0, accuracy: 1e-6)
        XCTAssertEqual(pDelta.translationDelta.z, -0.75, accuracy: 1e-4)

        // 3d. Rotate around Y axis by +32 degrees (unsnapped -> +32 deg, snapped 5 deg -> +30 deg)
        let rStartWorld = SIMD3<Double>(1.0, 0.0, 0.0)
        let angleRad = 32.0 * .pi / 180.0
        // Right-handed +Y rotation rotates +X toward -Z: (cos a, 0, -sin a)
        let rEndWorld = SIMD3<Double>(cos(angleRad), 0.0, -sin(angleRad))
        let rSession = try XCTUnwrap(GizmoController.beginDrag(
            screenPointTopLeft: proj2D(rStartWorld),
            viewportSizePoints: logicalSize,
            camera: camNear,
            tool: .rotate,
            handle: .yAxis,
            space: .world,
            pivotWorld: pivot,
            axisFrame: worldFrame
        ))
        let rDeltaRaw = GizmoController.updateDrag(
            session: rSession,
            screenPointTopLeft: proj2D(rEndWorld),
            viewportSizePoints: logicalSize,
            camera: camNear,
            snapSettings: SnapSettings(enabled: false)
        )
        XCTAssertEqual(rDeltaRaw.rotationAxis, SIMD3<Double>(0, 1, 0))
        XCTAssertEqual(rDeltaRaw.rotationAngleRadians * 180.0 / .pi, 32.0, accuracy: 0.1)

        let rDeltaSnap = GizmoController.updateDrag(
            session: rSession,
            screenPointTopLeft: proj2D(rEndWorld),
            viewportSizePoints: logicalSize,
            camera: camNear,
            snapSettings: SnapSettings(enabled: true, rotationIncrementDegrees: 5.0)
        )
        XCTAssertEqual(rDeltaSnap.rotationAngleRadians * 180.0 / .pi, 30.0, accuracy: 1e-6)

        // 3e. Axis scale along Y: drag from (0, 1.0, 0) to (0, 1.73, 0) -> 1.73x unsnapped, 1.7x snapped (0.1)
        let sSession = try XCTUnwrap(GizmoController.beginDrag(
            screenPointTopLeft: proj2D(SIMD3<Double>(0, 1.0, 0)),
            viewportSizePoints: logicalSize,
            camera: camNear,
            tool: .scale,
            handle: .yAxis,
            space: .world,
            pivotWorld: pivot,
            axisFrame: worldFrame
        ))
        let sDeltaRaw = GizmoController.updateDrag(
            session: sSession,
            screenPointTopLeft: proj2D(SIMD3<Double>(0, 1.73, 0)),
            viewportSizePoints: logicalSize,
            camera: camNear,
            snapSettings: SnapSettings(enabled: false)
        )
        XCTAssertEqual(sDeltaRaw.scaleFactor.x, 1.0, accuracy: 1e-6)
        XCTAssertEqual(sDeltaRaw.scaleFactor.y, 1.73, accuracy: 1e-4)
        XCTAssertEqual(sDeltaRaw.scaleFactor.z, 1.0, accuracy: 1e-6)

        let sDeltaSnap = GizmoController.updateDrag(
            session: sSession,
            screenPointTopLeft: proj2D(SIMD3<Double>(0, 1.73, 0)),
            viewportSizePoints: logicalSize,
            camera: camNear,
            snapSettings: SnapSettings(enabled: true, scaleIncrement: 0.1)
        )
        XCTAssertEqual(sDeltaSnap.scaleFactor.y, 1.7, accuracy: 1e-6)
    }

    // MARK: - 11. V1.4 Hardware Metal Ray-Traced Path Tracer, À-Trous Denoiser & Linear HDR / AOV Output

    func testHardwareMetalPathTracerConvergenceDenoiserAndAOVs() throws {
        // 1. Verify canonical MSL 3.1 shader source is byte-for-byte identical to disk file
        XCTAssertFalse(PathTracerShaderSources.pathTracerMSL.isEmpty)
        let thisFile = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ptMetalFile = repoRoot.appendingPathComponent("Sources/PolyMetal/Shaders/MacPolyPathTracer.metal")
        if FileManager.default.fileExists(atPath: ptMetalFile.path) {
            let diskSource = try String(contentsOf: ptMetalFile, encoding: .utf8)
            XCTAssertEqual(
                diskSource,
                PathTracerShaderSources.pathTracerMSL,
                "PathTracerShaderSources.pathTracerMSL must be byte-for-byte identical to Sources/PolyMetal/Shaders/MacPolyPathTracer.metal"
            )
        }

        // 2. Graceful error when device is nil
        XCTAssertFalse(MetalPathTracer.isSupported(device: nil))
        XCTAssertThrowsError(try MetalPathTracer(device: nil)) { error in
            XCTAssertEqual(error as? PolyMetalError, .noMetalDevice)
        }

        // 3. Require Apple Silicon hardware ray tracing GPU
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU device available")
        }
        XCTAssertTrue(MetalPathTracer.isSupported(device: device), "Apple Silicon GPU must support hardware Metal ray tracing")

        let pathTracer = try MetalPathTracer(device: device)
        XCTAssertTrue(pathTracer.supportsHardwareRayTracing)

        // 4. Build studio path-tracing scene:
        //    - Matte floor
        //    - Metallic clearcoat sphere (left)
        //    - Dielectric glass sphere (right, transmissionFactor = 0.9, ior = 1.5, sharing BLAS with left sphere!)
        //    - Emissive panel overhead/back
        //    - Directional key light with ray-traced shadows
        let rootColID = CollectionID()
        let floorMeshID = MeshID()
        let sphereMeshID = MeshID()
        let panelMeshID = MeshID()

        let floorMesh = MeshHandle.cube(id: floorMeshID, size: SIMD3<Double>(14.0, 0.2, 14.0))
        let sphereMesh = MeshHandle.uvSphere(id: sphereMeshID, radius: 0.9, segments: 32, rings: 16)
        let panelMesh = MeshHandle.cube(id: panelMeshID, size: SIMD3<Double>(2.6, 1.0, 0.08))

        let matteFloorMat = MaterialResource(
            name: "MatteFloor",
            baseColorFactor: SIMD4<Double>(0.72, 0.72, 0.74, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.85
        )
        let metallicClearcoatMat = MaterialResource(
            name: "MetallicClearcoat",
            baseColorFactor: SIMD4<Double>(0.94, 0.68, 0.36, 1.0),
            metallicFactor: 0.92,
            roughnessFactor: 0.20,
            clearcoatFactor: 0.85,
            clearcoatRoughness: 0.06
        )
        let glassMat = MaterialResource(
            name: "DielectricGlass",
            baseColorFactor: SIMD4<Double>(0.94, 0.98, 1.0, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.04,
            transmissionFactor: 0.9,
            ior: 1.5
        )
        let emissivePanelMat = MaterialResource(
            name: "EmissivePanel",
            baseColorFactor: SIMD4<Double>(1.0, 0.96, 0.90, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.9,
            emissiveFactor: SIMD3<Double>(8.0, 7.0, 5.5)
        )

        let floorID = ObjectID()
        let metalSphereID = ObjectID()
        let glassSphereID = ObjectID()
        let panelID = ObjectID()
        let keyLightID = ObjectID()
        let camID = ObjectID()

        let lightRotation = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: -32.0)
            * Quatd(axis: SIMD3<Double>(1, 0, 0), angleDegrees: -48.0)

        let env = EnvironmentSettings(
            preset: .studio,
            backgroundColor: SIMD3<Double>(0.08, 0.09, 0.11),
            exposureStops: 0.0,
            ambientIntensity: 0.45,
            studioPreviewOverride: false,
            hdriVisibleInBackground: true
        )

        let snapshot = DocumentSnapshot(
            rootCollectionID: rootColID,
            collections: [rootColID: CollectionNode(
                id: rootColID,
                name: "StudioPathTrace",
                objectIDs: [floorID, metalSphereID, glassSphereID, panelID, keyLightID, camID]
            )],
            objects: [
                floorID: SceneObject(
                    id: floorID,
                    name: "MatteFloor",
                    collectionID: rootColID,
                    transform: Transform(translation: SIMD3<Double>(0, -1.0, 0)),
                    kind: .mesh(MeshObjectData(meshID: floorMeshID, materialSlots: [matteFloorMat.id]))
                ),
                metalSphereID: SceneObject(
                    id: metalSphereID,
                    name: "MetallicClearcoatSphere",
                    collectionID: rootColID,
                    transform: Transform(translation: SIMD3<Double>(-1.2, 0.0, 0.0)),
                    kind: .mesh(MeshObjectData(meshID: sphereMeshID, materialSlots: [metallicClearcoatMat.id]))
                ),
                glassSphereID: SceneObject(
                    id: glassSphereID,
                    name: "GlassSphere",
                    collectionID: rootColID,
                    transform: Transform(translation: SIMD3<Double>(1.2, 0.0, 0.0)),
                    kind: .mesh(MeshObjectData(meshID: sphereMeshID, materialSlots: [glassMat.id]))
                ),
                panelID: SceneObject(
                    id: panelID,
                    name: "EmissivePanel",
                    collectionID: rootColID,
                    transform: Transform(translation: SIMD3<Double>(0.0, 2.0, -3.2)),
                    kind: .mesh(MeshObjectData(meshID: panelMeshID, materialSlots: [emissivePanelMat.id]))
                ),
                keyLightID: SceneObject(
                    id: keyLightID,
                    name: "KeyDirectional",
                    collectionID: rootColID,
                    transform: Transform(translation: SIMD3<Double>(-3, 5, 4), rotation: lightRotation),
                    kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1.0, 0.98, 0.94), intensity: 5.0, castsShadows: true))
                ),
                camID: SceneObject(
                    id: camID,
                    name: "StudioCam",
                    collectionID: rootColID,
                    transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0.0, 1.05, 5.4), target: SIMD3<Double>(0.0, 0.15, 0.0)),
                    kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36.0)))
                )
            ],
            objectOrder: [floorID, metalSphereID, glassSphereID, panelID, keyLightID, camID],
            meshes: [floorMeshID: floorMesh, sphereMeshID: sphereMesh, panelMeshID: panelMesh],
            materials: [
                matteFloorMat.id: matteFloorMat,
                metallicClearcoatMat.id: metallicClearcoatMat,
                glassMat.id: glassMat,
                emissivePanelMat.id: emissivePanelMat
            ],
            environment: env
        )

        let w = 160
        let h = 120
        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, aspectRatio: Double(w) / Double(h))

        // 5. Render 4 SPP noisy vs 4 SPP À-Trous denoised to verify spatial noise reduction
        let out4Raw = try pathTracer.renderFrame(
            packet: packet,
            width: w,
            height: h,
            settings: PathTracerSettings(samplesPerPixel: 4, maxBounces: 6, enableDenoiser: false, enableAOVExport: false)
        )
        // Seven full 16-row chunks plus an uneven tail. The same global seed,
        // camera and sample must yield exactly the same pixel coordinates.
        let tiled = try pathTracer.renderRows(packet: packet, width: w, height: h,
            settings: PathTracerSettings(samplesPerPixel: 4, maxBounces: 6, enableDenoiser: false, enableAOVExport: false),
            pixelBudget: w * 16)
        XCTAssertTrue(tiled.rgba8SRGBBytes == out4Raw.rgba8SRGBBytes)
        let out4Denoised = try pathTracer.renderFrame(
            packet: packet,
            width: w,
            height: h,
            settings: PathTracerSettings(samplesPerPixel: 4, maxBounces: 6, enableDenoiser: true, enableAOVExport: false)
        )
        XCTAssertTrue(out4Raw.usedHardwareRayTracing)
        XCTAssertEqual(out4Raw.samplesRendered, 4)
        XCTAssertNil(out4Raw.aovs)

        // Helper: measure high-frequency local spatial noise (mean squared 4-neighbor Laplacian) in a region
        func localNoiseEnergy(rgba: [UInt8], xRange: Range<Int>, yRange: Range<Int>) -> Double {
            func lum(_ x: Int, _ y: Int) -> Double {
                let i = (y * w + x) * 4
                return 0.2126 * Double(rgba[i]) + 0.7152 * Double(rgba[i + 1]) + 0.0722 * Double(rgba[i + 2])
            }
            var sumSq = 0.0
            var count = 0
            for y in yRange {
                for x in xRange {
                    let c = lum(x, y)
                    let avgN = 0.25 * (lum(x - 1, y) + lum(x + 1, y) + lum(x, y - 1) + lum(x, y + 1))
                    let diff = c - avgN
                    sumSq += diff * diff
                    count += 1
                }
            }
            return sumSq / Double(max(count, 1))
        }

        // Smooth foreground matte floor strip (below both spheres)
        let rawFloorNoise = localNoiseEnergy(rgba: out4Raw.rgba8SRGBBytes, xRange: 25..<135, yRange: 92..<112)
        let denoisedFloorNoise = localNoiseEnergy(rgba: out4Denoised.rgba8SRGBBytes, xRange: 25..<135, yRange: 92..<112)
        XCTAssertGreaterThan(rawFloorNoise, 0.05, "4 SPP raw path trace should exhibit measurable Monte Carlo noise on floor")
        XCTAssertLessThan(
            denoisedFloorNoise,
            rawFloorNoise * 0.55,
            "Edge-avoiding À-Trous denoiser must significantly reduce spatial noise on smooth regions (raw=\(rawFloorNoise), denoised=\(denoisedFloorNoise))"
        )

        // 6. Render 32 SPP + 5-pass À-Trous denoiser + full AOV bundle (Albedo/Normal/Depth PNG + 32-bit Linear HDR TIFF)
        let out32 = try pathTracer.renderFrame(
            packet: packet,
            width: w,
            height: h,
            settings: PathTracerSettings(samplesPerPixel: 32, maxBounces: 6, enableDenoiser: true, enableAOVExport: true)
        )
        XCTAssertEqual(out32.width, w)
        XCTAssertEqual(out32.height, h)
        XCTAssertEqual(out32.samplesRendered, 32)
        XCTAssertTrue(out32.usedHardwareRayTracing)
        XCTAssertGreaterThan(out32.renderTimeMilliseconds, 0.0)
        XCTAssertEqual(out32.rgba8SRGBBytes.count, w * h * 4)

        // Verify resolved sRGB PNG
        let beautyPNG = try decodePNGInfo(out32.pngData)
        XCTAssertEqual(beautyPNG.width, w)
        XCTAssertEqual(beautyPNG.height, h)
        XCTAssertEqual(beautyPNG.colorSpaceName, CGColorSpace.sRGB as String)

        // Verify non-black lit scene + distinct variation across metallic & glass sphere pixels
        func regionStats(rgba: [UInt8], xRange: Range<Int>, yRange: Range<Int>) -> (meanLum: Double, maxLum: Double, minLum: Double, meanRMinusB: Double) {
            var sumLum = 0.0
            var maxL = 0.0
            var minL = 255.0
            var sumRB = 0.0
            var count = 0
            for y in yRange {
                for x in xRange {
                    let i = (y * w + x) * 4
                    let r = Double(rgba[i])
                    let g = Double(rgba[i + 1])
                    let b = Double(rgba[i + 2])
                    let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    sumLum += l
                    if l > maxL { maxL = l }
                    if l < minL { minL = l }
                    sumRB += (r - b)
                    count += 1
                }
            }
            let n = Double(max(count, 1))
            return (sumLum / n, maxL, minL, sumRB / n)
        }

        let metalStats = regionStats(rgba: out32.rgba8SRGBBytes, xRange: 34..<66, yRange: 44..<78)
        let glassStats = regionStats(rgba: out32.rgba8SRGBBytes, xRange: 94..<126, yRange: 44..<78)
        XCTAssertGreaterThan(metalStats.meanLum, 35.0, "Metallic clearcoat sphere must be well-lit")
        XCTAssertGreaterThan(metalStats.maxLum - metalStats.minLum, 45.0, "Metallic clearcoat sphere must show clear highlight/shading contrast")
        XCTAssertGreaterThan(metalStats.meanRMinusB, 10.0, "Warm metallic sphere should reflect warm golden tint")
        XCTAssertGreaterThan(glassStats.meanLum, 35.0, "Glass sphere must be visibly lit/transmissive")
        XCTAssertGreaterThan(glassStats.maxLum - glassStats.minLum, 35.0, "Glass sphere must show Fresnel reflection and refraction variation")

        // Verify denoiser preserves edges across the metallic sphere silhouette
        let denoised32FloorNoise = localNoiseEnergy(rgba: out32.rgba8SRGBBytes, xRange: 25..<135, yRange: 92..<112)
        XCTAssertLessThan(denoised32FloorNoise, rawFloorNoise, "32 SPP denoised floor must be smoother than 4 SPP raw")

        // 7. Verify AOV Bundle: Albedo PNG, Normal PNG, Depth PNG, and 32-bit Linear Float HDR TIFF
        let aovs = try XCTUnwrap(out32.aovs, "AOV bundle must be emitted when enableAOVExport == true")

        let albedoInfo = try decodePNGInfo(aovs.albedoPNG)
        XCTAssertEqual(albedoInfo.width, w)
        XCTAssertEqual(albedoInfo.height, h)
        let metalAlbedo = regionStats(rgba: albedoInfo.rgba, xRange: 42..<58, yRange: 52..<68)
        XCTAssertGreaterThan(metalAlbedo.meanRMinusB, 15.0, "Albedo AOV must preserve warm copper/gold base color on left sphere")

        let normalInfo = try decodePNGInfo(aovs.normalPNG)
        XCTAssertEqual(normalInfo.width, w)
        XCTAssertEqual(normalInfo.height, h)
        // Floor normal should point strongly along +Y (G channel near 255)
        let floorNormalIdx = (104 * w + 80) * 4
        XCTAssertGreaterThan(normalInfo.rgba[floorNormalIdx + 1], 220, "Normal AOV on horizontal floor must point up (+Y -> G ~ 255)")

        let depthInfo = try decodePNGInfo(aovs.depthPNG)
        XCTAssertEqual(depthInfo.width, w)
        XCTAssertEqual(depthInfo.height, h)
        let centerFloorDepthVal = depthInfo.rgba[(104 * w + 80) * 4]
        let topCornerSkyDepthVal = depthInfo.rgba[(2 * w + 2) * 4]
        XCTAssertGreaterThan(centerFloorDepthVal, 20, "Depth AOV must record positive depth on scene geometry")
        XCTAssertEqual(topCornerSkyDepthVal, 0, "Depth AOV must be 0 on background sky pixels")

        // Verify 32-bit linear float HDR TIFF
        guard let tiffSource = CGImageSourceCreateWithData(aovs.linearHDRTIFF as CFData, nil),
              let tiffCG = CGImageSourceCreateImageAtIndex(tiffSource, 0, nil) else {
            XCTFail("Failed to decode 32-bit linear HDR TIFF via ImageIO")
            return
        }
        XCTAssertEqual(tiffCG.width, w)
        XCTAssertEqual(tiffCG.height, h)
        XCTAssertEqual(tiffCG.bitsPerComponent, 32, "Linear HDR TIFF must be 32-bit float per channel")
        XCTAssertTrue(tiffCG.bitmapInfo.contains(.floatComponents), "Linear HDR TIFF must carry IEEE 754 float components")
        XCTAssertEqual(tiffCG.colorSpace?.model, .rgb, "Linear HDR TIFF must be RGB color space")
        if let tiffProps = CGImageSourceCopyPropertiesAtIndex(tiffSource, 0, nil) as? [CFString: Any],
           let profileName = tiffProps[kCGImagePropertyProfileName] as? String {
            XCTAssertTrue(
                profileName.localizedCaseInsensitiveContains("linear"),
                "Linear HDR TIFF ICC profile must be linear (got '\(profileName)')"
            )
        } else {
            XCTAssertNotNil(tiffCG.colorSpace?.copyICCData(), "Linear HDR TIFF must carry embedded linearSRGB ICC profile")
        }

        // Verify actual HDR linear radiance > 1.0 preserved from emissive panel
        if let provider = tiffCG.dataProvider, let cfData = provider.data {
            let byteCount = CFDataGetLength(cfData)
            XCTAssertGreaterThanOrEqual(byteCount, w * h * 4 * MemoryLayout<Float>.stride)
            var maxHDRChannel: Float = 0.0
            let rawPtr = CFDataGetBytePtr(cfData)!
            rawPtr.withMemoryRebound(to: Float.self, capacity: w * h * 4) { floats in
                for i in 0..<(w * h * 4) where (i % 4) != 3 {
                    let v = floats[i]
                    if v.isFinite && v > maxHDRChannel {
                        maxHDRChannel = v
                    }
                }
            }
            XCTAssertGreaterThan(maxHDRChannel, 2.0, "32-bit linear HDR TIFF must preserve HDR values > 1.0 from emissive panel (got \(maxHDRChannel))")
        } else {
            XCTFail("Linear HDR TIFF CGImage missing data provider")
        }

        // 8. Verify Thin-Lens Depth of Field & Transparent Background paths execute cleanly
        let outDoF = try pathTracer.renderFrame(
            packet: packet,
            width: 80,
            height: 60,
            settings: PathTracerSettings(samplesPerPixel: 4, maxBounces: 4, enableDenoiser: true, apertureFStop: 2.0, focusDistance: 5.4, enableAOVExport: false),
            transparentBackground: true
        )
        XCTAssertEqual(outDoF.width, 80)
        XCTAssertEqual(outDoF.height, 60)
        // Top-left corner sky should be transparent (alpha == 0) while floor/spheres are opaque (alpha == 255)
        XCTAssertEqual(outDoF.rgba8SRGBBytes[3], 0, "Transparent background sky pixel must have alpha == 0")
        let floorPixelIdx = (52 * 80 + 40) * 4
        let opaqueFloorAlpha = outDoF.rgba8SRGBBytes[floorPixelIdx + 3]
        XCTAssertEqual(opaqueFloorAlpha, 255, "Opaque floor pixel must have alpha == 255")
    }

    @MainActor
    func testViewportPathTracedModeAndFallback() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU device available")
        }
        let renderer = MetalViewportRenderer(device: device)
        XCTAssertTrue(renderer.isDeviceAvailable)
        XCTAssertEqual(renderer.pathTraceSampleCount, 0)
        renderer.shadingMode = .pathTraced
        XCTAssertEqual(renderer.shadingMode, .pathTraced)
        XCTAssertEqual(renderer.pathTraceSampleCount, 0)
        XCTAssertNotNil(renderer.pathTracer, "Apple Silicon GPU should initialize viewport MetalPathTracer")
        renderer.shadingMode = .sceneLit
        XCTAssertEqual(renderer.pathTraceSampleCount, 0)
    }

    func testPathTracerSamplesBaseColorTextureQuadrants() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Metal ray tracing unavailable")
        }

        // Build crisp 64x64 4-quadrant texture (Red TL, Green TR, Blue BL, Yellow BR)
        let texSize = 64
        var rgba = [UInt8](repeating: 255, count: texSize * texSize * 4)
        for y in 0..<texSize {
            for x in 0..<texSize {
                let idx = (y * texSize + x) * 4
                let right = x >= texSize / 2
                let bottom = y >= texSize / 2
                if !right && !bottom { // Red TL
                    rgba[idx + 0] = 240; rgba[idx + 1] = 20; rgba[idx + 2] = 20
                } else if right && !bottom { // Green TR
                    rgba[idx + 0] = 20; rgba[idx + 1] = 240; rgba[idx + 2] = 20
                } else if !right && bottom { // Blue BL
                    rgba[idx + 0] = 20; rgba[idx + 1] = 40; rgba[idx + 2] = 240
                } else { // Yellow BR
                    rgba[idx + 0] = 240; rgba[idx + 1] = 230; rgba[idx + 2] = 20
                }
            }
        }
        let pngData = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgba), width: texSize, height: texSize, isSRGB: true).get()
        let img = ImageResource(name: "QuadTex", format: .png, width: texSize, height: texSize, encodedBytes: pngData)

        var snapshot = DocumentSnapshot.makeEmpty(name: "PTTexturedQuad")
        snapshot.images[img.id] = img
        let mat = MaterialResource(
            name: "QuadMat",
            baseColorFactor: SIMD4<Double>(1, 1, 1, 1),
            metallicFactor: 0.0,
            roughnessFactor: 0.9,
            baseColorTexture: TextureBinding(imageID: img.id)
        )
        snapshot.materials[mat.id] = mat

        let meshID = MeshID()
        let cube = MeshHandle.cube(id: meshID, size: SIMD3<Double>(2, 2, 2))
        snapshot.meshes[meshID] = cube
        snapshot.meshNames[meshID] = "Cube"

        let cubeObj = SceneObject(
            name: "TexturedCube",
            collectionID: snapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [mat.id]))
        )
        let camObj = SceneObject(
            name: "Cam",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 3.2), target: .zero),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36)))
        )
        let lightObj = SceneObject(
            name: "Key",
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, 2, 5)),
            kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1, 1, 1), intensity: 4.0))
        )
        for obj in [cubeObj, camObj, lightObj] {
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(obj.id)
        }
        snapshot.renderSettings.activeCameraID = camObj.id

        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)
        let pathTracer = try MetalPathTracer(device: device)
        let out = try pathTracer.renderFrame(
            packet: packet,
            width: 128,
            height: 128,
            settings: PathTracerSettings(samplesPerPixel: 16, maxBounces: 2, enableDenoiser: true, enableAOVExport: true)
        )

        func pixelAt(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let i = (y * 128 + x) * 4
            return (Int(out.rgba8SRGBBytes[i]), Int(out.rgba8SRGBBytes[i + 1]), Int(out.rgba8SRGBBytes[i + 2]))
        }

        // Sample 4 quadrants on the front face of the cube centered in the 128x128 frame
        let tl = pixelAt(48, 48)
        let tr = pixelAt(80, 48)
        let bl = pixelAt(48, 80)
        let br = pixelAt(80, 80)

        XCTAssertGreaterThan(tl.r, tl.g + 40, "Top-left quadrant should be red, got \(tl)")
        XCTAssertGreaterThan(tr.g, tr.r + 40, "Top-right quadrant should be green, got \(tr)")
        XCTAssertGreaterThan(bl.b, bl.r + 40, "Bottom-left quadrant should be blue, got \(bl)")
        XCTAssertGreaterThan(br.r + br.g, br.b * 2 + 60, "Bottom-right quadrant should be yellow, got \(br)")
        XCTAssertNotNil(out.aovs?.albedoPNG)
    }

    func testV18_PathTracerFullPBRTexturesAreaLightAndMotionBlur() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else {
            throw XCTSkip("Hardware Metal ray tracing not available on this device")
        }

        // Emissive split texture: left half bright warm orange, right half black
        var emRGBA = [UInt8](repeating: 255, count: 32 * 32 * 4)
        var nmRGBA = [UInt8](repeating: 255, count: 32 * 32 * 4)
        for y in 0..<32 {
            for x in 0..<32 {
                let idx = (y * 32 + x) * 4
                if x < 16 {
                    emRGBA[idx + 0] = 255; emRGBA[idx + 1] = 160; emRGBA[idx + 2] = 40
                } else {
                    emRGBA[idx + 0] = 0; emRGBA[idx + 1] = 0; emRGBA[idx + 2] = 0
                }
                // Tilted tangent-space normal map (+X tilted: R=235, G=128, B=180)
                nmRGBA[idx + 0] = 235; nmRGBA[idx + 1] = 128; nmRGBA[idx + 2] = 180
            }
        }
        let emPNG = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(emRGBA), width: 32, height: 32, isSRGB: true).get()
        let nmPNG = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(nmRGBA), width: 32, height: 32, isSRGB: false).get()

        let emImage = ImageResource(name: "emissive_split.png", format: .png, width: 32, height: 32, encodedBytes: emPNG)
        let nmImage = ImageResource(name: "tilted_normal.png", format: .png, width: 32, height: 32, encodedBytes: nmPNG)

        var snapshot = DocumentSnapshot.makeEmpty(name: "V18PathTracer")
        snapshot.images[emImage.id] = emImage
        snapshot.images[nmImage.id] = nmImage
        snapshot.environment.ambientIntensity = 0.05
        snapshot.environment.backgroundColor = SIMD3<Double>(0.02, 0.02, 0.03)

        let meshID = MeshID()
        let cubeMesh = MeshHandle.cube(id: meshID, size: SIMD3<Double>(2.0, 2.0, 2.0))
        snapshot.meshes[meshID] = cubeMesh
        snapshot.meshNames[meshID] = "Cube"

        let mat = MaterialResource(
            name: "EmissiveNormalMat",
            baseColorFactor: SIMD4<Double>(0.25, 0.25, 0.28, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.5,
            normalScale: 1.0,
            emissiveFactor: SIMD3<Double>(3.0, 2.0, 0.8),
            normalTexture: TextureBinding(imageID: nmImage.id),
            emissiveTexture: TextureBinding(imageID: emImage.id)
        )
        snapshot.materials[mat.id] = mat

        let cubeObj = SceneObject(
            name: "Cube",
            collectionID: snapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [mat.id]))
        )
        let camObj = SceneObject(
            name: "Cam",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 0, 4.5), target: .zero),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 50.0)))
        )
        let areaLightObj = SceneObject(
            name: "Softbox",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(2.0, 3.0, 3.5), target: .zero),
            kind: .light(LightData(kind: .area(width: 2.5, height: 2.0), color: SIMD3<Double>(0.9, 0.95, 1.0), intensity: 20.0))
        )
        for obj in [cubeObj, camObj, areaLightObj] {
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(obj.id)
        }
        snapshot.renderSettings.activeCameraID = camObj.id

        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)
        let pathTracer = try MetalPathTracer(device: device)
        let out = try pathTracer.renderFrame(
            packet: packet,
            width: 128,
            height: 128,
            settings: PathTracerSettings(samplesPerPixel: 16, maxBounces: 3, enableDenoiser: true, enableAOVExport: true)
        )

        let leftIdx = (64 * 128 + 48) * 4
        let rightIdx = (64 * 128 + 80) * 4
        let leftR = Int(out.rgba8SRGBBytes[leftIdx])
        let rightR = Int(out.rgba8SRGBBytes[rightIdx])
        XCTAssertGreaterThan(leftR, rightR + 50, "Left half with emissive texture must glow much brighter than right half (leftR=\(leftR), rightR=\(rightR))")

        // Verify normal map tilted the Normal AOV X channel away from neutral 128
        let aovs = try XCTUnwrap(out.aovs)
        let normalInfo = try decodePNGInfo(aovs.normalPNG)
        let centerNormR = Int(normalInfo.rgba[(64 * 128 + 64) * 4])
        XCTAssertGreaterThan(abs(centerNormR - 128), 18, "Tangent-space normal map must visibly perturb Path Tracer Normal AOV (R=\(centerNormR))")

        // Verify camera motion blur shutter runs cleanly with nextCameraViewProjMatrix
        let nextCam = CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0.8, 0, 4.5), target: .zero)
        var snapNext = snapshot
        snapNext.objects[camObj.id]?.transform = nextCam
        let packetNext = evaluator.evaluate(snapshot: snapNext, clipID: nil, frame: 0, quality: .full)
        let blurredOut = try pathTracer.renderFrame(
            packet: packet,
            width: 64,
            height: 64,
            settings: PathTracerSettings(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false, motionBlurShutter: 0.5),
            nextCameraViewProjMatrix: packetNext.activeCamera.cameraRelativeViewProjMatrix
        )
        XCTAssertEqual(blurredOut.rgba8SRGBBytes.count, 64 * 64 * 4)
    }

    func testV18_RealTimeSSAOAndHDRBloomPostProcess() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let renderer = try OffscreenRenderer(device: device)
        let evaluator = SceneEvaluator()

        var snapshot = DocumentSnapshot.makeEmpty(name: "V18PostFX")
        snapshot.environment.backgroundColor = SIMD3<Double>(0.01, 0.01, 0.015)
        snapshot.environment.ambientIntensity = 0.25

        let cubeID = MeshID()
        let cubeMesh = MeshHandle.cube(id: cubeID, size: SIMD3<Double>(1.4, 1.4, 1.4))
        snapshot.meshes[cubeID] = cubeMesh
        snapshot.meshNames[cubeID] = "EmissiveCube"

        let floorID = MeshID()
        let floorMesh = MeshHandle.plane(id: floorID, width: 8.0, depth: 8.0)
        snapshot.meshes[floorID] = floorMesh
        snapshot.meshNames[floorID] = "Floor"

        let glowMat = MaterialResource(
            name: "BrightGlow",
            baseColorFactor: SIMD4<Double>(1.0, 0.9, 0.7, 1.0),
            emissiveFactor: SIMD3<Double>(8.0, 6.0, 3.0)
        )
        let matteMat = MaterialResource(
            name: "MatteFloor",
            baseColorFactor: SIMD4<Double>(0.3, 0.32, 0.35, 1.0),
            roughnessFactor: 0.85
        )
        snapshot.materials[glowMat.id] = glowMat
        snapshot.materials[matteMat.id] = matteMat

        let cubeObj = SceneObject(
            name: "GlowCube",
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, 0.7, 0)),
            kind: .mesh(MeshObjectData(meshID: cubeID, materialSlots: [glowMat.id]))
        )
        let floorObj = SceneObject(
            name: "Floor",
            collectionID: snapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: floorID, materialSlots: [matteMat.id]))
        )
        let camObj = SceneObject(
            name: "Cam",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 2.2, 5.5), target: SIMD3<Double>(0, 0.7, 0)),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 50.0)))
        )
        let areaLight = SceneObject(
            name: "Softbox",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(2.5, 4.0, 3.0), target: .zero),
            kind: .light(LightData(kind: .area(width: 2.0, height: 1.5), intensity: 25.0))
        )
        for obj in [cubeObj, floorObj, camObj, areaLight] {
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(obj.id)
        }
        snapshot.renderSettings.activeCameraID = camObj.id

        // 1. Render baseline (Post-FX disabled)
        snapshot.environment.postProcess = PostProcessSettings()
        let basePacket = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)
        let basePixels = try renderer.renderRGBA8SRGB(packet: basePacket, width: 160, height: 120, samplesPerPixel: 1, shadingMode: .sceneLit)

        // 2. Render with Cinema Post-FX (SSAO + HDR Bloom + FXAA + Vignette)
        snapshot.environment.postProcess = PostProcessSettings(
            ssaoEnabled: true,
            ssaoIntensity: 0.9,
            ssaoRadius: 0.6,
            bloomEnabled: true,
            bloomThreshold: 1.0,
            bloomIntensity: 0.8,
            fxaaEnabled: true,
            vignetteIntensity: 0.12
        )
        let fxPacket = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)
        let fxPixels = try renderer.renderRGBA8SRGB(packet: fxPacket, width: 160, height: 120, samplesPerPixel: 1, shadingMode: .sceneLit)

        // Measure dark pixels outside the glowing cube where HDR bloom creates a bright halo!
        var baseHaloSum = 0
        var fxHaloSum = 0
        var darkPixelCount = 0
        for y in 4..<116 {
            for x in 4..<156 {
                let idx = (y * 160 + x) * 4
                let bSum = Int(basePixels[idx]) + Int(basePixels[idx + 1]) + Int(basePixels[idx + 2])
                if bSum < 120 {
                    baseHaloSum += bSum
                    fxHaloSum += Int(fxPixels[idx]) + Int(fxPixels[idx + 1]) + Int(fxPixels[idx + 2])
                    darkPixelCount += 1
                }
            }
        }
        XCTAssertGreaterThan(darkPixelCount, 500, "Scene must contain dark background pixels around the emissive cube")
        XCTAssertGreaterThan(fxHaloSum, baseHaloSum + 10000, "HDR Bloom must create a bright halo around emissive surfaces (base=\(baseHaloSum), fx=\(fxHaloSum))")
    }
}

extension PolyMetalTests {
    func testResidentUploadsStayLeasedAcrossCacheEviction() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let broker = ResourceBroker()
        let cache = try GPUResourceCache(device: device, resourceBroker: broker)
        let scene = DocumentSnapshot.makeDefault()
        let packet = SceneEvaluator().evaluate(snapshot: scene)
        let mesh = try XCTUnwrap(packet.meshes.values.first)
        let png = try makeSolidPNG(r: 12, g: 30, b: 40, a: 255)
        let image = ImageResource(name: "Resident", format: .png, width: 8, height: 8, encodedBytes: png)
        try autoreleasepool {
            let buffers = try XCTUnwrap(cache.meshBuffers(for: mesh))
            let texture = cache.texture(for: image, isSRGB: true)
            XCTAssertFalse(texture.isMissing)
            let before = cache.stats()
            XCTAssertEqual(before.meshUploadBytes, UInt64(buffers.byteSize))
            XCTAssertEqual(before.textureUploadBytes, 8 * 8 * 4)
            XCTAssertTrue(cache.meshBuffers(for: mesh) === buffers)
            XCTAssertTrue(cache.texture(for: image, isSRGB: true).texture === texture.texture)
            XCTAssertEqual(cache.stats().meshUploadBytes, before.meshUploadBytes)
            XCTAssertEqual(cache.stats().textureUploadBytes, before.textureUploadBytes)
            cache.clearAll()
            withExtendedLifetime((buffers, texture.texture)) {
                XCTAssertEqual(cache.stats().totalResidentBytes, 0)
                XCTAssertEqual(broker.snapshot.activeLeases, 4) // Vertex, triangle, wire and texture leases
                XCTAssertGreaterThanOrEqual(broker.snapshot.usage.gpuResidencyBytes, before.totalResidentBytes)
            }
        }
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        XCTAssertEqual(broker.snapshot.usage.gpuResidencyBytes, 0)
    }

    func testRejectedUploadsCannotSilentlyProduceFinalOutput() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let broker = ResourceBroker(limits: ResourceRequest(gpuResidencyBytes: 1))
        let cache = try GPUResourceCache(device: device, resourceBroker: broker)
        let renderer = try OffscreenRenderer(device: device, cache: cache)
        let packet = SceneEvaluator().evaluate(snapshot: DocumentSnapshot.makeDefault())
        XCTAssertThrowsError(try renderer.renderRGBA8SRGB(packet: packet, width: 64, height: 64)) { error in
            XCTAssertTrue(error.localizedDescription.contains("gpuResidencyBytes"))
        }
        XCTAssertGreaterThan(cache.stats().uploadFailures, 0)
        XCTAssertEqual(cache.stats().meshUploadBytes, 0)
        XCTAssertEqual(cache.stats().textureUploadBytes, 0)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }
}

extension PolyMetalTests {
    func testQ09RejectsEqualSerialAcrossEvaluatorsAndEqualPixelsAcrossDisplays() throws {
        let snapshot = DocumentSnapshot.makeDefault()
        let a = SceneEvaluator().evaluate(snapshot: snapshot)
        let b = SceneEvaluator().evaluate(snapshot: snapshot)
        let view = ViewportMetrics(boundsWidth: 120, boundsHeight: 80, drawableWidth: 240, drawableHeight: 160,
                                   origin: .bottomLeft, surfaceID: UUID())
        let token = PickContextToken(packet: a, viewport: view)
        XCTAssertEqual(a.packetSerial, b.packetSerial)
        XCTAssertNotEqual(a.packetIdentity, b.packetIdentity)
        let point = SIMD2<Double>(60, 40)
        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        var moved = view
        moved.surfaceID = UUID()
        var resized = view
        resized.boundsWidth = 240
        resized.boundsHeight = 160
        var flipped = view
        flipped.origin = .topLeft
        for (packet, metrics) in [(b, view), (a, moved), (a, resized), (a, flipped)] {
            guard case .stale = PickService.pickObject(at: point, viewport: metrics, packet: packet, expectedContext: token),
                  case .stale = PickService.boxSelectObjects(rect: rect, viewport: metrics, packet: packet, expectedContext: token)
            else { return XCTFail("A stale frame must not alter selection") }
        }
        let malformed = GPUPickBufferSnapshot(width: 240, height: 160, context: token, ids: [1])
        XCTAssertEqual(malformed.readID(pixelX: 0, pixelY: 0), 0)
        let cpu = PickService.boxSelectObjects(rect: rect, viewport: view, packet: a)
        let fallback = PickService.boxSelectObjects(rect: rect, viewport: view, packet: a, gpuPickBuffer: malformed)
        guard case .hit(let expected) = cpu, case .hit(let actual) = fallback else {
            return XCTFail("Missing GPU data must retain the CPU fallback")
        }
        XCTAssertEqual(actual, expected)
    }

    @MainActor
    func testShotPreviewDoesNotPickFromTheEditorVisibilitySet() {
        let viewport = MetalViewportRenderer(device: nil)
        viewport.currentPacket = SceneEvaluator().evaluate(snapshot: .makeDefault(), quality: .full)
        XCTAssertFalse(viewport.isShotPreview)
        XCTAssertNotNil(viewport.selectableContext())
        let generation = viewport.renderGeneration
        viewport.isShotPreview = true
        XCTAssertNil(viewport.selectableContext())
        XCTAssertNotEqual(viewport.renderGeneration, generation)
        let previewGeneration = viewport.renderGeneration
        viewport.isShotPreview = true
        XCTAssertEqual(viewport.renderGeneration, previewGeneration)
        viewport.isShotPreview = false
        XCTAssertNotNil(viewport.selectableContext())
        XCTAssertNotEqual(viewport.renderGeneration, previewGeneration)
    }

    @MainActor
    func testShotPreviewUsesRenderOnlyMeshesAndLightsWithoutMixingProgressiveSamples() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device)
        else { throw XCTSkip("Metal ray tracing unavailable") }
        let viewport = MetalViewportRenderer(device: device)
        let tracer = try XCTUnwrap(viewport.pathTracer)
        let queue = try XCTUnwrap(viewport.commandQueue)
        let encoder = try XCTUnwrap(viewport.sceneEncoder)
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder where id != scene.renderSettings.activeCameraID {
            scene.objects[id]?.viewportVisible = false
        }
        let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, aspectRatio: 1)
        viewport.currentPacket = packet
        let state = MetalPathTracer.ProgressiveViewportState()
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 32,
                                                           height: 32, mipmapped: false)
        desc.usage = .renderTarget
        desc.storageMode = .private
        let depth = try XCTUnwrap(device.makeTexture(descriptor: desc))
        desc.pixelFormat = .rgba16Float
        let color = try XCTUnwrap(device.makeTexture(descriptor: desc))
        for (shot, count) in [(false, 1), (true, 1), (true, 2), (false, 1)] {
            viewport.isShotPreview = shot
            let raster = encoder.buildLightingAndFrame(packet: packet, width: 32, height: 32,
                                                       shadingMode: .sceneLit, forRender: viewport.isShotPreview)
            XCTAssertEqual(raster.hasShadowLight, shot)
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            let metrics = encoder.encodeScenePass(commandBuffer: command, packet: packet,
                frameUniforms: raster.frame, lights: raster.lights, colorTarget: color, depthTarget: depth,
                shadowMap: nil, shadingMode: .sceneLit, xRay: false, forRender: viewport.isShotPreview,
                includeSelectionTint: false)
            XCTAssertEqual(metrics.triangleCount, shot ? 12 : 0)
            let result = try tracer.encodeProgressiveViewportStep(commandBuffer: command, state: state,
                packet: packet, width: 32, height: 32, depthTarget: depth, forRender: viewport.isShotPreview)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            XCTAssertEqual(result.sampleCount, count)
            let prepared = try XCTUnwrap(state.preparedScene)
            XCTAssertEqual(prepared.hasGeometry, shot)
            XCTAssertEqual(prepared.lightCount, shot ? 1 : 0)
        }
    }

    @MainActor
    func testQ09PresentedFrameOrderingAndSupersededInput() throws {
        let viewport = MetalViewportRenderer(device: nil)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault())
        viewport.currentPacket = packet
        let token = try XCTUnwrap(viewport.currentPickContextToken())
        var observed: [ViewportPresentation] = []
        viewport.onPresentation = { observed.append($0) }
        let serial = viewport.recordInput()
        func frame(_ id: UInt64) -> SubmittedFrame {
            SubmittedFrame(documentID: packet.documentID, revision: packet.documentRevision,
                           packetIdentity: packet.packetIdentity, quality: packet.quality,
                           tick: packet.evaluatedTick, token: token, packet: packet, serial: id,
                           inputSerial: serial, inputTime: 100, drawTime: 100.002,
                           renderGeneration: viewport.renderGeneration, meshUploadBytes: 128, meshBlitBytes: 0, textureUploadBytes: 0,
                           instanceUploadBytes: 144, overlayUploadBytes: 0)
        }
        viewport.presented(frame(1), at: 0)
        viewport.presented(frame(1), at: 100.012)
        viewport.presented(frame(1), at: 100.011)
        XCTAssertEqual(observed.count, 1)
        XCTAssertTrue(observed[0].isCurrent)
        XCTAssertNil(observed[0].intervalMilliseconds)
        XCTAssertEqual(try XCTUnwrap(observed[0].inputLatencyMilliseconds), 12, accuracy: 1e-6)
        viewport.recordInput()
        viewport.presented(frame(2), at: 100.028)
        XCTAssertEqual(observed.count, 2)
        XCTAssertFalse(observed[1].isCurrent)
        XCTAssertNil(observed[1].inputLatencyMilliseconds)
        XCTAssertEqual(try XCTUnwrap(observed[1].intervalMilliseconds), 16, accuracy: 1e-6)
        XCTAssertEqual(observed[1].meshUploadBytes, 128)
        XCTAssertEqual(observed[1].frameSerial, 2)
        XCTAssertEqual(observed[1].packetIdentity, packet.packetIdentity)
    }

    /// macOS sometimes reports 0 as the time of a frame that is on screen. The canvas ignored every click after such a frame.
    @MainActor
    func testFramesWithoutATimeTakeInputButNeverForAnOldView() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: NSRect(x: 0, y: 0, width: 64, height: 64), device: device)
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        renderer.attach(to: view)
        let first = SceneEvaluator().evaluate(snapshot: .makeDefault()), second = SceneEvaluator().evaluate(snapshot: .makeDefault())
        var timed: [UInt64] = []
        renderer.onPresentation = { timed.append($0.frameSerial) }
        func frame(_ packet: RenderPacket, _ serial: UInt64) throws -> SubmittedFrame {
            renderer.currentPacket = packet
            return SubmittedFrame(documentID: packet.documentID, revision: packet.documentRevision, packetIdentity: packet.packetIdentity,
                                  quality: packet.quality, tick: packet.evaluatedTick, token: try XCTUnwrap(renderer.currentPickContextToken()), packet: packet,
                                  serial: serial, inputSerial: 0, inputTime: nil, drawTime: 100 + Double(serial), renderGeneration: renderer.renderGeneration,
                                  meshUploadBytes: 0, meshBlitBytes: 0, textureUploadBytes: 0, instanceUploadBytes: 0, overlayUploadBytes: 0)
        }
        func takesInput() -> Bool { renderer.selectableContext() != nil }

        let one = try frame(first, 1)
        XCTAssertFalse(takesInput(), "Nothing is on screen yet.")
        renderer.presented(one, at: 0)
        XCTAssertTrue(takesInput(), "A frame without a time is on screen.")
        XCTAssertNil(renderer.lastPresentation, "It has no timing to record.")

        let two = try frame(second, 2)
        XCTAssertFalse(takesInput(), "The screen still shows the old packet.")
        renderer.presented(one, at: 0)
        XCTAssertFalse(takesInput(), "The old frame again changes nothing.")
        renderer.presented(two, at: 102.01)
        XCTAssertTrue(takesInput())

        // The packet changes while its frame is on the way.
        let three = try frame(first, 3), four = try frame(second, 4)
        renderer.presented(three, at: 0)
        XCTAssertFalse(takesInput(), "Frame 3 shows an old packet.")
        renderer.presented(four, at: 0)
        XCTAssertTrue(takesInput())
        // Reports that arrive late must neither block the newest frame nor bring an old one back.
        renderer.presented(three, at: 103.01)
        XCTAssertTrue(takesInput(), "A late report of an older frame leaves the newest one alone.")
        let five = try frame(first, 5)
        renderer.presented(four, at: 104.01)
        XCTAssertFalse(takesInput(), "Frame 4 is out of date now.")
        renderer.presented(five, at: 0)
        XCTAssertTrue(takesInput())
        // While a clip plays, the next packet is always on its way. Input counts for the picture on screen.
        let still = DocumentSnapshot.makeDefault()
        let start = SceneEvaluator().evaluate(snapshot: still, tick: 0), later = SceneEvaluator().evaluate(snapshot: still, tick: 4_000)
        renderer.presented(try frame(start, 6), at: 0)
        let onScreen = renderer.selectableContext()
        renderer.currentPacket = later
        XCTAssertNotNil(onScreen)
        XCTAssertEqual(renderer.selectableContext(), onScreen, "Only time has moved on.")
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: still, tick: 0)
        XCTAssertFalse(takesInput(), "The same moment again is something else that changed, such as the view.")
        renderer.presented(try frame(first, 7), at: 0)
        XCTAssertTrue(takesInput())
        renderer.backingPropertiesChanged()
        XCTAssertFalse(takesInput(), "A new surface needs a new frame.")
        renderer.presented(five, at: 0)
        XCTAssertFalse(takesInput())
        XCTAssertEqual(timed, [2, 3, 4], "Only frames with a time count for timing.")
    }

    func testQ09IncrementalMeshLeasesAndStableViewIDs() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let broker = ResourceBroker()
        let cache = try GPUResourceCache(device: device, resourceBroker: broker)
        let root = CollectionID()
        let meshID = MeshID()
        let a = SceneObject(id: ObjectID(), name: "A", collectionID: root, kind: .mesh(MeshObjectData(meshID: meshID)))
        let b = SceneObject(id: ObjectID(), name: "B", collectionID: root, kind: .mesh(MeshObjectData(meshID: meshID)))
        var scene = DocumentSnapshot(
            rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [a.id, b.id])],
            objects: [a.id: a, b.id: b], objectOrder: [a.id, b.id], meshes: [meshID: .cube(id: meshID)]
        )
        let evaluator = SceneEvaluator()
        try autoreleasepool {
            let packet = evaluator.evaluate(snapshot: scene)
            let tables = ViewportDrawTable.prepare(packet: packet, xRay: false, previous: nil, cache: cache)
            let mesh = try XCTUnwrap(packet.meshes.values.first)
            let original = try XCTUnwrap(cache.meshBuffers(for: mesh))
            let before = cache.stats()
            XCTAssertGreaterThan(before.instanceUploadBytes, 0)
            let replay = evaluator.evaluate(snapshot: scene)
            let same = ViewportDrawTable.prepare(packet: replay, xRay: false, previous: tables, cache: cache)
            XCTAssertEqual(cache.stats().instanceUploadBytes, before.instanceUploadBytes)
            scene.objectOrder.reverse()
            scene.collections[root]?.objectIDs.reverse()
            scene.meshes[meshID] = .cube(id: meshID, size: SIMD3(2.5, 1.25, 1.5))
            scene.revision += 1
            let changed = evaluator.evaluate(snapshot: scene)
            let latest = ViewportDrawTable.prepare(packet: changed, xRay: false, previous: same, cache: cache)
            let newMesh = try XCTUnwrap(changed.meshes.values.first)
            let replacement = try XCTUnwrap(cache.meshBuffers(for: newMesh, previousMeshHash: latest.previousHashes[a.id]))
            XCTAssertFalse(original.vertexBuffer === replacement.vertexBuffer)
            XCTAssertTrue(original.indexBuffer === replacement.indexBuffer)
            XCTAssertTrue(original.wireIndexBuffer === replacement.wireIndexBuffer)
            let after = cache.stats()
            XCTAssertEqual(after.meshUploadBytes - before.meshUploadBytes, UInt64(replacement.vertexBuffer.length))
            XCTAssertEqual(after.residentMeshBufferBytes, original.byteSize + replacement.vertexBuffer.length)
            XCTAssertEqual(after.reusedMeshBytes, UInt64(replacement.byteSize - replacement.vertexBuffer.length))
            XCTAssertEqual(tables.pickIDs, latest.pickIDs)
            let pick = try XCTUnwrap(tables.pickIDs[a.id])
            let view = ViewportMetrics(boundsWidth: 1, boundsHeight: 1, drawableWidth: 1, drawableHeight: 1)
            let token = PickContextToken(packet: changed, viewport: view)
            let gpu = GPUPickBufferSnapshot(width: 1, height: 1, context: token, ids: [pick], packetIDs: latest.packetIDs)
            XCTAssertEqual(changed.objectID(forPickID: gpu.readID(pixelX: 0, pixelY: 0)), a.id)
            guard case .hit(let ids) = PickService.boxSelectObjects(
                rect: CGRect(x: 0, y: 0, width: 1, height: 1), viewport: view, packet: changed, gpuPickBuffer: gpu
            ) else { return XCTFail("Lost stable pick ID after reordering") }
            XCTAssertEqual(ids, [a.id])
            cache.clearAll()
            XCTAssertEqual(cache.stats().residentMeshBufferBytes, 0)
            withExtendedLifetime((original, replacement)) {
                XCTAssertGreaterThanOrEqual(broker.snapshot.usage.gpuResidencyBytes, after.residentMeshBufferBytes)
            }
        }
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }
}

extension PolyMetalTests {
    @MainActor
    func testQ09RefusedGPUReadDoesNotClearSelectionOrGuessThroughAnOccluder() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let broker = ResourceBroker(limits: ResourceRequest(gpuResidencyBytes: 1))
        let renderer = MetalViewportRenderer(device: device, resourceBroker: broker)
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: .makeDefault())
        renderer.viewportMetrics = ViewportMetrics(boundsWidth: 64, boundsHeight: 64, drawableWidth: 128, drawableHeight: 128)
        let point = SIMD2<Double>(32, 32)
        let box = CGRect(x: 0, y: 0, width: 64, height: 64)
        guard case .stale = renderer.pickObject(at: point),
              case .stale = renderer.boxSelectObjects(rect: box) else {
            return XCTFail("An unavailable visibility pass must not issue a selection")
        }
        guard case .hit = renderer.pickObject(at: point, useGPUIDPass: false) else {
            return XCTFail("Independent CPU queries must still work")
        }
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    @MainActor
    func testQ09ViewportPagesMatchInlineRenderingAcrossPageBoundaries() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let encoder = try XCTUnwrap(renderer.sceneEncoder)
        let queue = try XCTUnwrap(renderer.commandQueue)
        let root = CollectionID()
        let mesh = MeshHandle.cube(size: SIMD3(repeating: 0.25))
        let cubes = (0..<130).map { index in
            let x = Double(index % 13 - 6) * 0.3
            let y = Double(index / 13 - 5) * 0.3
            return SceneObject(id: ObjectID(), name: "Cube \(index)", collectionID: root,
                               transform: Transform(translation: SIMD3(x, y, 0)),
                               kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        }
        let camera = SceneObject(id: ObjectID(), name: "Camera", collectionID: root,
                                 transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 0, 8), target: .zero),
                                 kind: .camera(CameraData(projection: .orthographic(width: 5))))
        let objects = cubes + [camera]
        let order = objects.map(\.id)
        var scene = DocumentSnapshot(rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: order)],
            objects: Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) }),
            objectOrder: order, meshes: [mesh.meshID: mesh])
        let evaluator = SceneEvaluator()
        scene.objects[cubes[3].id]?.locked = true
        let selection = SelectionState(selectedObjectIDs: [cubes[1].id, cubes[129].id], activeObjectID: cubes[129].id)
        let packet = evaluator.evaluate(snapshot: scene, selection: selection, aspectRatio: 1)
        let tables = ViewportDrawTable.prepare(packet: packet, xRay: false, previous: nil, cache: encoder.cache)
        XCTAssertEqual(tables.visible.count, cubes.count)

        let size = 192
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            desc.storageMode = format == .depth32Float ? .private : .shared
            desc.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(device.makeTexture(descriptor: desc))
        }
        let color = try texture(.rgba16Float)
        let depth = try texture(.depth32Float)
        let overlay = try texture(.bgra8Unorm)
        func draw(_ table: ViewportDrawTable?, _ mode: ShadingMode) throws -> [UInt8] {
            let cmd = try XCTUnwrap(queue.makeCommandBuffer())
            let setup = encoder.buildLightingAndFrame(packet: packet, width: size, height: size, shadingMode: mode)
            let metrics = encoder.encodeScenePass(commandBuffer: cmd, packet: packet, frameUniforms: setup.frame,
                lights: setup.lights, colorTarget: color, depthTarget: depth, shadowMap: nil, shadingMode: mode,
                xRay: false, forRender: false, includeSelectionTint: true, viewportTable: table)
            XCTAssertEqual(metrics.drawCalls, table == nil ? cubes.count : 2)
            XCTAssertEqual(metrics.triangleCount, cubes.count * 12)
            var context = ViewportOverlayContext()
            context.options.showNormals = true
            encoder.encodeOverlaysPass(commandBuffer: cmd, packet: packet, frameUniforms: setup.frame,
                colorTarget: overlay, depthTarget: depth, overlayContext: context, xRay: false, viewportTable: table)
            cmd.commit()
            cmd.waitUntilCompleted()
            XCTAssertEqual(cmd.status, .completed)
            var data = [UInt8](repeating: 0, count: size * size * 8)
            data.withUnsafeMutableBytes {
                color.getBytes($0.baseAddress!, bytesPerRow: size * 8, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
            }
            return data
        }
        for mode in [ShadingMode.solid, .wireframe] {
            let expected = try draw(nil, mode)
            let before = encoder.cache.stats()
            let actual = try draw(tables, mode)
            XCTAssertTrue(expected == actual)
            XCTAssertEqual(encoder.cache.stats().meshUploadBytes, before.meshUploadBytes)
            XCTAssertGreaterThan(before.overlayUploadBytes, 0)
            XCTAssertEqual(encoder.cache.stats().overlayUploadBytes, before.overlayUploadBytes)
        }

        renderer.viewportMetrics = ViewportMetrics(boundsWidth: 96, boundsHeight: 96, drawableWidth: size, drawableHeight: size)
        renderer.currentPacket = packet
        let token = try XCTUnwrap(renderer.currentPickContextToken())
        guard case .hit(let hit) = renderer.pickObject(at: SIMD2(48, 48), expectedContext: token) else {
            return XCTFail("Expected single-pixel pick")
        }
        XCTAssertEqual(hit.objectID, cubes[71].id)
        guard case .hit(let box) = renderer.boxSelectObjects(rect: CGRect(x: 0, y: 0, width: 96, height: 96),
                                                            expectedContext: token) else { return XCTFail("Expected box pick") }
        XCTAssertEqual(Set(box), Set(cubes.map(\.id)).subtracting([cubes[3].id]))
        let before = encoder.cache.stats().instanceUploadBytes
        scene.objects[cubes.last!.id]?.transform.translation.z += 0.1
        scene.revision += 1
        let changed = evaluator.evaluate(snapshot: scene, selection: selection, aspectRatio: 1)
        let updated = ViewportDrawTable.prepare(packet: changed, xRay: false, previous: tables, cache: encoder.cache)
        XCTAssertEqual(updated.visible.count, cubes.count)
        XCTAssertEqual(encoder.cache.stats().instanceUploadBytes - before, UInt64(2 * MemoryLayout<InstanceUniforms>.stride))
        renderer.currentPacket = changed
        guard case .stale = renderer.pickObject(at: SIMD2(48, 48), expectedContext: token) else {
            return XCTFail("Expected rejection of old pick context")
        }
    }
}

extension PolyMetalTests {
    func testQ09SparseProportionalEditMatchesAllFiftyThousandTriangles() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cache = try GPUResourceCache(device: device)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let grid = MeshHandle.sinusoidGrid(quadsX: 250, quadsZ: 100, sizeX: 20, sizeZ: 10, amplitude: 0.15, seed: 421)
        let root = CollectionID()
        let object = SceneObject(id: ObjectID(), name: "Grid", collectionID: root,
                                 kind: .mesh(MeshObjectData(meshID: grid.meshID)))
        var scene = DocumentSnapshot(rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [object.id])],
            objects: [object.id: object], objectOrder: [object.id], meshes: [grid.meshID: grid])
        let evaluator = SceneEvaluator()
        let base = try XCTUnwrap(evaluator.evaluate(snapshot: scene, quality: .full).meshes.values.first)
        let first = try XCTUnwrap(cache.meshBuffers(for: base))
        let original = try XCTUnwrap(base.displayMesh.vertices.baseAddress)
        let center = grid.vertices[grid.vertexCount / 2]
        let pivot = SIMD3<Double>(pgVec3d: center.position)
        var prior = first
        for step in 1...3 {
            let delta = Transform(translation: SIMD3(0, Double(step) * 0.01, 0))
            scene.meshes[grid.meshID] = try grid.transformVertices(vertexIDs: [center.id], transform: delta.matrix,
                pivot: pivot, proportional: true, proportionalRadius: grid.bounds.diagonal * 0.02, falloff: .smooth).get().mesh
            scene.revision += 1
            let changed = try XCTUnwrap(evaluator.evaluate(snapshot: scene, quality: .full).meshes.values.first)
            XCTAssertEqual(changed.triangleCount, 50_000)
            let before = cache.stats()
            let cmd = try XCTUnwrap(queue.makeCommandBuffer())
            let update = try XCTUnwrap(cache.encodeSparseUpdate(changed, previousHash: prior.meshHash, commandBuffer: cmd))
            XCTAssertEqual(cache.stats().cachedMeshCount, before.cachedMeshCount, "Unsubmitted buffers must never escape")
            if step == 3 { cache.clearAll() }
            cmd.commit()
            cmd.waitUntilCompleted()
            XCTAssertEqual(cmd.status, .completed)
            let stats = cache.stats()
            let transferred = stats.meshUploadBytes - before.meshUploadBytes
            XCTAssertGreaterThan(transferred, 0)
            XCTAssertLessThan(transferred, UInt64(update.vertexBuffer.length / 10))
            XCTAssertEqual(stats.meshBlitBytes - before.meshBlitBytes, UInt64(update.vertexBuffer.length))
            let expected = try XCTUnwrap(changed.displayMesh.vertices.baseAddress)
            XCTAssertEqual(memcmp(update.vertexBuffer.contents(), expected, update.vertexBuffer.length), 0)
            XCTAssertEqual(memcmp(first.vertexBuffer.contents(), original, first.vertexBuffer.length), 0)
            XCTAssertTrue(first.indexBuffer === update.indexBuffer)
            XCTAssertTrue(first.wireIndexBuffer === update.wireIndexBuffer)
            if step == 3 {
                XCTAssertEqual(stats.cachedMeshCount, 0, "Late completion repopulated an invalidated cache")
            } else {
                XCTAssertTrue(update === cache.meshBuffers(for: changed))
            }
            prior = update
            withExtendedLifetime(base) {}
        }
    }
}

extension PolyMetalTests {
    func testQ11OverlappingEditCagesOccludeEachOtherExceptInXRay() throws {
        let root = CollectionID()
        let front = ObjectID(), back = ObjectID()
        let big = MeshHandle.cube(size: SIMD3(repeating: 3))
        let small = MeshHandle.cube(size: SIMD3(repeating: 1))
        let subdivision = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))
        let a = SceneObject(id: front, name: "Front", collectionID: root,
            kind: .mesh(MeshObjectData(meshID: big.meshID, modifiers: [subdivision])))
        let b = SceneObject(id: back, name: "Back", collectionID: root,
            transform: Transform(translation: SIMD3(0, 0, -4)),
            kind: .mesh(MeshObjectData(meshID: small.meshID, modifiers: [subdivision])))
        let scene = DocumentSnapshot(rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [front, back])],
            objects: [front: a, back: b], objectOrder: [front, back], meshes: [big.meshID: big, small.meshID: small])
        var selection = SelectionState(selectedObjectIDs: [front, back], activeObjectID: back)
        try selection.beginMeshEditing(in: scene)
        let camera = CameraOverride.lookAt(eye: SIMD3(0, 0, 10), target: .zero,
                                           projection: .orthographic(width: 6), aspectRatio: 1)
        let packet = SceneEvaluator().evaluate(snapshot: scene, selection: selection, cameraOverride: camera, aspectRatio: 1)
        XCTAssertEqual(packet.instances.count, 2)
        for instance in packet.instances {
            let key = try XCTUnwrap(instance.editCageContentKey)
            XCTAssertEqual(packet.meshes[key]?.triangleCount, 12)
            XCTAssertEqual(packet.meshes[instance.contentKey]?.triangleCount, 48)
        }
        let viewport = ViewportMetrics(boundsWidth: 300, boundsHeight: 300, drawableWidth: 600,
                                       drawableHeight: 600, origin: .topLeft)
        let box = CGRect(x: 0, y: 0, width: 300, height: 300)
        for domain in ComponentDomain.allCases {
            guard case .empty = PickService.boxSelectComponents(rect: box, viewport: viewport, packet: packet,
                    activeObjectID: back, domain: domain, xRay: false) else {
                return XCTFail("Back cage leaked through in \\(domain) selection.")
            }
            guard case .hit(let ids) = PickService.boxSelectComponents(rect: box, viewport: viewport, packet: packet,
                    activeObjectID: back, domain: domain, xRay: true) else {
                return XCTFail("X-ray should allow picking the obscured cage.")
            }
            XCTAssertEqual(ids.count, domain == .edge ? 12 : (domain == .vertex ? 8 : 6))
        }
    }
}

private final class ScaleTestView: MTKView {
    var simulatedScale: CGFloat = 1
    override var preferredDrawableSize: CGSize {
        CGSize(width: bounds.width * simulatedScale, height: bounds.height * simulatedScale)
    }
}

extension PolyMetalTests {
    @MainActor
    func testBackingScaleChangeWithoutLayoutRefreshesTargetsAndPickContext() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = ScaleTestView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), device: device)
        renderer.attach(to: view)
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: .makeDefault())
        let before = try XCTUnwrap(renderer.currentPickContextToken())
        XCTAssertEqual(before.drawableWidth, 320)
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 1)
        view.simulatedScale = 2
        renderer.backingPropertiesChanged()
        XCTAssertEqual(view.drawableSize, CGSize(width: 640, height: 480))
        XCTAssertEqual(renderer.diagnostics().backingScaleFactor, 2)
        XCTAssertEqual(renderer.viewportMetrics.toDrawablePixel(SIMD2(160, 120))?.x, 320)
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 2)
        guard case .stale = renderer.pickObject(at: SIMD2(160, 120), expectedContext: before) else {
            return XCTFail("A 1x pick must not be used after migrating to 2x")
        }
        view.simulatedScale = 1
        renderer.backingPropertiesChanged()
        XCTAssertEqual(view.drawableSize, CGSize(width: 320, height: 240))
        XCTAssertNotEqual(before, renderer.currentPickContextToken())
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 3)
        view.setFrameSize(CGSize(width: 325.75, height: 240.25))
        renderer.backingPropertiesChanged()
        XCTAssertEqual(view.drawableSize, CGSize(width: 326, height: 240))
        XCTAssertEqual(renderer.viewportMetrics.drawableWidth, 326)
        XCTAssertEqual(renderer.viewportMetrics.drawableHeight, 240)
    }

    @MainActor
    func testPointOverlayKeepsLogicalDiameterOnRetina() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let encoder = try XCTUnwrap(renderer.sceneEncoder)
        let queue = try XCTUnwrap(renderer.commandQueue)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), aspectRatio: 1)
        let context = ViewportOverlayContext(options: .none, weightHeatmapPoints: [
            WeightHeatmapPoint(worldPosition: .zero, weight: 0)
        ])
        for scale in [1, 2] {
            let size = 64 * scale
            let region = MTLRegionMake2D(0, 0, size, size)
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
            desc.storageMode = .shared
            desc.usage = .renderTarget
            let color = try XCTUnwrap(device.makeTexture(descriptor: desc))
            desc.pixelFormat = .depth32Float
            desc.storageMode = .private
            let depth = try XCTUnwrap(device.makeTexture(descriptor: desc))
            var pixels = [UInt32](repeating: 0, count: size * size)
            pixels.withUnsafeBytes { color.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: size * 4) }
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            let frame = encoder.buildLightingAndFrame(packet: packet, width: size, height: size, shadingMode: .solid).frame
            encoder.encodeOverlaysPass(commandBuffer: command, packet: packet, frameUniforms: frame,
                colorTarget: color, depthTarget: depth, overlayContext: context, xRay: false, pixelsPerPoint: Float(scale))
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            pixels.withUnsafeMutableBytes { color.getBytes($0.baseAddress!, bytesPerRow: size * 4, from: region, mipmapLevel: 0) }
            let columns = Set(pixels.indices.filter { pixels[$0] != 0 }.map { $0 % size })
            XCTAssertEqual(Double(columns.count), 7 * Double(scale), accuracy: 1)
        }
    }

    func testFXAAPreservesStraightColorAcrossTransparentSilhouettes() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let evaluator = SceneEvaluator()
        var scene = DocumentSnapshot.makeEmpty()
        scene.environment.backgroundColor = .zero
        scene.environment.ambientIntensity = 0
        let mesh = MeshHandle.cube(size: [2.4, 0.8, 0.01])
        let ink = MaterialResource(name: "Gold", baseColorFactor: [0,0,0,1], emissiveFactor: [3,1,0.4])
        let plate = SceneObject(name: "Sign", collectionID: scene.rootCollectionID,
            transform: Transform(rotation: Quatd(axis: [0,0,1], angleRadians: 0.55)),
            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [ink.id])))
        scene.meshes[mesh.meshID] = mesh
        scene.materials[ink.id] = ink
        scene.objects[plate.id] = plate
        scene.objectOrder.append(plate.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(plate.id)
        let aspect = 97.0 / 63
        let camera = CameraOverride.lookAt(eye: [0,0,5], target: .zero, aspectRatio: aspect)
        func render(_ transparent: Bool, _ fxaa: Bool) throws -> [UInt8] {
            scene.environment.postProcess = PostProcessSettings(fxaaEnabled: fxaa)
            let packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: aspect)
            let frame = try renderer.renderFrame(packet: packet, settings: .init(width: 97, height: 63,
                samplesPerPixel: 4, transparentBackground: transparent), rejectBlockingErrors: true)
            if let path = ProcessInfo.processInfo.environment["MACPOLY_FXAA_IMAGES"] {
                try frame.pngData.write(to: URL(fileURLWithPath: path).appending(path: "clear-\(transparent)-fxaa-\(fxaa).png"))
            }
            return frame.rgba8SRGBBytes
        }
        let source = try render(true, false), filtered = try render(true, true)
        var partial = 0, hidden = 0, altered = 0
        var worst = [0, 0]
        for i in stride(from: 0, to: source.count, by: 4) {
            let alpha = Float(source[i+3]) / 255
            if source[i+3] != filtered[i+3] { altered += 1 }
            if alpha == 0 && source[i...i+2] != filtered[i...i+2] { hidden += 1 }
            guard alpha > 0, alpha < 1 else { continue }
            partial += 1
            for c in 0..<3 {
                for background in 0...1 {
                    func over(_ color: UInt8) -> Int {
                        let rgb = ColorService.sRGBToLinear(Float(color) / 255)
                        return Int(ColorService.linearToSRGB8(rgb * alpha + Float(background) * (1 - alpha)))
                    }
                    worst[background] = max(worst[background], abs(over(source[i+c]) - over(filtered[i+c])))
                }
            }
        }
        print("FXAA partial=\(partial) hidden=\(hidden) alteredAlpha=\(altered) compositeDelta=\(worst)")
        XCTAssertGreaterThan(partial, 30)
        XCTAssertEqual(altered, 0)
        XCTAssertEqual(hidden, 0)
        XCTAssertLessThanOrEqual(worst.max()!, 1)
        let opaque = try render(false, false), smoothed = try render(false, true)
        XCTAssertTrue(opaque != smoothed)
    }

    @MainActor
    func testFXAAPreservesAlignedHairlinesAndStillSmoothsDiagonals() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let encoder = try XCTUnwrap(renderer.sceneEncoder)
        let queue = try XCTUnwrap(renderer.commandQueue)
        let size = 16
        let region = MTLRegionMake2D(0, 0, size, size)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .shared
        let src = try XCTUnwrap(device.makeTexture(descriptor: desc))
        let dst = try XCTUnwrap(device.makeTexture(descriptor: desc))
        func filtered(_ input: [UInt32]) throws -> [UInt32] {
            input.withUnsafeBytes { src.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: size * 4) }
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            encoder.encodeFXAAPass(commandBuffer: command, srgbIn: src, srgbOut: dst)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            var output = [UInt32](repeating: 0, count: input.count)
            output.withUnsafeMutableBytes { dst.getBytes($0.baseAddress!, bytesPerRow: size * 4, from: region, mipmapLevel: 0) }
            return output
        }
        func filter(_ white: (Int, Int) -> Bool) throws -> Bool {
            let input: [UInt32] = (0..<(size * size)).map { white($0 % size, $0 / size) ? 0xffffffff : 0xff000000 }
            return try filtered(input) == input
        }
        // A saturated color hidden behind zero alpha must never bleed through.
        let edge: [UInt32] = (0..<(size * size)).map { $0 % size >= $0 / size ? 0x80ffffff : 0x00ff0000 }
        XCTAssertEqual(try filtered(edge), edge)
        let translucent = edge.map { $0 | 0x80000000 }
        let result = try filtered(translucent)
        XCTAssertTrue(result != translucent)
        XCTAssertTrue(result.allSatisfy { $0 >> 24 == 128 })
        XCTAssertTrue(try filter { x, _ in x == 8 })
        XCTAssertTrue(try filter { _, y in y == 8 })
        XCTAssertFalse(try filter { x, y in x >= y })
    }
}

extension PolyMetalTests {
    func testTiledPNGMatchesSynchronousStripsAcrossPartialBands() throws {
        let width = 1021, height = 563
        var state: UInt32 = 247
        var input = [UInt8](repeating: 0, count: width * height * 4)
        for i in input.indices {
            state = state &* 1664525 &+ 1013904223
            input[i] = UInt8(state >> 24)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        func encode(_ step: Int, stop: Bool = false) throws -> Data {
            let url = directory.appendingPathComponent(UUID().uuidString + ".png")
            let writer = try TilePNG(url: url, width: width, height: height)
            XCTAssertThrowsError(try writer.append(x: 0, y: 0, width: 0, height: 1, rgba: []))
            for y in stride(from: 0, to: height, by: 97) {
                let h = min(97, height - y)
                for x in stride(from: 0, to: width, by: step) {
                    let w = min(step, width - x)
                    var bytes = [UInt8]()
                    for row in y..<(y + h) {
                        let start = 4 * (width * row + x)
                        bytes.append(contentsOf: input[start..<(start + 4 * w)])
                    }
                    try writer.append(x: x, y: y, width: w, height: h, rgba: bytes)
                }
                if stop {
                    XCTAssertThrowsError(try writer.finish())
                    return Data()
                }
            }
            try writer.finish()
            return try Data(contentsOf: url)
        }
        let reference = try encode(width)
        XCTAssertTrue(try decodePNGInfo(reference).rgba == input)
        for step in [128, 256, 509] {
            XCTAssertTrue(try encode(step) == reference)
        }
        _ = try encode(127, stop: true)
    }

    func testPNGAcrossPendingBandLimitMatchesSynchronousBytes() throws {
        // One extra row crosses 4 MiB. A second split flushes the previous
        // pending write and the short final band terminates the stream.
        let width = 3840
        let limit = (4 * 1024 * 1024) / (1 + width * 4)
        let bands = [limit, limit + 1, 384, 3]
        func encode(split: Bool) throws -> Data {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: url) }
            let writer = try TilePNG(url: url, width: width, height: bands.reduce(0, +))
            var top = 0
            for h in bands {
                let w = split ? width / 2 : width
                var bytes = [UInt8](repeating: 0, count: w * 4 * h)
                var state: UInt32 = 247
                for row in 0..<h {
                    for column in 0..<(width * 2) {
                        state = state &* 1664525 &+ 1013904223
                        let index = row * w * 4 + column
                        bytes[index] = UInt8(state >> 24)
                        if !split { bytes[index + width * 2] = bytes[index] }
                    }
                }
                for left in stride(from: 0, to: width, by: w) {
                    try writer.append(x: left, y: top, width: w, height: h, rgba: bytes)
                }
                top += h
            }
            try writer.finish()
            return try Data(contentsOf: url)
        }
        XCTAssertTrue(try encode(split: false) == encode(split: true))
    }

    func testOversizedPNGPrefixFailureIsSynchronousAndSurvivesFinish() throws {
        enum Failure: Error { case write }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let png = try TilePNG(url: url, width: 3840, height: 640) { file, data in
            if data.dropFirst(4).prefix(4).elementsEqual("IDAT".utf8) { throw Failure.write }
            try file.write(contentsOf: data)
        }
        // 47 rows of noisy pixels force an IDAT write before queuing the tail.
        var bytes = [UInt8](repeating: 0, count: 1920 * 320 * 4)
        var state: UInt32 = 42
        for index in 0..<(1920 * 47 * 4) {
            state = state &* 1664525 &+ 1013904223
            bytes[index] = UInt8(state >> 24)
        }
        try png.append(x: 0, y: 0, width: 1920, height: 320, rgba: bytes)
        XCTAssertThrowsError(try png.append(x: 1920, y: 0, width: 1920, height: 320, rgba: bytes)) {
            XCTAssertTrue($0 is Failure)
        }
        XCTAssertThrowsError(try png.finish()) { XCTAssertTrue($0 is Failure) }
    }

    func testTilePNGDrainsCancellationAndKeepsWriteFailures() throws {
        enum Failure: Error { case write }
        for mode in ["background", "synchronous", "abandon"] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: url) }
            let reached = DispatchSemaphore(value: 0)
            var output: TilePNG? = try TilePNG(url: url, width: 64, height: mode == "synchronous" ? 16 : 32) { file, data in
                if data.dropFirst(4).prefix(4).elementsEqual("IDAT".utf8) {
                    reached.signal()
                    throw Failure.write
                }
                try file.write(contentsOf: data)
            }
            func send(_ x: Int) throws {
                try output?.append(x: x, y: 0, width: 32, height: 16, rgba: .init(repeating: 9, count: 32 * 16 * 4))
            }
            try send(0)
            if mode == "synchronous" {
                XCTAssertThrowsError(try send(32)) { XCTAssertTrue($0 is Failure) }
            } else {
                try send(32)
            }
            if mode != "abandon" {
                XCTAssertThrowsError(try output?.finish()) { XCTAssertTrue($0 is Failure) }
            }
            output = nil
            XCTAssertEqual(reached.wait(timeout: .now()), .success)
        }
    }

    func testParallelPNGPreservesEveryPixelAcrossPartialBands() throws {
        let width = 1021, height = 563
        var state: UInt32 = 421
        var input = [UInt8](repeating: 0, count: width * height * 4)
        for i in input.indices {
            state = state &* 1664525 &+ 1013904223
            input[i] = UInt8(state >> 24)
        }
        for alpha in [true, false] {
            let direct = try XCTUnwrap(ParallelPNG.encode(input, width: width, height: height, alpha: alpha))
            let bytes = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: input, width: width,
                                                            height: height, transparentBackground: alpha)
            XCTAssertTrue(direct == bytes)
            let decoded = try decodePNGInfo(bytes)
            XCTAssertEqual(decoded.width, width)
            XCTAssertEqual(decoded.height, height)
            XCTAssertEqual(decoded.colorSpaceName, CGColorSpace.sRGB as String)
            var expected = input
            if !alpha { for i in stride(from: 3, to: input.count, by: 4) { expected[i] = 255 } }
            XCTAssertTrue(decoded.rgba == expected)
        }
        XCTAssertThrowsError(try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: [], width: Int.max,
                                                                  height: 2, transparentBackground: false))
    }

    func testLargeCompositeStraightToLinearAndBack() throws {
        let width = 997, height = 401
        let rgba = (0..<(width * height * 4)).map { UInt8(truncatingIfNeeded: $0 &* 13) }
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: width,
                                                       height: height, transparentBackground: true)
        let film = try CompositeIO.image(png)
        for (index, channel) in ["R", "G", "B", "A"].enumerated() {
            guard case .float(let plane) = film.channels["ViewLayer.Combined." + channel] else {
                return XCTFail("Missing image channel")
            }
            let exact = plane.indices.allSatisfy { i in
                let a = Float(rgba[i * 4 + 3]) / 255
                return plane[i] == (index == 3 ? a : ColorService.sRGBToLinear(Float(rgba[4*i + index]) / 255) * a)
            }
            XCTAssertTrue(exact, channel)
        }
        let output = try decodePNGInfo(CompositeIO.png(film))
        XCTAssertTrue(output.rgba == rgba)
    }
}

extension PolyMetalTests {
    @MainActor
    func testOrbitSharesOnlyCameraIndependentResources() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let cache = try XCTUnwrap(renderer.resourceCache)
        let evaluator = SceneEvaluator()
        let doc = DocumentSnapshot.makeDefault()
        let scene = evaluator.evaluate(snapshot: doc)
        let maps = try XCTUnwrap(cache.maps(scene))
        let initial = ViewportDrawTable.prepare(packet: scene, xRay: false, previous: nil, cache: cache)
        let moving = evaluator.reproject(scene, cameraOverride: .lookAt(eye: [0, 0, 5], target: [0, 0, 10]))
        let next = ViewportDrawTable.prepare(packet: moving, xRay: true, previous: initial, cache: cache)
        XCTAssertTrue(maps === cache.maps(moving))
        XCTAssertEqual(initial.pickIDs, next.pickIDs)
        XCTAssertEqual(initial.meshHashes, next.meshHashes)
        XCTAssertFalse(initial.visible.isEmpty)
        XCTAssertTrue(next.visible.isEmpty)
        XCTAssertNotEqual(initial.packetIdentity, next.packetIdentity)
        let fresh = evaluator.evaluate(snapshot: doc)
        XCTAssertFalse(maps === cache.maps(fresh))
        XCTAssertNotEqual(fresh.sceneIdentity, moving.sceneIdentity)
    }
}
