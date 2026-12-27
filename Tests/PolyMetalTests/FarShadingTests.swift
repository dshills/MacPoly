import Metal
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// The soft shade in corners may not draw marks on smooth things far away.
final class FarShadingTests: XCTestCase {
    /// Everything glows evenly, so that only the shade can make a pixel darker.
    private func picture(_ meshes: [(MeshHandle, SIMD3<Double>)], eye: SIMD3<Double>, target: SIMD3<Double>, shade: Bool, width: Int, height: Int,
                         lens: Double = 30, strength: Double = 0.9, reach: Double = 0.45, farClip: Double = 1000) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var scene = DocumentSnapshot.makeEmpty(name: "Far")
        let glow = MaterialResource(name: "Glow", baseColorFactor: SIMD4(0, 0, 0, 1), roughnessFactor: 1, emissiveFactor: SIMD3(repeating: 0.4), doubleSided: true)
        scene.materials[glow.id] = glow
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: eye, target: target),
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: lens), farClip: farClip)))
        var objects = [camera]
        for (mesh, place) in meshes {
            scene.meshes[mesh.meshID] = mesh
            objects.append(SceneObject(name: "Shape", collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                       kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [glow.id]))))
        }
        for object in objects {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        scene.renderSettings.activeCameraID = camera.id
        scene.environment.ambientIntensity = 0
        scene.environment.postProcess = PostProcessSettings(ssaoEnabled: shade, ssaoIntensity: strength, ssaoRadius: reach, ssaoSurroundingsOnly: false)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
        return try OffscreenRenderer(device: device).renderRGBA8SRGB(packet: packet, width: width, height: height, samplesPerPixel: 1, shadingMode: .sceneLit)
    }

    func testDistantClipPlaneDoesNotShadeANearSilhouette() throws {
        // Column 48 ends the sloping panel exactly one metre away. Its right
        // neighbor is empty and must never beat the left one as a depth match.
        let panel = try MeshHandle.buildFromRaw(
            positions: [[-0.4, -0.6, -0.72], [0.003, -0.6, -1.0021], [0.003, 0.6, -1.0021], [-0.4, 0.6, -0.72]],
            faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3], cornerUVs: [[0, 0], [1, 0], [1, 1], [0, 1]]
        ).get().mesh
        func edge(_ far: Double, shade: Bool) throws -> [Int] {
            let pixels = try picture([(panel, .zero)], eye: .zero, target: [0, 0, -1], shade: shade, width: 97, height: 63, farClip: far)
            return (2..<61).map { Int(pixels[($0 * 97 + 48) * 4]) }
        }
        let plain = try edge(1000, shade: false)
        XCTAssertTrue(plain.allSatisfy { $0 > 100 })
        for far in [1000.0, 2_000_000, 100_000_000] {
            let shaded = try edge(far, shade: true)
            XCTAssertTrue(zip(plain, shaded).allSatisfy { abs($0 - $1) <= 1 }, "False silhouette shading at far clip \(far)")
        }
    }

    func testAFarCoarseDomeStaysClean() throws {
        for radius in [95.0, 300] {
            let dome = [(MeshHandle.uvSphere(id: MeshID(), radius: radius, segments: 16, rings: 8), SIMD3<Double>.zero)]
            let plain = try picture(dome, eye: SIMD3(0, 1.6, 0), target: SIMD3(0, 20, -60), shade: false, width: 1280, height: 800)
            let shaded = try picture(dome, eye: SIMD3(0, 1.6, 0), target: SIMD3(0, 20, -60), shade: true, width: 1280, height: 800)
            XCTAssertGreaterThan(plain[(400 * 1280 + 640) * 4], 40, "The dome has to be in the picture")
            let marks = stride(from: 0, to: plain.count, by: 4).count { abs(Int(plain[$0]) - Int(shaded[$0])) > 1 }
            XCTAssertEqual(marks, 0, "\(marks) pixels of a dome \(radius) m away changed")
        }
    }

    /// A smooth glowing wall 43 m from a long lens once showed fine curved lines, like fingerprints.
    func testAFarCurvedWallShowsNoFineLines() throws {
        for radius in [60.0, 300] {
            let wall = [(MeshHandle.uvSphere(id: MeshID(), radius: radius, segments: 512, rings: 256), SIMD3<Double>.zero)]
            let eye = SIMD3(0, 0.3, 43 - radius), target = SIMD3(0, 0.3, -radius)
            func draw(_ shade: Bool) throws -> [UInt8] {
                try picture(wall, eye: eye, target: target, shade: shade, width: 1280, height: 800, lens: 85, strength: 1.1, reach: 0.35)
            }
            let plain = try draw(false), shaded = try draw(true)
            XCTAssertGreaterThan(plain[(400 * 1280 + 640) * 4], 40, "The wall has to be in the picture")
            let marks = stride(from: 0, to: plain.count, by: 4).count { abs(Int(plain[$0]) - Int(shaded[$0])) > 1 }
            XCTAssertEqual(marks, 0, "\(marks) pixels of a wall with radius \(radius) m changed")
        }
    }

    func testACornerNearbyKeepsItsShade() throws {
        let corner = [(MeshHandle.plane(id: MeshID(), width: 8, depth: 8), SIMD3<Double>.zero), (MeshHandle.cube(id: MeshID(), size: SIMD3(repeating: 1.4)), SIMD3(0, 0.7, 0))]
        let plain = try picture(corner, eye: SIMD3(0, 2.2, 5.5), target: SIMD3(0, 0.7, 0), shade: false, width: 320, height: 200)
        let shaded = try picture(corner, eye: SIMD3(0, 2.2, 5.5), target: SIMD3(0, 0.7, 0), shade: true, width: 320, height: 200)
        let darker = stride(from: 0, to: plain.count, by: 4).count { Int(plain[$0]) - Int(shaded[$0]) > 8 }
        XCTAssertGreaterThan(darker, 300)
    }
}
