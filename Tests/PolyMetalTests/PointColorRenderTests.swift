import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

final class PointColorRenderTests: XCTestCase {
    private let left = SIMD4<Float>(0.9, 0.1, 0.3, 1), right = SIMD4<Float>(0.1, 0.8, 0.5, 1)

    /// A square that fills the picture. Its left corners have one color and its right corners another.
    private func packet(colors: Bool = true, material: MaterialResource?, images: [PolyCore.ImageResource] = [], swapped: Bool = false,
                        secondLayer: Bool = false) throws -> RenderPacket {
        var mesh = try MeshHandle.buildFromRaw(
            positions: [SIMD3(-1, -1, 0), SIMD3(1, -1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 0)], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
            cornerUVs: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]).get().mesh
        let (a, b) = swapped ? (right, left) : (left, right)
        if colors { mesh = try mesh.addingColorLayer(name: "Paint", colors: [a, b, b, a]) }
        if secondLayer { mesh = try mesh.addingColorLayer(name: "Other", colors: Array(repeating: SIMD4(0, 0, 0, 1), count: 4)) }
        let root = CollectionID()
        let host = SceneObject(name: "Square", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: material.map { [$0.id] } ?? [])))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 0, 3), target: .zero),
                                 kind: .camera(CameraData(projection: .orthographic(width: 2))))
        let scene = DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [host.id, camera.id])],
                                     objects: [host.id: host, camera.id: camera], objectOrder: [host.id, camera.id], meshes: [mesh.meshID: mesh],
                                     materials: material.map { [$0.id: $0] } ?? [:], images: Dictionary(uniqueKeysWithValues: images.map { ($0.id, $0) }))
        return SceneEvaluator().evaluate(snapshot: scene, aspectRatio: 1)
    }

    private func check(_ pixels: [SIMD4<Float>], side: Int, times factor: SIMD3<Float>, accuracy: Float, _ name: String, line: UInt = #line) {
        guard pixels.count == side * side else { return XCTFail("\(name): \(pixels.count) pixels", line: line) }
        for y in [side / 8, side / 2, side * 7 / 8] {
            for x in [side / 8, side * 3 / 8, side * 7 / 8] {
                let mixed = left + (right - left) * ((Float(x) + 0.5) / Float(side)), seen = pixels[y * side + x]
                for i in 0..<3 { XCTAssertEqual(seen[i], mixed[i] * factor[i], accuracy: accuracy, "\(name) at \(x), \(y)", line: line) }
            }
        }
    }

    private func albedo(_ device: (any MTLDevice)?, _ packet: RenderPacket, side: Int) throws -> [SIMD4<Float>] {
        var pixels = [SIMD4<Float>]()
        let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 1, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: side, height: side, tileSize: side)
        if let device {
            _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan) { pixels = $0.albedo }
        } else {
            _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { pixels = $0.albedo }
        }
        return pixels
    }

    func testAllThreeEnginesMultiplyMaterialTextureAndPointColors() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let side = 32, bytes = Array(repeating: SIMD4<UInt8>(188, 255, 128, 255), count: 64).withUnsafeBytes { Array($0) }
        let image = PolyCore.ImageResource(name: "Tint", format: .png, width: 8, height: 8, encodedBytes: try OffscreenRenderer.encodeSRGBPNG(
            rgba8Bytes: bytes, width: 8, height: 8, transparentBackground: true))
        let texture = SIMD3(ColorService.sRGBToLinear(188 / 255), 1, ColorService.sRGBToLinear(128 / 255)), factor = SIMD3<Float>(0.8, 0.5, 1)
        let raster = try OffscreenRenderer(device: device)
        for textured in [false, true] {
            let material = MaterialResource(name: "Paper", baseColorFactor: SIMD4(0.8, 0.5, 1, 1), metallicFactor: 0, roughnessFactor: 1,
                                            baseColorTexture: textured ? .init(imageID: image.id) : nil)
            let scene = try packet(material: material, images: textured ? [image] : [], secondLayer: true), expected = textured ? factor * texture : factor
            let name = textured ? "with a texture" : "plain"
            check(try raster.renderDiagnosticLinear(packet: scene, width: side, height: side, mode: .unlitBaseColor), side: side, times: expected,
                  accuracy: 0.01, "live view, \(name)")
            check(try albedo(nil, scene, side: side), side: side, times: expected, accuracy: 0.03, "processor, \(name)")
            check(try albedo(device, scene, side: side), side: side, times: expected, accuracy: 0.03, "graphics, \(name)")
        }
    }

    func testAShapeWithoutAMaterialShowsItsColors() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let plain = SIMD3<Float>(SIMD3(SurfaceBinding.defaultMaterial.baseColorFactor.x, SurfaceBinding.defaultMaterial.baseColorFactor.y,
                                       SurfaceBinding.defaultMaterial.baseColorFactor.z))
        let scene = try packet(material: nil)
        check(try OffscreenRenderer(device: device).renderDiagnosticLinear(packet: scene, width: 32, height: 32, mode: .unlitBaseColor), side: 32,
              times: plain, accuracy: 0.01, "live view")
        check(try albedo(device, scene, side: 32), side: 32, times: plain, accuracy: 0.03, "graphics")
    }

    func testSolidShowsTheColorsOnTheSameGray() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device), settings = RenderSettings(width: 32, height: 32, samplesPerPixel: 1)
        func middle(_ packet: RenderPacket) throws -> SIMD3<Int> {
            let bytes = try renderer.renderFrame(packet: packet, settings: settings, shadingMode: .solid).rgba8SRGBBytes, at = (16 * 32 + 16) * 4
            return SIMD3(Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2]))
        }
        let material = MaterialResource(name: "Paper", baseColorFactor: SIMD4(0.1, 0.1, 0.1, 1))
        let gray = try middle(packet(colors: false, material: material)), painted = try middle(packet(material: material))
        XCTAssertLessThan(abs(gray.x - gray.y), 8, "\(gray)")
        // The middle holds half of each color, about half of the red and green and less of the blue.
        XCTAssertLessThan(painted.x, gray.x - 20, "\(painted) \(gray)")
        XCTAssertGreaterThan(painted.x, painted.z)
        XCTAssertGreaterThan(painted.z, 30)
    }

    func testOnlyPaintedMeshesTakePartAndAnEditShowsAtOnce() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cache = try GPUResourceCache(device: device), material = MaterialResource(name: "Paper", baseColorFactor: .one)
        let plain = try XCTUnwrap(cache.maps(packet(colors: false, material: material)))
        XCTAssertTrue(plain.pointColors.isEmpty)
        XCTAssertNil(plain.coordinates)
        XCTAssertEqual(try XCTUnwrap(cache.maps(packet(material: material))).pointColors.count, 1)
        // The same renderer, first with one painting and then with the other.
        let renderer = try OffscreenRenderer(device: device)
        func corner(_ swapped: Bool) throws -> SIMD4<Float> {
            try renderer.renderDiagnosticLinear(packet: packet(material: material, swapped: swapped), width: 32, height: 32, mode: .unlitBaseColor)[0]
        }
        XCTAssertEqual(try corner(false).x, left.x, accuracy: 0.03)
        XCTAssertEqual(try corner(true).x, right.x, accuracy: 0.03)
    }

    func testBlendedCutOutAndSeeThroughSurfacesKeepTheirColors() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        for mode in [AlphaMode.mask(cutoff: 0.5), .blend] {
            let material = MaterialResource(name: "Paper", baseColorFactor: .one, alphaMode: mode)
            check(try renderer.renderDiagnosticLinear(packet: packet(material: material), width: 32, height: 32, mode: .unlitBaseColor), side: 32,
                  times: .one, accuracy: 0.01, "\(mode)")
        }
    }
}
