import XCTest
import simd
import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange

/// What rules between objects do arrives in game files as finished motion, although only the driving part has keys.
final class ObjectRuleExchangeTests: XCTestCase {
    private struct Stage {
        var doc: DocumentSnapshot = {
            var doc = DocumentSnapshot.makeEmpty(name: "Rules")
            doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
            return doc
        }()

        @discardableResult
        mutating func add(_ name: String, _ place: Transform, _ mesh: MeshHandle, parent: ObjectID? = nil, _ rules: [ObjectConstraint] = []) -> ObjectID {
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent, transform: place, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])), constraints: rules)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
            return object.id
        }

        mutating func move(_ target: TrackTarget, _ keys: [(frame: Int, value: KeyframeValue)]) {
            var clip = AnimationClip(name: "Motion", fps: 24, startFrame: 0, endFrame: 48)
            clip.tracks = [AnimationTrack(target: target, keyframes: keys.map { Keyframe(tick: clip.tick(atFrame: $0.frame), value: $0.value, interpolation: .linear) })]
            doc.clips = [clip.id: clip]
            doc.renderSettings.activeClipID = clip.id
        }
    }

    private func rule(_ rule: ObjectRule) -> ObjectConstraint { ObjectConstraint(kind: .rule(rule)) }

    private func world(_ name: String, _ doc: DocumentSnapshot, _ frame: Int, line: UInt = #line) throws -> simd_double4x4 {
        let object = try XCTUnwrap(doc.objects.values.first { $0.name == name }, line: line), clip = try XCTUnwrap(doc.clips.values.first, line: line)
        // The same moment, counted in the frames of this file. Turning parts get samples between frames, so a file can come back with more of them.
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: clip.startFrame + Int((Double(frame) * Double(clip.fps) / 24).rounded()))
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))", line: line)
        return try XCTUnwrap(packet.worldMatrices[object.id], line: line)
    }

    /// The driven part moves, has no keys of its own, and is where the scene shows it in both files.
    private func assertDelivered(_ name: String, _ doc: DocumentSnapshot, line: UInt = #line) throws {
        let id = try XCTUnwrap(doc.objects.values.first { $0.name == name }?.id, line: line)
        XCTAssertFalse(doc.clips.values.contains { $0.tracks.contains { $0.target.objectID == id } }, line: line)
        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertFalse(report.isBlocked, "\(report.errors)", line: line)
        let (data, made) = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes))
        XCTAssertTrue(made.informationalNotes.contains { $0.contains("‘\(name)’") && $0.contains("bakes") }, "\(made.informationalNotes)", line: line)
        let glb = try GLBImporter.importGLB(data: data).snapshot
        let fbx = try FBXImporter.importFBX(data: FBXExporter(doc, options: .init()).scene.encoded(), name: "Rules").snapshot
        var moved = 0.0
        let start = try world(name, doc, 0, line: line), probes = [SIMD3<Double>](arrayLiteral: .zero, [0.3, 0, 0], [0, 0.3, 0], [0, 0, 0.3])
        for frame in [0, 7, 16, 24, 33, 48] {
            let wanted = try world(name, doc, frame, line: line)
            moved = max(moved, probes.map { simd_distance(wanted.transformPoint($0), start.transformPoint($0)) }.max() ?? 0)
            for (kind, file) in [("GLB", glb), ("FBX", fbx)] {
                let read = try world(name, file, frame, line: line)
                for p in probes { XCTAssertLessThan(simd_distance(read.transformPoint(p), wanted.transformPoint(p)), 2e-4, "\(kind), frame \(frame)", line: line) }
            }
        }
        XCTAssertGreaterThan(moved, 0.05, "It moves.", line: line)
    }

    func testAFootOnUnevenGroundArrivesInGameFiles() throws {
        var s = Stage()
        let flat = MeshHandle.plane(width: 14, depth: 14, segX: 60, segZ: 60)
        let hills = try XCTUnwrap(flat.deformed(to: flat.vertices.map { SIMD3($0.position.x, 0.5 * sin($0.position.x) + 0.2 * cos($0.position.z), $0.position.z) }))
        let ground = s.add("Hills", .identity, hills)
        let foot = s.add("Foot", .identity, .cube(size: [0.3, 0.1, 0.5]), [rule(.surface(.init(way: .ride, gap: 0.05, leans: true, width: 0.3), on: ground))])
        s.move(.objectTranslation(foot), [(0, .vec3([-4, 0, -1])), (24, .vec3([0, 0.3, 0])), (48, .vec3([4, 0, 2]))])
        // Its walk across has keys, its height over the hills does not.
        let packet = try (0...48).map { try world("Foot", s.doc, $0).transformPoint(.zero) }
        XCTAssertGreaterThan(packet.map(\.y).max()! - packet.map(\.y).min()!, 0.5)
        let report = GLBExporter.preflightGLBExport(snapshot: s.doc)
        let glb = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: s.doc, options: .init(approvedLosses: report.requiredLossCodes)).0).snapshot
        let fbx = try FBXImporter.importFBX(data: FBXExporter(s.doc, options: .init()).scene.encoded(), name: "Rules").snapshot
        for frame in stride(from: 0, through: 48, by: 6) {
            for (kind, file) in [("GLB", glb), ("FBX", fbx)] {
                let read = try world("Foot", file, frame), wanted = try world("Foot", s.doc, frame)
                for p in [SIMD3<Double>.zero, [0.3, 0, 0], [0, 0.3, 0]] { XCTAssertLessThan(simd_distance(read.transformPoint(p), wanted.transformPoint(p)), 2e-4, "\(kind), frame \(frame)") }
            }
        }
    }

    func testAPistonArrivesInGameFiles() throws {
        var s = Stage()
        let box = { MeshHandle.cube(size: [0.2, 0.2, 0.2]) }
        let engine = s.add("Engine", Transform(translation: [3, 1, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 25)), box())
        let wheel = s.add("Wheel", .identity, box(), parent: engine), pin = s.add("Pin", Transform(translation: [0.5, 0, 0]), box(), parent: wheel)
        s.add("Piston", Transform(translation: [0, 2, 0]), box(), parent: engine, [rule(.distance(.init(length: 2, slide: .y), to: pin))])
        s.move(.objectRotation(wheel), (0...4).map { ($0 * 12, .quat(Quatd(axis: [0, 0, 1], angleDegrees: Double($0) * 90))) })
        try assertDelivered("Piston", s.doc)
    }

    func testALatchArrivesInGameFiles() throws {
        var s = Stage()
        let box = { MeshHandle.cube(size: [0.4, 0.2, 0.2]) }
        let chest = s.add("Chest", Transform(translation: [0, 0, 5], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90)), box())
        let lid = s.add("Lid", Transform(translation: [0, 1, -0.5]), box(), parent: chest)
        let link = LinkedMovement(source: .init(.turn, .x, from: 0, to: -60), result: .init(.turn, .z, from: 0, to: 45))
        s.add("Latch", Transform(translation: [0, 0.8, 0.5]), box(), parent: chest, [rule(.move(link, with: lid))])
        s.move(.objectRotation(lid), [(0, .quat(.identity)), (24, .quat(Quatd(axis: [1, 0, 0], angleDegrees: -60))), (48, .quat(Quatd(axis: [1, 0, 0], angleDegrees: -30)))])
        try assertDelivered("Latch", s.doc)
    }

    /// A Blender file names what it cannot carry, and an older rule that follows a bone is not mistaken for one without a target.
    func testBlenderFilesNameTheRules() throws {
        var s = Stage()
        var rig = SkeletonResource(name: "Rig", joints: [JointNode(name: "Hand", restLocalTransform: Transform(translation: [0, 1, 0]), boneLength: 0.5)])
        rig.recomputeInverseBindMatrices()
        s.doc.skeletons[rig.id] = rig
        let post = s.add("Post", Transform(translation: [0, 2, 0]), .cube(size: [0.2, 0.2, 0.2]))
        s.add("Load", Transform(translation: [0, 1, 0]), .cube(size: [0.2, 0.2, 0.2]), [rule(.distance(.init(length: 1), to: post))])
        s.add("Badge", .identity, .cube(size: [0.2, 0.2, 0.2]),
              [ObjectConstraint(kind: .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero), targetBone: BoneLink(skeletonID: rig.id, jointID: rig.joints[0].id, characterID: nil))])
        let losses = BlendSavePlan(s.doc).report.losses
        XCTAssertTrue(losses.contains { $0.contains("Load") && $0.contains("Keep a Distance") }, "\(losses)")
        XCTAssertFalse(losses.contains { $0.contains("Badge") && $0.contains("has no target") }, "\(losses)")
    }
}
