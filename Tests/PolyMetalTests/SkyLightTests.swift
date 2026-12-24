import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

final class SkyLightTests: XCTestCase {
    private final class Canvas: MTKView {
        var shown: (any CAMetalDrawable)?
        override var currentDrawable: (any CAMetalDrawable)? {
            let next = super.currentDrawable
            if let next { shown = next }
            return next
        }
    }

    /// Rows of spheres from mirror to matte, in metal, plastic, lacquer and glass.
    private func spheres(_ preset: EnvironmentPreset) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let old = scene.objects.values.first { $0.kind.meshData != nil }!
        scene.objects[old.id] = nil
        scene.objectOrder.removeAll { $0 == old.id }
        scene.collections[scene.rootCollectionID]?.objectIDs.removeAll { $0 == old.id }
        scene.environment.preset = preset
        for row in 0..<4 { for column in 0..<8 {
            var material = MaterialResource(name: "\(row) \(column)")
            material.roughnessFactor = Double(column) / 7
            material.metallicFactor = row == 0 ? 1 : 0
            material.clearcoatFactor = row == 2 ? 1 : 0
            material.clearcoatRoughness = Double(column) / 7
            material.transmissionFactor = row == 3 ? 0.9 : 0
            scene.materials[material.id] = material
            let mesh = MeshID()
            scene.meshes[mesh] = .uvSphere(id: mesh, radius: 0.45, segments: 32, rings: 16)
            let object = SceneObject(id: ObjectID(), name: material.name, collectionID: scene.rootCollectionID, parentID: nil, childOrder: row * 8 + column,
                transform: Transform(translation: SIMD3(Double(column) - 3.5, Double(row) - 1.5, 0), rotation: .identity, scale: SIMD3(1, 1, 1)),
                kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [material.id], modifiers: [])))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        } }
        return scene
    }

    @MainActor
    private func shoot(_ packet: RenderPacket, prepared: Bool) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = Canvas(frame: CGRect(x: 0, y: 0, width: 480, height: 240), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 960, height: 480)
        renderer.shadingMode = .sceneLit
        renderer.preparesSkyLight = prepared
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        renderer.currentPacket = packet
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 1)
        let target = try XCTUnwrap(view.shown?.texture)
        let buffer = try XCTUnwrap(device.makeBuffer(length: 960 * 480 * 4, options: .storageModeShared))
        let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: 960, height: 480, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: 960 * 4, destinationBytesPerImage: buffer.length)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        return [UInt8](UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length))
    }

    @MainActor
    func testPreparedLightLooksLikeTheSkyItself() throws {
        for preset in [EnvironmentPreset.studio, .imperialTwilight, .auroraNight, .alpineDawn] {
            var scene = spheres(preset)
            scene.environment.hdriRotationDegrees = 40
            let packet = SceneEvaluator().evaluate(snapshot: scene, cameraOverride: .lookAt(eye: SIMD3(0, 0, 9), target: .zero, aspectRatio: 2))
            let direct = try shoot(packet, prepared: false), prepared = try shoot(packet, prepared: true)
            XCTAssertGreaterThan(Set(direct).count, 60)
            let off = zip(direct, prepared).map { abs(Int($0) - Int($1)) }
            let score = try XCTUnwrap(ImageSimilarity.score(direct, prepared, width: 960, height: 480))
            print("SkyLight \(preset): similarity \(score), mean \(Double(off.reduce(0, +)) / Double(off.count)), most \(off.max()!)")
            // The northern lights score lowest: read directly, matte spheres show sharp copies of the curtains, which the map softens.
            XCTAssertGreaterThan(score, 0.99, "\(preset)")
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_SKY_PICTURES"] {
                for (name, bytes) in [("direct", direct), ("prepared", prepared)] {
                    var rgba = bytes
                    for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: 960, height: 480, transparentBackground: false)
                        .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(preset)-\(name).png"))
                }
            }
        }
    }
}
