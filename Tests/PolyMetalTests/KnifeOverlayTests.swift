import XCTest
import Metal
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class KnifeOverlayTests: XCTestCase {
    /// The path is drawn on the side it was cut, and the solid hides it from the other side.
    /// Set MACPOLY_KNIFE_IMAGES to a folder to keep the pictures.
    func testPathShowsOnTheNearSideOnly() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let size = 640, mesh = MeshHandle.cube(size: [2, 2, 2])
        let eye = SIMD3<Double>(3, 3.4, 5)
        func packet(_ eye: SIMD3<Double>) -> RenderPacket {
            let root = CollectionID(), id = ObjectID()
            let object = SceneObject(id: id, name: "Cube", collectionID: root, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
            let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: eye, target: .zero),
                                     kind: .camera(CameraData()))
            let scene = DocumentSnapshot(rootCollectionID: root,
                collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [id, camera.id])],
                objects: [id: object, camera.id: camera], objectOrder: [id, camera.id], meshes: [mesh.meshID: mesh])
            return SceneEvaluator().evaluate(snapshot: scene, frame: 0, cameraObjectID: camera.id, aspectRatio: 1)
        }
        func lens(_ packet: RenderPacket) -> QuadDrawView {
            QuadDrawView(viewProjection: packet.activeCamera.viewProjMatrix, viewport: SIMD2(Double(size), Double(size)))
        }
        let front = packet(eye), view = lens(front)
        var session = KnifeSession(mesh: mesh)
        for p in [[-0.6, 1, 0.3], [0.2, -0.4, 1]] as [SIMD3<Double>] { try session.click(XCTUnwrap(view.screen(p)), in: view) }
        try session.hover(XCTUnwrap(view.screen([1, 0.3, 0.2])), in: view)
        XCTAssertNil(session.problem)
        let state = SketchOverlayState(session, view: view, meshToWorld: matrix_identity_double4x4)
        XCTAssertEqual(state.lines.map(\.positions.count), [4, 4])
        XCTAssertEqual(state.points.map(\.positions.count), [2, 2, 2, 1])

        func colored(_ packet: RenderPacket, _ name: String) throws -> Int {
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
            context.sketch = SketchOverlayState(session, view: lens(packet), meshToWorld: matrix_identity_double4x4)
            encoder.encodeOverlaysPass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, colorTarget: screen,
                                       depthTarget: depth, overlayContext: context, xRay: false)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            var pixels = [UInt8](repeating: 0, count: size * size * 4)
            screen.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_KNIFE_IMAGES"] {
                var rgba = pixels
                for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2); rgba[i + 3] = 255 }
                try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: size, height: size, transparentBackground: false)
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("knife-\(name).png"))
            }
            // Strong color, which the gray solid does not have.
            return stride(from: 0, to: pixels.count, by: 4).filter { abs(Int(pixels[$0]) - Int(pixels[$0 + 2])) > 100 }.count
        }
        XCTAssertGreaterThan(try colored(front, "front"), 400)
        XCTAssertEqual(try colored(packet(-eye), "back"), 0, "Hidden behind the solid")
    }
}
