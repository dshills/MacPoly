import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest
import simd

final class StudioDeliveryTests: XCTestCase {
    func testAuthoredNormalsFollowSkinnedGeometryOnPlayback() throws {
        let panel = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]],
                                               faceCornerCounts: [3], faceVertexIndices: [0, 1, 2],
                                               cornerNormals: Array(repeating: [0, 0, 1], count: 3)).get().mesh
        let joint = JointID()
        let turn = Transform(rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90))
        let bone = EvaluatedBoneSegment(jointID: joint, name: "Wrist", headWorld: .zero,
                                        tailWorld: [0, 1, 0], isEndEffector: false)
        let solved = EvaluatedSkeleton(id: SkeletonID(), name: "Gesture", bones: [bone], jointWorldMatrices: [joint: turn.matrix])
        let pulls = Dictionary(uniqueKeysWithValues: panel.vertices.map { ($0.id, VertexSkinInfluence()) })
        for dual in [false, true] {
            let binding = MeshSkinBinding(skeletonID: solved.id, vertexWeights: pulls, useDualQuaternion: dual)
            let moved = SkinningEvaluator.deformMesh(baseMesh: panel, meshWorldMatrix: matrix_identity_double4x4,
                                                    shapeKeys: [], skinBinding: binding, evaluatedSkeleton: solved, pose: .init())
            XCTAssertEqual(moved.vertices.map(\.id), panel.vertices.map(\.id))
            XCTAssertEqual(moved.vertices[1].position.z, -1, accuracy: 1e-5)
            XCTAssertEqual(moved.corners[0].splitNormal.x, 1, accuracy: 1e-5)
            XCTAssertEqual(moved.corners[0].splitNormal.z, 0, accuracy: 1e-5)
            XCTAssertEqual(panel.corners[0].splitNormal.z, 1)
        }
    }

    func testDeliveredSkinSharesSmoothCornersButKeepsSeamsAndSeparatePoints() throws {
        // Lift one corner of a panel. Its smooth diagonal must stay connected
        // so the imported normals on either side turn together during motion.
        enum Panel { case smooth, uvSeam, hardEdge, separate }
        for panel in [Panel.smooth, .uvSeam, .hardEdge, .separate] {
            var points: [SIMD3<Double>] = [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]]
            if panel == .separate { points += [points[0], points[2]] }
            var uv: [SIMD2<Float>] = [[0, 0], [1, 0], [1, 1], [0, 0], [1, 1], [0, 1]]
            var normals = Array(repeating: SIMD3<Float>(0, 0, 1), count: 6)
            for i in 3..<6 {
                if panel == .uvSeam { uv[i].x += 1 }
                if panel == .hardEdge { normals[i] = [0, 0.6, 0.8] }
            }
            let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3, 3],
                faceVertexIndices: panel == .separate ? [0, 1, 2, 4, 5, 3] : [0, 1, 2, 0, 2, 3],
                cornerUVs: uv, cornerNormals: normals).get().mesh
            var scene = DocumentSnapshot.makeEmpty()
            let rig = SkeletonResource(name: "Rig", joints: [JointNode(name: "Root")])
            scene.skeletons[rig.id] = rig
            let weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, VertexSkinInfluence()) })
            let binding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights)
            let fold = ShapeKey(name: "Fold", vertexDeltas: [mesh.vertices[3].id: [0, 0, 0.5]])
            let data = MeshObjectData(meshID: mesh.meshID, skinBinding: binding, shapeKeys: [fold])
            let object = SceneObject(name: "Panel", collectionID: scene.rootCollectionID, kind: .mesh(data))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)

            let bytes = try StudioDelivery.export(scene, bodyID: object.id).data
            let copy = try GLBImporter.importGLB(data: bytes).snapshot
            let part = try XCTUnwrap(copy.objects.values.compactMap { $0.kind.meshData }.first)
            let surface = try XCTUnwrap(copy.meshes[part.meshID])
            XCTAssertEqual(surface.vertexCount, panel == .smooth ? 4 : 6, String(describing: panel))
            XCTAssertEqual(surface.faceCount, 2)
            guard panel == .smooth else { continue }
            let morph = try XCTUnwrap(part.shapeKeys.first)
            let bent = try surface.moving(to: surface.vertices.map {
                SIMD3<Double>(pgVec3d: $0.position) + (morph.vertexDeltas[$0.id] ?? .zero)
            }).get()
            defer { withExtendedLifetime(bent) {} }
            for (a, b) in [(0, 3), (2, 4)] {
                let left = bent.corners[a].splitNormal, right = bent.corners[b].splitNormal
                XCTAssertLessThan(left.z, 0.999)
                XCTAssertEqual(left.x, right.x, accuracy: 1e-6)
                XCTAssertEqual(left.y, right.y, accuracy: 1e-6)
                XCTAssertEqual(left.z, right.z, accuracy: 1e-6)
            }
        }
    }

    func testOnlyMatchingStudioTimingOverridesAnEndBoundary() {
        let clip = AnimationClip(name: "Gesture", fps: 30, startFrame: 10, endFrame: 89)
        let tags = ["extras": GLBFrameRate.extras(clip, preservePlayback: true)]
        XCTAssertTrue(GLBFrameRate.includesLastFrame(tags, fps: 30, last: 79))
        XCTAssertFalse(GLBFrameRate.includesLastFrame(tags, fps: 24, last: 79))
        XCTAssertFalse(GLBFrameRate.includesLastFrame(tags, fps: 30, last: 80))
        XCTAssertFalse(GLBFrameRate.includesLastFrame(["extras": GLBFrameRate.extras(clip)], fps: 30, last: 79))
        var loop = clip
        loop.terminalKeyFrame = 90
        let loopTags = ["extras": GLBFrameRate.extras(loop, preservePlayback: true)]
        XCTAssertFalse(GLBFrameRate.includesLastFrame(loopTags, fps: 30, last: 80))
    }

    private func adding(_ figure: NewFigure.Made, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: figure.command, to: scene, selection: .init()).get().snapshot
    }

    func testSkinProfileLossFollowsExportedFacesEvenAtZeroStrength() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let selection = SelectionState(selectedObjectIDs: [cube.id])
        var data = try XCTUnwrap(cube.kind.meshData)
        let id = try XCTUnwrap(data.materialSlots.first ?? nil)
        var unused = MaterialResource(name: "Unpainted", subsurfaceFactor: 0.6)
        try unused.setSkin(radiusMM: [2, 1, 0.5], mask: true, detail: 1)
        scene.materials[unused.id] = unused
        data.materialSlots.append(unused.id)
        scene.objects[cube.id]?.kind = .mesh(data)
        let guest = SceneObject(name: "Outside selection", collectionID: scene.rootCollectionID,
            kind: .mesh(.init(meshID: data.meshID, materialSlots: [unused.id])))
        scene.objects[guest.id] = guest
        scene.objectOrder.append(guest.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(guest.id)
        for (label, strength) in [("plain", 0.0), ("disabled", 0.0), ("active", 0.65)] {
            var material = MaterialResource(id: id, name: "Portrait", subsurfaceFactor: strength)
            let profiled = label != "plain"
            if profiled { try material.setSkin(radiusMM: [2.8, 1, 0.4], mask: true, detail: 0.5) }
            scene.materials[id] = material
            for format in [ExchangeFormat.glb, .gltf, .usda, .usdz] {
                let url = root.appendingPathComponent(label + "." + format.rawValue)
                let report = ExchangeRegistry.preflight(format, snapshot: scene, selection: selection)
                XCTAssertFalse(report.isBlocked, "\(report.errors)")
                let notices = report.losses.filter { $0.message.contains("skin profile") }
                XCTAssertEqual(report.requiredLossCodes.contains(.materials), profiled)
                XCTAssertEqual(notices.map(\.affectedEntities), profiled ? [["Portrait"]] : [])
                if profiled {
                    XCTAssertEqual(notices.first?.code, .materials)
                    if format == .glb {
                        let joined = ExchangeRegistry.preflight(format, snapshot: scene, selection: selection, joinsColors: true)
                        XCTAssertEqual(joined.losses.filter { $0.message.contains("skin profile") }, notices)
                    }
                    XCTAssertThrowsError(try ExchangeRegistry.write(format, snapshot: scene, to: url,
                        selection: selection, approved: report.requiredLossCodes.subtracting([.materials])))
                    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
                }
                let written = try ExchangeRegistry.write(format, snapshot: scene, to: url,
                    selection: selection, approved: report.requiredLossCodes)
                XCTAssertEqual(written.losses.filter { $0.message.contains("skin profile") }, notices)
                let copy = try ExchangeRegistry.read(format, from: url, authorizedRoot: root).snapshot
                XCTAssertFalse(copy.materials.isEmpty)
                XCTAssertTrue(copy.materials.values.allSatisfy { $0.skinProfile == nil })
                XCTAssertEqual(scene.materials[id], material)
            }
        }
    }

    func testStudioReportsSkinProfileOnlyOnceAndKeepsLegacyScatteringNotice() throws {
        let start = DocumentSnapshot.makeDefault()
        let bodyID = ObjectID()
        let made = try NewFigure.add(CharacterBody(), name: "Kai", objectID: bodyID, hair: nil, to: start)
        var scene = try adding(made, to: start)
        var body = try XCTUnwrap(scene.objects[bodyID]?.kind.meshData)
        let id = try XCTUnwrap(body.materialSlots.compactMap { $0 }.first)
        var unused = MaterialResource(name: "Unused", subsurfaceFactor: 1)
        unused.skinProfile = .standard
        scene.materials[unused.id] = unused
        body.materialSlots.append(unused.id)
        scene.objects[bodyID]?.kind = .mesh(body)
        for (profiled, strength) in [(false, 0.0), (false, 0.6), (true, 0.0), (true, 0.6)] {
            scene.materials[id]?.subsurfaceFactor = strength
            if profiled { try scene.materials[id]?.setSkin(radiusMM: [2, 1, 0.4], mask: true, detail: 1) }
            let result = try StudioDelivery.export(scene, bodyID: bodyID)
            XCTAssertEqual(result.report.components(separatedBy: "subsurface scattering").count - 1, profiled || strength > 0 ? 1 : 0)
            XCTAssertEqual(result.report.contains("skin profile"), profiled)
        }
    }

    func testOnlyFittedPortraitHairCanReplaceASelectedGroom() throws {
        let start = DocumentSnapshot.makeDefault(), body = ObjectID()
        let made = try NewFigure.add(CharacterBody(), name: "Kai", objectID: body, hair: nil, to: start)
        let base = try adding(made, to: start)
        let cut = try base.hairCommand(HairStyle(.short), on: body)
        var scene = try DocumentReducer.apply(command: cut.command, to: base, selection: .init()).get().snapshot
        let hair = cut.objectID
        let cube = try XCTUnwrap(start.defaultInitialSelection.activeObjectID)
        func surface(_ host: ObjectID) throws -> MeshHandle {
            let meshID = try XCTUnwrap(scene.objects[host]?.kind.meshData?.meshID)
            return try XCTUnwrap(scene.meshes[meshID])
        }
        // An unrelated groom and a brush with no planted guides cost no strands.
        scene.grooms[cube] = try .bind(to: surface(cube), count: 3, length: 0.04, radius: 0.001)
        scene.grooms[body] = try .empty(on: surface(body))
        let ordinary = try StudioDelivery.export(scene, bodyID: body)
        XCTAssertFalse(ordinary.report.contains("Attached strands"))
        for host in [body, hair] {
            let name = try XCTUnwrap(scene.objects[host]?.name)
            let custom = try GroomResource.bind(to: surface(host), count: 3, length: 0.04, radius: 0.001)
            let edited = try DocumentReducer.apply(command: .setGroom(objectID: host, groom: custom),
                                                   to: scene, selection: .init()).get().snapshot
            let before = edited.semanticHash()
            XCTAssertThrowsError(try StudioDelivery.export(edited, bodyID: body)) { error in
                XCTAssertTrue(error.localizedDescription.contains("groom"), error.localizedDescription)
                XCTAssertTrue(error.localizedDescription.contains("“\(name)”"), error.localizedDescription)
            }
            XCTAssertEqual(edited.semanticHash(), before)
            XCTAssertEqual(edited.grooms[host], custom)
        }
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
            let original = try XCTUnwrap(first.clips.values.first { $0.name == clip.name })
            XCTAssertEqual(clip.endFrame - clip.startFrame, original.endFrame - original.startFrame, clip.name)
            XCTAssertEqual(clip.terminalKeyFrame != nil, original.terminalKeyFrame != nil, clip.name)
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
        damaged = copy
        let points = try XCTUnwrap(copy.meshes[data.meshID])
        let high = try XCTUnwrap(points.vertices.max { $0.position.y < $1.position.y })
        let low = try XCTUnwrap(points.vertices.min { $0.position.y < $1.position.y })
        var mixed = data
        let highWeights = try XCTUnwrap(data.skinBinding?.vertexWeights[high.id])
        let lowWeights = try XCTUnwrap(data.skinBinding?.vertexWeights[low.id])
        XCTAssertNotEqual(highWeights, lowWeights)
        mixed.skinBinding?.vertexWeights[low.id] = highWeights
        mixed.skinBinding?.vertexWeights[high.id] = lowWeights
        damaged.objects[hero.id]?.kind = .mesh(mixed)
        XCTAssertThrowsError(try check(damaged), "Swapping head and foot weights preserves the sum and the set of joints.")
        damaged = copy
        let rig = try XCTUnwrap(copy.skeletons.values.first)
        let hips = try HumanBones(rig).hips
        let idle = try XCTUnwrap(copy.clips.values.first)
        let target = TrackTarget.jointRotation(rig.id, hips)
        XCTAssertTrue(idle.tracks.contains { $0.target == target })
        damaged.clips[idle.id]?.tracks.removeAll { $0.target == target }
        XCTAssertThrowsError(try check(damaged), "Idle hip motion peaks between the midpoint and endpoints.")
        damaged = copy
        var still = data
        let key = try XCTUnwrap(still.shapeKeys.firstIndex { !$0.vertexDeltas.isEmpty })
        let peak = try XCTUnwrap(still.shapeKeys[key].vertexDeltas.max { simd_length_squared($0.value) < simd_length_squared($1.value) })
        still.shapeKeys[key].vertexDeltas[peak.key] = -peak.value
        damaged.objects[hero.id]?.kind = .mesh(still)
        XCTAssertThrowsError(try check(damaged), "Reversing a morph offset preserves its magnitude.")
        still.shapeKeys[key].vertexDeltas.removeAll()
        damaged.objects[hero.id]?.kind = .mesh(still)
        XCTAssertThrowsError(try check(damaged))
    }
}
