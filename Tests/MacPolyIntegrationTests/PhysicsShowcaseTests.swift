import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import XCTest
import simd

/// Everything physics can do in one project: a stack that a keyed ram knocks over, a door on a motor, a chain, a flag,
/// a tablecloth and a soft ball. `MACPOLY_KEEP_PHYSICS=<file.macpoly>` keeps the project, to look at or to render.
final class PhysicsShowcaseTests: XCTestCase {
    private struct Stage {
        var doc = DocumentSnapshot.makeDefault()
        var ids = [String: ObjectID]()

        init() {
            for id in doc.objectOrder where doc.objects[id]?.kind.meshData != nil {
                doc.objects[id] = nil
                doc.objectOrder.removeAll { $0 == id }
                for key in doc.collections.keys { doc.collections[key]?.objectIDs.removeAll { $0 == id } }
            }
        }

        mutating func add(_ name: String, _ mesh: MeshHandle, _ physics: ObjectPhysics?, at place: SIMD3<Double>, turn: Quatd = .identity, color: SIMD4<Double>) {
            let material = MaterialResource(name: name, baseColorFactor: color, doubleSided: true)
            let mesh = physics?.isDeformable == true ? (try? mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh) ?? mesh : mesh
            doc.materials[material.id] = material
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: .init(translation: place, rotation: turn, scale: .one),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])), physics: physics)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            ids[name] = object.id
        }
    }

    private static let red = SIMD4(0.8, 0.12, 0.1, 1), blue = SIMD4(0.1, 0.3, 0.8, 1), wood = SIMD4(0.55, 0.3, 0.13, 1),
                       steel = SIMD4(0.5, 0.53, 0.58, 1), green = SIMD4(0.2, 0.7, 0.3, 1), cream = SIMD4(0.9, 0.82, 0.65, 1)
    private static let links = 8, lastFrame = 84

    private func stage() -> Stage {
        var s = Stage()
        s.add("Floor", .plane(width: 30, depth: 20, segX: 1, segZ: 1), nil, at: .zero, color: [0.35, 0.37, 0.4, 1])
        for i in 0..<6 {
            s.add("Box \(i)", .cube(size: .init(repeating: 0.5)), .init(shape: .box), at: [-5, 0.25 + 0.5 * Double(i), 0], color: i % 2 == 0 ? Self.wood : Self.cream)
        }
        s.add("Ram", .cube(size: [0.6, 0.6, 0.6]), .init(kind: .obstacle, shape: .box), at: [-8, 1.6, 0], color: Self.steel)
        s.add("Post", .cube(size: [0.15, 2.2, 0.15]), .init(kind: .obstacle, shape: .box), at: [-3, 1.1, 0], color: Self.steel)
        s.add("Door", .cube(size: [1, 2, 0.08]), .init(shape: .box, mass: 10), at: [-2.4, 1.1, 0], color: Self.blue)
        for i in 0..<Self.links {
            s.add("Link \(i)", .cube(size: [0.28, 0.1, 0.1]), .init(shape: .box, mass: 0.5), at: [0.15 + 0.3 * Double(i), 3.4, 0], color: Self.steel)
        }
        let flag = MeshHandle.plane(width: 1.8, depth: 1.2, segX: 15, segZ: 10)
        let pins = withExtendedLifetime(flag) { flag.vertices.filter { $0.position.x < -0.899 }.map(\.id) }
        s.add("Flag", flag, .init(kind: .cloth, mass: 0.3, fabric: .init(thickness: 0.01, airDrag: 1, pinnedVertexIDs: pins)),
              at: [4.5, 2.6, 0], turn: .init(axis: [1, 0, 0], angleDegrees: 90), color: Self.red)
        s.add("Pole", .cylinder(radius: 0.04, height: 3.4), .init(kind: .obstacle, shape: .cylinder), at: [3.54, 1.7, 0], color: Self.steel)
        s.add("Table", .cylinder(radius: 0.6, height: 1), .init(kind: .obstacle, shape: .cylinder), at: [-1, 0.5, 3], color: Self.wood)
        s.add("Tablecloth", .plane(width: 2, depth: 2, segX: 16, segZ: 16), .init(kind: .cloth, mass: 0.6), at: [-1, 1.2, 3], color: Self.cream)
        s.add("Jelly", .uvSphere(radius: 0.6, segments: 16, rings: 10), .init(kind: .soft, mass: 2, fabric: .init(stretch: 0.4, shear: 0.3)), at: [2.5, 2, 3], color: Self.green)

        let upright = Quatd(axis: [0, 0, 1], angleDegrees: 90)
        var joints = [PhysicsJoint(name: "Door Hinge", kind: .hinge, first: s.ids["Door"]!, second: s.ids["Post"]!, position: [-0.5, 0, 0], rotation: upright,
                                   lowerLimit: 0, upperLimit: 1.4, motorSpeed: 1, motorStrength: 200)]
        for i in 0..<Self.links {
            joints.append(PhysicsJoint(name: "Pin \(i)", kind: .ball, first: s.ids["Link \(i)"]!, second: i == 0 ? nil : s.ids["Link \(i - 1)"]!, position: [-0.15, 0, 0]))
        }
        s.doc.physics = ScenePhysics(world: .init(wind: [4, 0, 1.5], endFrame: Self.lastFrame), joints: joints)
        let ram = [(0, -8.0), (20, -8.0), (40, -5.4), (50, -8)].map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: .vec3([$0.1, 1.6, 0])) }
        let clip = AnimationClip(name: "Ram", endFrame: Self.lastFrame, tracks: [.init(target: .objectTranslation(s.ids["Ram"]!), keyframes: ram)])
        s.doc.clips[clip.id] = clip
        s.doc.renderSettings.activeClipID = clip.id
        for id in s.doc.objectOrder { if case .camera = s.doc.objects[id]!.kind { s.doc.objects[id]!.transform = CameraMath.cameraWorldTransform(eye: [0, 5, 14], target: [-0.6, 1.3, 0]) } }
        return s
    }

    func testStackDoorChainFlagTableclothAndSoftBallShareAProject() throws {
        let s = stage()
        XCTAssertEqual(PhysicsRun.problems(in: s.doc).map(\.message), [])
        XCTAssertEqual(PhysicsRun.status(of: s.doc), .neverRun)
        let bake = try PhysicsRun.bake(s.doc)
        let doc = try DocumentReducer.apply(command: .setPhysicsResult(bake), to: s.doc, selection: .init()).get().snapshot
        XCTAssertEqual(PhysicsRun.status(of: doc), .current)

        let url = ProcessInfo.processInfo.environment["MACPOLY_KEEP_PHYSICS"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { if ProcessInfo.processInfo.environment["MACPOLY_KEEP_PHYSICS"] == nil { try? FileManager.default.removeItem(at: url) } }
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("physics.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.15.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
        XCTAssertEqual(PhysicsRun.status(of: opened), .current)

        try checkMotion(opened, s, bake.clip.id)
        try checkExports(opened, s)
    }

    private func checkMotion(_ doc: DocumentSnapshot, _ s: Stage, _ clip: ClipID) throws {
        func world(_ frame: Int) throws -> [ObjectID: simd_double4x4] {
            try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: AnimationEvaluator.evaluate(snapshot: doc, clipID: clip, frame: frame))
        }
        func place(_ name: String, _ frame: Int, _ local: SIMD3<Double> = .zero) throws -> SIMD3<Double> {
            let p = try XCTUnwrap(world(frame)[s.ids[name]!]) * SIMD4(local, 1)
            return [p.x, p.y, p.z]
        }
        func points(_ name: String, _ frame: Int) throws -> [SIMD3<Double>] {
            let id = s.ids[name]!, matrix = try XCTUnwrap(world(frame)[id])
            return try XCTUnwrap(doc.meshMotion(for: id, clipID: clip)).positions(at: Double(frame)).map { let p = matrix * SIMD4($0, 1); return [p.x, p.y, p.z] }
        }

        // The stack stands until the ram comes, and then the upper boxes fall off it.
        for i in 0..<6 { XCTAssertLessThan(simd_distance(try place("Box \(i)", 20), [-5, 0.25 + 0.5 * Double(i), 0]), 0.01, "box \(i)") }
        XCTAssertLessThan(try place("Box 5", Self.lastFrame).y, 2)
        XCTAssertGreaterThan(try place("Box 3", Self.lastFrame).x, -4.8)
        for i in 0..<6 { XCTAssertGreaterThan(try place("Box \(i)", Self.lastFrame).y, 0.2, "box \(i) is above the floor") }

        // The motor turns the door to its limit about an edge that stays put.
        let door = try XCTUnwrap(world(Self.lastFrame)[s.ids["Door"]!]).columns.0
        XCTAssertEqual(abs(atan2(door.z, door.x)), 1.4, accuracy: 0.03)
        for frame in stride(from: 0, through: Self.lastFrame, by: 12) {
            XCTAssertLessThan(simd_distance(try place("Door", frame, [-0.5, 0, 0]), [-2.9, 1.1, 0]), 0.005)
            // Links stay joined while the chain swings.
            for i in 0..<Self.links {
                let end = i == 0 ? SIMD3<Double>(0, 3.4, 0) : try place("Link \(i - 1)", frame, [0.15, 0, 0])
                XCTAssertLessThan(simd_distance(try place("Link \(i)", frame, [-0.15, 0, 0]), end), 0.01, "link \(i) at \(frame)")
            }
        }
        XCTAssertLessThan(try place("Link \(Self.links - 1)", 20).y, 2.4)

        let flag = try points("Flag", Self.lastFrame), start = try points("Flag", 0)
        for (now, then) in zip(flag, start) where then.x < 3.601 { XCTAssertLessThan(simd_distance(now, then), 0.002) }
        XCTAssertGreaterThan(zip(flag, start).map { simd_distance($0, $1) }.max()!, 0.2)

        // The cloth lies on the table and hangs down its side, without entering it.
        let cloth = try points("Tablecloth", Self.lastFrame)
        let top = cloth.filter { simd_length(SIMD2($0.x + 1, $0.z - 3)) < 0.45 }.map(\.y).sorted()
        XCTAssertGreaterThan(top[0], 1.005)
        XCTAssertEqual(top[top.count / 2], 1.01, accuracy: 0.01, "The wind lifts a few folds, and the rest lies on the table.")
        XCTAssertLessThan(cloth.map(\.y).min()!, 0.7)
        XCTAssertFalse(cloth.contains { $0.y < 0.995 && $0.y > 0.005 && simd_length(SIMD2($0.x + 1, $0.z - 3)) < 0.55 })

        // The ball squashes when it lands and is round again at the end.
        func height(_ frame: Int) throws -> Double { let y = try points("Jelly", frame).map(\.y); return y.max()! - y.min()! }
        let heights = try (0...Self.lastFrame).map(height)
        XCTAssertLessThan(heights.min()!, 1.1)
        XCTAssertGreaterThan(heights[Self.lastFrame], heights.min()! + 0.04)
        XCTAssertGreaterThan(try points("Jelly", Self.lastFrame).map(\.y).min()!, 0)
    }

    private func checkExports(_ doc: DocumentSnapshot, _ s: Stage) throws {
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).data
        let back = try GLBImporter.importGLB(data: glb).snapshot
        let door = try XCTUnwrap(back.objects.values.first { $0.name == "Door" })
        XCTAssertTrue(back.clips.values.contains { $0.tracks.contains { $0.target == .objectRotation(door.id) } })
    }
}
