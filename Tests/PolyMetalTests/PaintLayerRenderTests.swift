import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

final class PaintLayerRenderTests: XCTestCase {
    /// A two meter square facing +Z with a layer named Paint, seen by a camera that shows exactly the square.
    private func square() throws -> (doc: DocumentSnapshot, id: ObjectID, material: MaterialID) {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[-1, -1, 0], [1, -1, 0], [1, 1, 0], [-1, 1, 0]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
            cornerUVs: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]).get().mesh
        let root = CollectionID(), material = MaterialResource(name: "Clay", baseColorFactor: [0.5, 0.5, 0.5, 1])
        let host = SceneObject(name: "Square", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 0, 3], target: .zero),
                                 kind: .camera(CameraData(projection: .orthographic(width: 2))))
        let doc = DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [host.id, camera.id])],
                                   objects: [host.id: host, camera.id: camera], objectOrder: [host.id, camera.id],
                                   meshes: [mesh.meshID: mesh], materials: [material.id: material])
        return (doc, host.id, material.id)
    }

    private func apply(_ command: DocumentCommand, to doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private let view = PaintView(viewProjection: simd_double4x4(rows: [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, -0.1, 0.5], [0, 0, 0, 1]]), size: [64, 64])!

    /// A slope that is high at `start` and level at `end`.
    private func slope(_ start: SIMD2<Double>, _ end: SIMD2<Double>) throws -> SIMD3<Float> {
        let (doc, id, _) = try square()
        let target = try PaintTarget(objectID: id, slot: 0, in: doc, size: 256)
        let compositor = PaintCompositor(images: target.images), layer = PaintLayer(name: "Paint")
        let stack = try target.stack.applying(.add(layer)).applying(.bump(0.1))
            .filling(.object, layer: layer.id, values: PaintValues(height: 1), gradient: PaintGradient(start: start, end: end), view: view,
                     surface: target.surface(in: doc), slot: 0, compositor: compositor)
        let painted = try apply(target.command("Gradient", to: stack, compositor: compositor), to: doc)
        let normals = try OffscreenRenderer().renderDiagnosticLinear(packet: SceneEvaluator().evaluate(snapshot: painted, aspectRatio: 1), width: 64, height: 64, mode: .worldNormals)
        let n = normals[32 * 64 + 32]
        return SIMD3(n.x, n.y, n.z) * 2 - 1
    }

    func testPaintedHeightTiltsTheSurfaceDownhill() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let right = try slope([28, 32], [36, 32]), left = try slope([36, 32], [28, 32])
        let down = try slope([32, 28], [32, 36]), up = try slope([32, 36], [32, 28])
        XCTAssertGreaterThan(right.x, 0.05, "High on the left faces right.")
        XCTAssertLessThan(left.x, -0.05)
        XCTAssertLessThan(down.y, -0.05, "High at the top faces down.")
        XCTAssertGreaterThan(up.y, 0.05)
        for n in [right, left] { XCTAssertEqual(n.y, 0, accuracy: 0.03) }
        for n in [up, down] { XCTAssertEqual(n.x, 0, accuracy: 0.03) }
    }

    func testLivePreviewShowsExactlyWhatIsKept() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let (start, id, material) = try square()
        let first = try PaintTarget(objectID: id, slot: 0, in: start, size: 256)
        let layer = PaintLayer(name: "Paint", opacity: 0.8), values = PaintValues(color: [0.1, 0.3, 0.9], roughness: 0.4, metalness: 0.2, height: 0.6)
        var compositor = PaintCompositor(images: first.images)
        let filled = try first.stack.applying(.add(layer)).filling(.object, layer: layer.id, values: values, surface: first.surface(in: start), slot: 0, compositor: compositor)
        let doc = try apply(first.command("Fill", to: filled, compositor: compositor), to: start)

        let target = try PaintTarget(objectID: id, slot: 0, in: doc)
        compositor = PaintCompositor(images: target.images)
        var brush = PaintBrush()
        brush.radius = 9
        brush.values = PaintValues(color: [1, 0.2, 0], roughness: 0.9, metalness: 1, height: 1)
        let stroke = try PaintStroke(stack: target.stack, layer: layer.id, surface: target.surface(in: doc), slot: 0, compositor: compositor, brush: brush, view: view)
        let packet = SceneEvaluator().evaluate(snapshot: doc, aspectRatio: 1), cache = try GPUResourceCache(device: device)
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        let maps = try SurfaceMaps(packet: packet, cache: cache, painting: stroke.imageIDs, commandBuffer: command)
        for x in stride(from: 10.0, through: 54, by: 11) {
            try stroke.move(to: [x, 30])
            try maps.updatePaint(stroke.takePreviewRegions(), cache: cache, commandBuffer: command)
        }
        try stroke.end()
        try maps.updatePaint(stroke.takePreviewRegions(), cache: cache, commandBuffer: command)
        let buffers = try (0..<3).map { _ in try XCTUnwrap(device.makeBuffer(length: 256 * 1024, options: .storageModeShared)) }
        let blit = try XCTUnwrap(command.makeBlitCommandEncoder())
        for (role, buffer) in zip([MapRole.base, .normal, .combined], buffers) {
            blit.copy(from: maps.texture(role), sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: 256, height: 256, depth: 1),
                      to: buffer, destinationOffset: 0, destinationBytesPerRow: 1024, destinationBytesPerImage: 256 * 1024)
        }
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)

        let kept = try apply(target.command("Paint", to: stroke.result(), compositor: compositor), to: doc), result = try XCTUnwrap(kept.materials[material])
        for (binding, buffer) in zip([result.baseColorTexture, result.normalTexture, result.metallicRoughnessTexture], buffers) {
            let image = try PaintPicture(XCTUnwrap(kept.images[XCTUnwrap(binding).imageID]))
            let shown = Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt8.self), count: 256 * 1024))
            XCTAssertEqual(shown == image.rgba, true, "\(image.name)")
        }
        let before = try PaintPicture(XCTUnwrap(doc.images[XCTUnwrap(result.baseColorTexture).imageID] ?? doc.images[XCTUnwrap(doc.materials[material]?.baseColorTexture).imageID]))
        let after = try PaintPicture(XCTUnwrap(kept.images[XCTUnwrap(result.baseColorTexture).imageID]))
        XCTAssertNotEqual(before.rgba, after.rgba)
    }
}
