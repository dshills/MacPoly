import Foundation
import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange
import simd
import XCTest

/// A walking character under Subdivide goes out in every format that carries motion, also in the frames where a few
/// of its small faces fold.
final class SmoothCharacterExportTests: XCTestCase {
    private typealias V = SIMD3<Double>

    private func points(_ doc: DocumentSnapshot, frame: Int) throws -> [V] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID ?? doc.clips.keys.first, frame: frame, quality: .full)
        XCTAssertFalse(packet.hasBlockingErrors, packet.diagnostics.map(\.message).joined(separator: " "))
        return try packet.instances.flatMap { instance -> [V] in
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).meshHandle
            return withExtendedLifetime(mesh) { mesh.vertices.map { instance.worldMatrix.transformPoint(V($0.position.x, $0.position.y, $0.position.z)) } }
        }
    }

    /// The largest distance from a sample of points to the nearest one of the other surface.
    private func distance(_ a: [V], _ b: [V]) -> Double {
        stride(from: 0, to: a.count, by: max(1, a.count / 400)).map { i in b.lazy.map { simd_distance_squared($0, a[i]) }.min()?.squareRoot() ?? .infinity }.max() ?? .infinity
    }

    func testAWalkingSmoothHeroGoesOut() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let id = ObjectID()
        doc = try DocumentReducer.apply(command: doc.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, at: .zero, turn: 25, moves: .init(moves: [.walk])).command,
                                        to: doc, selection: .init()).get().snapshot
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        // A lift afterwards keeps USD from leaving the smoothing to the other program.
        for after in [false, true] {
            data.modifiers = [ModifierSpec(name: "Subdivide", kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true, pinBoundaryCorners: true))]
            if after { data.modifiers.append(ModifierSpec(name: "Twist", kind: .simpleDeform(mode: .twist, axis: .y, angleDegrees: 1, factor: 0))) }
            doc.objects[id]?.kind = .mesh(data)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("smooth-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            for format in [ExchangeFormat.glb, .fbx, .usda] {
                let report = ExchangeRegistry.preflight(format, snapshot: doc), file = folder.appendingPathComponent("Hero." + format.rawValue)
                XCTAssertEqual(report.errors.map(\.message), [], "\(format)")
                try ExchangeRegistry.write(format, snapshot: doc, to: file, approved: report.requiredLossCodes)
                let copy = try ExchangeRegistry.read(format, from: file, authorizedRoot: folder).snapshot
                let moves = !copy.clips.isEmpty
                print("SMOOTH \(format) twist \(after): clip \(moves), says \(report.losses.map(\.message))")
                XCTAssertTrue(moves, "\(format) lost the walking clip.")
                if format != .usda {
                    XCTAssertTrue(report.losses.contains { $0.code == .animation && $0.message == SmoothMotion.loss })
                }
                for frame in [0, 5, 11, 17] {
                    let wanted = try points(doc, frame: frame), got = try points(copy, frame: frame)
                    let error = distance(wanted, got)
                    print("SMOOTH   frame \(frame): \(wanted.count) and \(got.count) points, \(error) m")
                    XCTAssertLessThan(error, 0.002, "\(format), twist \(after), frame \(frame)")
                }
            }
        }
    }
}
