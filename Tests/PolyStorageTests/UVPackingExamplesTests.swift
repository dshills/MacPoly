import XCTest
import simd
import PolyCore
@testable import PolyStorage

final class UVPackingExamplesTests: XCTestCase {
    private func filled(_ mesh: MeshHandle) -> Double {
        let corners = mesh.corners
        return mesh.faces.reduce(0) { sum, face in
            let start = Int(face.cornerStart), count = Int(face.cornerCount)
            var area = 0.0
            for k in 0..<count {
                let a = corners[start + k].uv, b = corners[start + (k + 1) % count].uv
                area += Double(a.x) * Double(b.y) - Double(b.x) * Double(a.y)
            }
            return sum + abs(area) / 2
        }
    }

    func testPackingFillsAtLeastAsMuchOnEveryExample() throws {
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("project.yml").path) {
            guard root.pathComponents.count > 1 else { return XCTFail("No project root") }
            root.deleteLastPathComponent()
        }
        let examples = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Examples"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "macpoly" }.sorted { $0.path < $1.path }
        XCTAssertGreaterThan(examples.count, 60)
        // Maps with thousands of pieces take minutes in a debug build. Set this to include them.
        let everything = ProcessInfo.processInfo.environment["MACPOLY_PACK_EVERYTHING"] != nil
        let lock = NSLock()
        nonisolated(unsafe) var names = Set<String>()
        nonisolated(unsafe) var tested = 0, better = 0, before = 0.0, after = 0.0, slowest = (0.0, "")
        DispatchQueue.concurrentPerform(iterations: examples.count) { index in
            autoreleasepool {
                let name = examples[index].lastPathComponent
                do {
                    let meshes = try PackageReader().read(at: examples[index]).snapshot.meshes.values
                    for mesh in meshes where mesh.faceCount > 0 {
                        // Meshes that the baseline cannot pack have nothing to compare with.
                        if !everything, try mesh.uvGetIslands().get().count > 200 { continue }
                        guard case .success(let old) = mesh.uvPackIslands() else { continue }
                        let start = Date()
                        let new = try mesh.packingUVs(UVPackSettings())
                        let seconds = Date().timeIntervalSince(start)
                        let a = filled(old.mesh), b = filled(new)
                        XCTAssertGreaterThanOrEqual(b, a * (1 - 1e-5), "\(name) \(mesh.meshID)")
                        XCTAssertTrue(new.corners.allSatisfy { $0.uv.x >= 0 && $0.uv.x <= 1 && $0.uv.y >= 0 && $0.uv.y <= 1 }, name)
                        lock.withLock {
                            names.insert(name); tested += 1; before += a; after += b
                            if b > a * 1.001 { better += 1 }
                            if seconds > slowest.0 { slowest = (seconds, "\(name), \(mesh.faceCount) faces") }
                        }
                    }
                } catch { XCTFail("\(name). \(error)") }
            }
        }
        XCTAssertGreaterThan(tested, 100)
        XCTAssertEqual(names, Set(examples.map(\.lastPathComponent)), "Every example takes part")
        print("UV packing. \(tested) meshes, \(better) better, average fill \(before / Double(tested)) to \(after / Double(tested)), slowest \(slowest)")
    }
}
