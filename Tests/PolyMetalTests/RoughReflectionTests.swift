import MetalKit
import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyMetal

/// The live view has to reflect as much of the sky as the ray traced picture, whatever the roughness and the angle.
/// Set MACPOLY_ROUGH_PICTURES to a folder to keep the pictures.
final class RoughReflectionTests: XCTestCase {
    private static let width = 960, height = 480
    private static let roughness = [0.2, 0.4, 0.6, 0.8, 1.0]

    private typealias Look = @Sendable (MaterialResource, Double) -> MaterialResource

    private final class Canvas: MTKView {
        var shown: (any CAMetalDrawable)?
        override var currentDrawable: (any CAMetalDrawable)? {
            let next = super.currentDrawable
            if let next { shown = next }
            return next
        }
    }

    private func sky(_ light: (SIMD3<Float>) -> SIMD3<Float>) -> PolyCore.ImageResource {
        let w = 256, h = 128
        var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(h) +X \(w)\n".utf8)
        for y in 0..<h {
            let a = (Float(y) + 0.5) / Float(h) * .pi
            for x in 0..<w {
                let b = ((Float(x) + 0.5) / Float(w) - 0.5) * 2 * .pi
                let c = light(SIMD3(sin(a) * cos(b), cos(a), sin(a) * sin(b))), top = max(c.x, c.y, c.z)
                let e = top.exponent + 1, k = 256 * scalbn(Float(1), -Int(e))
                data.append(contentsOf: [UInt8(c.x * k), UInt8(c.y * k), UInt8(c.z * k), UInt8(Int(e) + 128)])
            }
        }
        return PolyCore.ImageResource(name: "Sky", format: .hdr, width: w, height: h, encodedBytes: data)
    }

    /// Three rows of balls, the first at the top, from smooth on the left to rough on the right. Only the sky lights them.
    private func packet(_ rows: [Look], under sky: PolyCore.ImageResource) -> RenderPacket {
        var doc = DocumentSnapshot.makeEmpty(name: "Rough")
        doc.images[sky.id] = sky
        doc.environment.hdriImageID = sky.id
        doc.environment.hdriVisibleInBackground = true
        doc.environment.ambientIntensity = 1
        doc.environment.postProcess = PostProcessSettings()
        for (row, look) in rows.enumerated() { for (column, roughness) in Self.roughness.enumerated() {
            let material = look(MaterialResource(name: "\(row) \(column)"), roughness)
            doc.materials[material.id] = material
            let mesh = MeshID()
            doc.meshes[mesh] = .uvSphere(id: mesh, radius: 0.45, segments: 96, rings: 48)
            let object = SceneObject(name: material.name, collectionID: doc.rootCollectionID,
                                     transform: Transform(translation: [Double(column - 2) * 1.6, Double(1 - row) * 1.4, 0], rotation: .identity, scale: .one),
                                     kind: .mesh(.init(meshID: mesh, materialSlots: [material.id])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        } }
        return SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride: .lookAt(eye: SIMD3(0, 0, 9), target: .zero, aspectRatio: 2))
    }

    /// RGBA, rows from the top.
    @MainActor
    private func live(_ packet: RenderPacket, _ device: any MTLDevice) throws -> [UInt8] {
        let renderer = MetalViewportRenderer(device: device), w = Self.width, h = Self.height
        let view = Canvas(frame: CGRect(x: 0, y: 0, width: w / 2, height: h / 2), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: w, height: h)
        renderer.shadingMode = .sceneLit
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        renderer.currentPacket = packet
        view.draw()
        let target = try XCTUnwrap(view.shown?.texture)
        let buffer = try XCTUnwrap(device.makeBuffer(length: w * h * 4, options: .storageModeShared))
        let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: buffer.length)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length))
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
        return bytes
    }

    private func save(_ bytes: [UInt8], _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["MACPOLY_ROUGH_PICTURES"] else { return }
        try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: Self.width, height: Self.height, transparentBackground: false)
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    /// Mean of a square of 8 pixels, `out` of the way from the middle of a ball to its right edge.
    private func level(_ bytes: [UInt8], _ row: Int, _ column: Int, _ out: Double) -> Double {
        let unit = 107.0, x = Int(480 + Double(column - 2) * 1.6 * unit + out * 0.45 * unit), y = Int(240 - Double(1 - row) * 1.4 * unit)
        var sum = 0
        for v in (y - 4)..<(y + 4) { for u in (x - 4)..<(x + 4) { for c in 0..<3 { sum += Int(bytes[(v * Self.width + u) * 4 + c]) } } }
        return Double(sum) / 192
    }

    private static let plain: [(name: String, look: Look)] = [
        ("black", { var m = $0; m.baseColorFactor = [0, 0, 0, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; return m }),
        ("gray", { var m = $0; m.baseColorFactor = [0.18, 0.18, 0.18, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; return m }),
        ("metal", { var m = $0; m.baseColorFactor = [0.6, 0.6, 0.6, 1]; m.metallicFactor = 1; m.roughnessFactor = $1; return m })
    ]
    /// On black, so that nothing hides the layer. The columns change the roughness of the layer.
    private static let layered: [(name: String, look: Look)] = [
        ("coat", { var m = $0; m.baseColorFactor = [0, 0, 0, 1]; m.metallicFactor = 0; m.roughnessFactor = 1; m.clearcoatFactor = 1; m.clearcoatRoughness = $1; return m }),
        ("sheen", { var m = $0; m.baseColorFactor = [0, 0, 0, 1]; m.metallicFactor = 0; m.roughnessFactor = 1; m.sheenColor = [0.4, 0.4, 0.4]; m.sheenRoughness = $1; return m }),
        ("satin", { var m = $0; m.baseColorFactor = [0.05, 0.01, 0.01, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; m.sheenColor = [0.1, 0.1, 0.1]; m.sheenRoughness = 0.4; return m })
    ]

    @MainActor
    func testLiveReflectsAsMuchOfAnEvenSkyAsTheTracer() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), even = sky { _ in SIMD3(repeating: 0.5) }
        for (set, rows, allowed) in [("plain", Self.plain, 7.0), ("layered", Self.layered, 10.0)] {
            let packet = packet(rows.map(\.look), under: even), canvas = try live(packet, device)
            let traced = try tracer.renderFrame(packet: packet, width: Self.width, height: Self.height,
                                                settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 4, enableDenoiser: false)).rgba8SRGBBytes
            try save(canvas, "even-\(set)-live")
            try save(traced, "even-\(set)-traced")
            for (row, look) in rows.enumerated() { for (column, roughness) in Self.roughness.enumerated() { for out in [0.0, 0.7, 0.88] {
                let a = level(canvas, row, column, out), b = level(traced, row, column, out)
                print("ROUGH \(look.name) \(roughness) at \(out): live \(Int(a.rounded())), traced \(Int(b.rounded()))")
                XCTAssertEqual(a, b, accuracy: allowed, "\(look.name), roughness \(roughness), \(out) from the middle")
            } } }
        }
    }

    /// For people to look at: the same balls under a low sun and a blue sky.
    @MainActor
    func testPicturesUnderAnEveningSky() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ROUGH_PICTURES"] != nil else { throw XCTSkip("Set MACPOLY_ROUGH_PICTURES to a folder.") }
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let sun = simd_normalize(SIMD3<Float>(-0.6, 0.4, 0.7)), tracer = try MetalPathTracer(device: device)
        let evening = sky { d in
            let low = powf(1 - max(d.y, 0), 5)
            guard d.y > 0 else { return SIMD3(0.23, 0.18, 0.14) }
            return simd_mix(SIMD3(0.24, 0.40, 0.66), SIMD3(0.92, 0.66, 0.46), SIMD3(repeating: low)) + SIMD3(18, 11, 5.5) * (simd_dot(d, sun) > 0.985 ? 1 : 0)
        }
        for (set, rows) in [("plain", Self.plain), ("layered", Self.layered)] {
            let packet = packet(rows.map(\.look), under: evening)
            try save(try live(packet, device), "evening-\(set)-live")
            try save(try tracer.renderFrame(packet: packet, width: Self.width, height: Self.height,
                                            settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 4, enableDenoiser: false)).rgba8SRGBBytes, "evening-\(set)-traced")
        }
    }
}
