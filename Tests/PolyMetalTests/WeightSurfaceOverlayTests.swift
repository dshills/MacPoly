import XCTest
import Metal
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class WeightSurfaceOverlayTests: XCTestCase {
    private let size = 256

    /// The colors lie on the side one looks at, also on a mirrored object, and the wire of the selection does not cover them.
    func testColorsCoverTheNearSideOfASelectedMesh() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        for mirrored in [false, true] {
            let red = try reddish(device: device, mirrored: mirrored, weights: true)
            XCTAssertGreaterThan(red, 0.9, "mirrored \(mirrored)")
            XCTAssertLessThan(try reddish(device: device, mirrored: mirrored, weights: false), 0.1, "Without weights the ball is gray and orange.")
        }
    }

    func testRecoloringChangesOnlyTheGivenPoints() {
        let overlay = WeightSurfaceOverlay(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], triangles: [[0, 1, 2]]) { _ in WeightSurfaceOverlay.color(weight: 0) }
        overlay.recolor([1, 9]) { _ in WeightSurfaceOverlay.color(weight: 1) }
        XCTAssertEqual(overlay.color(at: 0), WeightSurfaceOverlay.color(weight: 0))
        XCTAssertEqual(overlay.color(at: 1), WeightSurfaceOverlay.color(weight: 1))
        XCTAssertEqual(WeightSurfaceOverlay.color(weight: .nan), WeightSurfaceOverlay.color(weight: 0))
    }

    /// The share of the ball's middle that is red.
    private func reddish(device: any MTLDevice, mirrored: Bool, weights: Bool) throws -> Double {
        let ball = MeshHandle.uvSphere(radius: 1, segments: 24, rings: 16), root = CollectionID(), id = ObjectID()
        var place = Transform.identity
        if mirrored { place.scale.x = -1 }
        let object = SceneObject(id: id, name: "Skin", collectionID: root, transform: place, kind: .mesh(MeshObjectData(meshID: ball.meshID)))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0.5, 0.6, 4], target: .zero), kind: .camera(CameraData()))
        let scene = DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [id, camera.id])],
            objects: [id: object, camera.id: camera], objectOrder: [id, camera.id], meshes: [ball.meshID: ball])
        let chosen = SelectionState(selectedObjectIDs: [id], activeObjectID: id)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, selection: chosen, cameraObjectID: camera.id, aspectRatio: 1)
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
            colorTarget: linear, depthTarget: depth, shadowMap: nil, shadingMode: .solid, xRay: false, forRender: false, includeSelectionTint: true)
        encoder.encodeResolvePass(commandBuffer: command, linearSource: linear, outputTarget: screen, exposureStops: 0,
            transparentBackground: false, applyToneMap: true, encodeSRGB: true)
        var context = ViewportOverlayContext(selection: chosen, show3DCursor: false)
        context.options.showGrid = false
        context.options.showOrigin = false
        context.options.showGizmos = false
        if weights {
            let world = scene.worldMatrix(objectID: id), rig = SkeletonResource(name: "Rig", joints: [JointNode(name: "Bone")])
            let stroke = try WeightStroke(binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: [:]), mesh: ball, world: world, skeleton: rig)
            context.weights = WeightSurfaceOverlay(positions: stroke.nodePositions, triangles: stroke.nodeTriangles, isMirrored: world.determinant < 0) { _ in
                WeightSurfaceOverlay.color(weight: 1)
            }
        }
        encoder.encodeOverlaysPass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, colorTarget: screen,
                                   depthTarget: depth, overlayContext: context, xRay: false)
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        screen.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        let middle = (size / 2 - 20..<size / 2 + 20)
        let red = middle.reduce(0) { sum, y in sum + middle.filter { x in
            let at = (y * size + x) * 4
            return Int(pixels[at + 2]) > 110 && Int(pixels[at + 1]) < 90 && Int(pixels[at]) < 90
        }.count }
        return Double(red) / Double(middle.count * middle.count)
    }
}
