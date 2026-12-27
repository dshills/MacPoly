import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class StudioDeliveryTests: XCTestCase {
    private func adding(_ figure: NewFigure.Made, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: figure.command, to: scene, selection: .init()).get().snapshot
    }

    func testStyledFigureDeliversOnlyItsOwnSkinsAndClips() throws {
        let start = DocumentSnapshot.makeDefault(), body = ObjectID()
        let style = CharacterBody(.realistic, detail: .medium, face: .init(.anime), hand: .ordinary)
        let made = try NewFigure.add(style, name: "Rowan", objectID: body, expressions: true,
                                     moves: .init(moves: [.idle, .wave]), hair: .layered, skirt: .layeredSkirt,
                                     expression: .smirk, to: start)
        let first = try adding(made, to: start)
        let hair = try XCTUnwrap(made.hairID), skirt = try XCTUnwrap(first.ruffles(on: body).first)
        let guest = try NewFigure.add(CharacterBody(), name: "Guest", moves: .init(moves: [.walk]), to: first)
        var scene = try adding(guest, to: first)
        scene.renderSettings.activeClipID = try XCTUnwrap(guest.moves.first?.clipID)

        let result = try StudioDelivery.export(scene, bodyID: body)
        let reopened = try GLBImporter.importGLB(data: result.data)
        XCTAssertFalse(reopened.isPartialPreview)
        let copy = reopened.snapshot
        XCTAssertEqual(copy.skeletons.count, 1)
        let rig = try XCTUnwrap(copy.skeletons.values.first), human = try HumanBones(rig)
        XCTAssertNotNil(human.left.fullHand)
        XCTAssertNotNil(human.right.fullHand)
        XCTAssertEqual(rig.joints.map(\.name), scene.skeletons[made.skeletonID]?.joints.map(\.name))
        let parts = copy.objects.values.filter { $0.kind.meshData != nil }
        let skins = first.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == made.skeletonID }
        XCTAssertTrue(Set([body, hair, skirt]).isSubset(of: Set(skins.map(\.id))))
        XCTAssertEqual(Set(parts.map(\.name)), Set(skins.map(\.name)))
        XCTAssertFalse(copy.objects.values.contains { ["Camera", "Key Light", "Cube", "Guest"].contains($0.name) })
        for part in parts {
            let data = try XCTUnwrap(part.kind.meshData), binding = try XCTUnwrap(data.skinBinding)
            let mesh = try XCTUnwrap(copy.meshes[data.meshID])
            XCTAssertEqual(binding.skeletonID, rig.id)
            XCTAssertTrue(binding.weightReport(mesh: mesh, skeleton: rig).isValid)
            XCTAssertFalse(data.materialSlots.compactMap { $0.flatMap { copy.materials[$0] } }.isEmpty)
        }
        let rowan = try XCTUnwrap(parts.first { $0.name == "Rowan" })
        let face = try XCTUnwrap(rowan.kind.meshData)
        XCTAssertTrue(Set(FaceExpression.basic.map(\.rawValue)).isSubset(of: Set(face.shapeKeys.map(\.name))))
        let smile = try XCTUnwrap(face.shapeKeys.first { $0.name == FaceExpression.mouthSmileLeft.rawValue })
        XCTAssertGreaterThan(smile.weight, 0)
        XCTAssertFalse(smile.vertexDeltas.isEmpty)
        let blink = try XCTUnwrap(face.shapeKeys.first { $0.name == FaceExpression.eyeBlinkLeft.rawValue })
        let idle = try XCTUnwrap(copy.clips.values.first { $0.name == "Rowan Idle" })
        let eyes = try XCTUnwrap(idle.tracks.first { $0.target == .shapeKeyWeight(rowan.id, blink.id) })
        XCTAssertTrue(eyes.keyframes.contains { key in
            guard case .scalar(let weight) = key.value else { return false }
            return weight > 0.9
        })
        XCTAssertEqual(Set(copy.clips.values.map(\.name)), Set(made.moves.map(\.name)))
        for clip in copy.clips.values {
            XCTAssertTrue(clip.moves(rig.id, in: copy))
            XCTAssertTrue(clip.tracks.contains { track in
                guard case .jointRotation(rig.id, _) = track.target, let first = track.keyframes.first else { return false }
                return track.keyframes.contains { $0.value != first.value }
            })
        }
        XCTAssertTrue(result.report.contains("\(skins.count) skinned meshes"))
        XCTAssertTrue(result.report.contains("2 clips"))
        XCTAssertTrue(result.report.contains("anime look"))
        XCTAssertEqual(scene.clips.count, 3)
    }

    func testDetachedSkinAndDamagedReimports() throws {
        let start = DocumentSnapshot.makeDefault(), body = ObjectID()
        let teeth = try XCTUnwrap(start.objects.values.first { $0.name == "Cube" })
        XCTAssertThrowsError(try StudioDelivery.export(start, bodyID: teeth.id))
        let made = try NewFigure.add(CharacterBody(), name: "Kai", objectID: body, moves: .init(moves: [.idle]), to: start)
        var scene = try adding(made, to: start)
        // Stand in for a separately fitted part. Its only link is the skin.
        var part = try XCTUnwrap(teeth.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[part.meshID])
        let weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, VertexSkinInfluence()) })
        part.skinBinding = MeshSkinBinding(skeletonID: made.skeletonID, vertexWeights: weights)
        scene.objects[teeth.id]?.kind = .mesh(part)
        scene.objects[teeth.id]?.name = "Teeth"
        let result = try StudioDelivery.export(scene, bodyID: body)
        let copy = try GLBImporter.importGLB(data: result.data).snapshot
        XCTAssertNotNil(copy.objects.values.first { $0.name == "Teeth" }?.kind.meshData?.skinBinding)
        let hero = try XCTUnwrap(copy.objects.values.first { $0.name == "Kai" })
        let data = try XCTUnwrap(hero.kind.meshData)
        func check(_ edited: DocumentSnapshot) throws {
            _ = try StudioDelivery.audit(scene, ids: [body, teeth.id], rigID: made.skeletonID, reimported: edited)
        }
        try check(copy)
        var damaged = copy
        damaged.skeletons.removeAll()
        XCTAssertThrowsError(try check(damaged))
        damaged = copy
        damaged.materials.removeAll()
        XCTAssertThrowsError(try check(damaged))
        damaged = copy
        damaged.clips.removeAll()
        XCTAssertThrowsError(try check(damaged))
        damaged = copy
        var unbound = data
        unbound.skinBinding?.vertexWeights.removeAll()
        damaged.objects[hero.id]?.kind = .mesh(unbound)
        XCTAssertThrowsError(try check(damaged))
        var rigid = data
        rigid.skinBinding?.vertexWeights = data.skinBinding?.vertexWeights.mapValues { _ in VertexSkinInfluence() } ?? [:]
        damaged.objects[hero.id]?.kind = .mesh(rigid)
        XCTAssertThrowsError(try check(damaged), "Normalized weights all on the root lose the body's other influences.")
        var still = data
        let key = try XCTUnwrap(still.shapeKeys.firstIndex { !$0.vertexDeltas.isEmpty })
        still.shapeKeys[key].vertexDeltas.removeAll()
        damaged.objects[hero.id]?.kind = .mesh(still)
        XCTAssertThrowsError(try check(damaged))
    }
}
