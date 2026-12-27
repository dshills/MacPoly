import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

final class FBXImportTests: XCTestCase {
    private typealias F = FBXFixture

    private func only(_ doc: DocumentSnapshot, _ name: String) throws -> SceneObject {
        try XCTUnwrap(doc.objects.values.first { $0.name == name }, "Missing \(name) in \(doc.objects.values.map(\.name))")
    }

    private func world(_ doc: DocumentSnapshot, _ name: String) throws -> [SIMD3<Double>] {
        let object = try only(doc, name), mesh = try XCTUnwrap(object.kind.meshData.flatMap { doc.meshes[$0.meshID] })
        return mesh.vertices.map { doc.worldMatrix(objectID: object.id).transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)) }
    }

    private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ accuracy: Double = 1e-9, line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), accuracy, "\(a) is not \(b)", line: line)
    }

    private func messages(_ result: ExchangeImportResult) -> String { result.report.warnings.map(\.message).joined(separator: "\n") }

    // MARK: - Files from MacPoly (IMP-03)

    private func reopened(_ doc: DocumentSnapshot, _ options: FBXImportOptions = .init()) throws -> ExchangeImportResult {
        let data = try FBXExporter(doc, options: .init()).scene.encoded()
        return try FBXImporter.importFBX(data: data, name: doc.name, options: options)
    }

    func testASurfaceFromAnotherProgramStaysEditable() throws {
        // An exact tube with a closed side, as modeling programs write it: eight points around and two along.
        let start = SurfaceSource(.sphere), ring = start.row(2, along: .v).map { start.points[$0] }
        var file = FBXFixture()
        file.add("Model", 1, "Fender", "NurbsSurface")
        var points = [Double]()
        for height in [0.0, 300] { for p in ring { points += [p.position.x * 100, height, p.position.z * 100, p.weight] } }
        func patch(_ id: Int64, _ values: [Double]) {
            file.add("Geometry", id, "Body", "NurbsSurface", [], [
                .init("NurbsSurfaceOrder", [.int(3), .int(2)]), .init("Dimensions", [.int(8), .int(2)]), .init("Step", [.int(6), .int(6)]),
                .init("Form", [.text("Closed"), .text("Open")]), .init("Points", [.reals(values)]),
                .init("KnotVectorU", [.reals(start.u.knots)]), .init("KnotVectorV", [.reals([0, 0, 1, 1])])])
        }
        patch(2, points)
        file.link(1, 0)
        file.link(2, 1)
        file.add("Model", 3, "Broken", "NurbsSurface")
        patch(4, Array(points.dropLast(4)))
        file.link(3, 0)
        file.link(4, 3)
        let result = try file.imported(), scene = result.snapshot
        let object = try XCTUnwrap(scene.objects.values.first { $0.name == "Fender" }), id = try XCTUnwrap(object.kind.meshData?.meshID)
        guard case .surface(let surface) = scene.geometrySources[id] else { return XCTFail("Not editable") }
        XCTAssertEqual([surface.u.count, surface.v.count, surface.u.wrap, surface.detail], [8, 2, 1, 6])
        let mesh = try XCTUnwrap(scene.meshes[id]), world = scene.worldMatrix(objectID: object.id)
        let places = mesh.vertices.map { v -> SIMD3<Double> in let p = world * SIMD4(v.position.x, v.position.y, v.position.z, 1); return SIMD3(p.x, p.y, p.z) }
        // The file counts in centimeters.
        for p in places { XCTAssertEqual(simd_length(SIMD2(p.x, p.z)), 1, accuracy: 1e-9) }
        XCTAssertEqual(places.map(\.y).max() ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(mesh.vertexCount - mesh.edgeCount + mesh.faceCount, 0, "Closed around, open at the ends")
        XCTAssertNoThrow(try surface.insertingRow(after: 3, along: .u))
        XCTAssertNil(scene.objects.values.first { $0.name == "Broken" }?.kind.meshData)
        XCTAssertTrue(messages(result).contains("Broken"))
    }

    func testFBXRejectsShapeOffsetsOnLiveSubdivision() throws {
        for panel in [AnimatedPanel.bend, .mix, .remote, .lift] {
            for mixed in [false, true] {
                try panel.checkBlocked(.fbx, panel.scene(mixed: mixed))
            }
        }
        let doc = try AnimatedPanel.lift.scene(mixed: true)
        let selected = SelectionState(selectedObjectIDs: [try XCTUnwrap(doc.objectOrder.last)])
        XCTAssertFalse(ExchangeRegistry.preflight(.fbx, snapshot: doc, selection: selected).isBlocked)
        for frame in 0...2 {
            let frozen = FBXExporter(doc, options: .init(frame: frame))
            XCTAssertFalse(frozen.report.isBlocked)
            let shape = try XCTUnwrap(frozen.scene.geometries.first { $0.name == "Panel" })
            XCTAssertTrue(shape.shapes.isEmpty)
            XCTAssertEqual(shape.points.count, 9)
            XCTAssertTrue(shape.points.allSatisfy { $0.y == Double(frame) / 2 })
        }
    }

    func testFBXSkinnedSubdivisionStillProjectsMotion() throws {
        var doc = try AnimatedPanel.lift.scene()
        let id = try XCTUnwrap(doc.objectOrder.first)
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(doc.meshes[data.meshID])
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        data.skinBinding = .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        func export(_ stack: [ModifierSpec]) -> FBXExporter {
            data.modifiers = stack
            doc.objects[id]?.kind = .mesh(data)
            return FBXExporter(doc, options: .init())
        }

        let sub = data.modifiers[0]
        let hidden = ModifierSpec(kind: sub.kind, hiddenIn: .finalRender)
        let zero = ModifierSpec(kind: .subdivide(levels: 0, viewportLevels: nil, preserveBoundaries: true))
        let array = ModifierSpec(kind: .array(count: 2, offset: [4, 0, 0], rotationDegrees: .zero, scale: .one))
        let hiddenArray = ModifierSpec(kind: array.kind, hiddenIn: .finalRender)
        let canvasOnly = ModifierSpec(kind: array.kind, hiddenIn: .canvas)

        // Only the first effective stage determines eligibility. Sample the entire render stack.
        let cases: [([ModifierSpec], Int)] = [
            ([sub], 9), ([hidden, sub], 9), ([zero, sub], 9), ([hiddenArray, sub], 9),
            ([hidden, zero, sub, array], 18)
        ]
        for (stack, count) in cases {
            let result = export(stack)
            XCTAssertFalse(result.report.isBlocked)
            XCTAssertTrue(result.report.losses.contains { $0.message == SmoothMotion.loss })
            let geometry = try XCTUnwrap(result.scene.geometries.first)
            XCTAssertTrue(geometry.clusters.isEmpty)
            XCTAssertEqual(geometry.points.count, count)
            XCTAssertEqual(geometry.shapes.count, 2)
            for (i, shape) in geometry.shapes.enumerated() {
                XCTAssertEqual(shape.deltas, Array(repeating: [0, Double(i + 1) / 2, 0], count: count))
            }
        }

        // Without render subdivision, retain the skin and original editable lift.
        for stack in [[hidden], [zero], [hidden, zero]] {
            let result = export(stack)
            XCTAssertFalse(result.report.isBlocked)
            XCTAssertFalse(result.report.losses.contains { $0.message == SmoothMotion.loss })
            let geometry = try XCTUnwrap(result.scene.geometries.first)
            XCTAssertFalse(geometry.clusters.isEmpty)
            XCTAssertEqual(geometry.points.count, 4)
            XCTAssertEqual(geometry.shapes.map(\.name), ["Lift"])
        }

        for stack in [[array, sub], [hidden, array, sub], [zero, canvasOnly, sub]] {
            let result = export(stack)
            XCTAssertTrue(result.report.isBlocked)
            XCTAssertFalse(result.report.losses.contains { $0.message == SmoothMotion.loss })
        }
    }

    func testFBXInactiveSubdivisionKeepsEditableShapes() throws {
        var doc = try AnimatedPanel.lift.scene()
        let id = try XCTUnwrap(doc.objectOrder.first)
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        var disabled = data.modifiers[0], hidden = disabled
        disabled.enabled = false
        hidden.hiddenIn = .finalRender
        let zero = ModifierSpec(kind: .subdivide(levels: 0, viewportLevels: nil, preserveBoundaries: true))
        for stack in [[], [disabled], [hidden], [zero]] {
            data.modifiers = stack
            doc.objects[id]?.kind = .mesh(data)
            let export = FBXExporter(doc, options: .init())
            XCTAssertFalse(export.report.isBlocked)
            let shape = try XCTUnwrap(export.scene.geometries.first?.shapes.first)
            XCTAssertEqual(shape.deltas, Array(repeating: [0, 1, 0], count: 4))
        }
        data.modifiers = [ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 0, preserveBoundaries: true))]
        data.shapeKeys = []
        doc.clips = [:]
        doc.renderSettings.activeClipID = nil
        doc.objects[id]?.kind = .mesh(data)
        let still = FBXExporter(doc, options: .init())
        XCTAssertFalse(still.report.isBlocked)
        XCTAssertEqual(still.scene.geometries.first?.points.count, 9)
    }

    func testReopenedRigMatchesAtEveryFrame() throws {
        let arm = GameAssetFixtures.arm(), result = try reopened(arm.doc), doc = result.snapshot
        XCTAssertEqual(messages(result), "")
        XCTAssertEqual(doc.objectOrder.compactMap { doc.objects[$0]?.name }, ["Arm"])
        let skeleton = try XCTUnwrap(doc.skeletons.values.first)
        XCTAssertEqual(doc.skeletons.count, 1)
        XCTAssertEqual(skeleton.name, "ArmRig")
        XCTAssertEqual(skeleton.joints.map(\.name), ["Upper", "Lower", "End"])
        XCTAssertEqual(skeleton.joints.map { j in skeleton.joints.first { $0.id == j.parentJointID }?.name }, [nil, "Upper", "Lower"])
        for (a, b) in zip(skeleton.joints, arm.skeleton.joints) {
            XCTAssertEqual(a.boneLength, b.boneLength, accuracy: 1e-9)
            XCTAssertLessThan(a.inverseBindMatrix.distance(to: b.inverseBindMatrix), 1e-9)
        }
        XCTAssertEqual(doc.objects.values.first?.kind.meshData?.shapeKeys.map(\.name), ["Flex"])
        try compare(arm.doc, doc)
    }

    func testReopenedMotionKeepsHierarchyAndClips() throws {
        let source = GameAssetFixtures.motion(), result = try reopened(source), doc = result.snapshot
        XCTAssertEqual(messages(result), "")
        XCTAssertEqual(Set(doc.objects.values.map(\.name)), ["Boom", "Cart", "Wheel"])
        XCTAssertEqual(try only(doc, "Wheel").parentID, try only(doc, "Cart").id)
        XCTAssertEqual(doc.skeletons.values.map(\.name), ["Crane"])
        XCTAssertEqual(doc.clips[try XCTUnwrap(doc.renderSettings.activeClipID)]?.name, "Drive")
        try compare(source, doc)
        // A straight move over the whole clip needs only its two ends.
        let cart = try only(doc, "Cart").id
        let clip = try XCTUnwrap(doc.clips.values.first { $0.name == "Drive" })
        XCTAssertEqual(clip.tracks.first { $0.target == .objectTranslation(cart) }?.keyframes.count, 2)
    }

    /// Vertex by vertex, in the order in which the exporter wrote them.
    private func compare(_ source: DocumentSnapshot, _ copy: DocumentSnapshot, line: UInt = #line) throws {
        XCTAssertEqual(Set(source.clips.values.map(\.name)), Set(copy.clips.values.map(\.name)), line: line)
        for clip in source.clips.values {
            let other = try XCTUnwrap(copy.clips.values.first { $0.name == clip.name })
            XCTAssertEqual(other.fps, clip.fps, line: line)
            XCTAssertEqual(other.endFrame - other.startFrame, clip.endFrame - clip.startFrame, line: line)
            for frame in clip.startFrame...clip.endFrame {
                let a = try F.points(source, clip: clip.id, frame: frame, exported: true), b = try F.points(copy, clip: other.id, frame: frame - clip.startFrame + other.startFrame)
                XCTAssertEqual(Set(a.keys), Set(b.keys), line: line)
                for (name, points) in a { XCTAssertLessThan(F.distance(points, b[name] ?? []), 1e-5, "\(name) at \(frame) of \(clip.name)", line: line) }
            }
        }
    }

    func testReopenedPropAndMaterials() throws {
        let (prop, _) = GameAssetFixtures.prop()
        for convention in GameAssetConvention.supported(by: .fbx) {
            let data = try FBXExporter(prop, options: .init(convention: convention)).scene.encoded()
            let result = try FBXImporter.importFBX(data: data, name: "Prop")
            XCTAssertEqual(result.snapshot.objects.values.map(\.name), ["Crate"], convention.rawValue)
            XCTAssertTrue(messages(result).contains("collision meshes were left out"))
            XCTAssertLessThan(F.distance(try XCTUnwrap(F.corners(prop, clip: nil, frame: 0)["Crate"]),
                                         try XCTUnwrap(F.corners(result.snapshot, clip: nil, frame: 0)["Crate"])), 1e-5)
        }
        let source = try GameAssetFixtures.materials(), result = try reopened(source), doc = result.snapshot
        XCTAssertEqual(messages(result), "")
        let slots = try XCTUnwrap(only(doc, "Corner").kind.meshData).materialSlots.map { $0.flatMap { doc.materials[$0] } }
        XCTAssertEqual(slots.map { $0?.name }, ["Orange", "Checks"])
        let orange = try XCTUnwrap(slots[0])
        XCTAssertLessThan(simd_distance(orange.baseColorFactor, [0.8, 0.4, 0.1, 1]), 1e-9)
        XCTAssertEqual(orange.metallicFactor, 0.25, accuracy: 1e-9)
        XCTAssertEqual(orange.roughnessFactor, 0.4, accuracy: 1e-9)
        let image = try XCTUnwrap(slots[1]?.baseColorTexture.flatMap { doc.images[$0.imageID] })
        XCTAssertEqual(image.encodedBytes, source.images.values.first?.encodedBytes)
        let mesh = try XCTUnwrap(doc.meshes.values.first), original = try XCTUnwrap(source.meshes.values.first)
        XCTAssertEqual(mesh.uvLayers.map(\.name), original.uvLayers.map(\.name))
        let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: mesh.uvLayers[0].id))
        XCTAssertEqual(uv.map(\.y).min() ?? -1, 0, accuracy: 1e-6)
        XCTAssertEqual(uv.map(\.y).max() ?? -1, 0.5, accuracy: 1e-6)
    }

    // MARK: - Files from Blender (IMP-04)

    func testBlenderFilesMatchAtSeveralFrames() throws {
        typealias Frames = [String: [String: [[Double]]]]
        struct Expected: Decodable { let objects: Frames, rig: [String: Frames] }
        let expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: F.folder.appendingPathComponent("expected.json")))
        func check(_ doc: DocumentSnapshot, _ clip: AnimationClip, _ frames: Frames) throws {
            XCTAssertEqual(frames.count, 5)
            for (frame, meshes) in frames {
                // Blender starts scene takes at their own frame and action takes at zero.
                let seen = try F.points(doc, clip: clip.id, frame: clip.startFrame + XCTUnwrap(Int(frame)) - 1)
                for (name, points) in meshes {
                    XCTAssertLessThan(F.distance(points.map { [$0[0], $0[1], $0[2]] }, seen[name] ?? []), 2e-5, "\(name) at \(frame) of \(clip.name)")
                }
            }
        }
        let objects = try ExchangeRegistry.read(.fbx, from: F.folder.appendingPathComponent("objects.fbx")), doc = objects.snapshot
        XCTAssertEqual(messages(objects), "")
        XCTAssertEqual(try only(doc, "Tip").parentID, try only(doc, "Arm").id)
        XCTAssertEqual(try only(doc, "Arm").parentID, try only(doc, "Base").id)
        let base = try only(doc, "Base")
        // Blender's hidden factor of a hundred does not reach the user.
        XCTAssertLessThan(simd_reduce_max(abs(base.transform.scale)), 2.001)
        XCTAssertEqual(doc.clips.count, 1)
        XCTAssertEqual(doc.clips.values.first?.fps, 25)
        try check(doc, XCTUnwrap(doc.clips.values.first), expected.objects)
        let mesh = try XCTUnwrap(base.kind.meshData.flatMap { doc.meshes[$0.meshID] })
        XCTAssertEqual(mesh.uvLayers.map(\.name), ["First", "Second"])
        XCTAssertEqual(mesh.colorLayers.map(\.name), ["Tint"])
        let materials = base.kind.meshData?.materialSlots.compactMap { $0.flatMap { doc.materials[$0] } } ?? []
        XCTAssertEqual(materials.map(\.name), ["Red", "Steel"])
        XCTAssertEqual(materials.map(\.roughnessFactor), [0.3, 0.6], accuracy: 1e-5)
        XCTAssertEqual(materials.map(\.metallicFactor), [0, 1], accuracy: 1e-5)

        let rig = try ExchangeRegistry.read(.fbx, from: F.folder.appendingPathComponent("rig.fbx"))
        XCTAssertEqual(messages(rig), "")
        let skeleton = try XCTUnwrap(rig.snapshot.skeletons.values.first)
        XCTAssertEqual(skeleton.name, "Crane")
        XCTAssertEqual(skeleton.joints.map(\.name), ["Lower", "Middle", "Upper"])
        XCTAssertEqual(try only(rig.snapshot, "Boom").kind.meshData?.shapeKeys.map(\.name), ["Bulge", "Lean"])
        XCTAssertEqual(rig.snapshot.clips.count, 2, "\(rig.snapshot.clips.values.map(\.name))")
        for (name, frames) in expected.rig {
            try check(rig.snapshot, XCTUnwrap(rig.snapshot.clips.values.first { $0.name.contains(name) }), frames)
        }
    }

    // MARK: - Axes, units and pivots (IMP-01)

    private func simple(_ properties: [FBXNode] = [], settings: [FBXNode] = []) -> FBXFixture {
        var file = FBXFixture(settings: settings)
        file.add("Model", 10, "Thing", "Mesh", properties)
        file.addMesh(20)
        file.link(10, 0)
        file.link(20, 10)
        return file
    }

    func testAxesUnitsAndMirroring() throws {
        // Blender's usual Z up, measured in metres.
        let upright = [F.property("UpAxis", Int32(2)), F.property("UpAxisSign", Int32(1)), F.property("FrontAxis", Int32(1)), F.property("FrontAxisSign", Int32(-1)),
                       F.property("CoordAxis", Int32(0)), F.property("CoordAxisSign", Int32(1)), F.property("UnitScaleFactor", 100.0)]
        var points = try world(simple([F.property("Lcl Translation", [1, 2, 3])], settings: upright).imported().snapshot, "Thing")
        near(points[0], [1, 3, -2])
        near(points[1], [101, 3, -2])
        near(points[2], [1, 3, -202])
        near(points[3], [1, 303, -2])
        // Every signed axis set gives the same volume, facing outwards.
        for up in 0..<3 {
            for front in 0..<3 where front != up {
                for signs in 0..<8 {
                    func sign(_ bit: Int) -> Int32 { signs >> bit & 1 == 0 ? 1 : -1 }
                    let settings = [F.property("UpAxis", Int32(up)), F.property("UpAxisSign", sign(0)), F.property("FrontAxis", Int32(front)),
                                    F.property("FrontAxisSign", sign(1)), F.property("CoordAxis", Int32(3 - up - front)), F.property("CoordAxisSign", sign(2))]
                    let doc = try simple([F.property("Lcl Rotation", [30, 40, 50]), F.property("Lcl Translation", [100, 200, 300])], settings: settings).imported().snapshot
                    points = try world(doc, "Thing")
                    let m = FBXTransform.matrix([30, 40, 50], order: 0)
                    func expected(_ p: SIMD3<Double>) -> SIMD3<Double> {
                        let q = (m * p + [100, 200, 300]) / 100
                        return [Double(sign(2)) * q[3 - up - front], Double(sign(0)) * q[up], Double(sign(1)) * q[front]]
                    }
                    for (point, corner) in zip(points, F.corner) { near(point, expected(corner)) }
                    let mesh = try XCTUnwrap(doc.meshes.values.first)
                    XCTAssertGreaterThan(try volume(mesh), 0, "Inside out for \(up) \(front) \(signs)")
                }
            }
        }
        XCTAssertThrowsError(try simple(settings: [F.property("UpAxis", Int32(0))]).imported())
        XCTAssertThrowsError(try simple(settings: [F.property("UpAxis", Int32(7))]).imported())
        XCTAssertThrowsError(try simple(settings: [F.property("UnitScaleFactor", 0.0)]).imported())
    }

    private func volume(_ mesh: MeshHandle) throws -> Double {
        let display = try mesh.triangulateDisplay().get().displayMesh
        return withExtendedLifetime(display) {
            let p = display.indices.map { i -> SIMD3<Double> in
                let v = display.vertices[Int(i)].position
                return [Double(v.x), Double(v.y), Double(v.z)]
            }
            return stride(from: 0, to: p.count, by: 3).reduce(0) { $0 + simd_dot(p[$1], simd_cross(p[$1 + 1], p[$1 + 2])) / 6 }
        }
    }

    func testPivotsOffsetsAndRotationOrders() throws {
        // Turning a quarter about a pivot moves everything except the pivot.
        var points = try world(simple([F.property("RotationPivot", [100, 0, 0]), F.property("Lcl Rotation", [0, 0, 90])]).imported().snapshot, "Thing")
        near(points[1], [1, 0, 0])
        near(points[0], [1, -1, 0])
        points = try world(simple([F.property("ScalingPivot", [0, 200, 0]), F.property("Lcl Scaling", [1, 3, 1])]).imported().snapshot, "Thing")
        near(points[2], [0, 2, 0])
        near(points[0], [0, -4, 0])
        points = try world(simple([F.property("RotationOffset", [10, 20, 30]), F.property("ScalingOffset", [1, 2, 3])]).imported().snapshot, "Thing")
        near(points[0], [0.11, 0.22, 0.33])
        // Pre-rotation comes before the animated rotation, and post-rotation is undone after it.
        points = try world(simple([F.property("PreRotation", [90, 0, 0]), F.property("Lcl Rotation", [0, 0, 90])]).imported().snapshot, "Thing")
        near(points[1], [0, 0, 1])
        points = try world(simple([F.property("PostRotation", [0, 0, 90])]).imported().snapshot, "Thing")
        near(points[1], [0, -1, 0])
        // Without active rotation only the plain angles count.
        points = try world(simple([F.property("RotationActive", Int32(0)), F.property("PreRotation", [90, 0, 0])]).imported().snapshot, "Thing")
        near(points[1], [1, 0, 0])
        near(points[2], [0, 2, 0])

        func turn(_ axis: SIMD3<Double>, _ degrees: Double) -> simd_quatd { simd_quatd(angle: degrees * .pi / 180, axis: axis) }
        let x = turn([1, 0, 0], 20), y = turn([0, 1, 0], 50), z = turn([0, 0, 1], 110)
        for (order, expected) in [z * y * x, y * z * x, x * z * y, z * x * y, y * x * z, x * y * z].enumerated() {
            let doc = try simple([F.property("RotationOrder", Int32(order)), F.property("Lcl Rotation", [20, 50, 110])]).imported().snapshot
            for (point, corner) in zip(try world(doc, "Thing"), F.corner) { near(point, expected.act(corner) / 100) }
        }
    }

    func testGeometricTransformMovesOnlyTheMesh() throws {
        var file = simple([F.property("GeometricTranslation", [0, 50, 0]), F.property("GeometricRotation", [0, 0, 90]), F.property("GeometricScaling", [2, 1, 1]),
                           F.property("Lcl Translation", [100, 0, 0])])
        file.add("Model", 11, "Child", "Null", [F.property("Lcl Translation", [0, 0, 100])])
        file.link(11, 10)
        let doc = try file.imported().snapshot
        near(try world(doc, "Thing")[1], [1, 2.5, 0])
        let child = try only(doc, "Child")
        near(doc.worldMatrix(objectID: child.id).transformPoint(.zero), [1, 0, 1])
    }

    func testScaleInheritance() throws {
        for kind in [Int32(0), 1, 2] {
            var file = FBXFixture()
            file.add("Model", 1, "Parent", "Null", [F.property("Lcl Scaling", [2, 1, 1])])
            file.add("Model", 10, "Thing", "Mesh", [F.property("InheritType", kind), F.property("Lcl Rotation", [0, 90, 0])])
            file.addMesh(20)
            for (a, b) in [(1, 0), (10, 1), (20, 10)] as [(Int64, Int64)] { file.link(a, b) }
            let points = try world(file.imported().snapshot, "Thing")
            // The child's X axis points along the parent's Z axis, and its Z along the parent's X.
            let x = points[1] - points[0], z = points[3] - points[0]
            switch kind {
            case 1: near(x, [0, 0, -1]); near(z, [6, 0, 0])
            case 0: near(x, [0, 0, -2]); near(z, [3, 0, 0])
            default: near(x, [0, 0, -1]); near(z, [3, 0, 0])
            }
        }
    }

    // MARK: - Meshes (IMP-01)

    func testPolygonsAndEveryMappingMode() throws {
        let square: [SIMD3<Double>] = [[0, 0, 0], [100, 0, 0], [100, 100, 0], [0, 100, 0], [200, 50, 0]]
        let faces = [[0, 1, 2, 3], [1, 4, 2]]
        let uv: [Double] = [0, 0, 1, 0, 1, 1, 0, 1, 0.5, 0.5]
        func file(_ layers: [FBXNode]) -> FBXFixture {
            var file = FBXFixture()
            file.add("Model", 10, "Thing", "Mesh")
            file.addMesh(20, points: square, polygons: faces, layers: layers)
            file.link(10, 0)
            file.link(20, 10)
            return file
        }
        func corners(_ layer: FBXNode) throws -> [SIMD2<Float>] {
            let result = try file([layer]).imported(), mesh = try XCTUnwrap(result.snapshot.meshes.values.first)
            XCTAssertEqual(mesh.faceCount, 2)
            XCTAssertEqual(mesh.cornerCount, 7)
            XCTAssertEqual(mesh.uvLayers.map(\.name), ["Map"])
            return try XCTUnwrap(mesh.uvCoordinates(layerID: mesh.uvLayers[0].id))
        }
        let points: [SIMD2<Float>] = [[0, 1], [1, 1], [1, 0], [0, 0], [0.5, 0.5]], order = [0, 1, 2, 3, 1, 4, 2]
        XCTAssertEqual(try corners(F.layer("LayerElementUV", name: "Map", "ByVertice", "Direct", [.init("UV", [.reals(uv)])])), order.map { points[$0] })
        XCTAssertEqual(try corners(F.layer("LayerElementUV", name: "Map", "ByPolygonVertex", "IndexToDirect",
                                           [.init("UV", [.reals(uv)]), .init("UVIndex", [.ints(order)])])), order.map { points[$0] })
        XCTAssertEqual(try corners(F.layer("LayerElementUV", name: "Map", "ByPolygonVertex", "Direct",
                                           [.init("UV", [.reals(order.flatMap { [uv[$0 * 2], uv[$0 * 2 + 1]] })])])), order.map { points[$0] })
        XCTAssertEqual(try corners(F.layer("LayerElementUV", name: "Map", "ByVertice", "IndexToDirect",
                                           [.init("UV", [.reals(uv)]), .init("UVIndex", [.ints([4, 3, 2, 1, 0])])])), order.map { points[4 - $0] })
        XCTAssertEqual(try corners(F.layer("LayerElementUV", name: "Map", "ByPolygon", "Direct", [.init("UV", [.reals(uv)])])), [0, 0, 0, 0, 1, 1, 1].map { points[$0] })
        XCTAssertEqual(try corners(F.layer("LayerElementUV", name: "Map", "AllSame", "IndexToDirect",
                                           [.init("UV", [.reals(uv)]), .init("UVIndex", [.ints([2])])])), order.map { _ in points[2] })

        // Normals, colors and materials together.
        var full = file([
            F.layer("LayerElementNormal", "ByPolygon", "Direct", [.init("Normals", [.reals([0, 0, 1, 0, 0.6, 0.8])])]),
            F.layer("LayerElementColor", name: "Paint", "ByVertice", "IndexToDirect", [.init("Colors", [.reals([1, 0, 0, 1, 0, 1, 0, 0.5])]), .init("ColorIndex", [.ints([0, 1, 0, 1, 1])])]),
            F.layer("LayerElementMaterial", "ByPolygon", "IndexToDirect", [.init("Materials", [.ints([1, 0])])])])
        full.add("Material", 30, "One", "", [F.property("DiffuseColor", [1, 0, 0]), F.property("DiffuseFactor", 0.5)])
        full.add("Material", 31, "Two", "", [F.property("TransparencyFactor", 0.25), F.property("EmissiveColor", [0, 2, 0])])
        full.link(30, 10)
        full.link(31, 10)
        let doc = try full.imported().snapshot, mesh = try XCTUnwrap(doc.meshes.values.first)
        XCTAssertEqual(try XCTUnwrap(mesh.cornerColors(layerID: mesh.colorLayers[0].id)), [0, 1, 0, 1, 1, 1, 0].map { $0 == 0 ? [1, 0, 0, 1] : [0, 1, 0, 0.5] })
        XCTAssertEqual(mesh.colorLayers.map(\.name), ["Paint"])
        let slots = try XCTUnwrap(only(doc, "Thing").kind.meshData).materialSlots.map { $0.flatMap { doc.materials[$0] } }
        XCTAssertEqual(slots.map { $0?.name }, ["One", "Two"])
        XCTAssertEqual(slots[0]?.baseColorFactor, [0.5, 0, 0, 1])
        XCTAssertEqual(slots[1]?.baseColorFactor.w ?? 0, 0.75, accuracy: 1e-12)
        XCTAssertEqual(slots[1]?.emissiveFactor, [0, 2, 0])
        let display = try mesh.triangulateDisplay().get().displayMesh
        withExtendedLifetime(display) {
            XCTAssertEqual(Set(display.submeshes.filter { $0.indexCount > 0 }.map { Int($0.materialSlot) }), [0, 1])
            XCTAssertTrue(display.vertices.contains { abs($0.normal.y - 0.6) < 1e-5 }, "Custom normals survive.")
        }
        // A table that is too short is an error, never a guess.
        XCTAssertThrowsError(try file([F.layer("LayerElementUV", name: "Map", "ByPolygonVertex", "IndexToDirect", [.init("UV", [.reals(uv)]), .init("UVIndex", [.ints([0, 1])])])]).imported())
        XCTAssertThrowsError(try file([F.layer("LayerElementUV", name: "Map", "ByVertice", "IndexToDirect", [.init("UV", [.reals(uv)]), .init("UVIndex", [.ints([0, 1, 2, 3, 99])])])]).imported())
    }

    func testMeshesTheKernelRefusesAreRepairedAndReported() throws {
        // Three faces on one edge, a face without area, a repeated face and a loose edge.
        let points: [SIMD3<Double>] = [[0, 0, 0], [100, 0, 0], [0, 100, 0], [0, -100, 0], [0, 0, 100], [200, 0, 0]]
        var file = FBXFixture()
        file.add("Model", 10, "Fin", "Mesh")
        file.addMesh(20, "Fin", points: points, polygons: [[0, 1, 2], [1, 0, 3], [0, 1, 4], [0, 1, 5], [0, 1, 2], [2, 3]])
        file.link(10, 0)
        file.link(20, 10)
        let result = try file.imported(), mesh = try XCTUnwrap(result.snapshot.meshes.values.first)
        XCTAssertEqual(mesh.faceCount, 4)
        let text = messages(result)
        XCTAssertTrue(text.contains("faces without any area"), text)
        XCTAssertTrue(text.contains("vertices were doubled"), text)
        XCTAssertTrue(text.contains("loose edges"), text)
    }

    // MARK: - Skeletons and shapes (IMP-02)

    /// A bone that moved after binding, below a scaled parent, with a mesh bound elsewhere.
    private func skinned(weights: [[(Int, Double)]] = [[(0, 1), (1, 1), (2, 0.5), (3, 1)], [(2, 0.5)]], boneCount: Int = 2) -> (FBXFixture, [simd_double4x4], simd_double4x4) {
        var file = FBXFixture()
        file.add("Model", 1, "Rig", "Null", [F.property("Lcl Scaling", [2, 2, 2])])
        file.link(1, 0)
        file.add("Model", 10, "Skin", "Mesh", [F.property("Lcl Translation", [5, 6, 7])])
        file.addMesh(20)
        file.link(10, 0)
        file.link(20, 10)
        file.add("Deformer", 30, "Skin", "Skin")
        file.link(30, 20)
        var expected = [simd_double4x4]()
        let bindMesh = simd_double4x4(translation: [10, 0, 0])
        var parent: Int64 = 1, above = simd_double4x4(diagonal: [2, 2, 2, 1])
        for bone in 0..<boneCount {
            let id = Int64(100 + bone)
            file.add("Model", id, "Bone\(bone)", "LimbNode", [F.property("Lcl Translation", [0, 25, 0]), F.property("Lcl Rotation", [0, 0, 15]), F.property("PreRotation", [10, 0, 0])])
            file.link(id, parent)
            parent = id
            let local = simd_double4x4(translation: [0, 25, 0]) * simd_double4x4(FBXTransform.matrix([10, 0, 0], order: 0) * FBXTransform.matrix([0, 0, 15], order: 0))
            above = above * local
            let link = simd_double4x4(translation: [0, 40 * Double(bone), 0]) * simd_double4x4(diagonal: [2, 2, 2, 1])
            expected.append(above * link.inverse * bindMesh)
            let pairs = weights.indices.contains(bone) ? weights[bone] : []
            file.add("Deformer", id + 100, "Bone\(bone)", "Cluster", [], [
                .init("Indexes", [.ints(pairs.map(\.0))]), .init("Weights", [.reals(pairs.map(\.1))]),
                .init("Transform", [F.matrix(link.inverse * bindMesh)]), .init("TransformLink", [F.matrix(link)])])
            file.link(id + 100, 30)
            file.link(id, id + 100)
        }
        return (file, expected, bindMesh)
    }

    func testBindPoseDiffersFromTheCurrentPose() throws {
        let (file, bones, _) = skinned(), result = try file.imported(), doc = result.snapshot
        let points = try XCTUnwrap(F.points(doc, clip: nil, frame: 0)["Skin"])
        for (i, corner) in F.corner.enumerated() {
            let a = bones[0].transformPoint(corner), b = bones[1].transformPoint(corner)
            near(points[i], (i == 2 ? (a + b) / 2 : a) / 100, 1e-5)
        }
        let skeleton = try XCTUnwrap(doc.skeletons.values.first)
        XCTAssertEqual(skeleton.name, "Rig")
        XCTAssertEqual(skeleton.joints.map(\.name), ["Bone0", "Bone1"])
        XCTAssertEqual(doc.objects.values.map(\.name), ["Skin"], "The holder of the bones is the skeleton itself.")
        XCTAssertEqual(messages(result), "")
    }

    func testManyWeightsAndLooseVertices() throws {
        let (file, _, _) = skinned(weights: [[(0, 0.1)], [(0, 0.3)], [(0, 0.2)], [(0, 0.05)], [(0, 0.25)], [(0, 0.1), (1, 3)]], boneCount: 6)
        let result = try file.imported(), doc = result.snapshot
        let mesh = try XCTUnwrap(doc.meshes.values.first), skin = try XCTUnwrap(only(doc, "Skin").kind.meshData?.skinBinding)
        let first = try XCTUnwrap(skin.vertexWeights[mesh.vertices[0].id])
        let pairs = Dictionary(uniqueKeysWithValues: first.shares.map { (Int($0.bone), $0.share) })
        XCTAssertEqual(first.jointIndices, [1, 4, 2, 0], "The strongest come first.")
        XCTAssertEqual(pairs.count, 6, "Up to eight are kept.")
        XCTAssertEqual(pairs[1] ?? 0, 0.3, accuracy: 1e-6)
        XCTAssertEqual(pairs.values.reduce(0, +), 1, accuracy: 1e-6)
        XCTAssertEqual(skin.vertexWeights[mesh.vertices[1].id]?.weights, [1, 0, 0, 0])
        XCTAssertFalse(messages(result).contains("strongest were kept"))
        XCTAssertTrue(messages(result).contains("2 vertices of ‘Skin’ had no bone"))
        XCTAssertTrue(skin.weightReport(mesh: mesh, skeleton: try XCTUnwrap(doc.skeletons.values.first)).isValid)

        // Ten bones on one point. The eight strongest stay, and the import says so.
        let (many, _, _) = skinned(weights: [[(0, 0.05), (1, 1), (2, 1), (3, 1)]] + [0.3, 0.1, 0.2, 0.1, 0.05, 0.04, 0.06, 0.07, 0.03].map { [(0, $0)] }, boneCount: 10)
        let ten = try many.imported(), tenMesh = try XCTUnwrap(ten.snapshot.meshes.values.first)
        let kept = try XCTUnwrap(only(ten.snapshot, "Skin").kind.meshData?.skinBinding?.vertexWeights[tenMesh.vertices[0].id])
        XCTAssertEqual(Set(kept.shares.map { Int($0.bone) }), [0, 1, 2, 3, 4, 5, 7, 8])
        XCTAssertEqual(kept.weights.x, 0.3 / 0.93, accuracy: 1e-6)
        XCTAssertTrue(messages(ten).contains("1 vertices of ‘Skin’ followed more than eight bones. The eight strongest were kept."), messages(ten))
    }

    func testSparseShapeKeysAndTheirAnimation() throws {
        var file = simple([F.property("Lcl Rotation", [0, 0, 90])])
        file.add("Deformer", 40, "Morph", "BlendShape")
        file.add("Deformer", 41, "Grow", "BlendShapeChannel", [F.property("DeformPercent", 25.0)], [.init("FullWeights", [.reals([50, 100])])])
        file.add("Geometry", 42, "Half", "Shape", [], [.init("Indexes", [.ints([1])]), .init("Vertices", [.reals([1, 1, 1])])])
        file.add("Geometry", 43, "Grow", "Shape", [], [.init("Indexes", [.ints([1, 3])]), .init("Vertices", [.reals([100, 0, 0, 0, 0, -100])])])
        for (a, b) in [(40, 20), (41, 40), (42, 41), (43, 41)] as [(Int64, Int64)] { file.link(a, b) }
        file.addTake(50, "Pulse", stop: F.second)
        file.add("AnimationCurveNode", 60, "DeformPercent", "")
        file.addCurve(61, times: [0, F.second], values: [0, 150])
        file.link(60, 51)
        file.link(60, 41, "DeformPercent")
        file.link(61, 60, "d|DeformPercent")
        let result = try file.imported()
        let doc = result.snapshot
        var still = doc
        still.renderSettings.activeClipID = nil
        let key = try XCTUnwrap(only(doc, "Thing").kind.meshData?.shapeKeys.first)
        XCTAssertEqual(key.name, "Grow")
        XCTAssertEqual(key.weight, 0.25)
        XCTAssertEqual(key.vertexDeltas.count, 2)
        near(try XCTUnwrap(F.points(still, clip: nil, frame: 0)["Thing"])[1], [0, 1.25, 0], 1e-6)
        let clip = try XCTUnwrap(doc.clips.values.first)
        near(try XCTUnwrap(F.points(doc, clip: clip.id, frame: 10)["Thing"])[3], [0, 0, 2.5], 1e-6)
        near(try XCTUnwrap(F.points(doc, clip: clip.id, frame: 30)["Thing"])[3], [0, 0, 1.5], 1e-6)
        XCTAssertEqual(key.range, 0...1.5)
        XCTAssertTrue(messages(result).contains("in-between shapes"))
        XCTAssertFalse(messages(result).contains("percent"))
        file.objects.removeAll { $0.properties.first?.integer == 43 }
        file.add("Geometry", 43, "Grow", "Shape", [], [.init("Indexes", [.ints([99])]), .init("Vertices", [.reals([1, 1, 1])])])
        XCTAssertThrowsError(try file.imported(), "A shape that points past the mesh.")
    }

    // MARK: - Animation (IMP-02)

    private func turning(_ values: [Double], times: [Int64], settings: [FBXNode] = [F.property("TimeMode", Int32(6))], flags: [Int] = [4], data: [Double] = [0, 0, 0, 0],
                         runs: [Int]? = nil, property: String = "Lcl Rotation", stop: Int64 = F.second) -> FBXFixture {
        var file = simple(settings: settings)
        file.addTake(50, "Turn", stop: stop)
        file.add("AnimationCurveNode", 60, "R", "", [F.property("d|X", 0.0), F.property("d|Y", 0.0)])
        file.addCurve(61, times: times, values: values, flags: flags, data: data, runs: runs)
        file.link(60, 51)
        file.link(60, 10, property)
        file.link(61, 60, "d|Z")
        return file
    }

    func testLongTurnsNeverFlip() throws {
        // Three whole turns between two keys.
        let doc = try turning([0, 1080], times: [0, F.second]).imported().snapshot, clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.fps, clip.startFrame, clip.endFrame, clip.terminalKeyFrame], [30, 0, 29, 30], "The first moment comes only once in a loop.")
        for frame in 0...30 {
            let angle = Double(frame) * 36 * .pi / 180
            near(try XCTUnwrap(F.points(doc, clip: clip.id, frame: frame)["Thing"])[1], [cos(angle), sin(angle), 0], 1e-5)
        }
        let keys = try XCTUnwrap(clip.tracks.first).keyframes
        for (a, b) in zip(keys, keys.dropFirst()) {
            guard case .quat(let p) = a.value, case .quat(let q) = b.value else { return XCTFail("Expected rotations") }
            XCTAssertGreaterThan(simd_dot(p.xyzw, q.xyzw), 0)
        }
    }

    func testBonesChangeSizeAndMovesKeepTheirOwnNames() throws {
        var (file, _, _) = skinned()
        let still = try file.imported().snapshot
        file.addTake(500, "Grow", stop: F.second)
        file.addTake(600, "Grow", stop: F.second)
        for take in [500, 600] as [Int64] {
            file.add("AnimationCurveNode", take + 10, "S", "")
            file.link(take + 10, take + 1)
            file.link(take + 10, 101, "Lcl Scaling")
            for (i, axis) in ["X", "Y", "Z"].enumerated() {
                file.addCurve(take + 20 + Int64(i), times: [0, F.second], values: [1, axis == "Y" ? 3 : 1])
                file.link(take + 20 + Int64(i), take + 10, "d|\(axis)")
            }
        }
        let result = try file.imported(), doc = result.snapshot
        XCTAssertEqual(messages(result), "")
        XCTAssertEqual(doc.clips.values.map(\.name).sorted(), ["Grow", "Grow.001"])
        let clip = try XCTUnwrap(doc.clips.values.first { $0.name == "Grow" }), skeleton = try XCTUnwrap(doc.skeletons.values.first)
        let track = try XCTUnwrap(clip.tracks.first { $0.target == .jointScale(skeleton.id, skeleton.joints[1].id) })
        guard case .vec3(let last) = try XCTUnwrap(track.keyframes.last).value else { return XCTFail("Expected a size") }
        near(last, [1, 3, 1], 1e-5)
        // Only the point that follows the second bone moves.
        let before = try XCTUnwrap(F.points(still, clip: nil, frame: 0)["Skin"]), after = try XCTUnwrap(F.points(doc, clip: clip.id, frame: clip.terminalKeyFrame ?? clip.endFrame)["Skin"])
        near(before[1], after[1], 1e-6)
        XCTAssertGreaterThan(simd_distance(before[2], after[2]), 0.01)
    }

    func testStepsHandlesTimeUnitsAndSeveralTakes() throws {
        let t = F.second
        // Hold, then a curve with slopes 0 and 0, which passes its middle at half height.
        var file = turning([0, 90, 0], times: [0, t / 2, t], flags: [2, 0x408, 4], data: Array(repeating: 0, count: 12), runs: [1, 1, 1])
        file.addTake(70, "Shift", start: t, stop: 2 * t)
        file.add("AnimationCurveNode", 80, "T", "")
        file.addCurve(81, times: [t, 2 * t], values: [0, 100])
        file.link(80, 71)
        file.link(80, 10, "Lcl Translation")
        file.link(81, 80, "d|X")
        let doc = try file.imported().snapshot
        XCTAssertEqual(Set(doc.clips.values.map(\.name)), ["Turn", "Shift"])
        let turn = try XCTUnwrap(doc.clips.values.first { $0.name == "Turn" }), shift = try XCTUnwrap(doc.clips.values.first { $0.name == "Shift" })
        XCTAssertEqual(doc.renderSettings.activeClipID, turn.id)
        func angle(_ frame: Int) throws -> Double {
            let p = try XCTUnwrap(F.points(doc, clip: turn.id, frame: frame)["Thing"])[1]
            return atan2(p.y, p.x) * 180 / .pi
        }
        XCTAssertEqual(try angle(14), 0, accuracy: 1e-4)
        XCTAssertEqual(try angle(15), 90, accuracy: 1e-4)
        XCTAssertEqual(try angle(30), 0, accuracy: 1e-4)
        let u = 7.0 / 15
        XCTAssertEqual(try angle(22), 90 * (1 - u * u * (3 - 2 * u)), accuracy: 1e-3)
        XCTAssertEqual(turn.tracks.first?.keyframes.first?.interpolation, .step)
        XCTAssertEqual([shift.startFrame, shift.endFrame], [30, 60], "A take keeps its place in time.")
        near(try XCTUnwrap(F.points(doc, clip: shift.id, frame: 45)["Thing"])[0], [0.5, 0, 0], 1e-6)

        // The newer clock, and a broadcast rate.
        let short: Int64 = 141_120_000
        file = turning([0, 90], times: [0, short], settings: [F.property("TimeMode", Int32(13))], stop: short)
        file.version = 7700
        file.otherFlags = [.init("TCDefinition", [.int(0)])]
        let modern = try file.imported().snapshot, clip = try XCTUnwrap(modern.clips.values.first)
        XCTAssertEqual(clip.preciseFPS, 24_000.0 / 1001, accuracy: 1e-9)
        XCTAssertEqual(clip.endFrame, 24)
        file = turning([0, 90], times: [0, t], settings: [F.property("TimeMode", Int32(14)), F.property("CustomFrameRate", 12.5)])
        XCTAssertEqual(try XCTUnwrap(file.imported().snapshot.clips.values.first).preciseFPS, 12.5, accuracy: 1e-9)
    }

    func testPivotedAnimationAndSkinnedMeshBelowAMovingParent() throws {
        var file = turning([0, 90], times: [0, F.second])
        let model = try XCTUnwrap(file.objects.firstIndex { $0.properties.first?.integer == 10 })
        file.objects[model].children[0].children.append(F.property("RotationPivot", [100, 0, 0]))
        var doc = try file.imported().snapshot, clip = try XCTUnwrap(doc.clips.values.first)
        for frame in [0, 10, 30] {
            let a = Double(frame) * 3 * .pi / 180
            near(try XCTUnwrap(F.points(doc, clip: clip.id, frame: frame)["Thing"])[0], [1 - cos(a), -sin(a), 0], 1e-5)
        }
        // The skeleton's parent carries both the bones and the mesh.
        var rig = skinned().0
        let bones = skinned().1
        rig.links.removeAll { $0.properties[1].integer == 10 && $0.properties[2].integer == 0 }
        rig.link(10, 1)
        rig.addTake(50, "Drive", stop: F.second)
        rig.add("AnimationCurveNode", 60, "T", "")
        rig.addCurve(61, times: [0, F.second], values: [0, 300])
        rig.link(60, 51)
        rig.link(60, 1, "Lcl Translation")
        rig.link(61, 60, "d|X")
        let result = try rig.imported()
        doc = result.snapshot
        clip = try XCTUnwrap(doc.clips.values.first)
        for frame in [0, 15, 30] {
            near(try XCTUnwrap(F.points(doc, clip: clip.id, frame: frame)["Skin"])[1], bones[0].transformPoint(F.corner[1]) / 100 + [Double(frame) / 10, 0, 0], 1e-5)
        }
        XCTAssertTrue(messages(result).contains("now stands on its own"))
    }

    // MARK: - Files, options and failures

    func testWideAndCompressedFilesReadTheSame() throws {
        var file = simple([F.property("Lcl Translation", [1, 2, 3])])
        let plain = try world(file.imported().snapshot, "Thing")
        for version in [7300, 7500, 7700] {
            file.version = version
            let doc = try FBXImporter.importFBX(data: file.encoded(compressed: true), name: "Test").snapshot
            XCTAssertEqual(try world(doc, "Thing"), plain)
        }
    }

    func testStaticImportLeavesOutMotion() throws {
        let source = GameAssetFixtures.arm(), result = try reopened(source.doc, .init(staticOnly: true)), doc = result.snapshot
        XCTAssertTrue(doc.skeletons.isEmpty && doc.clips.isEmpty)
        XCTAssertEqual(doc.objects.values.map(\.name), ["Arm"])
        let data = try XCTUnwrap(doc.objects.values.first?.kind.meshData)
        XCTAssertTrue(data.skinBinding == nil && data.shapeKeys.isEmpty)
        XCTAssertTrue(messages(result).contains("static import"))
    }

    func testReportNamesWhatWasLeftOut() throws {
        var file = simple()
        file.add("Model", 11, "Lens", "Camera")
        file.add("NodeAttribute", 12, "", "Camera")
        file.link(11, 0)
        file.objects.removeLast()
        file.add("Material", 30, "Paint", "")
        file.add("Texture", 31, "Gloss", "")
        file.add("Texture", 32, "Color", "", [], [.init("RelativeFilename", [.text("..\\secret\\color.png")])])
        file.link(30, 10)
        file.link(31, 30, "SpecularColor")
        file.link(32, 30, "DiffuseColor")
        file.add("Constraint", 33, "Aim", "")
        file.add("Geometry", 34, "Path", "NurbsCurve")
        file.add("Model", 35, "Curve", "NurbsCurve")
        file.link(35, 0)
        file.link(34, 35)
        let text = messages(try file.imported())
        for part in ["‘Lens’", "SpecularColor", "‘color.png’ is a separate file", "Constraint", "‘Curve’"] { XCTAssertTrue(text.contains(part), "\(part) in \(text)") }
    }

    func testTexturesNeedAnApprovedFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Asset/tex"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = try XCTUnwrap(GameAssetFixtures.materials().images.values.first).encodedBytes
        try png.write(to: folder.appendingPathComponent("Asset/tex/my color.png"))
        try png.write(to: folder.appendingPathComponent("outside.png"))
        func write(_ reference: String) throws -> URL {
            var file = simple()
            file.add("Material", 30, "Paint", "")
            file.add("Texture", 32, "Color", "", [], [.init("RelativeFilename", [.text(reference)])])
            file.link(30, 10)
            file.link(32, 30, "DiffuseColor")
            let url = folder.appendingPathComponent("Asset/thing.fbx")
            try file.encoded().write(to: url)
            return url
        }
        let root = folder.appendingPathComponent("Asset")
        var url = try write("tex\\my color.png")
        XCTAssertEqual(try ExchangeRegistry.read(.fbx, from: url).snapshot.images.count, 0)
        XCTAssertEqual(try ExchangeRegistry.read(.fbx, from: url, authorizedRoot: root).snapshot.images.values.map(\.name), ["my color"])
        for escape in ["..\\outside.png", folder.appendingPathComponent("outside.png").path] {
            url = try write(escape)
            let result = try ExchangeRegistry.read(.fbx, from: url, authorizedRoot: root)
            XCTAssertTrue(result.snapshot.images.isEmpty)
            XCTAssertTrue(messages(result).contains("was not found in the chosen folder"))
        }
    }

    func testDamagedFilesFailCleanly() throws {
        let (file, _, _) = skinned(), whole = try file.encoded(compressed: true)
        for data in [Data(), FBXNode.header, Data("; FBX 7.4.0 project file".utf8), whole.prefix(whole.count / 2)] {
            XCTAssertThrowsError(try FBXImporter.importFBX(data: data, name: "Bad"))
        }
        for version in [6100, 7200, 8000] {
            var old = file
            old.version = version
            XCTAssertThrowsError(try old.imported()) { XCTAssertTrue($0.localizedDescription.contains("7.3 to 7.7"), "\($0)") }
        }
        // Flip bytes all over the file. Nothing may crash, hang or allocate without bound.
        var random = SystemRandomNumberGeneratorSeed(state: 7)
        for _ in 0..<600 {
            var data = whole
            for _ in 0..<Int.random(in: 1...6, using: &random) { data[Int.random(in: 27..<data.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            _ = try? FBXImporter.importFBX(data: data, name: "Fuzz")
        }
        var loop = FBXFixture()
        loop.add("Model", 1, "A", "Null")
        loop.add("Model", 2, "B", "Null")
        loop.link(1, 2)
        loop.link(2, 1)
        XCTAssertThrowsError(try loop.imported())
        var deep = FBXFixture()
        for i in 1...300 { deep.add("Model", Int64(i), "N\(i)", "Null"); deep.link(Int64(i), Int64(i - 1)) }
        XCTAssertThrowsError(try deep.imported()) { XCTAssertTrue($0.localizedDescription.contains("256 levels")) }
        var bent = simple()
        bent.objects[1].children[2] = .init("PolygonVertexIndex", [.ints([0, 1, 99, -1])])
        XCTAssertThrowsError(try bent.imported())
        XCTAssertThrowsError(try turning([0, 1], times: [5, 1]).imported(), "Keys that run backwards.")
        XCTAssertThrowsError(try turning([0, 1], times: [0, F.second * 100_000], stop: F.second * 100_000).imported()) {
            XCTAssertTrue($0.localizedDescription.contains("100,000 frames"))
        }
    }

    func testCancelledImportStops() async throws {
        let data = try FBXExporter(GameAssetFixtures.motion(), options: .init()).scene.encoded()
        let task = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try FBXImporter.importFBX(data: data, name: "Stop"); return false } catch is CancellationError { return true }
        }
        let stopped = try await task.value
        XCTAssertTrue(stopped)
    }

    func testAppendIsOneUndoStep() throws {
        let result = try reopened(GameAssetFixtures.motion())
        var target = DocumentSnapshot.makeEmpty(name: "Open")
        GameAssetFixtures.add(.cube(), name: "Cart", to: &target)
        guard case .batch(let commands, let label) = try result.appendCommand(to: target) else { return XCTFail("Expected one batch") }
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(label, "Import Motion")
    }

    /// Set MACPOLY_ASSET_DIR to write files for Scripts/Parity/fbx_blender.py measure.
    func testWritesPivotFilesForBlender() throws {
        let folder = try GameAssetFixtures.outputFolder()
        for (name, file) in Self.pivotCases() { try file.encoded().write(to: folder.appendingPathComponent("\(name).fbx")) }
    }

    /// Blender's own reader placed these files. Its positions are in Fixtures/Parity/fbx/pivots.json.
    func testPivotsMatchBlendersReader() throws {
        let expected = try JSONDecoder().decode([String: [String: [[Double]]]].self, from: Data(contentsOf: F.folder.appendingPathComponent("pivots.json")))
        let cases = Self.pivotCases()
        XCTAssertEqual(Set(expected.keys), Set(cases.map(\.0)))
        for (name, file) in cases {
            let doc = try file.imported().snapshot
            for (object, points) in try XCTUnwrap(expected[name]) {
                XCTAssertLessThan(F.distance(points.map { [$0[0], $0[1], $0[2]] }, try world(doc, object)), 1e-5, "\(object) in \(name)")
            }
        }
    }

    private static func pivotCases() -> [(String, FBXFixture)] {
        let zUp = [F.property("UpAxis", Int32(2)), F.property("UpAxisSign", Int32(1)), F.property("FrontAxis", Int32(1)), F.property("FrontAxisSign", Int32(-1)),
                   F.property("CoordAxis", Int32(0)), F.property("CoordAxisSign", Int32(1)), F.property("UnitScaleFactor", 2.54)]
        return (0..<6).map { order in
            var file = FBXFixture(settings: order % 2 == 0 ? [F.property("UpAxis", Int32(1)), F.property("UpAxisSign", Int32(1)), F.property("FrontAxis", Int32(2)),
                F.property("FrontAxisSign", Int32(1)), F.property("CoordAxis", Int32(0)), F.property("CoordAxisSign", Int32(1)), F.property("UnitScaleFactor", 1.0)] : zUp)
            let k = Double(order + 1)
            file.add("Model", 1, "Outer", "Mesh", [
                F.property("RotationActive", Int32(1)), F.property("RotationOrder", Int32(order)), F.property("Lcl Translation", [10 * k, 20, 30]),
                F.property("Lcl Rotation", [15 * k, 40, 70]), F.property("Lcl Scaling", [1.5, 1.5, 1.5]), F.property("PreRotation", [10, 20 * k, 30]),
                F.property("PostRotation", [5, 6, 7 * k]), F.property("RotationOffset", [1, 2, 3]), F.property("RotationPivot", [40, 50, 60]),
                F.property("ScalingOffset", [4, 5, 6]), F.property("ScalingPivot", [70, 80, 90])])
            file.add("Model", 2, "Inner", "Mesh", [
                F.property("RotationActive", Int32(1)), F.property("Lcl Translation", [50, 0, 0]), F.property("Lcl Rotation", [0, 30, 10]),
                F.property("RotationPivot", [0, 25, 0]), F.property("GeometricTranslation", [1, 2, 3]), F.property("GeometricRotation", [0, 0, 45])])
            file.addMesh(20, "OuterShape")
            file.addMesh(21, "InnerShape")
            for (a, b) in [(1, 0), (2, 1), (20, 1), (21, 2)] as [(Int64, Int64)] { file.link(a, b) }
            return ("pivot\(order)", file)
        }
    }
}

/// Repeatable random numbers.
struct SystemRandomNumberGeneratorSeed: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ state >> 29
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= accuracy }, "\(a) is not \(b)", file: file, line: line)
}
