import Foundation
import ModelIO
import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyExchange

/// Characters in USD files, compared with the scene point by point in every frame.
final class USDCharacterTests: XCTestCase {
    private typealias V = SIMD3<Double>
    /// 0.1 mm.
    private let close = 1e-4

    // MARK: - Scenes

    private func run(_ command: DocumentCommand, _ doc: inout DocumentSnapshot) throws {
        doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
    }

    private func hero(_ moves: [HumanMove], at place: V = .zero, turn: Double = 0) throws -> (doc: DocumentSnapshot, id: ObjectID, rig: SkeletonID, clip: ClipID) {
        var doc = DocumentSnapshot.makeEmpty()
        let id = ObjectID(), made = try doc.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, at: place, turn: turn, moves: .init(moves: moves))
        try run(made.command, &doc)
        return (doc, id, made.skeletonID, try XCTUnwrap(made.moves.first).clipID)
    }

    private func loose(_ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        var doc = doc
        for rig in doc.skeletons.values {
            for var hold in rig.ikConstraints {
                hold.weight = 0
                try run(.setIKConstraint(skeletonID: rig.id, constraint: hold), &doc)
            }
        }
        return doc
    }

    /// Moves every slider of the face in the clip.
    private func talking(_ doc: DocumentSnapshot, _ id: ObjectID, _ clip: ClipID) throws -> DocumentSnapshot {
        var doc = doc
        let rate = try XCTUnwrap(doc.clips[clip]).fps
        for (i, slider) in try XCTUnwrap(doc.objects[id]?.kind.meshData).faceControls.enumerated() {
            for (frame, value) in [(0, SIMD2<Double>.zero), (5 + i, [0.5, slider.name == "Open Mouth" ? -0.8 : 0.7]), (16, .zero)] {
                try run(doc.movingFaceControl(slider.id, of: id, to: value, key: (clip, TimeClock.frameToTicks(frame: frame, fps: rate))), &doc)
            }
        }
        return doc
    }

    // MARK: - Files

    private func options(_ doc: DocumentSnapshot, only ids: Set<ObjectID>? = nil, frame: Int? = nil, line: UInt = #line) -> USDExportOptions {
        let report = USDExporter.preflightUSDExport(snapshot: doc, options: .init(selectedObjectIDs: ids, currentPoseFrame: frame))
        XCTAssertEqual(report.errors.map(\.message), [], line: line)
        return .init(selectedObjectIDs: ids, currentPoseFrame: frame, approvedLosses: report.requiredLossCodes)
    }

    private func text(_ doc: DocumentSnapshot, only ids: Set<ObjectID>? = nil, line: UInt = #line) throws -> String {
        try USDExporter.exportUSDA(snapshot: doc, options: options(doc, only: ids, line: line)).usdaString
    }

    private func tool(_ name: String, _ arguments: [String]) throws -> (code: Int32, text: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/" + name)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }

    private func withFile<T>(_ ending: String, _ body: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("USDCharacters-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try body(folder.appendingPathComponent("Scene." + ending))
    }

    // MARK: - Points

    /// World points of a mesh, each once. In the scene they come in the order in which the triangles need them, as in the file. A mesh that was read has them in the order of its file.
    private func points(_ doc: DocumentSnapshot, _ name: String, clip: AnimationClip, frame: Int, isRead: Bool) throws -> [V] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        let instance = try XCTUnwrap(packet.instances.first { $0.name == name }, "\(name) in \(packet.instances.map(\.name))")
        let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
        return withExtendedLifetime(mesh) {
            var seen = Set<UInt64>()
            let once = mesh.vertices.filter { seen.insert($0.vertexID).inserted }
            return (isRead ? once.sorted { $0.vertexID < $1.vertexID } : once)
                .map { instance.worldMatrix.transformPoint(V(Double($0.position.x), Double($0.position.y), Double($0.position.z))) }
        }
    }

    /// The largest distance between a point in the scene and the same point in the file, over all frames.
    @discardableResult
    private func compare(_ doc: DocumentSnapshot, _ file: DocumentSnapshot, _ names: [String], within limit: Double? = nil, note: String, line: UInt = #line) throws -> Double {
        let id = try XCTUnwrap(doc.renderSettings.activeClipID ?? doc.clips.keys.min()), clip = try XCTUnwrap(doc.clips[id]), copy = try XCTUnwrap(file.clips.values.first)
        XCTAssertEqual(copy.fps, clip.fps, line: line)
        var worst = 0.0, moved = 0.0
        for name in names {
            let first = try points(doc, name, clip: clip, frame: clip.startFrame, isRead: false)
            for frame in clip.startFrame...clip.endFrame {
                let a = try points(doc, name, clip: clip, frame: frame, isRead: false), b = try points(file, name, clip: copy, frame: frame, isRead: true)
                let gap = FBXFixture.distance(a, b)
                XCTAssertLessThan(gap, limit ?? close, "\(note), \(name) at \(frame)", line: line)
                worst = max(worst, gap)
                moved = max(moved, FBXFixture.distance(first, a))
            }
        }
        XCTAssertGreaterThan(moved, 0.01, "\(note) moves", line: line)
        print("USD characters, \(note): largest difference \(worst * 1000) mm, largest movement \(moved) m")
        return worst
    }

    private func same(_ a: [V], _ b: [V], _ limit: Double, _ note: String, line: UInt = #line) {
        XCTAssertFalse(a.isEmpty || b.isEmpty, note, line: line)
        for (from, to) in [(a, b), (b, a)] {
            let worst = from.map { p in to.lazy.map { simd_distance_squared($0, p) }.min() ?? .infinity }.max() ?? .infinity
            XCTAssertLessThan(worst.squareRoot(), limit, note, line: line)
        }
    }

    // MARK: - The four characters

    func testWalkingWithHeldFeet() throws {
        let (doc, _, rig, _) = try hero([.walk], at: [2, 0, -1], turn: 30)
        XCTAssertTrue(try XCTUnwrap(doc.skeletons[rig]).ikConstraints.contains { $0.weight > 0 }, "Something holds the feet.")
        let made = try text(doc)
        try compare(doc, USDImporter.importUSD(data: Data(made.utf8)).snapshot, ["Hero"], note: "held feet")
        XCTAssertEqual(made.components(separatedBy: "def Skeleton ").count, 2)
        XCTAssertTrue(made.contains("primvars:skel:jointWeights"))
    }

    func testRunningWithoutGoals() throws {
        let doc = try loose(hero([.run]).doc)
        try compare(doc, USDImporter.importUSD(data: Data(text(doc).utf8)).snapshot, ["Hero"], note: "no goals")
    }

    func testFacesAndBlinking() throws {
        let made = try hero([.idle]), doc = try talking(made.doc, made.id, made.clip)
        let file = try USDImporter.importUSD(data: Data(text(doc).utf8)).snapshot
        try compare(doc, file, ["Hero"], note: "faces and blinking")
        let names = Set(file.objects.values.flatMap { $0.kind.meshData?.shapeKeys ?? [] }.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["eyeBlinkLeft", "eyeBlinkRight", "jawOpen", "mouthSmileLeft"]), "\(names)")
    }

    func testHairAndPalette() throws {
        var (doc, id, _, _) = try hero([.walk])
        try run(doc.hairCommand(HairStyle(.braid, finish: .cards, length: 1.4, curl: 0.3), on: id).command, &doc)
        try run(doc.collectingPalette().command, &doc)
        let made = try text(doc)
        XCTAssertEqual(made.components(separatedBy: "def SkelRoot ").count, 2, "Hair and body share one group.")
        XCTAssertEqual(made.components(separatedBy: "def Skeleton ").count, 2, "Hair and body share one skeleton.")
        try compare(doc, USDImporter.importUSD(data: Data(made.utf8)).snapshot, ["Hero", "Hero Hair"], note: "hair and palette")
    }

    func testEveryKindOfFileHoldsTheCharacter() throws {
        let (doc, _, _, _) = try hero([.walk])
        for ending in ["usd", "usda", "usdc", "usdz"] {
            try withFile(ending) { file in
                _ = try USDLayerExchange.write(doc, to: file, options: options(doc))
                try compare(doc, ExchangeRegistry.read(XCTUnwrap(ExchangeFormat(rawValue: ending)), from: file).snapshot, ["Hero"], note: ending)
            }
        }
    }

    // MARK: - Apple's tools

    func testAppleToolsAcceptTheFiles() throws {
        let made = try hero([.walk], at: [1, 0, 0]), doc = try talking(made.doc, made.id, made.clip), usda = try text(doc)
        for ending in ["usda", "usdz"] {
            try withFile(ending) { file in
                _ = try USDLayerExchange.write(doc, to: file, options: options(doc))
                let check = try tool("usdchecker", [file.path])
                XCTAssertEqual(check.code, 0, "\(ending): \(check.text.prefix(800))")
                let read = try tool("usdcat", ["--flatten", file.path])
                XCTAssertEqual(read.code, 0, "\(ending): \(read.text.prefix(400))")
                XCTAssertFalse(read.text.contains("Warning"), "\(ending): \(read.text.prefix(400))")
                for word in ["def SkelRoot", "def Skeleton", "def SkelAnimation", "def BlendShape", "blendShapeWeights.timeSamples"] { XCTAssertTrue(read.text.contains(word), "\(ending): \(word)") }
            }
        }
        XCTAssertTrue(usda.contains("metersPerUnit = 1\n") && usda.contains("upAxis = \"Y\""))
    }

    /// Model I/O reads the skeleton, the weights and the motion, and the points are worked out here from those.
    func testModelIOGivesTheSamePoints() throws {
        let (doc, _, _, clipID) = try hero([.walk], at: [2, 0, -1], turn: 30), clip = try XCTUnwrap(doc.clips[clipID])
        try withFile("usdc") { url in
            _ = try USDLayerExchange.write(doc, to: url, options: options(doc))
            let asset = MDLAsset(url: url)
            XCTAssertEqual(asset.upAxis, [0, 1, 0])
            let mesh = try XCTUnwrap((asset.childObjects(of: MDLMesh.self) as? [MDLMesh])?.first)
            let bind = try XCTUnwrap(mesh.componentConforming(to: MDLComponent.self) as? MDLAnimationBindComponent ?? mesh.components.compactMap { $0 as? MDLAnimationBindComponent }.first)
            let skeleton = try XCTUnwrap(bind.skeleton), motion = try XCTUnwrap(bind.jointAnimation as? MDLPackedJointAnimation)
            let paths = skeleton.jointPaths, count = paths.count
            XCTAssertEqual(motion.jointPaths, paths)
            let inverse = skeleton.jointBindTransforms.double4x4Array.map(\.inverse)
            XCTAssertEqual(inverse.count, count)
            let places = try XCTUnwrap(mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3))
            let joints = try XCTUnwrap(mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeJointIndices, as: .uShort4))
            let weights = try XCTUnwrap(mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeJointWeights, as: .float4))
            let times = motion.rotations.keyTimes.map(\.doubleValue)
            XCTAssertEqual(times.count, clip.endFrame - clip.startFrame + 1)
            for frame in Swift.stride(from: clip.startFrame, through: clip.endFrame, by: 5) {
                let time = times[frame - clip.startFrame]
                let moves = motion.translations.float3Array(atTime: time), turns = motion.rotations.floatQuaternionArray(atTime: time), sizes = motion.scales.float3Array(atTime: time)
                var worlds = [String: simd_double4x4](), matrices = [simd_double4x4]()
                for (i, path) in paths.enumerated() {
                    let own = Transform(translation: V(moves[i]), rotation: Quatd(x: Double(turns[i].imag.x), y: Double(turns[i].imag.y), z: Double(turns[i].imag.z), w: Double(turns[i].real)), scale: V(sizes[i])).matrix
                    let parent = path.split(separator: "/").dropLast().joined(separator: "/")
                    let world = (worlds[parent] ?? matrix_identity_double4x4) * own
                    worlds[path] = world
                    matrices.append(world * inverse[i] * bind.geometryBindTransform)
                }
                let found = Swift.stride(from: 0, to: mesh.vertexCount, by: 5).map { i -> V in
                    let p = V(places.dataStart.loadUnaligned(fromByteOffset: i * places.stride, as: MTLFloat3.self).simd)
                    let which = joints.dataStart.loadUnaligned(fromByteOffset: i * joints.stride, as: SIMD4<UInt16>.self), share = weights.dataStart.loadUnaligned(fromByteOffset: i * weights.stride, as: SIMD4<Float>.self)
                    return (0..<4).reduce(V.zero) { $0 + Double(share[$1]) * matrices[min(count - 1, Int(which[$1]))].transformPoint(p) }
                }
                let wanted = try points(doc, "Hero", clip: clip, frame: frame, isRead: false)
                let worst = found.map { p in wanted.lazy.map { simd_distance_squared($0, p) }.min() ?? .infinity }.max() ?? .infinity
                XCTAssertLessThan(worst.squareRoot(), close, "frame \(frame)")
            }
            print("USD characters, Model I/O: \(count) joints, \(mesh.vertexCount) points")
        }
    }

    // MARK: - Units, axes and sizes

    func testBonesStandInTheWorldInMetersWithYUp() throws {
        // The object is carried, turned and scaled, which must not reach the bones a second time.
        let (doc, _, rigID, _) = try hero([.walk], at: [3, 0.5, -2], turn: 75), made = try text(doc)
        let file = try USDImporter.importUSD(data: Data(made.utf8)).snapshot, rig = try XCTUnwrap(doc.skeletons[rigID]), copy = try XCTUnwrap(file.skeletons.values.first)
        XCTAssertEqual(copy.joints.map(\.name).sorted(), rig.joints.map(\.name).sorted())
        let group = try XCTUnwrap(made.range(of: "def SkelRoot ")), skeleton = try XCTUnwrap(made.range(of: "def Skeleton "))
        XCTAssertFalse(made[group.lowerBound..<skeleton.lowerBound].contains("xformOp"), "The group has no place of its own.")
        XCTAssertTrue(made.contains("metersPerUnit = 1\n") && made.contains("upAxis = \"Y\""))
        // The head stays about as high above the feet as in the scene.
        let clip = try XCTUnwrap(doc.clips.values.first), shown = try points(file, "Hero", clip: XCTUnwrap(file.clips.values.first), frame: 0, isRead: true), wanted = try points(doc, "Hero", clip: clip, frame: 0, isRead: false)
        XCTAssertEqual(try XCTUnwrap(shown.map(\.y).max()), try XCTUnwrap(wanted.map(\.y).max()), accuracy: close)
    }

    /// Bones whose size changes, with a point about two meters from the root. USD stores the sizes of bones with half precision.
    private func chain(sizes: [(Int, V)]) throws -> (doc: DocumentSnapshot, id: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        let steps = 5, length = 0.4, ids = (0..<steps).map { _ in JointID() }
        let joints = (0..<steps).map { i in
            JointNode(id: ids[i], name: "Bone \(i)", parentJointID: i > 0 ? ids[i - 1] : nil, restLocalTransform: Transform(translation: [0, i > 0 ? length : 0, 0]),
                      inverseBindMatrix: Transform(translation: [0, -Double(i) * length, 0]).matrix, boneLength: length)
        }
        let rig = SkeletonResource(name: "Chain", joints: joints)
        // A tower of boxes, one for each bone.
        let mesh = MeshHandle.cube(size: [0.1, 2, 0.1]), clip = AnimationClip(name: "Grow", fps: 24, startFrame: 0, endFrame: 24)
        let body = SceneObject(name: "Tower", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1, 0]), kind: .mesh(.init(meshID: mesh.meshID,
            skinBinding: .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: Transform(translation: [0, 1, 0]).matrix, skeleton: rig))))
        try run(.addObject(object: body, mesh: mesh, meshName: "Tower"), &doc)
        doc.skeletons[rig.id] = rig
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        for (i, joint) in ids.enumerated() {
            for (frame, size) in sizes { try run(.insertKeyframe(clipID: clip.id, target: .jointScale(rig.id, joint), keyframe: .init(tick: clip.tick(atFrame: frame), value: .vec3(size))), &doc) }
            for (frame, angle) in [(0, 0.0), (24, 7.0 + Double(i))] {
                try run(.insertKeyframe(clipID: clip.id, target: .jointRotation(rig.id, joint), keyframe: .init(tick: clip.tick(atFrame: frame), value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: angle)))), &doc)
            }
        }
        return (doc, body.id)
    }

    func testBonesThatKeepTheirSizeAreExactAtTheEndOfALongChain() throws {
        let (doc, _) = try chain(sizes: [(0, [1, 1, 1])])
        try compare(doc, USDImporter.importUSD(data: Data(text(doc).utf8)).snapshot, ["Tower"], note: "long chain, still sizes")
    }

    /// Between 0.5 and 1 half precision has steps of 1/2048, so one size is off by up to 1/4096 of itself. Five bones in a row of two meters can add up to about
    /// 2 m × 5 / 4096 = 2.4 mm at worst. This limit belongs to USD and counts only while sizes change.
    func testBonesThatChangeTheirSizeStayWithinTheStepsOfTheFormat() throws {
        let (doc, _) = try chain(sizes: [(0, [1, 1, 1]), (24, [0.83, 0.91, 0.77])])
        let worst = try compare(doc, USDImporter.importUSD(data: Data(text(doc).utf8)).snapshot, ["Tower"], within: 2.4e-3, note: "long chain, changing sizes")
        XCTAssertGreaterThan(worst, 0)
    }

    // MARK: - Faces without an armature

    /// The head of a ready-made character without its bones, carried by a turning cart.
    private func head() throws -> (doc: DocumentSnapshot, id: ObjectID) {
        let made = try hero([.idle])
        var doc = try talking(made.doc, made.id, made.clip)
        guard case .mesh(var data)? = doc.objects[made.id]?.kind else { throw XCTSkip("No mesh") }
        data.skinBinding = nil
        doc.objects[made.id]?.kind = .mesh(data)
        let clip = try XCTUnwrap(doc.clips[made.clip])
        for (frame, place) in [(0, V.zero), (clip.endFrame, V(0.5, 0.2, 0))] {
            try run(.insertKeyframe(clipID: clip.id, target: .objectTranslation(made.id), keyframe: .init(tick: clip.tick(atFrame: frame), value: .vec3(place))), &doc)
        }
        doc.renderSettings.activeClipID = clip.id
        return (doc, made.id)
    }

    func testAFaceWithoutAnArmatureMoves() throws {
        let (doc, id) = try head(), made = try text(doc, only: [id])
        XCTAssertTrue(made.contains("def SkelRoot \"Hero\"") && made.contains("blendShapeWeights.timeSamples"))
        let report = USDExporter.preflightUSDExport(snapshot: doc, options: .init(selectedObjectIDs: [id]))
        XCTAssertTrue(report.informationalNotes.contains { $0.contains("Moving shape keys") && $0.contains("Hero") }, "\(report.informationalNotes)")
        try compare(doc, USDImporter.importUSD(data: Data(made.utf8)).snapshot, ["Hero"], note: "face without an armature")
        try withFile("usda") { file in
            try Data(made.utf8).write(to: file)
            let check = try tool("usdchecker", [file.path])
            XCTAssertEqual(check.code, 0, "\(check.text.prefix(800))")
        }
    }

    func testAFaceAtRestAndASinglePoseStayPlainGeometry() throws {
        var (doc, id) = try head()
        let still = try USDExporter.exportUSDA(snapshot: doc, options: options(doc, only: [id], frame: 7)).usdaString
        XCTAssertFalse(still.contains("Skel"))
        // Without keys for the face, and without blinking, nothing of it moves.
        doc = doc.withoutBlinking()
        doc.propertyAnimation = nil
        for (clip, value) in doc.clips { doc.clips[clip]?.tracks = value.tracks.filter { if case .shapeKeyWeight = $0.target { return false } else { return true } } }
        XCTAssertFalse(try text(doc, only: [id]).contains("Skel"))
    }

    func testASinglePoseOfACharacterHasNoSkeleton() throws {
        let (doc, _, _, clip) = try hero([.walk]), made = try USDExporter.exportUSDA(snapshot: doc, options: options(doc, frame: 9)).usdaString
        XCTAssertFalse(made.contains("Skel"))
        let file = try USDImporter.importUSD(data: Data(made.utf8)).snapshot
        let packet = SceneEvaluator().evaluate(snapshot: file, clipID: nil, frame: 0, quality: .full), instance = try XCTUnwrap(packet.instances.first { $0.name == "Hero" })
        let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
        let shown = withExtendedLifetime(mesh) { mesh.vertices.map { instance.worldMatrix.transformPoint(V(Double($0.position.x), Double($0.position.y), Double($0.position.z))) } }
        same(try points(doc, "Hero", clip: XCTUnwrap(doc.clips[clip]), frame: 9, isRead: false), shown, close, "one pose")
    }

    // MARK: - What a skeleton cannot carry

    /// Subdividing makes points that follow no bone, so the finished shape is written for each frame.
    func testSubdividedCharactersMoveWithoutASkeleton() throws {
        var (doc, id) = try chain(sizes: [(0, [1, 1, 1])])
        doc.objects[id]?.kind = try { guard case .mesh(var data)? = doc.objects[id]?.kind else { throw XCTSkip("No mesh") }
            data.modifiers = [ModifierSpec(name: "Smooth", kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))]
            return .mesh(data) }()
        for selected in [nil, Set([id])] {
            let report = USDExporter.preflightUSDExport(snapshot: doc, options: .init(selectedObjectIDs: selected))
            XCTAssertEqual(report.errors.map(\.message), [])
            let loss = try XCTUnwrap(report.losses.first { $0.message.contains("‘Tower’") }, "\(report.losses.map(\.message))")
            XCTAssertEqual(loss.affectedEntities, ["Tower"])
            XCTAssertTrue(loss.message.contains("follow no bone") && loss.message.contains("To keep the skeleton"), loss.message)
        }
        // The same words reach the app, tools and scripts, which all ask here.
        XCTAssertTrue(ExchangeRegistry.preflight(.usdz, snapshot: doc).losses.contains { $0.message.contains("‘Tower’") && $0.message.contains("follow no bone") })
        let made = try text(doc)
        XCTAssertTrue(made.contains("points.timeSamples"))
        let file = try USDImporter.importUSD(data: Data(made.utf8)).snapshot, clip = try XCTUnwrap(doc.clips.values.first), copy = try XCTUnwrap(file.clips.values.first)
        for frame in [0, 6, 13, 24] { same(try points(doc, "Tower", clip: clip, frame: frame, isRead: false), try points(file, "Tower", clip: copy, frame: frame, isRead: true), close, "subdivided at \(frame)") }
    }

    /// One character that cannot be written is named, and the rest of the scene goes out.
    func testWhatCannotBeWrittenIsNamedAndTheRestGoesOut() throws {
        var (doc, id) = try chain(sizes: [(0, [1, 1, 1])])
        guard case .mesh(var data)? = doc.objects[id]?.kind else { return XCTFail("No mesh") }
        data.modifiers = [ModifierSpec(name: "Smooth", kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))]
        doc.objects[id]?.kind = .mesh(data)
        let mesh = MeshHandle.cube(size: [1, 1, 1]), box = SceneObject(name: "Box", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        try run(.addObject(object: box, mesh: mesh, meshName: "Box"), &doc)
        try MeshMotionExport.$maximumPoints.withValue(10) {
            let report = USDExporter.preflightUSDExport(snapshot: doc)
            XCTAssertEqual(report.errors.map(\.message), [])
            let loss = try XCTUnwrap(report.losses.first { $0.message.contains("‘Tower’ is left out") }, "\(report.losses.map(\.message))")
            XCTAssertEqual(loss.affectedEntities, ["Tower"])
            XCTAssertEqual(loss.code, .hierarchy)
            XCTAssertTrue(loss.message.contains("follow no bone") && loss.message.contains("too many points") && loss.message.contains("export a single pose"), loss.message)
            XCTAssertThrowsError(try USDExporter.exportUSDA(snapshot: doc), "Nobody loses an object without agreeing to it.")
            let file = try USDImporter.importUSD(data: Data(text(doc).utf8)).snapshot
            XCTAssertEqual(file.objects.values.filter { $0.kind.meshData != nil }.map(\.name), ["Box"])
            // Alone, there is nothing else to write.
            let alone = USDExporter.preflightUSDExport(snapshot: doc, options: .init(selectedObjectIDs: [id]))
            XCTAssertTrue(alone.errors.contains { $0.targetEntity == id.uuidString && $0.message.contains("‘Tower’ cannot be written") && $0.suggestedAction != nil }, "\(alone.errors.map(\.message))")
        }
    }

    /// Scenes without bones and shape keys do not reach the new code at all.
    func testOtherScenesHaveNoCharacters() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [1, 1, 1]), box = SceneObject(name: "Box", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        try run(.addObject(object: box, mesh: mesh, meshName: "Box"), &doc)
        XCTAssertTrue(USDCharacters.members(of: doc, in: [box.id]).isEmpty && USDCharacters.faces(of: doc, in: [box.id]).isEmpty)
        XCTAssertFalse(try text(doc).contains("Skel"))
    }
}

private struct MTLFloat3 {
    let x: Float, y: Float, z: Float
    var simd: SIMD3<Float> { [x, y, z] }
}
