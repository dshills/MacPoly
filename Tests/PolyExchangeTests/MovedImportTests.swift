import Foundation
@testable import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyExchange

/// A character from a file keeps its shape and its moves wherever it is moved, turned or resized, as our own characters do.
final class MovedImportTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private let spots = [Transform(translation: [2, 0, -1]), Transform(rotation: Quatd(axis: [0, 1, 0], angleDegrees: 115)), Transform(scale: SIMD3(repeating: 1.6)),
                         Transform(translation: [-3, 1.5, 2], rotation: Quatd(axis: simd_normalize([0.2, 1, -0.1]), angleDegrees: -70), scale: SIMD3(repeating: 0.5))]
    private static let files = ["usd/motion.usda", "fbx/rig.fbx", "glb/walker.glb"].map {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/" + $0)
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot
    }

    /// A body, an arm of its own, and a move that turns the whole figure and bends the arm. `at` is where the meshes stand in the file.
    private func figure(at place: Transform = .identity, pieces: [String] = ["Body", "Arm"], length: Double = 0.3, bend: Double = 70) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Hero")
        let hips = JointID(), chest = JointID(), upper = JointID(), lower = JointID(), side = Quatd(axis: [0, 0, 1], angleDegrees: -90)
        var rig = SkeletonResource(name: "Bones", joints: [
            JointNode(id: hips, name: "Hips", restLocalTransform: Transform(translation: [0, 1, 0]), boneLength: 0.4),
            JointNode(id: chest, name: "Chest", parentJointID: hips, restLocalTransform: Transform(translation: [0, 0.4, 0]), boneLength: 0.3),
            JointNode(id: upper, name: "UpperArm", parentJointID: chest, restLocalTransform: Transform(translation: [0.2, 0.1, 0], rotation: side), boneLength: length),
            JointNode(id: lower, name: "LowerArm", parentJointID: upper, restLocalTransform: Transform(translation: [0, length, 0]), boneLength: length)])
        rig.recomputeInverseBindMatrices()
        doc.skeletons[rig.id] = rig
        let back = place.matrix.inverse
        for name in pieces {
            let isArm = name == "Arm", cube = MeshHandle.cube()
            let mesh = try cube.rebuildingWithPositions(cube.vertices.map { corner in
                let p = corner.position
                return back.transformPoint(isArm ? [p.x < 0 ? 0.2 : 0.2 + length * 2, 1.5 + (p.y < 0 ? -0.1 : 0.1), p.z < 0 ? -0.1 : 0.1]
                                                 : [p.x < 0 ? -0.2 : 0.2, p.y < 0 ? 0.9 : 1.7, p.z < 0 ? -0.1 : 0.1])
            }).get()
            var weights = [UInt64: VertexSkinInfluence]()
            for (old, new) in zip(cube.vertices, mesh.vertices) {
                weights[new.id] = isArm ? VertexSkinInfluence(jointIndices: [old.position.x < 0 ? 2 : 3, 0, 0, 0])
                    : VertexSkinInfluence(jointIndices: [old.position.y < 0 ? 0 : 1, 2, 0, 0], weights: [0.9, 0.1, 0, 0])
            }
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: place, kind: .mesh(.init(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights))))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        func keys(_ a: KeyframeValue, _ b: KeyframeValue) -> [Keyframe] { [(0, a), (24, b)].map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: $0.1) } }
        let clip = AnimationClip(name: "Wave", fps: 24, startFrame: 0, endFrame: 24, tracks: [
            AnimationTrack(target: .jointTranslation(rig.id, hips), keyframes: keys(.vec3([0, 1, 0]), .vec3([0, 1.2, 0.5]))),
            AnimationTrack(target: .jointRotation(rig.id, hips), keyframes: keys(.quat(.identity), .quat(Quatd(axis: [0, 1, 0], angleDegrees: 50)))),
            AnimationTrack(target: .jointRotation(rig.id, lower), keyframes: keys(.quat(.identity), .quat(Quatd(axis: [1, 0, 0], angleDegrees: bend))))])
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        return doc
    }

    private func write(_ doc: DocumentSnapshot, _ format: ExchangeFormat) throws -> URL {
        let file = folder.appendingPathComponent("Hero.\(format.rawValue)")
        _ = try ExchangeRegistry.write(format, snapshot: doc, to: file, approved: Set(ExchangeLossCode.allCases), overwrite: true)
        return file
    }

    private func stage(_ file: URL) throws -> DocumentSnapshot { try SceneImportPlan.add([SceneImportSettings().read(file)], to: .makeEmpty(name: "Stage")).snapshot }

    /// The meshes with bones that hang from no other one.
    private func bodies(_ scene: DocumentSnapshot) -> [ObjectID] {
        func bends(_ id: ObjectID?) -> Bool { id.flatMap { scene.objects[$0]?.kind.meshData?.skinBinding } != nil }
        return scene.objectOrder.filter { bends($0) && !bends(scene.objects[$0]?.parentID) }
    }

    private func object(_ name: String, _ scene: DocumentSnapshot) throws -> SceneObject { try XCTUnwrap(scene.objects.values.first { $0.name == name }, name) }

    /// Every point of the meshes with bones, in the world.
    private func points(_ scene: DocumentSnapshot, _ frame: Int, clip: ClipID? = nil) throws -> [ObjectID: [SIMD3<Double>]] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip ?? scene.renderSettings.activeClipID, frame: frame, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        var result = [ObjectID: [SIMD3<Double>]]()
        for instance in packet.instances where scene.objects[instance.objectID]?.kind.meshData?.skinBinding != nil {
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
            result[instance.objectID] = withExtendedLifetime(mesh) {
                var seen = Set<UInt64>()
                return mesh.vertices.filter { seen.insert($0.vertexID).inserted }.sorted { $0.vertexID < $1.vertexID }
                    .map { instance.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)]) }
            }
        }
        return result
    }

    /// The points of `now` are those of `before`, moved as a whole.
    private func assertMoved(_ now: DocumentSnapshot, from before: DocumentSnapshot, by change: simd_double4x4, only: Set<ObjectID>? = nil, _ text: String, line: UInt = #line) throws {
        for frame in [0, 11, 24] {
            let a = try points(before, frame).filter { only?.contains($0.key) ?? true }, b = try points(now, frame)
            XCTAssertFalse(a.isEmpty, text, line: line)
            for (id, old) in a {
                let new = try XCTUnwrap(b[id], text, line: line)
                XCTAssertEqual(old.count, new.count, text, line: line)
                XCTAssertLessThan(zip(old, new).map { simd_distance(change.transformPoint($0), $1) }.max() ?? .infinity, 2e-5, "\(text), \(before.objects[id]?.name ?? "") at \(frame)", line: line)
            }
        }
    }

    /// Moves every figure of the scene in every way, and back again.
    private func check(_ scene: DocumentSnapshot, _ text: String, line: UInt = #line) throws {
        let ids = bodies(scene)
        XCTAssertFalse(ids.isEmpty, text, line: line)
        for id in ids {
            let rig = try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID)
            XCTAssertEqual(scene.skeletons[rig]?.carrier?.objectID, id, text, line: line)
            for spot in spots {
                let history = TransactionHistory(initialSnapshot: scene), old = try XCTUnwrap(scene.objects[id]).transform
                let world = scene.worldMatrix(objectID: id), above = world * old.matrix.inverse
                let next = try Transform.decompose(matrix: above.inverse * spot.matrix * world)
                if case .failed(let error) = history.commit(command: .setTransform(objectID: id, transform: next)) { throw error }
                let moved = history.currentSnapshot, own = Set(scene.objectOrder.filter { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig })
                try assertMoved(moved, from: scene, by: spot.matrix, only: own, "\(text) \(spot.translation)", line: line)
                let others = Set(scene.objectOrder).subtracting(own)
                if ids.count > 1 { try assertMoved(moved, from: scene, by: matrix_identity_double4x4, only: others, "\(text), the other figure", line: line) }
                _ = try history.undo().get()
                XCTAssertEqual(history.currentSnapshot.skeletons, scene.skeletons)
                try assertMoved(history.currentSnapshot, from: scene, by: matrix_identity_double4x4, "\(text), undone", line: line)
            }
        }
    }

    func testAFigureFromAFileTakesItsBonesAlong() throws {
        for format in [ExchangeFormat.glb, .fbx] {
            for place in [Transform.identity, Transform(translation: [0.3, 0.2, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -90), scale: SIMD3(repeating: 0.01))] {
                let scene = try stage(write(figure(at: place), format))
                XCTAssertEqual(scene.skeletons.count, 1)
                XCTAssertEqual(bodies(scene).count, 1, "The arm goes along with the body.")
                try check(scene, format.rawValue)
            }
        }
        // Files that other programs wrote.
        for file in Self.files {
            let scene = try stage(file)
            XCTAssertFalse(scene.skeletons.isEmpty)
            try check(scene, file.lastPathComponent)
        }
    }

    func testNothingLooksDifferentAfterTheImport() throws {
        for file in try [write(figure(), .glb), write(figure(), .fbx)] + Self.files {
            let plain = try ExchangeRegistry.read(XCTUnwrap(ExchangeFormat(rawValue: file.pathExtension)), from: file).snapshot, carried = plain.carryingFigures(fromFile: true)
            XCTAssertTrue(plain.skeletons.values.allSatisfy { $0.carrier == nil })
            XCTAssertTrue(carried.skeletons.values.allSatisfy { $0.carrier != nil })
            try assertMoved(carried, from: plain, by: matrix_identity_double4x4, file.lastPathComponent)
            XCTAssertEqual(carried.carryingFigures(fromFile: true), carried, "Once is enough.")
        }
    }

    func testACopyHasItsOwnBonesAndMoves() throws {
        for format in [ExchangeFormat.glb, .fbx] {
            let scene = try stage(write(figure(), format)), body = try XCTUnwrap(bodies(scene).first), history = TransactionHistory(initialSnapshot: scene)
            if case .failed(let error) = history.commit(command: .duplicateObjects(objectIDs: [body], linked: false, offset: [2, 0, 0])) { throw error }
            let both = history.currentSnapshot, copy = try XCTUnwrap(bodies(both).first { $0 != body }), rig = try XCTUnwrap(both.objects[copy]?.kind.meshData?.skinBinding?.skeletonID)
            XCTAssertEqual(both.skeletons.count, 2)
            XCTAssertEqual(both.skeletons[rig]?.carrier?.objectID, copy)
            XCTAssertEqual(both.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == rig }.count, 2, "The arm is copied too.")
            // The copy does the same two meters away, and moving it leaves the first one alone.
            let move = try XCTUnwrap(both.clips.values.first { $0.moves(rig, in: both) }).id, moved = try run(.setTransform(objectID: copy, transform: Transform(translation: [0, 0, 4], rotation: spots[1].rotation)), both)
            for frame in [0, 24] {
                let first = try points(scene, frame), now = try points(both, frame, clip: move), later = try points(moved, frame, clip: move)
                XCTAssertLessThan(try zip(XCTUnwrap(first[body]), XCTUnwrap(now[copy])).map { simd_distance($0 + [2, 0, 0], $1) }.max()!, 2e-5)
                let start = both.worldMatrix(objectID: copy).inverse, end = moved.worldMatrix(objectID: copy)
                XCTAssertLessThan(try zip(XCTUnwrap(now[copy]), XCTUnwrap(later[copy])).map { simd_distance((end * start).transformPoint($0), $1) }.max()!, 2e-5)
                XCTAssertEqual(now[body], later[body])
            }
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.skeletons, scene.skeletons)
        }
    }

    func testFiguresOfOlderProjectsAreRecognized() throws {
        // As it was before: added from the file, without a carrier and without a note about the file.
        func older(_ doc: DocumentSnapshot, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
            let file = try write(doc, .glb)
            return try run(ExchangeRegistry.read(.glb, from: file).appendCommand(to: scene), scene)
        }
        var scene = try older(figure(), to: .makeEmpty(name: "Old"))
        XCTAssertNil(scene.skeletons.values.first?.carrier)
        XCTAssertNil(try object("Body", scene).importSource)
        scene.renderSettings.activeClipID = scene.clips.values.first?.id
        let opened = scene.carryingFigures()
        try assertMoved(opened, from: scene, by: matrix_identity_double4x4, "opened")
        try check(opened, "older project")

        // Moved before it was repaired: it stays exactly as it was left, and goes along from there.
        let body = try object("Body", scene).id
        let torn = try run(.setTransform(objectID: body, transform: Transform(translation: [1, 0, 0])), scene)
        let old = try XCTUnwrap(points(scene, 24)[body]), now = try XCTUnwrap(points(torn, 24)[body])
        XCTAssertGreaterThan(zip(old, now).map { simd_distance($0 + [1, 0, 0], $1) }.max() ?? 0, 0.3, "Without the bones it tears.")
        try assertMoved(torn.carryingFigures(), from: torn, by: matrix_identity_double4x4, "moved before")
    }

    /// Opening an older project shows what it showed before, at every frame of every clip, and writes the same bones into a file.
    func testNoFrameChangesAndTheSameSkeletonIsExported() throws {
        for file in try [write(figure(at: Transform(translation: [0.3, 0.2, 0], scale: SIMD3(repeating: 0.01))), .glb)] + Self.files {
            let name = file.lastPathComponent, empty = DocumentSnapshot.makeEmpty(name: "Old")
            let old = try run(ExchangeRegistry.read(XCTUnwrap(ExchangeFormat(rawValue: file.pathExtension)), from: file).appendCommand(to: empty), empty), now = old.carryingFigures()
            XCTAssertNotEqual(now, old, name)
            XCTAssertEqual(now.revision, old.revision, "The project does not count as edited.")
            for clip in old.clips.values {
                for frame in clip.startFrame...clip.endFrame {
                    let a = try points(old, frame, clip: clip.id), b = try points(now, frame, clip: clip.id)
                    XCTAssertEqual(Set(a.keys), Set(b.keys))
                    XCTAssertLessThan(a.flatMap { id, list in zip(list, b[id] ?? []).map { simd_distance($0, $1) } }.max() ?? .infinity, 1e-6, "\(name), \(clip.name) \(frame)")
                }
            }
            for format in [ExchangeFormat.glb, .fbx] {
                let rigs = try [old, now].map { scene in
                    try ExchangeRegistry.read(format, from: write(scene, format)).snapshot.skeletons.values.sorted { $0.name < $1.name }
                }
                XCTAssertEqual(rigs[0].map(\.name), rigs[1].map(\.name), name)
                for (a, b) in zip(rigs[0], rigs[1]) {
                    XCTAssertEqual(a.joints.map(\.name), b.joints.map(\.name), name)
                    for (one, other) in zip(a.joints, b.joints) {
                        for (x, y) in [(one.restLocalTransform.matrix, other.restLocalTransform.matrix), (one.inverseBindMatrix, other.inverseBindMatrix)] {
                            XCTAssertLessThan((0..<4).map { simd_reduce_max(simd_abs(x[$0] - y[$0])) }.max()!, 1e-5, "\(name), \(format.rawValue), \(one.name)")
                        }
                    }
                }
            }
        }
    }

    func testWhatIsNotClearlyOneFigureStaysAsItIs() throws {
        let alone = try figure(pieces: ["Body"]), both = try figure()
        XCTAssertEqual(alone.carryingFigures().skeletons.values.first?.carrier?.objectID, alone.objectOrder.first)
        // Two meshes that only share the bones, side by side in the scene, may be two things.
        XCTAssertEqual(both.carryingFigures(), both)
        XCTAssertNotEqual(both.carryingFigures(fromFile: true), both)

        var locked = alone, id = try XCTUnwrap(alone.objectOrder.first)
        locked.objects[id]?.locked = true
        XCTAssertEqual(locked.carryingFigures(), locked)

        // Keys that move the mesh itself, or a parent of it, already say where it goes.
        var keyed = alone
        let clip = try XCTUnwrap(keyed.clips.values.first)
        keyed.clips[clip.id]?.tracks.append(AnimationTrack(target: .objectTranslation(id), keyframes: [Keyframe(tick: 0, value: .vec3([1, 0, 0]))]))
        XCTAssertEqual(keyed.carryingFigures(), keyed)

        // Two copies on one skeleton are two figures.
        let twins = try run(.duplicateObjects(objectIDs: [id], linked: true, offset: [2, 0, 0]), alone)
        XCTAssertEqual(twins.carryingFigures(), twins)
        id = try XCTUnwrap(twins.objectOrder.last)
        XCTAssertNil(twins.carryingFigures().objects[id]?.parentID)
    }

    func testAChangedFileMeetsAFigureThatWasMoved() throws {
        let start = Transform(translation: [0.1, 0, 0])
        for (place, moves) in [(start, true), (Transform(translation: [0.1, 0.4, 0]), true), (Transform(translation: [0.1, 0.4, 0]), false)] {
            var scene = try stage(write(figure(at: start), .glb))
            let body = try object("Body", scene).id, spot = Transform(translation: [3, 0, 1], rotation: spots[1].rotation)
            if moves { scene = try run(.setTransform(objectID: body, transform: Transform.decompose(matrix: spot.matrix * scene.worldMatrix(objectID: body))), scene) }
            let file = try write(figure(at: place, length: 0.4, bend: 50), .glb), wanted = try stage(file)
            let replacement = try XCTUnwrap(SceneImportSettings().read(file).replacement(in: scene)), after = try run(replacement.command(), scene)
            XCTAssertEqual(after.skeletons.values.first?.carrier?.objectID, body)
            let change = try after.worldMatrix(objectID: body) * wanted.worldMatrix(objectID: object("Body", wanted).id).inverse
            if !moves { XCTAssertLessThan(simd_distance(change.transformPoint([1, 2, 3]), [1, 2, 3]), 1e-6) }
            for frame in [0, 24] {
                let a = try points(wanted, frame), b = try points(after, frame)
                for name in ["Body", "Arm"] {
                    let old = try XCTUnwrap(a[object(name, wanted).id]), new = try XCTUnwrap(b[object(name, after).id])
                    XCTAssertLessThan(zip(old, new).map { simd_distance(change.transformPoint($0), $1) }.max() ?? .infinity, 2e-5, "\(name) at \(frame), \(place.translation), \(moves)")
                }
            }
        }
    }
}
