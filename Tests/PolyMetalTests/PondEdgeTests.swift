import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import XCTest

/// A pond in a green bank, over a floor with stripes that run from side to side. MACPOLY_POND_PICTURES names a folder that keeps the picture.
final class PondEdgeTests: XCTestCase {
    /// The bent view leaves the picture near its lower edge. What lies outside may not all come from the outermost row.
    func testTheFloorStaysVisibleDownToTheEdgeOfThePicture() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var scene = DocumentSnapshot.makeEmpty()
        func put(_ name: String, _ size: SIMD3<Double>, _ color: SIMD4<Double>, _ places: [SIMD3<Double>], clear: Bool = false) {
            let mesh = MeshHandle.cube(size: size)
            let material = MaterialResource(name: name, baseColorFactor: color, roughnessFactor: clear ? 0.02 : 1, transmissionFactor: clear ? 1 : 0, ior: clear ? 1.33 : 1.5)
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            for place in places {
                let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                         kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
                scene.objects[object.id] = object
                scene.objectOrder.append(object.id)
                scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            }
        }
        put("Floor", [6, 0.1, 4], [0.6, 0.02, 0.02, 1], [[0, -0.5, 0]])
        put("Stripe", [6, 0.02, 0.02], [0.9, 0.9, 0.9, 1], (0..<60).map { [0, -0.45, -1 + Double($0) * 0.04] })
        put("Water", [5, 0.35, 3], [1, 1, 1, 1], [[0, -0.225, 0]], clear: true)
        scene.environment.ambientIntensity = 1
        let size = 384
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full,
                                               cameraOverride: .lookAt(eye: [0, 1.2, 1.6], target: [0, -0.1, -0.6], aspectRatio: 1), aspectRatio: 1)
        let picture = try OffscreenRenderer(device: device).renderFrame(packet: packet, settings: RenderSettings(width: size, height: size))
        if let folder = ProcessInfo.processInfo.environment["MACPOLY_POND_PICTURES"] {
            try picture.pngData.write(to: URL(fileURLWithPath: folder).appendingPathComponent("pond-lower-edge.png"))
        }
        for column in [size / 4, size / 2, size * 3 / 4] {
            let blue = (size - 21..<size - 1).map { Int(picture.rgba8SRGBBytes[($0 * size + column) * 4 + 2]) }
            let spread = (blue.max() ?? 0) - (blue.min() ?? 0)
            print("POND lower edge, column \(column): stripes differ by \(spread)")
            XCTAssertGreaterThan(spread, 40, "Column \(column) is one streak")
            let last = (size - size / 48..<size).map { Int(picture.rgba8SRGBBytes[($0 * size + column) * 4 + 2]) }.max() ?? 0
            print("POND lower edge, column \(column): brightest of the last rows \(last)")
            XCTAssertGreaterThan(last, 200, "Column \(column) ends in the color of the floor")
        }
    }

    /// The view into water bends down, so at the near bank it looks for a floor that the bank hides in the picture. It must not
    /// take the rim of the bank for it, over and over, which draws every column as one long streak.
    func testTheFloorStaysVisibleUpToTheNearBank() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var scene = DocumentSnapshot.makeEmpty()
        func put(_ name: String, _ size: SIMD3<Double>, _ color: SIMD4<Double>, _ place: SIMD3<Double>, clear: Bool = false) {
            let mesh = MeshHandle.cube(size: size)
            let material = MaterialResource(name: name, baseColorFactor: color, roughnessFactor: clear ? 0.02 : 1, transmissionFactor: clear ? 1 : 0, ior: clear ? 1.33 : 1.5)
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        let green = SIMD4<Double>(0.03, 0.5, 0.03, 1)
        put("Near Bank", [6, 0.6, 1], green, [0, -0.3, 1.5])
        put("Far Bank", [6, 0.6, 1], green, [0, -0.3, -1.5])
        // A little shorter than the banks, or the two flicker where they end together.
        put("Floor", [6, 0.1, 3.8], [0.6, 0.02, 0.02, 1], [0, -0.5, 0])
        for n in 0..<10 { put("Stripe \(n)", [6, 0.02, 0.1], [0.9, 0.9, 0.9, 1], [0, -0.45, -0.9 + Double(n) * 0.2]) }
        put("Water", [2.4, 0.35, 2], [1, 1, 1, 1], [0, -0.225, 0], clear: true)
        scene.environment.ambientIntensity = 1
        let size = 384
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full,
                                               cameraOverride: .lookAt(eye: [0, 1.6, 4], target: [0, -0.1, 0], aspectRatio: 1), aspectRatio: 1)
        let picture = try OffscreenRenderer(device: device).renderFrame(packet: packet, settings: RenderSettings(width: size, height: size))
        if let folder = ProcessInfo.processInfo.environment["MACPOLY_POND_PICTURES"] {
            try picture.pngData.write(to: URL(fileURLWithPath: folder).appendingPathComponent("pond-edge.png"))
        }
        let bytes = picture.rgba8SRGBBytes
        for column in [size * 2 / 5, size / 2, size * 3 / 5] {
            func pixel(_ y: Int) -> SIMD3<Int> { let i = (y * size + column) * 4; return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])] }
            func isBank(_ y: Int) -> Bool { let p = pixel(y); return p.y > p.x + 40 && p.y > p.z + 40 }
            // Up over the near bank, then a few rows into the water.
            let first = try XCTUnwrap((0..<size).reversed().first(where: isBank), "No bank in column \(column)")
            let water = try XCTUnwrap((0..<first).reversed().first { !isBank($0) }, "No water in column \(column)")
            // Through the water even the red floor has some blue. Ten stripes lie there. More of them would mean that some show twice.
            let far = (0..<water).reversed().first(where: isBank) ?? 0
            let bright = (far + 1..<water).map { pixel($0).z > 200 }
            let stripes = zip(bright, bright.dropFirst()).count { !$0 && $1 }
            print("POND column \(column): \(stripes) stripes")
            XCTAssertLessThanOrEqual(stripes, 10, "Column \(column) shows some twice")
            XCTAssertGreaterThanOrEqual(stripes, 5, "Column \(column) hides most of them")
            let band = (max(water - size / 12, 0)..<water - 1).map(pixel)
            let blue = band.map(\.z), spread = (blue.max() ?? 0) - (blue.min() ?? 0)
            print("POND column \(column): stripes differ by \(spread) in \(band.count) rows at the near bank")
            XCTAssertGreaterThan(spread, 40, "Column \(column) is one streak")
            let green = band.map { $0.y - $0.x }.max() ?? 0
            print("POND column \(column): green over red by \(green) at the near bank")
            XCTAssertLessThan(green, 8, "Column \(column) shows the bank in the water")
        }
    }
}
