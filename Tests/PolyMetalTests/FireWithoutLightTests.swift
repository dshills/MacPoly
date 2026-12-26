import CryptoKit
import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// A fire from a project that was saved before flames lit their surroundings. Every renderer has to draw it as it did then.
/// The numbers below come from a Mac mini, where the last version without `VolumeLook.firelight` drew these pictures to the byte as this one.
/// Another graphics chip may differ in the last digits.
final class FireWithoutLightTests: XCTestCase {
    /// Mean color of the ground beside the fire, of a rough and of a polished metal block, and of the flames.
    private static let places = [(4, 24, 14, 30), (3, 14, 10, 20), (22, 14, 29, 20), (13, 8, 19, 18)]

    private func scene(firelight: Double? = nil) throws -> RenderPacket {
        func id(_ n: UInt8) -> ObjectID { ObjectID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, n))) }
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        // As it is stored in such a project.
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(VolumeLook(for: .fire))) as? [String: Any])
        stored["firelight"] = firelight
        let look = try JSONDecoder().decode(VolumeLook.self, from: JSONSerialization.data(withJSONObject: stored))
        var fire = SceneObject(id: id(1), name: "Fire", collectionID: root, transform: Transform(translation: [0, 1.3, 0]), kind: .empty)
        fire.volume = SceneVolume(kind: .fire, size: [1.8, 2.6, 1.8], look: look)
        scene.volumeBakes[fire.id] = try VolumeBake.synthetic(dimensions: [36, 52, 36]) { _, q in
            let x = q.x - 0.5, z = q.z - 0.5, up = q.y / 0.4, core = max(0, 1 - (x * x + z * z) / 0.02)
            return up < 1 ? (0.3 * core, core * (1 - 0.4 * up), min(1, 2 * core)) : (max(0, 0.4 - 8 * (x * x + z * z)), 0, 0)
        }
        var all = [fire]
        func box(_ n: UInt8, _ low: SIMD3<Double>, _ high: SIMD3<Double>, metal: Double, rough: Double) throws {
            let points = (0..<8).map { i in SIMD3(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z) }
            let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [UInt32](repeating: 4, count: 6),
                                                   faceVertexIndices: [0, 2, 3, 1, 4, 5, 7, 6, 0, 1, 5, 4, 2, 6, 7, 3, 0, 4, 6, 2, 1, 3, 7, 5]).get().mesh
            let paint = MaterialResource(baseColorFactor: [0.6, 0.6, 0.6, 1], metallicFactor: metal, roughnessFactor: rough)
            scene.meshes[mesh.meshID] = mesh
            scene.materials[paint.id] = paint
            all.append(SceneObject(id: id(n), name: "Box \(n)", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id]))))
        }
        try box(2, [-9, -1, -9], [9, 0, 9], metal: 0, rough: 1)
        try box(3, [-2.2, 0, -1.2], [-1.1, 1.6, -0.9], metal: 1, rough: 0.6)
        try box(4, [1.1, 0, -1.2], [2.2, 1.6, -0.9], metal: 1, rough: 0.05)
        let camera = SceneObject(id: id(5), name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 1.6, 5], target: [0, 0.8, 0]),
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: 40))))
        all.append(camera)
        scene.objects = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        scene.objectOrder = all.map(\.id)
        scene.collections[root]?.objectIDs = all.map(\.id)
        scene.renderSettings.activeCameraID = camera.id
        scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: [0.01, 0.01, 0.01], ambientIntensity: 0.03)
        return SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
    }

    private func means(_ picture: [SIMD4<Float>]) -> [SIMD3<Float>] {
        Self.places.map { x0, y0, x1, y1 in
            let found = (y0..<y1).flatMap { y in (x0..<x1).map { picture[y * 32 + $0] } }, sum = found.reduce(.zero, +) / Float(found.count)
            return SIMD3(sum.x, sum.y, sum.z)
        }
    }

    /// Compares the picture that `draw` makes with what is `known` of the old one, `within` a share of the brightest color of each place.
    private func check(_ name: String, _ known: [SIMD3<Float>], within share: Float, draw: (RenderPacket) throws -> [SIMD4<Float>]) throws {
        let picture = try draw(scene())
        XCTAssertEqual(picture.count, 1_024)
        let means = means(picture)
        print("FIRELIGHT OFF \(name) \(SHA256.hash(data: picture.withUnsafeBytes { Data($0) }).prefix(8).map { String(format: "%02x", $0) }.joined()) \(means.map { [$0.x, $0.y, $0.z] })")
        // A little light from all around shows every surface.
        for (place, (x0, y0, x1, y1)) in Self.places.enumerated() {
            let darkest = (y0..<y1).flatMap { y in (x0..<x1).map { picture[y * 32 + $0].x } }.min() ?? 0
            XCTAssertGreaterThan(darkest, 1e-5, "\(name), place \(place) has black pixels, which prove nothing.")
            XCTAssertGreaterThan(means[place].x, 1e-4, "\(name), something is to be seen in place \(place).")
        }
        XCTAssertGreaterThan(means[3].x - means[3].z, 0.003, "\(name), there are orange flames before the gray background.")
        XCTAssertEqual(means.count, known.count)
        for (place, (mean, old)) in zip(means, known).enumerated() {
            for i in 0..<3 { XCTAssertEqual(mean[i], old[i], accuracy: share * old.max() + 1e-6, "\(name), place \(place), color \(i)") }
        }
        // The same fire with its light has to fail that comparison, or it would prove nothing.
        let lit = self.means(try draw(scene(firelight: 1)))[0].x - means[0].x
        XCTAssertGreaterThan(lit, 1.5 * (share * (known.first?.max() ?? 0) + 1e-6), "\(name), firelight on the ground would be noticed.")
    }

    private let settings = PathTracerSettings(samplesPerPixel: 64, maxBounces: 4, enableDenoiser: false)

    func testProcessorDrawsAnOlderFireAsBefore() throws {
        let known: [SIMD3<Float>] = [[0.0004553776, 0.00023459809, 0.00018697746], [0.00035403637, 0.00021929551, 0.00018908449],
                                     [0.00019127496, 0.00016300373, 0.00015828518], [0.009552601, 0.0050093564, 0.004155905]]
        try check("processor", known, within: 0.001) { packet in
            var made: PathTraceTile?
            try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: 32, height: 32, tileSize: 64)) { made = $0 }
            return try XCTUnwrap(made).beauty
        }
    }

    // MARK: - On the graphics chip

    /// This renderer lights the scene far more brightly, so firelight adds only a hundredth to the ground.
    func testRealisticDrawsAnOlderFireAsBefore() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Hardware path tracing is unavailable.") }
        let known: [SIMD3<Float>] = [[0.22974521, 0.2308837, 0.23256126], [0.126539, 0.1254345, 0.12444977],
                                     [0.14377184, 0.14383061, 0.14397494], [0.1033947, 0.09899271, 0.098507814]]
        let tracer = try MetalPathTracer(device: device)
        try check("realistic", known, within: 0.003) { packet in
            var made: PathTraceTile?
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: 32, height: 32, tileSize: 64)) { made = $0 }
            return try XCTUnwrap(made).beauty
        }
    }

    func testCanvasDrawsAnOlderFireAsBefore() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip.") }
        let known: [SIMD3<Float>] = [[0.027869415, 0.028155264, 0.028529612], [0.0074666343, 0.007529577, 0.0077332994],
                                     [0.008122853, 0.008391335, 0.008966719], [0.020803325, 0.016450373, 0.015809631]]
        let offscreen = try OffscreenRenderer()
        try check("canvas", known, within: 0.02) { try offscreen.renderDiagnosticLinear(packet: $0, width: 32, height: 32, mode: .none) }
    }
}
