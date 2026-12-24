@testable import PolyCore
import XCTest

/// Body from Edges and Voxel Remesh take their surface from a grid of distances.
final class GridSurfaceTests: XCTestCase {
    private let shapes: [(String, MeshHandle)] = [("cube", .cube()), ("cone", .cone()), ("cylinder", .cylinder()), ("torus", .torus()), ("sphere", .uvSphere()), ("plane", .plane())]

    /// Every edge has two faces, so the surface is closed.
    private func open(_ mesh: MeshHandle) -> Int {
        defer { withExtendedLifetime(mesh) {} }
        var uses = [UInt64: Int]()
        for corner in mesh.corners { uses[corner.edgeID, default: 0] += 1 }
        return uses.values.filter { $0 != 2 }.count
    }

    func testBodiesCloseOnEveryShape() {
        var failures = [String]()
        for (name, mesh) in shapes {
            for (radius, detail) in [(0.05, 10), (0.12, 8), (0.15, 10), (0.12, 24), (0.03, 3)] as [(Double, UInt32)] {
                switch mesh.bodyAroundEdges(radius: radius, detail: detail, smoothing: 0, weights: nil) {
                case .failure(let error): failures.append("\(name) radius \(radius) detail \(detail): \(error.localizedDescription)")
                case .success(let made): if open(made.mesh) > 0 { failures.append("\(name) radius \(radius) detail \(detail): open") }
                }
            }
        }
        XCTAssertEqual(failures, [])
    }

    func testVoxelRemeshClosesThinAndTouchingParts() throws {
        var failures = [String]()
        for (name, mesh) in shapes where name == "cube" || name == "torus" || name == "cylinder" {
            let frame = try mesh.bodyAroundEdges(radius: 0.06, detail: 8, smoothing: 0, weights: nil).get().mesh
            for size in [0.05, 0.07, 0.09, 0.11, 0.13, 0.17] {
                switch frame.voxelRemesh(voxelSize: size) {
                case .failure(let error): failures.append("\(name) voxel \(size): \(error.localizedDescription)")
                case .success(let made): if open(made) > 0 { failures.append("\(name) voxel \(size): open") }
                }
            }
        }
        XCTAssertEqual(failures, [])
    }
}
