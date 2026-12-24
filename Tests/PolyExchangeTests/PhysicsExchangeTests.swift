import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest
import simd

final class PhysicsExchangeTests: XCTestCase {
    private let frames = 0...4

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    /// Where a point of the flag is at a frame: it rises and shears, so that quads bend.
    private func moved(_ point: SIMD3<Double>, _ frame: Int) -> SIMD3<Double> {
        point + [0, Double(frame) * 0.5 + point.x * point.z * 0.1 * Double(frame), 0]
    }

    /// A box that fell and a flag that moved, as a physics run leaves them.
    private func scene(subdivided: Bool = false, linked: Bool = false) throws -> (doc: DocumentSnapshot, box: ObjectID, flag: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(name: "Physics")
        let cube = MeshHandle.cube(), cloth = MeshHandle.plane(segX: 2, segZ: 2)
        let box = SceneObject(name: "Box", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID)))
        let modifiers = subdivided ? [ModifierSpec(name: "Subdivide", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))] : []
        let flag = SceneObject(name: "Flag", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cloth.meshID, modifiers: modifiers)))
        doc = try run(doc, .addObject(object: box, mesh: cube))
        doc = try run(doc, .addObject(object: flag, mesh: cloth))
        if linked {
            let twin = SceneObject(name: "Twin", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cloth.meshID)))
            doc = try run(doc, .addObject(object: twin, mesh: nil))
        }
        doc = try run(doc, .setObjectPhysics(settings: [box.id: ObjectPhysics(), flag.id: ObjectPhysics(kind: .cloth)]))
        doc = try run(doc, .setScenePhysics(world: .init(endFrame: frames.upperBound), joints: [PhysicsJoint(name: "Rope", kind: .ball, first: box.id, second: flag.id)]))
        let rest = cloth.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        let motion = try MeshMotion(mesh: cloth, fps: 24, startFrame: 0, frames: frames.map { frame in rest.map { moved($0, frame) } })
        let keys = frames.map { Keyframe(tick: TimeClock.frameToTicks(frame: $0, fps: 24), value: .vec3([0, -Double($0), 0])) }
        let clip = AnimationClip(name: "Physics", fps: 24, endFrame: frames.upperBound, tracks: [.init(target: .objectTranslation(box.id), keyframes: keys)])
        doc = try run(doc, .setPhysicsResult(PhysicsBake(clip: clip, inputs: "a", motions: [flag.id: motion])))
        return (doc, box.id, flag.id)
    }

    private func usd(_ doc: DocumentSnapshot, frame: Int? = nil) throws -> (text: String, report: ExchangeConversionReport) {
        let losses = USDExporter.preflightUSDExport(snapshot: doc, options: .init(currentPoseFrame: frame))
        let result = try USDExporter.exportUSDA(snapshot: doc, options: .init(currentPoseFrame: frame, approvedLosses: losses.requiredLossCodes))
        XCTAssertEqual(result.report.losses.map(\.message), losses.losses.map(\.message))
        return (result.usdaString, result.report)
    }

    private func numbers(_ text: Substring) -> [Double] { text.split { !"0123456789+-.e".contains($0) }.compactMap { Double($0) } }

    /// Heights of all points under a prim, by frame. Frame nil is the default value.
    private func points(_ text: String, _ prim: String) throws -> (rest: [Double], samples: [Int: [Double]]) {
        let start = try XCTUnwrap(text.range(of: "def Xform \"\(prim)\"")).upperBound
        let body = text[start..<(text.range(of: "def Xform ", range: start..<text.endIndex)?.lowerBound ?? text.endIndex)]
        func line(_ prefix: String) -> Substring? { body.split(separator: "\n").first { $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) } }
        func heights(_ values: [Double]) -> [Double] { stride(from: 1, to: values.count, by: 3).map { values[$0] } }
        let rest = try heights(numbers(XCTUnwrap(line("point3f[] points = ")).split(separator: "=")[1]))
        var samples = [Int: [Double]]()
        if let row = line("point3f[] points.timeSamples = ") {
            for part in row.split(separator: "{")[1].split(separator: "]") {
                let pair = part.split(separator: "[")
                guard pair.count == 2, let frame = numbers(pair[0]).first else { continue }
                samples[Int(frame)] = heights(numbers(pair[1]))
            }
        }
        return (rest, samples)
    }

    func testUSDCarriesSolvedPointsAndKeys() throws {
        let (doc, _, _) = try scene()
        let (text, report) = try usd(doc)
        XCTAssertTrue(text.contains("endTimeCode = 4"))
        XCTAssertTrue(text.contains("xformOp:translate.timeSamples = { 0: (0, 0, 0), 1: (0, -1, 0)"), "Rigid bodies are ordinary keys.")
        let flag = try points(text, "Flag")
        XCTAssertEqual(flag.samples.keys.sorted(), Array(frames))
        // A 2 by 2 sheet has 16 corners. Its middle point moves only up.
        for frame in frames {
            let heights = try XCTUnwrap(flag.samples[frame])
            XCTAssertEqual(heights.count, 16)
            let wanted = Double(frame) * 0.5
            XCTAssertEqual(try XCTUnwrap(heights.max()), wanted + 0.1 * Double(frame), accuracy: 1e-3)
            XCTAssertEqual(try XCTUnwrap(heights.min()), wanted - 0.1 * Double(frame), accuracy: 1e-3)
        }
        XCTAssertEqual(flag.rest, flag.samples[0])
        XCTAssertTrue(try points(text, "Box").samples.isEmpty)
        XCTAssertTrue(text.contains("normal3f[] normals.timeSamples = { 0: ["))
        XCTAssertFalse(report.losses.contains { $0.message.contains("solved motion") })
        XCTAssertTrue(report.informationalNotes.contains { $0.contains("Flag") && $0.contains("point samples") })
        XCTAssertTrue(report.losses.contains { $0.affectedEntities.contains { $0.contains("Physics settings, joints and world") } })
        // The reader accepts the file.
        XCTAssertNoThrow(try USDReader(Data(text.utf8)))
        // One frame holds the shape of that frame.
        let still = try points(try usd(doc, frame: 3).text, "Flag")
        XCTAssertTrue(still.samples.isEmpty)
        XCTAssertEqual(try XCTUnwrap(still.rest.max()), 1.8, accuracy: 1e-3)
    }

    func testUSDMotionPassesThroughModifiersAndLinkedMeshes() throws {
        let smooth = try points(try usd(try scene(subdivided: true).doc).text, "Flag")
        XCTAssertEqual(smooth.samples.count, frames.count)
        XCTAssertEqual(smooth.samples[4]?.count, 64)
        XCTAssertGreaterThan(try XCTUnwrap(smooth.samples[4]?.min()), 1.5)
        // The twin shares the mesh and has no motion of its own.
        let text = try usd(try scene(linked: true).doc).text
        XCTAssertEqual(try points(text, "Flag").samples.count, frames.count)
        let twin = try points(text, "Twin")
        XCTAssertTrue(twin.samples.isEmpty)
        XCTAssertEqual(twin.rest.map(abs).max(), 0)
    }

    func testMotionThatDoesNotFitIsNamed() throws {
        let (doc, _, flag) = try scene()
        let clip = try XCTUnwrap(doc.clips.values.first), evaluator = SceneEvaluator()
        let first = evaluator.evaluate(snapshot: doc, clipID: clip.id, frame: 0, quality: .full)
        XCTAssertEqual(try MeshMotionExport.sample(doc, [flag], clip: clip, first: first, evaluator: evaluator, limit: 79, writing: true).frozen, [flag])
        let fits = try MeshMotionExport.sample(doc, [flag], clip: clip, first: first, evaluator: evaluator, limit: 80, writing: true)
        XCTAssertEqual(fits.frozen, [])
        XCTAssertEqual(fits.samples[flag]?.points.count, 5)
        // An edited mesh no longer fits the motion, and shows as authored.
        var edited = doc
        let mesh = MeshHandle.plane(id: doc.objects[flag]!.kind.meshData!.meshID, segX: 3, segZ: 3)
        edited.meshes[mesh.meshID] = mesh
        XCTAssertEqual(MeshMotionExport.moving(edited, clipID: clip.id), [])
        XCTAssertTrue(try points(try usd(edited).text, "Flag").samples.isEmpty)
    }

    func testOtherFormatsCarryKeysAndNameTheMotion() throws {
        let (doc, _, _) = try scene()
        func names(_ report: ExchangeConversionReport, _ words: String) -> Bool {
            report.losses.contains { $0.code == .animation && $0.message.contains(words) && $0.affectedEntities == ["Flag"] }
        }
        func settings(_ report: ExchangeConversionReport) -> Bool {
            report.losses.contains { $0.code == .hierarchy && $0.affectedEntities.contains { $0.contains("Physics settings, joints and world") } }
        }
        for format in [ExchangeFormat.glb, .gltf, .fbx] {
            let report = ExchangeRegistry.preflight(format, snapshot: doc)
            XCTAssertTrue(names(report, "keep their authored shape"), "\(format)")
            XCTAssertTrue(settings(report), "\(format)")
            XCTAssertTrue(names(ExchangeRegistry.preflight(format, snapshot: doc, frame: 2), "frame 2"), "\(format)")
        }
        for format in [ExchangeFormat.obj, .stl, .ply, .abc] {
            let report = ExchangeRegistry.preflight(format, snapshot: doc, frame: 2)
            XCTAssertTrue(names(report, "frame 2"), "\(format)")
            XCTAssertTrue(settings(report), "\(format)")
        }
        // The fall arrives as ordinary animation.
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).fbx")
        defer { try? FileManager.default.removeItem(at: url) }
        try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: ExchangeRegistry.preflight(.fbx, snapshot: doc).requiredLossCodes)
        for back in [try GLBImporter.importGLB(data: glb.data).snapshot, try FBXImporter.importFBX(data: Data(contentsOf: url), name: "Back").snapshot] {
            let box = try XCTUnwrap(back.objects.values.first { $0.name == "Box" }), clip = try XCTUnwrap(back.clips.values.first)
            let pose = AnimationEvaluator.evaluate(snapshot: back, clipID: clip.id, frame: clip.startFrame + 3)
            XCTAssertEqual(try XCTUnwrap(pose.objectTransforms[box.id]).translation.y, -3, accuracy: 1e-3)
            XCTAssertFalse(back.usesPhysics)
        }
    }

    func testBlenderCopyNamesPhysics() throws {
        let (doc, _, _) = try scene()
        let plan = BlendSavePlan(doc)
        XCTAssertNotNil(plan.motion, "Solved keys transfer.")
        XCTAssertTrue(plan.report.losses.contains { $0.contains("Physics settings, joints and world stay in MacPoly") })
        XCTAssertTrue(plan.report.losses.contains { $0.contains("motion of cloth, soft bodies") && $0.contains("Flag") })
        let plain = BlendSavePlan(try run(run(run(doc, .setPhysicsResult(nil)), .setScenePhysics(world: .init(), joints: [])),
                                          .setObjectPhysics(settings: Dictionary(uniqueKeysWithValues: doc.objectOrder.map { ($0, nil) }))))
        XCTAssertFalse(plain.report.losses.contains { $0.contains("motion of cloth, soft bodies") })
    }

    /// A box whose nodes show the flag.
    private func readingScene() throws -> (doc: DocumentSnapshot, reader: ObjectID, flag: ObjectID) {
        let (start, box, flag) = try scene()
        var info = GeometryNode.fresh(.objectInfo)
        info.parameters["object"] = .string(flag.uuidString)
        info.parameters["asInstance"] = .bool(false)
        let out = GeometryNode(name: "Out", kind: .groupOutput)
        let mesh = MeshHandle.cube(), reader = SceneObject(name: "Reader", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        var doc = try run(start, .addObject(object: reader, mesh: mesh))
        doc = try run(doc, .setGeometryGraph(objectID: reader.id, graph: GeometryNodeGraph(nodes: [info, out],
            links: [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")], formatVersion: 2)))
        doc.renderSettings.activeClipID = doc.physics?.result?.clipID
        XCTAssertNotNil(doc.objects[box])
        return (doc, reader.id, flag)
    }

    func testNodesThatReadSolvedClothAreNotFrozenWithoutAWord() throws {
        let (doc, reader, flag) = try readingScene(), only: Set<ObjectID> = [reader]
        func named(_ report: ExchangeConversionReport) -> Bool {
            report.errors.contains { $0.message.contains("geometry nodes that read the changing object 'Flag'") && $0.targetEntity == reader.uuidString }
        }
        XCTAssertTrue(named(USDExporter.preflightUSDExport(snapshot: doc, options: .init(selectedObjectIDs: only))))
        XCTAssertTrue(named(GLBExporter.preflightGLBExport(snapshot: doc, options: .init(selectedObjectIDs: only))))
        XCTAssertTrue(named(FBXExporter(doc, options: .init(selection: only, convention: .unreal)).report))
        // Without the motion the flag stands still.
        var still = doc
        still.meshMotions = [:]
        XCTAssertFalse(named(USDExporter.preflightUSDExport(snapshot: still, options: .init(selectedObjectIDs: only))))

        // One frame shows what the scene shows, also when only another solved cloth is exported with the reader.
        let cloth = MeshHandle.plane(segX: 2, segZ: 2), other = SceneObject(name: "Other", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cloth.meshID)))
        var both = try run(doc, .addObject(object: other, mesh: cloth))
        both.meshMotions[other.id] = both.meshMotions[flag]
        XCTAssertEqual(both.meshMotions[other.id]?.matches(cloth), true)
        for ids in [only, [reader, other.id]] {
            let options = USDExportOptions(selectedObjectIDs: ids, currentPoseFrame: 4, approvedLosses: Set(ExchangeLossCode.allCases))
            let shown = try points(USDExporter.exportUSDA(snapshot: both, options: options).usdaString, "Reader").rest
            XCTAssertEqual(try XCTUnwrap(shown.min()), 1.9, accuracy: 0.51)
            XCTAssertGreaterThan(try XCTUnwrap(shown.min()), 1, "The flag has risen by two metres.")
        }
    }
}
