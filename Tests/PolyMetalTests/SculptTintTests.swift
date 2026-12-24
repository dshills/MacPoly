import XCTest
import Metal
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class SculptTintTests: XCTestCase {
    private let size = 256

    private func packet(_ mesh: MeshHandle) -> RenderPacket {
        let root = CollectionID(), id = ObjectID()
        let object = SceneObject(id: id, name: "Plate", collectionID: root, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 0, 5], target: .zero), kind: .camera(CameraData()))
        let scene = DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [id, camera.id])],
                                     objects: [id: object, camera.id: camera], objectOrder: [id, camera.id], meshes: [mesh.meshID: mesh])
        var selection = SelectionState()
        selection.selectedObjectIDs = [id]
        selection.activeObjectID = id
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, selection: selection, cameraObjectID: camera.id, aspectRatio: 1)
    }

    private func draw(_ packet: RenderPacket, tint: SIMD2<Float>?, device: any MTLDevice, shading: ShadingMode = .materialPreview,
                      outlines: Bool = false) throws -> [UInt8] {
        let renderer = try OffscreenRenderer(device: device), encoder = renderer.sceneEncoder
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(device.makeTexture(descriptor: d))
        }
        let linear = try texture(.rgba16Float), depth = try texture(.depth32Float), screen = try texture(.bgra8Unorm)
        let command = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
        let setup = encoder.buildLightingAndFrame(packet: packet, width: size, height: size, shadingMode: shading)
        _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights,
            colorTarget: linear, depthTarget: depth, shadowMap: nil, shadingMode: shading, xRay: false, forRender: false, includeSelectionTint: false)
        encoder.encodeResolvePass(commandBuffer: command, linearSource: linear, outputTarget: screen, exposureStops: 0,
            transparentBackground: false, applyToneMap: true, encodeSRGB: true)
        var context = ViewportOverlayContext(show3DCursor: false)
        context.options.showGrid = false
        context.options.showAxes = false
        context.options.showOrigin = false
        context.options.showIcons = false
        context.options.showOutlines = outlines
        context.sculptTint = tint
        encoder.encodeOverlaysPass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, colorTarget: screen,
                                   depthTarget: depth, overlayContext: context, xRay: false)
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        screen.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return pixels
    }

    func testSetsShowInTheColorOfTheList() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cube = MeshHandle.cube(size: [2, 2, 2])
        let middle = (size / 2 * size + size / 2) * 4
        for set in [1, 2, 7, 4000, 65535] as [UInt32] {
            let marked = try cube.settingFaceSetValues(.init(repeating: set << 8, count: 6))
            let pixels = try draw(packet(marked), tint: SIMD2(1, 1), device: device), color = FaceSetSummary.color(of: set)
            for (channel, value) in [color.z, color.y, color.x].enumerated() {
                XCTAssertEqual(Double(pixels[middle + channel]) / 255, value, accuracy: 0.03, "set \(set) channel \(channel)")
            }
        }
    }

    /// Finished pictures, and any view without the tint, look the same with and without sets.
    func testSetsNeverChangeTheSurfaceItself() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cube = MeshHandle.cube(size: [2, 2, 2])
        let marked = try cube.settingFaceSetValues((1...6).map { UInt32($0 * 1000) << 8 })
        for shading in [ShadingMode.solid, .materialPreview, .sceneLit] {
            XCTAssertEqual(try draw(packet(cube), tint: nil, device: device, shading: shading), try draw(packet(marked), tint: nil, device: device, shading: shading), "\(shading)")
        }
        // A surface without sets or mask is not tinted.
        XCTAssertEqual(try draw(packet(cube), tint: nil, device: device), try draw(packet(cube), tint: SIMD2(1, 1), device: device))
    }

    func testMaskDarkensWithAndWithoutSets() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cube = try MeshHandle.cube(size: [2, 2, 2]).invertMask().get(), middle = (size / 2 * size + size / 2) * 4
        let marked = try cube.settingFaceSetValues(.init(repeating: 3 << 8, count: 6))
        for mesh in [cube, marked] {
            let pixels = try draw(packet(mesh), tint: SIMD2(1, 0.4), device: device)
            for channel in 0..<3 { XCTAssertLessThan(pixels[middle + channel], 40) }
        }
        XCTAssertEqual(try draw(packet(cube), tint: nil, device: device, shading: .solid), try draw(packet(marked), tint: nil, device: device, shading: .solid))
    }

    /// Every edge of a dense sculpt in the selection color would hide the sets below it.
    func testSelectionEdgesDoNotCoverTheSculpt() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let scene = packet(MeshHandle.cube(size: [2, 2, 2])), plain = try draw(scene, tint: nil, device: device)
        XCTAssertNotEqual(try draw(scene, tint: nil, device: device, outlines: true), plain, "Selected objects keep their edges elsewhere")
        XCTAssertEqual(try draw(scene, tint: .zero, device: device, outlines: true), plain)
    }
}
