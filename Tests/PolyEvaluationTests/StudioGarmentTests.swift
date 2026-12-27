import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

final class StudioGarmentTests: XCTestCase {
    private typealias V = SIMD3<Double>
    private let bodyID = ObjectID()
    private let indigo = V(0.12, 0.08, 0.34)

    private func figure(_ body: CharacterBody, idle: Bool = false) throws -> DocumentSnapshot {
        let scene = DocumentSnapshot.makeEmpty()
        let add = try scene.characterCommand(body, name: "Model", objectID: bodyID, at: [1, 0, -2], turn: 35,
                                             expressions: false, moves: .init(moves: idle ? [.idle] : []))
        return try DocumentReducer.apply(command: add.command, to: scene, selection: .init()).get().snapshot
    }

    private struct Fit {
        let scene: DocumentSnapshot
        let id: ObjectID
        let data: MeshObjectData
        let mesh: MeshHandle
        var points: [V] { mesh.vertices.map { V(pgVec3d: $0.position) } }

        func strip(_ name: String) throws -> [V] {
            let weights = try XCTUnwrap(data.vertexGroups.first { $0.name == name }?.weights)
            return mesh.vertices.filter { weights[$0.id] > 0 }.map { V(pgVec3d: $0.position) }
        }
    }

    private func fit(_ scene: DocumentSnapshot, length: Double = 0.55, flare: Double = 0.65, drape: Double = 0.8,
                     color: V? = nil) throws -> Fit {
        let command = try scene.studioGarmentCommand(for: bodyID, length: length, flare: flare, drape: drape, color: color ?? indigo)
        let result = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get()
        let after = result.snapshot
        let pieces = after.descendantObjectIDs(of: bodyID).filter { after.objects[$0]?.kind.meshData?.skinBinding != nil }
        XCTAssertEqual(pieces.count, 1)
        let id = try XCTUnwrap(pieces.first), data = try XCTUnwrap(after.objects[id]?.kind.meshData)
        XCTAssertEqual(result.selection.activeObjectID, bodyID)
        XCTAssertEqual(Set(result.selection.selectedObjectIDs), [id, bodyID])
        return Fit(scene: after, id: id, data: data, mesh: try XCTUnwrap(after.meshes[data.meshID]))
    }

    func testJacketProposalIsIndependentOfPreviewBlinkTiming() throws {
        var draft = StudioCharacter(.theo)
        draft.motion = .wave
        draft.wearsHair = false
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.fittings.leftHand = .fist
        var preview = StudioCharacter.Preview()
        let source = try preview.clothingSource(draft)
        func peakBlink(_ graph: StudioCharacter.Preview.FrameSource) throws -> Double {
            let body = try XCTUnwrap(graph.scene.objects[graph.bodyID]?.kind.meshData)
            let lid = try XCTUnwrap(body.shapeKeys.first { $0.name == "eyeBlinkLeft" })
            let clip = try XCTUnwrap(graph.clipID.flatMap { graph.scene.clips[$0] })
            return try XCTUnwrap((clip.startFrame...clip.endFrame).map { frame in
                let pose = AnimationEvaluator.evaluate(snapshot: graph.scene, clipID: clip.id, frame: frame)
                return pose.shapeKeyWeights[lid.id] ?? lid.weight
            }.max())
        }
        XCTAssertEqual(try peakBlink(source), 0)

        let first = try preview.clothing(draft, frame: 36, adjusting: .jacket, region: .left)
        let fit = try XCTUnwrap(first.replacement)
        let original = try XCTUnwrap(first.pieces.first { $0.kind == .jacket })
        let trial = try XCTUnwrap(first.trial)
        XCTAssertLessThan(trial.crossed, original.crossed)
        XCTAssertLessThanOrEqual(trial.lengthMM, original.lengthMM)
        XCTAssertLessThanOrEqual(trial.fabric.inside, original.fabric.inside)
        XCTAssertLessThanOrEqual(trial.trim.inside, original.trim.inside)
        XCTAssertLessThanOrEqual(first.maximumMM, 6.02)

        var fresh = StudioCharacter.Preview()
        let reopened = try StudioCharacter.read(draft.encoded())
        let second = try fresh.clothing(reopened, frame: 36, adjusting: .jacket, region: .left)
        XCTAssertTrue(second.replacement == fit, "The same jacket must produce identical packed offsets.")
        let range = try StudioClothingRange(model: fresh, recipe: reopened, kind: .jacket, trial: fit)
        let replay = try range.measure(36)
        XCTAssertEqual(replay.source.fabric, original.fabric)
        XCTAssertEqual(replay.adjusted?.fabric, trial.fabric)
        XCTAssertEqual(replay.adjusted?.trim, trial.trim)

        let playing = try preview.prepare(draft, animated: true)
        XCTAssertEqual(try peakBlink(playing), 1)
    }

    func testFitAcrossBuildsAndStyles() throws {
        let bodies = [
            CharacterBody(.stocky, detail: .medium),
            CharacterBody(.tall, width: 0.84, detail: .high),
            CharacterBody(.hero, legs: 0.48, width: 0.92, detail: .medium, face: .init(.anime)),
            CharacterBody(.hero, detail: .high, face: .init(.anime))
        ]
        for body in bodies {
            let scene = try figure(body), made = try fit(scene)
            XCTAssertEqual(made.scene.objects[bodyID], scene.objects[bodyID])
            XCTAssertEqual(made.scene.skeletons, scene.skeletons)
            XCTAssertEqual(made.scene.objects[made.id]?.parentID, bodyID)
            XCTAssertTrue(made.mesh.validate().isValid)
            XCTAssertFalse(made.mesh.isReadOnlyPreview)
            XCTAssertTrue(made.mesh.faces.allSatisfy { $0.cornerCount == 4 })
            XCTAssertEqual(Set(made.mesh.faces.map(\.materialSlot)), [0, 1, 2])
            XCTAssertEqual(made.mesh.corners.map(\.uv.x).min(), 0)
            XCTAssertEqual(made.mesh.corners.map(\.uv.x).max(), 1)
            let cloth = try XCTUnwrap(made.data.materialSlots[0].flatMap { made.scene.materials[$0] })
            XCTAssertTrue(cloth.doubleSided)
            XCTAssertEqual(cloth.anime != nil, body.face.style == .anime)
            XCTAssertEqual(cloth.baseColorFactor, SIMD4(indigo.x, indigo.y, indigo.z, 1))

            let surface = try XCTUnwrap(scene.objects[bodyID]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }).makeSurfaceIndex().get()
            let skirt = try made.mesh.makeSurfaceIndex().get(), band = try made.strip("Studio Waistband")
            let waist = try XCTUnwrap(band.map(\.y).max()), hip = body.height * body.legs
            XCTAssertGreaterThan(waist, hip)
            XCTAssertLessThan(try XCTUnwrap(made.points.map(\.y).min()), hip * 0.6)
            // Shoot toward the center from outside, so that between the thighs
            // the far leg cannot be mistaken for the surface of the near one.
            for y in [waist - body.height * 0.005, hip, hip - body.height * 0.035, hip - body.height * 0.08] {
                for k in 0..<36 {
                    let angle = Double(k) * .pi / 18, ray = V(sin(angle), 0, cos(angle))
                    let start = V(0, y, 0) + ray * (0.42 * body.height)
                    let hit = try XCTUnwrap(skirt.raycast(origin: start, direction: -ray))
                    XCTAssertGreaterThan(simd_dot(hit.normal, ray), 0)
                    if let skin = surface.raycast(origin: start, direction: -ray, maxDistance: 0.42 * body.height) {
                        XCTAssertGreaterThan(skin.distance - hit.distance, 0)
                        if y > hip { XCTAssertLessThan(skin.distance - hit.distance, body.height * 0.03) }
                    }
                }
            }
        }
    }

    func testDrapeSettlesWithoutMovingTheBandAndRefitsInPlace() throws {
        let scene = try figure(.init(.realistic, detail: .medium))
        let cut = try fit(scene, drape: 0), settled = try fit(cut.scene, drape: 1), again = try fit(scene, drape: 1)
        XCTAssertEqual(cut.id, settled.id)
        XCTAssertEqual(cut.mesh.meshID, settled.mesh.meshID)
        XCTAssertEqual(cut.data.materialSlots, settled.data.materialSlots)
        XCTAssertEqual(cut.data.vertexGroups, settled.data.vertexGroups)
        XCTAssertEqual(cut.mesh.vertices.map(\.id), settled.mesh.vertices.map(\.id))
        XCTAssertEqual(try cut.strip("Studio Waistband"), try settled.strip("Studio Waistband"))
        XCTAssertEqual(settled.points, again.points)
        XCTAssertEqual(settled.data.skinBinding?.vertexWeights, again.data.skinBinding?.vertexWeights)
        func lengths(_ mesh: MeshHandle) -> [Double] {
            let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
            return mesh.edges.map { simd_distance(points[$0.v0]!, points[$0.v1]!) }
        }
        let strain = zip(lengths(cut.mesh), lengths(settled.mesh)).map { abs($1 / $0 - 1) }
        XCTAssertLessThan(try XCTUnwrap(strain.max()), 0.1)
        func hem(_ fit: Fit) throws -> (height: Double, radius: Double) {
            let strip = try fit.strip("Studio Hem")
            return (strip.map(\.y).reduce(0, +) / Double(strip.count), strip.map { hypot($0.x, $0.z) }.reduce(0, +) / Double(strip.count))
        }
        let before = try hem(cut), after = try hem(settled)
        XCTAssertLessThan(after.height, before.height - 0.001)
        XCTAssertLessThan(after.radius, before.radius - 0.001)
        let narrow = try fit(settled.scene, length: 0, flare: 0, color: [0.8, 0.15, 0.1])
        let long = try fit(narrow.scene, length: 1, flare: 1)
        XCTAssertGreaterThan(try hem(narrow).height, try hem(long).height + 0.2)
        XCTAssertGreaterThan(try hem(long).radius, try hem(narrow).radius + 0.08)
        XCTAssertEqual(narrow.scene.materials.count, long.scene.materials.count)
        XCTAssertEqual(narrow.data.materialSlots[0].flatMap { narrow.scene.materials[$0]?.baseColorFactor }, [0.8, 0.15, 0.1, 1])
    }

    func testSkinWeightsAndIdleMotion() throws {
        for style in FaceShape.Style.allCases {
            let body = CharacterBody(.hero, detail: .medium, face: .init(style))
            let base = try figure(body, idle: true), made = try fit(base)
            let scene = made.scene, data = try XCTUnwrap(scene.objects[bodyID]?.kind.meshData)
            let binding = try XCTUnwrap(made.data.skinBinding), rig = try XCTUnwrap(scene.skeletons[binding.skeletonID])
            XCTAssertEqual(binding.skeletonID, data.skinBinding?.skeletonID)
            XCTAssertEqual(binding.useDualQuaternion, data.skinBinding?.useDualQuaternion)
            XCTAssertTrue(binding.weightReport(mesh: made.mesh, skeleton: rig).isValid)
            let bones = Set(binding.vertexWeights.values.flatMap { $0.shares.map { rig.joints[Int($0.bone)].name } })
            XCTAssertTrue(bones.isSuperset(of: ["Hips", "Spine", "Thigh.L", "Thigh.R"]))
            XCTAssertEqual(base.clips, scene.clips)
            let clip = try XCTUnwrap(scene.clips.values.first)
            let band = try XCTUnwrap(made.data.vertexGroups.first { $0.name == "Studio Waistband" }?.weights)
            let skin = try XCTUnwrap(scene.meshes[data.meshID])
            var samples = [[V]]()
            for frame in [0, 18, 36] {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
                func posed(_ id: ObjectID, _ mesh: MeshHandle, _ binding: MeshSkinBinding?) -> MeshHandle {
                    SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: scene.worldMatrix(objectID: id), shapeKeys: [],
                                                 skinBinding: binding, evaluatedSkeleton: solved, pose: pose, skeleton: rig)
                }
                let surface = try posed(bodyID, skin, data.skinBinding).makeSurfaceIndex().get()
                let skirt = posed(made.id, made.mesh, binding)
                XCTAssertTrue(skirt.validate().isValid)
                let ring = skirt.vertices.filter { band[$0.id] > 0 }.map { V(pgVec3d: $0.position) }
                XCTAssertEqual(ring.count, band.count)
                for p in ring {
                    let hit = try XCTUnwrap(surface.nearest(to: p))
                    XCTAssertGreaterThan(simd_dot(p - hit.point, hit.normal), 0)
                    XCTAssertLessThan(hit.distance, body.height * 0.03)
                }
                samples.append(ring)
            }
            XCTAssertGreaterThan(zip(samples[0], samples[1]).map(simd_distance).max() ?? 0, 0.001)
        }
    }

    func testRejectsUnknownBodyAndInvalidSettings() throws {
        let empty = DocumentSnapshot.makeEmpty()
        XCTAssertThrowsError(try empty.studioGarmentCommand(for: bodyID, length: 0.6, flare: 0.5, drape: 1, color: indigo))
        let scene = try figure(.init(detail: .medium))
        XCTAssertThrowsError(try fit(scene, length: -0.01))
        XCTAssertThrowsError(try fit(scene, flare: .nan))
        XCTAssertThrowsError(try fit(scene, drape: 1.01))
        XCTAssertThrowsError(try fit(scene, color: [.infinity, 0, 0]))
    }
}
