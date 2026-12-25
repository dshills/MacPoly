import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest
import simd

/// A file splits the points of a figure at hard edges and seams. Clothes fit it all the same, and the figure stays as it came.
final class DressImportedTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    /// The same figure twice: straight from MacPoly, and after a trip through a GLB file.
    private func figures(_ build: CharacterBody.Build, _ detail: CharacterBody.Detail) throws -> (own: (scene: DocumentSnapshot, id: ObjectID), file: (scene: DocumentSnapshot, id: ObjectID)) {
        let empty = DocumentSnapshot.makeEmpty(name: "Hero"), id = ObjectID()
        var own = try run(empty.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        // Goals and helper bones do not fit in a GLB file without baking.
        for rig in own.skeletons.keys { own.skeletons[rig]?.ikConstraints = []; own.skeletons[rig]?.rigAuthoring = nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("Hero.glb")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try GLBExporter.exportGLB(snapshot: own, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: own).requiredLossCodes)).data.write(to: file)
        let read = try SceneImportPlan.add([SceneImportSettings().read(file)], to: .makeEmpty(name: "Stage")).snapshot
        return ((own, id), (read, try XCTUnwrap(read.skeletons.keys.first.flatMap { read.wearer(following: $0) })))
    }

    private func holes(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> [Double] {
        let count = try XCTUnwrap(scene.skeletons.values.first).joints.count
        return try XCTUnwrap(OutfitProbe(id, in: scene)).holes([simd_double4x4](repeating: matrix_identity_double4x4, count: count)).map(\.depth)
    }

    private func box(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> (low: SIMD3<Double>, high: SIMD3<Double>) {
        let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), world = scene.worldMatrix(objectID: id)
        let points = mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
        return (points.reduce(points[0], simd_min), points.reduce(points[0], simd_max))
    }

    func testEveryPieceFitsAFigureFromAFile() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in detail == .lowPoly ? CharacterBody.Build.allCases : [.hero] {
                let (own, file) = try figures(build, detail)
                let body = try XCTUnwrap(file.scene.objects[file.id]?.kind.meshData), mesh = try XCTUnwrap(file.scene.meshes[body.meshID])
                XCTAssertGreaterThan(mesh.vertexCount, own.scene.meshes[own.scene.objects[own.id]!.kind.meshData!.meshID]!.vertexCount, "The file did not split any point.")
                let outfits = Garment.Kind.allCases.map { ("only \($0)", [Garment($0)]) } + Outfit.allCases.map { ("\($0)", $0.pieces) }
                for (name, pieces) in outfits {
                    let title = "\(detail) \(build) \(name)"
                    do {
                        let made = try file.scene.dressCommand(pieces, on: file.id), scene = try run(made.command, file.scene)
                        let same = try own.scene.dressCommand(pieces, on: own.id), native = try run(same.command, own.scene)
                        for (piece, twin) in zip(made.pieces, same.pieces) {
                            // What ends under another piece is cut from what the other covers, a little differently for triangles than for quads.
                            if pieces.count == 1 || piece.kind == .jacket || piece.kind == .hat {
                                let a = try box(piece.id, scene), b = try box(twin.id, native)
                                XCTAssertLessThan(max(simd_distance(a.low, b.low), simd_distance(a.high, b.high)), 0.03, "\(title) \(piece.kind)")
                            }
                            let cloth = try XCTUnwrap(scene.objects[piece.id]?.kind.meshData), binding = try XCTUnwrap(cloth.skinBinding)
                            XCTAssertTrue(binding.weightReport(mesh: try XCTUnwrap(scene.meshes[cloth.meshID]), skeleton: try XCTUnwrap(scene.skeletons[binding.skeletonID])).isValid, title)
                        }
                        let open = try holes(file.id, scene), usual = try holes(own.id, native)
                        print("DRESSED", title, made.pieces.map { "\($0.kind) \($0.triangles)" }, "own", same.pieces.map(\.triangles), "holes", open.count, usual.count)
                        XCTAssertEqual(open.count, 0, "\(title) \((open.max() ?? 0) * 1000) mm, straight from MacPoly \(usual.count)")
                        // The figure itself is as it came, with its hard edges, seams and weights.
                        let after = try XCTUnwrap(scene.objects[file.id]?.kind.meshData)
                        XCTAssertEqual(scene.meshes[after.meshID]?.contentHashHex, mesh.contentHashHex, title)
                        XCTAssertEqual(after.skinBinding?.vertexWeights, body.skinBinding?.vertexWeights, title)
                        // All points in one place are covered together, so that no face is left half open.
                        let covered = after.vertexGroups.first.map { Set($0.weights.ids) } ?? []
                        XCTAssertFalse(covered.isEmpty && pieces.count > 1, title)
                        var kinds = [SIMD3<Double>: Set<Bool>]()
                        for vertex in mesh.vertices { kinds[SIMD3(pgVec3d: vertex.position), default: []].insert(covered.contains(vertex.id)) }
                        XCTAssertFalse(kinds.values.contains { $0.count > 1 }, title)
                    } catch { XCTFail("\(title): \(error)".prefix(300).description) }
                }
            }
        }
    }
}
