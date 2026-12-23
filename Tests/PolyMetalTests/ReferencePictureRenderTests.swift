import CoreGraphics
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
import UniformTypeIdentifiers
import XCTest
import simd
@testable import PolyMetal

@MainActor
final class ReferencePictureRenderTests: XCTestCase {
    private let size = 200

    /// Four quarters: red and green on top, blue and white below.
    private func card() throws -> PolyCore.ImageResource {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for (color, x, y) in [((1.0, 0.0, 0.0), 0, 32), ((0, 1, 0), 32, 32), ((0, 0, 1), 0, 0), ((1, 1, 1), 32, 0)] {
            context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fill(CGRect(x: x, y: y, width: 32, height: 32))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return .init(name: "Card.png", format: .png, width: 64, height: 64, encodedBytes: data as Data)
    }

    /// A 1 m cube at the origin and an orthographic camera 4 m wide.
    private func scene() -> DocumentSnapshot {
        let root = CollectionID(), mesh = MeshHandle.cube(size: SIMD3(1, 1, 1))
        let cube = SceneObject(name: "Cube", collectionID: root, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        return DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [cube.id])],
                                objects: [cube.id: cube], objectOrder: [cube.id], meshes: [mesh.meshID: mesh])
    }

    private func packet(_ scene: DocumentSnapshot, eye: SIMD3<Double> = SIMD3(0, 0, 10)) -> RenderPacket {
        SceneEvaluator().evaluate(snapshot: scene, frame: 0, cameraOverride: CameraOverride(
            position: eye, viewMatrix: CameraMath.lookAt(eye: eye, target: .zero, up: SIMD3(0, 1, 0)),
            projection: .orthographic(width: 4), aspectRatio: 1))
    }

    private struct Picture {
        let bytes: [UInt8], size: Int
        /// Red, green and blue at a place given in meters from the middle.
        func at(_ x: Double, _ y: Double) -> SIMD3<Int> {
            let column = Int((x / 4 + 0.5) * Double(size)), row = Int((0.5 - y / 4) * Double(size)), i = (row * size + column) * 4
            return SIMD3(Int(bytes[i + 2]), Int(bytes[i + 1]), Int(bytes[i]))
        }
    }

    private func draw(_ references: [ReferenceOverlay], eye: SIMD3<Double> = SIMD3(0, 0, 10), xRay: Bool = false) throws -> Picture {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let packet = packet(scene(), eye: eye)
        let offscreen = try OffscreenRenderer(device: device), encoder = offscreen.sceneEncoder
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(device.makeTexture(descriptor: d))
        }
        let linear = try texture(.rgba16Float), depth = try texture(.depth32Float), screen = try texture(.bgra8Unorm)
        let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer())
        let setup = encoder.buildLightingAndFrame(packet: packet, width: size, height: size, shadingMode: .solid, xRay: xRay)
        _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights,
            colorTarget: linear, depthTarget: depth, shadowMap: nil, shadingMode: .solid, xRay: xRay, forRender: false,
            includeSelectionTint: false)
        encoder.encodeResolvePass(commandBuffer: command, linearSource: linear, outputTarget: screen, exposureStops: 0,
            transparentBackground: false, applyToneMap: true, encodeSRGB: true)
        ReferencePictureRenderer(cache: encoder.cache).encode(references, camera: packet.activeCamera, commandBuffer: command,
                                                              color: screen, depth: depth, xRay: xRay, waits: true)
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        screen.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return Picture(bytes: pixels, size: size)
    }

    private func reference(_ image: PolyCore.ImageResource, _ change: (inout ReferencePicture) -> Void = { _ in }) -> ReferenceOverlay {
        var picture = ReferencePicture(name: "Card", imageID: image.id, size: SIMD2(3, 3), opacity: 1)
        change(&picture)
        return ReferenceOverlay(picture: picture, image: image)
    }

    private let red = SIMD3(255, 0, 0), green = SIMD3(0, 255, 0), blue = SIMD3(0, 0, 255), white = SIMD3(255, 255, 255)

    // MARK: - REF-02

    func testPictureStaysBehindTheModelWithItsOwnColors() throws {
        let image = try card(), empty = try draw([])
        // In front of the cube, but told to stay behind it.
        for z in [3.0, -3, -5000] {
            let shown = try draw([reference(image) { $0.position.z = z }])
            XCTAssertEqual(shown.at(-1.2, 1.2), red)
            XCTAssertEqual(shown.at(1.2, 1.2), green)
            XCTAssertEqual(shown.at(-1.2, -1.2), blue)
            XCTAssertEqual(shown.at(1.2, -1.2), white)
            XCTAssertEqual(shown.at(0.2, 0.2), empty.at(0.2, 0.2), "The cube covers it")
            XCTAssertEqual(shown.at(1.8, 1.8), empty.at(1.8, 1.8), "Outside its size")
        }
    }

    func testPictureInTheSceneFollowsDepth() throws {
        let image = try card(), empty = try draw([])
        let front = try draw([reference(image) { $0.depth = .inScene; $0.position.z = 2 }])
        XCTAssertEqual(front.at(0.2, 0.2), green)
        let back = try draw([reference(image) { $0.depth = .inScene; $0.position.z = -2 }])
        XCTAssertEqual(back.at(0.2, 0.2), empty.at(0.2, 0.2))
        XCTAssertEqual(back.at(1.2, 1.2), green)
        // The nearer of two pictures is on top whatever their order in the list.
        let near = reference(image) { $0.depth = .inScene; $0.position.z = 3; $0.flipHorizontal = true }
        let far = reference(image) { $0.depth = .inScene; $0.position.z = 2 }
        for order in [[near, far], [far, near]] { XCTAssertEqual(try draw(order).at(1.2, 1.2), red) }
    }

    /// While an artist marks points, the model must not cover the picture.
    func testPictureOnTopCoversTheModelAndOtherPictures() throws {
        let image = try card()
        var marking = reference(image) { $0.position.z = -3 }
        marking.isOnTop = true
        let other = reference(image) { $0.depth = .inScene; $0.position.z = 3; $0.flipHorizontal = true }
        for order in [[marking, other], [other, marking]] {
            let shown = try draw(order)
            XCTAssertEqual(shown.at(0.2, 0.2), green)
            XCTAssertEqual(shown.at(-1.2, 1.2), red)
        }
    }

    func testOpacityFlipVisibilityAndDirection() throws {
        let image = try card(), empty = try draw([])
        let half = try draw([reference(image) { $0.opacity = 0.5 }]).at(1.2, -1.2), under = empty.at(1.2, -1.2)
        for channel in 0..<3 { XCTAssertEqual(Double(half[channel]), Double(under[channel] + 255) / 2, accuracy: 2) }
        XCTAssertEqual(try draw([reference(image) { $0.flipHorizontal = true }]).at(-1.2, 1.2), green)
        XCTAssertEqual(try draw([reference(image) { $0.flipVertical = true }]).at(-1.2, 1.2), blue)
        XCTAssertEqual(try draw([reference(image) { $0.isVisible = false }]).bytes, empty.bytes)
        let straight = reference(image) { $0.onlyStraightOn = true }
        XCTAssertEqual(try draw([straight]).at(-1.2, 1.2), red)
        XCTAssertEqual(try draw([straight], eye: SIMD3(2, 0, 10)).bytes, try draw([], eye: SIMD3(2, 0, 10)).bytes)
        for facing in ReferencePicture.Facing.allCases {
            let item = reference(image) { $0.rotation = facing.rotation; $0.onlyStraightOn = true }
            let shown = try draw([item], eye: item.picture.normal * 10)
            if facing != .top, facing != .bottom {
                XCTAssertEqual(shown.at(-1.2, 1.2), red, "\(facing) reads the right way round")
                XCTAssertEqual(shown.at(1.2, 1.2), green)
            }
        }
    }

    func testXRaySelectionAndUnreadableFiles() throws {
        let image = try card()
        let through = try draw([reference(image)], xRay: true).at(1.2, 1.2)
        XCTAssertGreaterThan(through.y, 150)
        XCTAssertLessThan(through.y, 254, "Lighter, because nothing hides it")
        var selected = reference(image)
        selected.isSelected = true
        let edge = try draw([selected]).at(-1.49, 0.7)
        XCTAssertGreaterThan(edge.x, 200)
        XCTAssertGreaterThan(edge.y, 100)
        var broken = image
        broken.encodedBytes = Data("broken".utf8)
        broken.sha256 = PolyCore.ImageResource.computeSHA256Hex(broken.encodedBytes)
        let card = try draw([reference(broken)]).at(1.2, 1.2)
        XCTAssertEqual(card.x, card.y, accuracy: 25, "A plain card")
        XCTAssertEqual([1, 4, 5, 16, 64].map(ReferencePictureRenderer.textureAxis), [4096, 4096, 2048, 2048, 1024])
    }

    // MARK: - REF-04

    func testRendersPreviewsBoundsAndPicksNeverChange() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let image = try card(), plain = scene()
        var marked = plain
        marked.images[image.id] = image
        marked.referencePictures = [
            reference(image) { $0.depth = .inScene; $0.position.z = 2; $0.size = SIMD2(500, 500) }.picture,
            reference(image).picture]
        let before = packet(plain), after = packet(marked)
        XCTAssertEqual(before.sceneBounds, after.sceneBounds)
        XCTAssertEqual(before.stats.visibleTriangleCount, after.stats.visibleTriangleCount)
        XCTAssertTrue(after.diagnostics.isEmpty)

        let offscreen = try OffscreenRenderer(device: device)
        for mode in [ShadingMode.solid, .materialPreview, .sceneLit] {
            for final in [true, false] {
                XCTAssertEqual(try offscreen.renderRGBA8SRGB(packet: before, width: 128, height: 128, shadingMode: mode, forRender: final),
                               try offscreen.renderRGBA8SRGB(packet: after, width: 128, height: 128, shadingMode: mode, forRender: final))
            }
        }
        if MetalPathTracer.isSupported(device: device) {
            let tracer = try MetalPathTracer(device: device)
            let a = try tracer.renderFrame(packet: before, width: 64, height: 64, settings: PathTracerSettings(samplesPerPixel: 2))
            let b = try tracer.renderFrame(packet: after, width: 64, height: 64, settings: PathTracerSettings(samplesPerPixel: 2))
            XCTAssertEqual(a.rgba8SRGBBytes, b.rgba8SRGBBytes)
        }

        let viewport = MetalViewportRenderer(device: device)
        viewport.overlayContext.references = marked.referencePictures.map { ReferenceOverlay(picture: $0, image: image) }
        XCTAssertEqual(viewport.visibleReferences.count, 2)
        XCTAssertEqual(try viewport.renderCameraPreviewRGBA8(packet: before, width: 128, height: 128),
                       try viewport.renderCameraPreviewRGBA8(packet: after, width: 128, height: 128))
        viewport.isShotPreview = true
        XCTAssertTrue(viewport.visibleReferences.isEmpty, "A shot shows what the camera records")
    }
}
