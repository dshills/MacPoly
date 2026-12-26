import Metal
import PolyCore
@testable import PolyEvaluation
import simd
import XCTest
@testable import PolyMetal

/// Hard edges that catch light as if they were rounded, while the mesh stays as it is.
final class SoftEdgeTests: XCTestCase {
    private let width = 240, height = 160

    private func scene(_ mesh: MeshHandle, soft: Double, metal: Double = 0, baked: Bool = false) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Edges")
        let look = MaterialResource(name: "Look", baseColorFactor: [0.5, 0.5, 0.5, 1], metallicFactor: metal, roughnessFactor: 0.45)
        doc.materials[look.id] = look
        doc.materials[look.id]?.softEdges = soft
        doc.meshes[mesh.meshID] = mesh
        let box = SceneObject(name: "Box", collectionID: doc.rootCollectionID, transform: .identity, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [look.id])))
        let camera = SceneObject(name: "Camera", collectionID: doc.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [1.6, 1.5, 2.4], target: .zero),
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: 50))))
        let sun = SceneObject(name: "Sun", collectionID: doc.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [-2, 3.4, 2.4], target: .zero),
                              kind: .light(LightData(kind: .directional, intensity: 3)))
        for object in [box, camera, sun] {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        doc.renderSettings.activeCameraID = camera.id
        doc.environment.postProcess = PostProcessSettings(ssaoEnabled: false)
        guard baked else { return doc }
        let made = try TextureSetMaker.combine([box.id], settings: TextureSetSettings(name: "Baked", size: 1024), in: doc)
        return try DocumentReducer.apply(command: made.command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func live(_ doc: DocumentSnapshot, times: Int = 1, name: String? = nil) throws -> [Double] {
        let width = width * times, height = height * times
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
        let bytes = try OffscreenRenderer(device: device).renderRGBA8SRGB(packet: packet, width: width, height: height, samplesPerPixel: 4, shadingMode: .sceneLit)
        if let name, let folder = ProcessInfo.processInfo.environment["MACPOLY_REAL_PICTURES"] {
            try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: width, height: height, isSRGB: true).get().write(to: URL(fileURLWithPath: folder).appendingPathComponent("edges-\(name)-\(times).png"))
        }
        return shades(bytes)
    }

    private func shades(_ bytes: [UInt8]) -> [Double] { stride(from: 0, to: bytes.count, by: 4).map { (Double(bytes[$0]) + Double(bytes[$0 + 1]) + Double(bytes[$0 + 2])) / 3 } }

    /// How many places changed by more than `least`, and by how much at most.
    private func change(_ a: [Double], _ b: [Double], least: Double = 4) -> (count: Int, most: Double) {
        let gaps = zip(a, b).map { abs($0 - $1) }
        return (gaps.count { $0 > least }, gaps.max() ?? 0)
    }

    func testEdgesCatchLightAndFacesStay() throws {
        let box = MeshHandle.cube(size: .one), hard = try live(scene(box, soft: 0)), soft = try live(scene(box, soft: 0.03)), seen = change(hard, soft)
        print("SOFT EDGES box: \(seen.count) of \(hard.count) places changed, at most by \(seen.most)")
        XCTAssertGreaterThan(seen.count, 150, "The three visible edges show")
        XCTAssertLessThan(seen.count, hard.count / 10, "The faces stay as they are")
        XCTAssertGreaterThan(seen.most, 15)
    }

    func testRoundThingsAndGroovesStay() throws {
        // The inside of a box has only grooves.
        let p: [SIMD3<Double>] = (0..<8).map { [$0 & 1 == 0 ? -1 : 1, $0 & 2 == 0 ? -1 : 1, $0 & 4 == 0 ? -1 : 1] }
        let outside: [[UInt32]] = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
        for (faces, count) in [(outside, 4), (outside.map { Array($0.reversed()) }, 0)] {
            let box = try MeshHandle.buildFromRaw(positions: p, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0 }).get().mesh
            XCTAssertEqual(HardEdges(box, displayMesh: try box.triangulateDisplay().get().displayMesh)?.near.first?.count ?? 0, count)
        }
        let ball = MeshHandle.uvSphere(id: MeshID(), radius: 0.6, segments: 32, rings: 16)
        XCTAssertEqual(change(try live(scene(ball, soft: 0)), try live(scene(ball, soft: 0.03))).count, 0)
    }

    func testAWideSettingLeavesTheMiddleOfEachFaceFlat() throws {
        let edges = try XCTUnwrap(HardEdges(MeshHandle.cube(size: .one), displayMesh: MeshHandle.cube(size: .one).triangulateDisplay().get().displayMesh))
        XCTAssertEqual(edges.near.first?.count, 4)
        let n = SIMD3<Double>(edges.edges[edges.near[0].lowerBound].first), up = SIMD3<Double>(0, 0, 0)
        XCTAssertEqual(simd_length(n), 1, accuracy: 1e-6)
        // The middle of the box is half a meter from every edge line's plane, far more than a quarter of a face.
        XCTAssertEqual(edges.soften([0, 1, 0], at: up, corner: 0, width: 10, scale: .one), [0, 1, 0])
    }

    /// The flat sides of a low-poly barrel meet at 36 degrees and are its form. Its rims are real edges.
    func testFacetsOfABarrelStayClear() throws {
        let ring = (0..<10).map { i -> SIMD2<Double> in let a = Double(i) / 10 * 2 * .pi; return [cos(a), sin(a)] }
        let points = ring.map { SIMD3($0.x, -1, $0.y) } + ring.map { SIMD3($0.x, 1, $0.y) }
        let sides = (0..<10).flatMap { i -> [UInt32] in let j = (i + 1) % 10; return [i, i + 10, j + 10, j].map(UInt32.init) }
        let barrel = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: 10) + [10, 10],
                                                 faceVertexIndices: sides + (0..<10).map(UInt32.init) + (10..<20).reversed().map(UInt32.init)).get().mesh
        let edges = try XCTUnwrap(HardEdges(barrel, displayMesh: barrel.triangulateDisplay().get().displayMesh))
        let long = edges.edges.filter { abs($0.from.x - $0.to.x) + abs($0.from.z - $0.to.z) < 1e-5 }, rims = edges.edges.filter { abs($0.from.y - $0.to.y) < 1e-5 }
        XCTAssertFalse(long.isEmpty)
        XCTAssertFalse(rims.isEmpty)
        // A side is 0.62 wide. About a twentieth of it turns at each edge, so nine tenths stay flat.
        XCTAssertLessThan(HardEdges.share * (long.map(\.reach).max() ?? 1), 0.62 / 18)
        XCTAssertGreaterThan(HardEdges.share * (rims.map(\.reach).min() ?? 0), 0.4)
    }

    func testBakedEdgesLookLikeLiveOnes() throws {
        let box = MeshHandle.cube(size: .one), doc = try scene(box, soft: 0.03, baked: true)
        XCTAssertTrue(doc.objects.values.compactMap(\.kind.meshData).flatMap(\.materialSlots).compactMap { $0 }.allSatisfy { doc.materials[$0]?.softEdges == 0 && doc.materials[$0]?.normalTexture != nil })
        func mean(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(a.count) }
        // Baking alone changes whole faces by a shade or so, because its images have eight bits. That is no fault of the edges, so only
        // what the edges add is compared. In a small picture an edge is three pixels wide, and the live one then spreads its glint.
        let empty = try scene(box, soft: 0, baked: true)
        var shares = [Double]()
        for times in [1, 4] {
            let hard = try live(scene(box, soft: 0), times: times, name: "hard"), soft = try live(scene(box, soft: 0.03), times: times, name: "soft")
            let plain = try live(empty, times: times, name: "baked-hard"), baked = try live(doc, times: times, name: "baked-soft")
            let gap = mean(zip(baked, plain).map { $0 - $1 }, zip(soft, hard).map { $0 - $1 }), all = mean(hard, soft)
            print("SOFT EDGES baked at \(width * times): \(gap) from what the live edges add, which is \(all). Baking alone changes \(mean(plain, hard)).")
            shares.append(gap / all)
        }
        XCTAssertLessThan(shares[1], 0.35)
    }

    func testFinalPicturesAgree() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        let box = MeshHandle.cube(size: .one)
        func final(_ soft: Double) throws -> [Double] {
            let packet = SceneEvaluator().evaluate(snapshot: try scene(box, soft: soft), frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
            return shades(try MetalPathTracer(device: device).renderFrame(packet: packet, width: width, height: height, settings: .init(samplesPerPixel: 64, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes)
        }
        let finals = (try final(0), try final(0.03)), views = (try live(scene(box, soft: 0)), try live(scene(box, soft: 0.03)))
        // Where the working view gets brighter, the final picture does too.
        let bright = views.0.indices.filter { views.1[$0] - views.0[$0] > 12 }
        XCTAssertGreaterThan(bright.count, 30)
        let more = bright.count { finals.1[$0] > finals.0[$0] }
        print("SOFT EDGES final: \(more) of \(bright.count) bright places agree")
        XCTAssertGreaterThan(Double(more), Double(bright.count) * 0.8)
    }
}
