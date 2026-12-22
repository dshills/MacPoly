import XCTest
import Metal
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class QuadDrawOverlayTests: XCTestCase {
    private let size = 640

    /// Draw on a bumpy ball through a real scene camera, then render what the viewport shows.
    /// Set MACPOLY_QUAD_DRAW_IMAGES to a folder to keep the pictures.
    func testCageShowsOnTheNearSideOnly() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let ball = MeshHandle.uvSphere(radius: 1, segments: 128, rings: 64)
        let sculpt = try ball.rebuildingWithPositions(ball.vertices.map {
            let p = SIMD3($0.position.x, $0.position.y, $0.position.z)
            return p * (1 + 0.06 * sin(5 * p.x) * sin(6 * p.y + 1))
        }).get()
        let front = try packet(sculpt, eye: SIMD3(0.8, 0.6, 3.4)), view = lens(front)
        var cage = MeshHandle.empty(), session = QuadDrawSession(surface: try QuadDrawSurface(sculpt), cage: cage)
        func stroke(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ intent: QuadDrawSession.Intent = .draw) throws {
            let action = try XCTUnwrap(session.press(a, intent: intent, in: view) ?? session.release(b, in: view))
            cage = try action.apply(to: cage)
            session.update(cage: cage)
        }
        for p in [SIMD2(240.0, 240), SIMD2(300, 240), SIMD2(300, 300), SIMD2(240, 300)] { try stroke(p, p) }
        try stroke(SIMD2(270, 270), SIMD2(270, 270), .fill)
        func pull(_ a: SIMD2<Double>, _ b: SIMD2<Double>, by offset: SIMD2<Double>) throws {
            func near(_ p: SIMD2<Double>) -> SIMD3<Double> {
                session.cage.points[session.cage.ids.min { simd_distance(view.screen(session.cage.points[$0]!)!, p)
                    < simd_distance(view.screen(session.cage.points[$1]!)!, p) }!]!
            }
            let middle = view.screen((near(a) + near(b)) / 2)!
            try stroke(middle, middle + offset)
        }
        for i in 0..<3 { try pull(SIMD2(300 + 60 * Double(i), 240), SIMD2(300 + 60 * Double(i), 300), by: SIMD2(60, 0)) }
        for row in 0..<2 { for i in 0..<4 {
            let x = 240 + 60 * Double(i), y = 300 + 60 * Double(row)
            try pull(SIMD2(x, y), SIMD2(x + 60, y), by: SIMD2(0, 60))
        } }
        XCTAssertEqual(cage.faceCount, 12)
        XCTAssertEqual(cage.vertexCount, 20, "Every neighbor welded")
        XCTAssertTrue(cage.faces.allSatisfy { $0.cornerCount == 4 })

        // A pending extension at the right edge.
        let edge = view.screen((session.cage.points[session.cage.boundary[0].a]! + session.cage.points[session.cage.boundary[0].b]!) / 2)!
        _ = session.press(edge, intent: .draw, in: view)
        session.drag(edge + SIMD2(0, -55), in: view)
        let near = try render(front, session, device: device, name: "front")
        XCTAssertGreaterThan(blue(near), 2_200)
        session.cancel()
        let back = try packet(sculpt, eye: SIMD3(-0.8, -0.6, -3.4))
        XCTAssertEqual(blue(try render(back, session, device: device, name: "back")), 0, "Hidden behind the sculpt")
    }

    private func packet(_ mesh: MeshHandle, eye: SIMD3<Double>) throws -> RenderPacket {
        let root = CollectionID(), id = ObjectID()
        let object = SceneObject(id: id, name: "Sculpt", collectionID: root, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: eye, target: .zero),
                                 kind: .camera(CameraData()))
        let scene = DocumentSnapshot(rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [id, camera.id])],
            objects: [id: object, camera.id: camera], objectOrder: [id, camera.id], meshes: [mesh.meshID: mesh])
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, cameraObjectID: camera.id, aspectRatio: 1)
    }

    private func lens(_ packet: RenderPacket) -> QuadDrawView {
        QuadDrawView(viewProjection: packet.activeCamera.viewProjMatrix, viewport: SIMD2(Double(size), Double(size)))
    }

    private func blue(_ pixels: [UInt8]) -> Int {
        stride(from: 0, to: pixels.count, by: 4).filter { Int(pixels[$0]) > Int(pixels[$0 + 2]) + 120 }.count
    }

    private func render(_ packet: RenderPacket, _ session: QuadDrawSession, device: any MTLDevice, name: String) throws -> [UInt8] {
        let renderer = try OffscreenRenderer(device: device), encoder = renderer.sceneEncoder
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(device.makeTexture(descriptor: d))
        }
        let linear = try texture(.rgba16Float), depth = try texture(.depth32Float), screen = try texture(.bgra8Unorm)
        let command = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
        let setup = encoder.buildLightingAndFrame(packet: packet, width: size, height: size, shadingMode: .solid)
        _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights,
            colorTarget: linear, depthTarget: depth, shadowMap: nil, shadingMode: .solid, xRay: false, forRender: false,
            includeSelectionTint: false)
        encoder.encodeResolvePass(commandBuffer: command, linearSource: linear, outputTarget: screen, exposureStops: 0,
            transparentBackground: false, applyToneMap: true, encodeSRGB: true)
        var context = ViewportOverlayContext(show3DCursor: false)
        context.options.showGrid = false
        context.options.showAxes = false
        context.options.showOrigin = false
        context.options.showIcons = false
        context.sketch = SketchOverlayState(session, view: lens(packet), cageToWorld: matrix_identity_double4x4)
        encoder.encodeOverlaysPass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, colorTarget: screen,
                                   depthTarget: depth, overlayContext: context, xRay: false)
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        screen.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        if let folder = ProcessInfo.processInfo.environment["MACPOLY_QUAD_DRAW_IMAGES"] {
            var rgba = pixels
            for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2); rgba[i + 3] = 255 }
            let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: size, height: size, transparentBackground: false)
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("quad-draw-\(name).png"))
        }
        return pixels
    }
}
