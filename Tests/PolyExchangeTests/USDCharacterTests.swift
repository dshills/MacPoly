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
    /// Quads are cut along the diagonal that suits the pose, so the triangles need the points of a few faces in another order later on. `order` keeps that of the first frame.
    private func points(_ doc: DocumentSnapshot, _ name: String, clip: AnimationClip, frame: Int, isRead: Bool, order: [UInt64]? = nil) throws -> [V] {
        let found = try numbered(doc, name, clip: clip, frame: frame, isRead: isRead)
        guard let order else { return found.map(\.place) }
        let places = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.place) })
        XCTAssertEqual(places.count, order.count)
        return try order.map { try XCTUnwrap(places[$0]) }
    }
    private func numbered(_ doc: DocumentSnapshot, _ name: String, clip: AnimationClip, frame: Int, isRead: Bool) throws -> [(id: UInt64, place: V)] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        let instance = try XCTUnwrap(packet.instances.first { $0.name == name }, "\(name) in \(packet.instances.map(\.name))")
        let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
        return withExtendedLifetime(mesh) {
            var seen = Set<UInt64>()
            let once = mesh.vertices.filter { seen.insert($0.vertexID).inserted }
            return (isRead ? once.sorted { $0.vertexID < $1.vertexID } : once)
                .map { ($0.vertexID, instance.worldMatrix.transformPoint(V(Double($0.position.x), Double($0.position.y), Double($0.position.z)))) }
        }
    }

    /// The largest distance between a point in the scene and the same point in the file, over all frames. Names in USD have no spaces.
    @discardableResult
    private func compare(_ doc: DocumentSnapshot, _ file: DocumentSnapshot, _ names: [String], within limit: Double? = nil, note: String, line: UInt = #line) throws -> Double {
        let id = try XCTUnwrap(doc.renderSettings.activeClipID ?? doc.clips.keys.min()), clip = try XCTUnwrap(doc.clips[id]), copy = try XCTUnwrap(file.clips.values.first)
        XCTAssertEqual(copy.fps, clip.fps, line: line)
        var worst = 0.0, moved = 0.0
        for name in names {
            let start = try numbered(doc, name, clip: clip, frame: clip.startFrame, isRead: false), order = start.map(\.id), first = start.map(\.place)
            for frame in clip.startFrame...clip.endFrame {
                let a = try points(doc, name, clip: clip, frame: frame, isRead: false, order: order), b = try points(file, name.replacingOccurrences(of: " ", with: "_"), clip: copy, frame: frame, isRead: true)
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

    /// A skirt swings with bones of its own, and those have to arrive with their motion too.
    func testASwingingSkirtMovesTheSame() throws {
        var (doc, id, rigID, clipID) = try hero([.run])
        let made = try doc.ruffleCommand(Ruffle(.waist).swinging(0.7, 0.35), on: id)
        try run(HairMotion.adding(to: made.command, of: rigID, in: doc), &doc)
        let skirt = try XCTUnwrap(doc.objects[made.id]?.name), bones = try XCTUnwrap(doc.skeletons[rigID]).joints.filter { $0.name.hasPrefix("Cloth ") }
        XCTAssertEqual(bones.count, 16)
        let written = try text(doc)
        XCTAssertEqual(written.components(separatedBy: "def Skeleton ").count, 2, "Skirt and body share one skeleton.")
        let file = try USDImporter.importUSD(data: Data(written.utf8)).snapshot, rig = try XCTUnwrap(file.skeletons.values.first), clip = try XCTUnwrap(file.clips.values.first)
        let arrived = rig.joints.filter { $0.name.hasPrefix("Cloth_") }
        XCTAssertEqual(arrived.count, bones.count)
        // The bones that swing in the scene swing in the file.
        let before = try XCTUnwrap(doc.clips[clipID])
        func swings(_ clip: AnimationClip, _ rig: SkeletonID, _ bones: [JointNode]) -> Int {
            bones.filter { bone in
                clip.tracks.contains { track in
                    guard track.target == .jointRotation(rig, bone.id) else { return false }
                    return track.keyframes.contains { key in if case .quat(let q) = key.value { return q.angularDistanceRadians(to: bone.restLocalTransform.rotation) > 0.05 } else { return false } }
                }
            }.count
        }
        let moving = swings(before, rigID, bones)
        XCTAssertGreaterThan(moving, 4)
        XCTAssertEqual(swings(clip, rig.id, arrived), moving)
        try compare(doc, file, [skirt], note: "swinging skirt")
        // Skin below the skirt is left out. The scene decides that anew in poses that bend a face far, so there the edge of the hidden skin moves a little,
        // while the file keeps one edge. The body is compared with all of its skin.
        guard var data = doc.objects[id]?.kind.meshData else { return XCTFail("The body is missing.") }
        XCTAssertFalse(data.modifiers.isEmpty)
        data.modifiers = []
        doc.objects[id]?.kind = .mesh(data)
        try compare(doc, USDImporter.importUSD(data: Data(text(doc).utf8)).snapshot, ["Hero", skirt], note: "body below a swinging skirt")
    }

    func testEveryKindOfFileHoldsTheCharacter() throws {
        let (doc, _, _, clip) = try hero([.walk])
        for ending in ["usd", "usda", "usdc", "usdz"] {
            try withFile(ending) { file in
                _ = try USDLayerExchange.write(doc, to: file, options: options(doc))
                let copy = try ExchangeRegistry.read(XCTUnwrap(ExchangeFormat(rawValue: ending)), from: file, authorizedRoot: file.deletingLastPathComponent()).snapshot
                XCTAssertEqual(copy.clips.values.first?.name, doc.clips[clip]?.name, ending)
                try compare(doc, copy, ["Hero"], note: ending)
            }
        }
    }

    // MARK: - Apple's tools

    func testAppleToolsAcceptTheFiles() throws {
        let made = try hero([.walk], at: [1, 0, 0]), doc = try talking(made.doc, made.id, made.clip), usda = try text(doc)
        for ending in ["usd", "usda", "usdz"] {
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
            let skeleton = try XCTUnwrap(bind.skeleton)
            // The file binds the motion to the skeleton, so Model I/O keeps it there and not at the mesh.
            let played = skeleton.components.lazy.compactMap { ($0 as? MDLAnimationBindComponent)?.jointAnimation }.first ?? bind.jointAnimation
            let motion = try XCTUnwrap(played as? MDLPackedJointAnimation)
            let paths = skeleton.jointPaths, count = paths.count
            XCTAssertEqual(motion.jointPaths, paths)
            let inverse = skeleton.jointBindTransforms.double4x4Array.map(\.inverse)
            XCTAssertEqual(inverse.count, count)
            let places = try XCTUnwrap(mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3))
            let joints = try XCTUnwrap(mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeJointIndices, as: .uShort4))
            let weights = try XCTUnwrap(mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeJointWeights, as: .float4))
            let times = motion.rotations.keyTimes.map(\.doubleValue)
            // The key that closes a loop lies one frame after the last picture and is in the file too.
            XCTAssertEqual(times.count, max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame) - clip.startFrame + 1)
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
        // Names in USD have only letters, digits and underscores.
        XCTAssertEqual(copy.joints.map(\.name).sorted(), rig.joints.map { String($0.name.map { $0.isLetter || $0.isNumber ? $0 : "_" }) }.sorted())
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

    func testChosenUSDActionsKeepNamesMotionAndReplacementIdentity() throws {
        var doc = try chain(sizes: []).doc
        let rig = try XCTUnwrap(doc.skeletons.values.first)
        let joint = try XCTUnwrap(rig.joints.first)
        func action(_ name: String, _ start: Int, _ end: Int, _ angle: Double) -> AnimationClip {
            var clip = AnimationClip(name: name, startFrame: start, endFrame: end)
            clip.tracks = [AnimationTrack(target: .jointRotation(rig.id, joint.id), keyframes: [
                Keyframe(tick: clip.startTick, value: .quat(.identity)),
                Keyframe(tick: clip.endTick, value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: angle)))
            ])]
            return clip
        }
        func check(_ url: URL, _ reach: AnimationClip, _ retract: AnimationClip) throws {
            doc.clips = [reach.id: reach, retract.id: retract]
            var files = [ExchangeImportResult]()
            for clip in [reach, retract] {
                doc.renderSettings.activeClipID = clip.id == reach.id ? retract.id : reach.id
                let file = url.deletingLastPathComponent().appendingPathComponent("\(files.count).usda")
                let options = USDExportOptions(clipID: clip.id)
                let report = USDExporter.preflightUSDExport(snapshot: doc, options: options)
                XCTAssertFalse(report.isBlocked, "\(report.errors)")
                let written = try USDLayerExchange.write(doc, to: file, options: options)
                XCTAssertEqual(written.requiredLossCodes, report.requiredLossCodes)
                let text = try String(contentsOf: file, encoding: .utf8)
                XCTAssertTrue(text.contains("def SkelAnimation \"Animation\""))
                XCTAssertTrue(text.contains("displayName = \"\(clip.name)\""))
                files.append(try SceneImportSettings().read(file))
            }
            for order in [files, Array(files.reversed())] {
                let scene = try SceneImportPlan.add(order, to: .makeEmpty()).snapshot
                XCTAssertEqual(scene.clips.values.map(\.name).sorted(), ["Reach", "Retract"])
                XCTAssertEqual(scene.skeletons.count, 2)
                for original in [reach, retract] {
                    let clip = try XCTUnwrap(scene.clips.values.first { $0.name == original.name })
                    XCTAssertEqual([clip.startFrame, clip.endFrame], [original.startFrame, original.endFrame])
                    let owner = try XCTUnwrap(scene.skeletons.values.first { clip.moves($0.id, in: scene) })
                    let root = try XCTUnwrap(owner.joints.first)
                    for frame in original.startFrame...original.endFrame {
                        let a = AnimationEvaluator.evaluate(snapshot: doc, clipID: original.id, frame: frame)
                        let b = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame)
                        let expected = try XCTUnwrap(a.jointRotations[joint.id])
                        let actual = b.jointRotations[root.id] ?? root.restLocalTransform.rotation
                        XCTAssertLessThan(expected.angularDistanceRadians(to: actual), 1e-5)
                    }
                }
                let again = try SceneImportPlan.add(order, to: scene, replacing: [.init(), .init()]).snapshot
                XCTAssertEqual(again.clips, scene.clips)
                XCTAssertEqual(again.objectOrder, scene.objectOrder)
            }
        }
        var reach = action("Reach", 7, 15, 54), retract = action("Retract", 31, 43, -78)
        try withFile("usda") { try check($0, reach, retract) }
        // Labels follow the selected clip ID, independently of its range, motion and active sibling.
        swap(&reach.name, &retract.name)
        try withFile("usda") { try check($0, reach, retract) }
    }

    func testUSDActionDisplayNameEscapingAndFallback() throws {
        var doc = try chain(sizes: []).doc
        let id = try XCTUnwrap(doc.renderSettings.activeClipID)
        let name = "Cafe\u{301} / \"腕\" \\ Bend\n2"
        doc.clips[id]?.name = name
        let stage = try text(doc)
        let file = try USDImporter.importUSD(data: Data(stage.utf8)).snapshot
        let clip = try XCTUnwrap(file.clips.values.first)
        XCTAssertEqual(Array(clip.name.utf8), Array(name.utf8))
        try withFile("usda") { url in
            try Data(stage.utf8).write(to: url)
            let flattened = try tool("usdcat", ["--flatten", url.path])
            XCTAssertEqual(flattened.code, 0, flattened.text)
            let reopened = try USDImporter.importUSD(data: Data(flattened.text.utf8)).snapshot
            XCTAssertEqual(Array(try XCTUnwrap(reopened.clips.values.first).name.utf8), Array(name.utf8))
        }
        let legacy = stage.components(separatedBy: "\n").filter { !$0.contains("displayName = ") }.joined(separator: "\n")
        XCTAssertEqual(try USDImporter.importUSD(data: Data(legacy.utf8)).snapshot.clips.values.first?.name, "Animation")
    }

    func testBonesThatKeepTheirSizeAreExactAtTheEndOfALongChain() throws {
        let (doc, _) = try chain(sizes: [(0, [1, 1, 1])])
        try compare(doc, USDImporter.importUSD(data: Data(text(doc).utf8)).snapshot, ["Tower"], note: "long chain, still sizes")
    }

    /// The points that the numbers in the file give, by the rules of UsdSkel. They are worked out here, without MacPoly's own reader.
    private func skinned(_ made: String, frames: ClosedRange<Int>) throws -> [[V]] {
        func after(_ start: String) throws -> Substring {
            let found = try XCTUnwrap(made.range(of: start), start)
            return made[found.upperBound...].prefix { $0 != "\n" }
        }
        func numbers(_ text: Substring) -> [Double] { text.split { !"-+.e0123456789".contains($0) }.compactMap { Double($0) } }
        func samples(_ start: String) throws -> [[Double]] {
            let list = try after(start + ".timeSamples = {").split(separator: "]").compactMap { part in part.firstIndex(of: "[").map { numbers(part[$0...]) } }
            XCTAssertEqual(list.count, frames.count, start)
            return list
        }
        func matrices(_ list: [Double]) -> [simd_double4x4] {
            stride(from: 0, to: list.count, by: 16).map { at in simd_double4x4((0..<4).map { SIMD4(list[at + $0 * 4], list[at + $0 * 4 + 1], list[at + $0 * 4 + 2], list[at + $0 * 4 + 3]) }) }
        }
        func triple(_ list: [Double], _ i: Int) -> V { V(list[i * 3], list[i * 3 + 1], list[i * 3 + 2]) }
        let paths = try after("uniform token[] joints = ").split(separator: "\"").filter { $0.contains("Bone") }.map(String.init)
        let bind = try matrices(numbers(after("bindTransforms = "))), place = try XCTUnwrap(matrices(numbers(after("geomBindTransform = "))).first)
        // Bones that only turn keep one place, which is then written once.
        let still = try numbers(after("float3[] translations = ")), moves = made.contains("translations.timeSamples") ? try samples("translations") : frames.map { _ in still }
        let turns = try samples("rotations"), sizes = try samples("half3[] scales")
        let points = try numbers(after("point3f[] points = ")), joints = try numbers(after("skel:jointIndices = ").prefix { $0 != "]" }).map { Int($0) }
        let weights = try numbers(after("skel:jointWeights = ").prefix { $0 != "]" })
        XCTAssertEqual([bind.count, joints.count, weights.count], [paths.count, points.count / 3 * 4, points.count / 3 * 4])
        return frames.map { frame in
            let at = frame - frames.lowerBound
            var worlds = [String: simd_double4x4](), change = [simd_double4x4]()
            for (i, path) in paths.enumerated() {
                let turn = Quatd(x: turns[at][i * 4 + 1], y: turns[at][i * 4 + 2], z: turns[at][i * 4 + 3], w: turns[at][i * 4]), size = triple(sizes[at], i)
                // The size as a program gets it, with half precision.
                let own = Transform(translation: triple(moves[at], i), rotation: turn, scale: V(Double(Float16(size.x)), Double(Float16(size.y)), Double(Float16(size.z)))).matrix
                let world = (worlds[path.split(separator: "/").dropLast().joined(separator: "/")] ?? matrix_identity_double4x4) * own
                worlds[path] = world
                change.append(world * bind[i].inverse * place)
            }
            return (0..<points.count / 3).map { p in
                (0..<4).reduce(V.zero) { $0 + weights[p * 4 + $1] * change[joints[p * 4 + $1]].transformPoint(triple(points, p)) }
            }
        }
    }

    /// Between 0.5 and 1 half precision has steps of 1/2048, so one size is off by up to 1/4096 of itself. Five bones in a row of two meters can add up to about
    /// 2 m × 5 / 4096 = 2.4 mm at worst. This limit belongs to USD and counts only while sizes change.
    func testBonesThatChangeTheirSizeStayWithinTheStepsOfTheFormat() throws {
        let (doc, _) = try chain(sizes: [(0, [1, 1, 1]), (24, [0.83, 0.91, 0.77])]), made = try text(doc), clip = try XCTUnwrap(doc.clips.values.first)
        let start = try numbered(doc, "Tower", clip: clip, frame: 0, isRead: false), order = start.map(\.id), first = start.map(\.place)
        var worst = 0.0, moved = 0.0
        for (frame, found) in try skinned(made, frames: 0...24).enumerated() {
            let wanted = try points(doc, "Tower", clip: clip, frame: frame, isRead: false, order: order)
            worst = max(worst, FBXFixture.distance(wanted, found))
            moved = max(moved, FBXFixture.distance(first, wanted))
        }
        print("USD characters, long chain, changing sizes: largest difference \(worst * 1000) mm, largest movement \(moved) m")
        XCTAssertGreaterThan(moved, 0.01)
        XCTAssertGreaterThan(worst, 0)
        XCTAssertLessThan(worst, 2.4e-3)
        // Opened in MacPoly again, the bones still change their size.
        let read = try USDImporter.importUSD(data: Data(made.utf8))
        XCTAssertEqual(read.warnings.filter { $0.contains("size") || $0.contains("scale") }, [])
        try compare(doc, read.snapshot, ["Tower"], within: 2.4e-3, note: "changing sizes, opened again")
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

    /// A key that is limited to an area goes out as it shows, not with its whole shape.
    func testAKeyLimitedToAnAreaMovesOnlyThere() throws {
        var (doc, id) = try head()
        let data = try XCTUnwrap(doc.objects[id]?.kind.meshData), key = try XCTUnwrap(data.shapeKeys.first { $0.name == "jawOpen" })
        let moved = key.vertexDeltas.keys.sorted(), half = Dictionary(uniqueKeysWithValues: moved.prefix(moved.count / 2).map { ($0, Float(1)) })
        try run(doc.prepareShapeKeys(.limit(key.id, to: .points(half)), on: id).command, &doc)
        let shown = try XCTUnwrap(doc.objects[id]?.kind.meshData?.shownShapeKeys().first { $0.id == key.id })
        XCTAssertNotEqual(shown.vertexDeltas, key.vertexDeltas, "The area must change the shape, or this test shows nothing.")
        try compare(doc, USDImporter.importUSD(data: Data(text(doc, only: [id]).utf8)).snapshot, ["Hero"], note: "key with an area")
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

    /// The chain with other modifiers on its mesh.
    private func chain(_ kinds: [ModifierKind], creased: Float? = nil) throws -> (doc: DocumentSnapshot, id: ObjectID) {
        var (doc, id) = try chain(sizes: [(0, [1, 1, 1])])
        guard case .mesh(var data)? = doc.objects[id]?.kind else { throw ExchangeError.invalidInput("No mesh") }
        data.modifiers = kinds.map { ModifierSpec(kind: $0) }
        doc.objects[id]?.kind = .mesh(data)
        if let creased, let mesh = doc.meshes[data.meshID] {
            let edges = mesh.edges.prefix(4).map(\.id)
            doc.meshes[data.meshID] = try mesh.settingCreases(edgeIDs: edges, weights: edges.map { _ in creased })
        }
        return (doc, id)
    }

    private func smooth(_ levels: Int = 2, pins: Bool = false) -> ModifierKind { .subdivide(levels: levels, viewportLevels: 1, preserveBoundaries: true, pinBoundaryCorners: pins) }

    /// Solidify makes points that follow no bone, so the finished shape is written for each frame.
    func testCharactersWithNewPointsMoveWithoutASkeleton() throws {
        let made = try chain([.solidify(thickness: 0.02, offset: 1, createRim: true)]), doc = made.doc, id = made.id
        for selected in [nil, Set([id])] {
            let report = USDExporter.preflightUSDExport(snapshot: doc, options: .init(selectedObjectIDs: selected))
            XCTAssertEqual(report.errors.map(\.message), [])
            let loss = try XCTUnwrap(report.losses.first { $0.message.contains("‘Tower’") }, "\(report.losses.map(\.message))")
            XCTAssertEqual(loss.affectedEntities, ["Tower"])
            XCTAssertTrue(loss.message.contains("follow no bone") && loss.message.contains("To keep the skeleton"), loss.message)
        }
        // The same words reach the app, tools and scripts, which all ask here.
        XCTAssertTrue(ExchangeRegistry.preflight(.usdz, snapshot: doc).losses.contains { $0.message.contains("‘Tower’") && $0.message.contains("follow no bone") })
        try assertFinishedShapes(doc, "solidify")
    }

    private func assertFinishedShapes(_ doc: DocumentSnapshot, _ note: String, line: UInt = #line) throws {
        let made = try text(doc, line: line)
        XCTAssertTrue(made.contains("points.timeSamples"), note, line: line)
        XCTAssertFalse(made.contains("catmullClark"), note, line: line)
        let file = try USDImporter.importUSD(data: Data(made.utf8)).snapshot, clip = try XCTUnwrap(doc.clips.values.first), copy = try XCTUnwrap(file.clips.values.first)
        for frame in [0, 6, 13, 24] { same(try points(doc, "Tower", clip: clip, frame: frame, isRead: false), try points(file, "Tower", clip: copy, frame: frame, isRead: true), close, "\(note) at \(frame)", line: line) }
    }

    // MARK: - Smoothing by the other program

    func testSplitSubdivisionMotionMustFitTheUSDMesh() throws {
        for panel in [AnimatedPanel.bend, .mix, .remote] {
            for mixed in [false, true] {
                let doc = try panel.scene(mixed: mixed)
                try checkSampledPanel(panel, in: doc, format: .usda, mixed: mixed)
            }
        }
        let bend = try AnimatedPanel.bend.scene(mixed: true)
        try checkSampledPanel(.bend, in: bend, format: .usdz, mixed: true)
        let selected = SelectionState(selectedObjectIDs: [try XCTUnwrap(bend.objectOrder.last)])
        XCTAssertFalse(ExchangeRegistry.preflight(.usda, snapshot: bend, selection: selected).isBlocked)
        let pose = try USDExporter.exportUSDA(snapshot: bend, options: options(bend, frame: 1)).usdaString
        XCTAssertFalse(pose.contains("catmullClark"))
        XCTAssertFalse(pose.contains("points.timeSamples"))
    }

    private func checkSampledPanel(_ panel: AnimatedPanel, in doc: DocumentSnapshot, format: ExchangeFormat, mixed: Bool) throws {
        let id = try XCTUnwrap(doc.objectOrder.first)
        let data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let cage = try XCTUnwrap(doc.meshes[data.meshID])
        let expected = panel.poses.map { PanelSubdivision(cage, keys: data.shapeKeys, weights: $0) }
        let evaluator = SceneEvaluator()
        var triangles = [Int]()
        for (frame, pose) in expected.enumerated() {
            let packet = evaluator.evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, frame: frame, quality: .full)
            XCTAssertFalse(packet.hasBlockingErrors)
            let item = try XCTUnwrap(packet.instances.first { $0.objectID == id })
            let surface = try XCTUnwrap(packet.meshes[item.contentKey])
            try pose.check(surface.meshHandle, "\(panel) frame \(frame)")
            // USD uses the first frame's triangle cuts over the same ordered quad corners.
            if frame == 0 {
                triangles = surface.displayMesh.indices.map(Int.init)
                XCTAssertEqual(triangles.count, pose.corners.count / 4 * 6)
            }
        }
        try withFile(format.rawValue) { url in
            let report = ExchangeRegistry.preflight(format, snapshot: doc)
            XCTAssertFalse(report.isBlocked, "\(report.errors)")
            try ExchangeRegistry.write(format, snapshot: doc, to: url, approved: report.requiredLossCodes)
            if format == .usda {
                let layer = try USDReader(Data(contentsOf: url))
                let mesh = try XCTUnwrap(layer.prims.values.first { $0.properties["points"]?.samples != nil })
                let samples = layer.samples(try XCTUnwrap(mesh.properties["points"]?.samples))
                XCTAssertEqual(samples.map(\.time), expected.indices.map(Double.init))
                let counts = layer.integers(try XCTUnwrap(mesh.properties["faceVertexCounts"]?.value))
                XCTAssertEqual(counts, Array(repeating: 3, count: triangles.count / 3))
                XCTAssertEqual(layer.integers(try XCTUnwrap(mesh.properties["faceVertexIndices"]?.value)), triangles)
                for (sample, pose) in zip(samples, expected) {
                    let points = layer.triples(sample.value)
                    XCTAssertEqual(points.count, pose.corners.count)
                    XCTAssertLessThan(FBXFixture.distance(points, pose.corners), 1e-6, "\(panel) file frame \(sample.time)")
                }
            }
            let copy = try ExchangeRegistry.read(format, from: url, authorizedRoot: url.deletingLastPathComponent()).snapshot
            XCTAssertEqual(copy.objects.values.contains { $0.name == "Box" }, mixed)
            let object = try XCTUnwrap(copy.objects.values.first { $0.name == "Panel" })
            let mesh = try XCTUnwrap(object.kind.meshData.flatMap { copy.meshes[$0.meshID] })
            let index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            XCTAssertEqual(mesh.corners.map { index[$0.vertexID] ?? -1 }, triangles)
            let clip = try XCTUnwrap(copy.clips.values.first)
            let cache = try XCTUnwrap(copy.meshCaches[object.id])
            XCTAssertTrue(cache.isPlaying && cache.motion.matches(mesh))
            XCTAssertEqual(cache.motion.frameCount, expected.count)
            XCTAssertEqual([clip.startFrame, clip.endFrame], [0, expected.count - 1])
            for (frame, pose) in expected.enumerated() {
                // Compare by file index at the reopened clip time. The last remote
                // fold flattens two triangles, so display repair can hide points.
                let seconds = TimeClock.ticksToSeconds(clip.tick(atFrame: frame))
                let actual = cache.motion.positions(at: cache.place(at: seconds))
                XCTAssertEqual(actual.count, pose.corners.count)
                XCTAssertLessThan(FBXFixture.distance(actual, pose.corners), close, "\(panel) reopened frame \(frame)")
            }
        }
    }

    func testUSDRejectsChangingSplitConnectivityInCacheSamples() throws {
        // MeshMotionExport.posed rebuilds authored positions for each sample.
        // Each rebuild selects its own parents from those coordinates.
        var cached = try AnimatedPanel.bend.scene(mixed: true)
        let id = try XCTUnwrap(cached.objectOrder.first)
        let clip = try XCTUnwrap(cached.clips.values.first)
        let motion = try MotionRecording(cached, objectID: id).motion()
        cached.meshCaches[id] = MeshCache(motion: motion, name: "Bend")
        var loops = [[UInt64]]()
        for frame in 0...2 {
            let sample = try MeshMotionExport.posed(cached, [id], clip: clip, frame: frame)
            let packet = SceneEvaluator().evaluate(snapshot: sample, clipID: clip.id, frame: frame, quality: .full)
            XCTAssertFalse(packet.hasBlockingErrors)
            let item = try XCTUnwrap(packet.instances.first { $0.objectID == id })
            let mesh = try XCTUnwrap(packet.meshes[item.contentKey]?.meshHandle)
            loops.append(mesh.corners.map(\.vertexID))
        }
        XCTAssertEqual(loops.map(\.count), [16, 24, 16])
        XCTAssertEqual(loops[0], loops[2])
        try AnimatedPanel.bend.checkBlocked(.usda, cached)
        try AnimatedPanel.bend.checkBlocked(.usdz, cached)
    }

    func testFixedSubdivisionMotionInUSD() throws {
        let plain = try AnimatedPanel.lift.scene()
        let editable = try text(plain)
        XCTAssertTrue(editable.contains("catmullClark") && editable.contains("blendShapeWeights.timeSamples"))
        let split = try AnimatedPanel.splitLift.scene()
        let sampled = try text(split)
        XCTAssertFalse(sampled.contains("catmullClark"))
        XCTAssertTrue(sampled.contains("points.timeSamples"))
        let copy = try USDImporter.importUSD(data: Data(sampled.utf8)).snapshot
        let first = try XCTUnwrap(split.clips.values.first), second = try XCTUnwrap(copy.clips.values.first)
        for frame in 0...2 {
            let expected = try points(split, "Panel", clip: first, frame: frame, isRead: false)
            let got = try points(copy, "Panel", clip: second, frame: frame, isRead: true)
            for p in expected { XCTAssertLessThan(try XCTUnwrap(got.map { simd_distance($0, p) }.min()), close) }
            for p in got { XCTAssertLessThan(try XCTUnwrap(expected.map { simd_distance($0, p) }.min()), close) }
        }
        var still = split
        still.clips.removeAll()
        still.renderSettings.activeClipID = nil
        let geometry = try text(still)
        XCTAssertFalse(geometry.contains("catmullClark") || geometry.contains("points.timeSamples"))
    }

    func testSubdividedCharactersKeepTheirBones() throws {
        for pins in [false, true] { for creased in [nil, Float(1)] {
            let (doc, id) = try chain([smooth(pins: pins)], creased: creased), made = try text(doc), note = "corners \(pins), creases \(creased ?? 0)"
            XCTAssertTrue(made.contains("subdivisionScheme = \"catmullClark\"") && made.contains("interpolateBoundary = \"\(pins ? "edgeAndCorner" : "edgeOnly")\""), note)
            XCTAssertTrue(made.contains("def Skeleton ") && !made.contains("points.timeSamples") && !made.contains("normal3f[]"), note)
            XCTAssertTrue(made.contains("faceVertexCounts = [4, 4, 4, 4, 4, 4]"), "The faces stay as they are. \(note)")
            XCTAssertEqual(made.contains("creaseSharpnesses = [10, 10, 10, 10]"), creased != nil, note)
            let loss = try XCTUnwrap(USDExporter.preflightUSDExport(snapshot: doc).losses.first { $0.message.contains("Catmull-Clark") }, note)
            XCTAssertEqual(loss.affectedEntities, ["Tower"])
            XCTAssertTrue(loss.message.contains("Some programs show only the coarse mesh"), loss.message)

            // Smoothed here by the same number of levels, the file gives the same points in every frame.
            var file = try USDImporter.importUSD(data: Data(made.utf8)).snapshot
            let copy = try XCTUnwrap(file.objects.values.first { $0.kind.meshData?.skinBinding != nil })
            guard case .mesh(var data) = copy.kind else { return XCTFail(note) }
            XCTAssertEqual(data.modifiers.count, 1, note)
            data.modifiers = [ModifierSpec(kind: smooth(pins: pins))]
            file.objects[copy.id]?.kind = .mesh(data)
            // The importer leaves creases out and says so, so they are set again for this comparison.
            if creased != nil, let mesh = file.meshes[data.meshID], let own = doc.objects[id]?.kind.meshData.flatMap({ doc.meshes[$0.meshID] }) {
                func place(_ mesh: MeshHandle, _ id: UInt64) -> V { mesh.vertices.first { $0.id == id }.map { V($0.position.x, $0.position.y, $0.position.z) } ?? V(repeating: .nan) }
                let sharp = own.edges.prefix(4).map { [place(own, $0.v0), place(own, $0.v1)] }
                let world = file.worldMatrix(objectID: copy.id), home = doc.worldMatrix(objectID: id)
                let edges = mesh.edges.filter { edge in
                    let ends = [place(mesh, edge.v0), place(mesh, edge.v1)].map(world.transformPoint)
                    return sharp.contains { pair in let there = pair.map(home.transformPoint); return (0..<2).allSatisfy { i in ends.contains { simd_distance($0, there[i]) < 1e-3 } } }
                }.map(\.id)
                XCTAssertEqual(edges.count, 4, note)
                file.meshes[data.meshID] = try mesh.settingCreases(edgeIDs: edges, weights: edges.map { _ in 1 })
            }
            let clip = try XCTUnwrap(doc.clips.values.first), motion = try XCTUnwrap(file.clips.values.first)
            for frame in [0, 6, 13, 24] { same(try points(doc, "Tower", clip: clip, frame: frame, isRead: false), try points(file, copy.name, clip: motion, frame: frame, isRead: true), close, "\(note) at \(frame)") }
            try withFile("usda") { url in
                try Data(made.utf8).write(to: url)
                let check = try tool("usdchecker", [url.path])
                XCTAssertEqual(check.code, 0, "\(note): \(check.text.prefix(800))")
            }
        } }
    }

    /// The same smoothing written down by hand: the rules of Catmull and Clark for a cube, with and without a sharp ring.
    func testOurSmoothingFollowsThePublishedRules() throws {
        let cube = MeshHandle.cube(size: [2, 2, 2]), soft = try cube.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        func has(_ mesh: MeshHandle, _ p: V) -> Bool { withExtendedLifetime(mesh) { mesh.vertices.contains { simd_distance(V($0.position.x, $0.position.y, $0.position.z), p) < 1e-9 } } }
        // Face point: the middle. Edge point: the mean of two ends (1, 1) and two face points (1, 0), (0, 1). Corner: (F + 2R) / 3 with F = 1/3 and R = 2/3.
        XCTAssertTrue(has(soft, [1, 0, 0]) && has(soft, [0.75, 0.75, 0]) && has(soft, V(repeating: 5.0 / 9)))
        let top = cube.edges.filter { edge in [edge.v0, edge.v1].allSatisfy { id in cube.vertices.first { $0.id == id }!.position.y > 0 } }.map(\.id)
        XCTAssertEqual(top.count, 4)
        let ring = try cube.settingCreases(edgeIDs: top, weights: [1, 1, 1, 1]).applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        // A sharp edge keeps its middle, and a point between two sharp edges becomes 3/4 of itself and 1/8 of each neighbor.
        XCTAssertTrue(has(ring, [1, 1, 0]) && has(ring, [0.75, 1, 0.75]))
    }

    func testOtherSmoothingIsWrittenFrameByFrame() throws {
        // A part crease gets softer with each level in USD. A twist after smoothing cannot be carried by the coarse mesh.
        let part = try chain([smooth()], creased: 0.5).doc
        XCTAssertTrue(USDExporter.preflightUSDExport(snapshot: part).losses.contains { $0.message.contains("part crease") && $0.message.contains("set these creases to 0 or 1") })
        try assertFinishedShapes(part, "part crease")
        let after = try chain([smooth(), .simpleDeform(mode: .twist, axis: .y, angleDegrees: 40, factor: 0)]).doc
        try assertFinishedShapes(after, "twist after smoothing")
    }

    // MARK: - Characters without a clip

    /// The points of the file as it opens, against the plain geometry of a single pose, which is what USD held before.
    private func assertSamePose(_ doc: DocumentSnapshot, _ name: String, line: UInt = #line) throws {
        XCTAssertTrue(doc.clips.isEmpty, line: line)
        func shown(_ made: String) throws -> [V] {
            let file = try USDImporter.importUSD(data: Data(made.utf8)).snapshot
            let packet = SceneEvaluator().evaluate(snapshot: file, clipID: file.renderSettings.activeClipID, frame: 0, quality: .full)
            let instance = try XCTUnwrap(packet.instances.first { $0.name == name }), mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
            return withExtendedLifetime(mesh) { mesh.vertices.map { instance.worldMatrix.transformPoint(V(Double($0.position.x), Double($0.position.y), Double($0.position.z))) } }
        }
        let bones = try text(doc, line: line), plain = try USDExporter.exportUSDA(snapshot: doc, options: options(doc, frame: 0, line: line)).usdaString
        XCTAssertTrue(bones.contains("def Skeleton ") && !bones.contains("timeSamples"), line: line)
        XCTAssertFalse(plain.contains("Skel"), line: line)
        same(try shown(bones), try shown(plain), close, name, line: line)
    }

    func testACharacterWithoutAClipKeepsItsBonesAndItsPose() throws {
        var (doc, _, rigID, _) = try hero([.walk], at: [1, 0, 2], turn: 40)
        let walking = doc
        doc.clips = [:]
        doc.renderSettings.activeClipID = nil
        doc.propertyAnimation = nil
        try assertSamePose(doc, "Hero")
        // An arm raised by hand is part of the pose that the app shows.
        var rig = try XCTUnwrap(doc.skeletons[rigID])
        let arm = try XCTUnwrap(rig.joints.first { $0.name.lowercased().contains("arm") }, "\(rig.joints.map(\.name))")
        var raised = arm.restLocalTransform
        raised.rotation = Quatd(axis: [0, 0, 1], angleDegrees: 50) * raised.rotation
        let before = try text(doc)
        rig.poseOverrides[arm.id] = raised
        doc.skeletons[rigID] = rig
        XCTAssertNotEqual(try text(doc), before, "The arm moved.")
        try assertSamePose(doc, "Hero")

        // Reattaching the walk must not change the solved default pose of this placed character.
        var animated = walking
        animated.skeletons[rigID] = rig
        func untimed(_ source: DocumentSnapshot) throws -> [JointNode] {
            let file = try USDImporter.importUSD(data: Data(text(source).utf8)).snapshot
            return try XCTUnwrap(file.skeletons.values.first).joints
        }
        let still = try untimed(doc), moving = try untimed(animated)
        XCTAssertEqual(still.map(\.name), moving.map(\.name))
        XCTAssertEqual(still.map(\.restLocalTransform), moving.map(\.restLocalTransform))
    }

    /// A twist after the bones depends on the bent shape. No skeleton gives the same, so the pose stays plain geometry.
    func testAPoseThatNoSkeletonGivesStaysPlain() throws {
        var (doc, _) = try chain([.simpleDeform(mode: .twist, axis: .y, angleDegrees: 70, factor: 0)])
        for id in doc.skeletons.keys { for joint in doc.skeletons[id]!.joints.dropFirst() {
            doc.skeletons[id]!.poseOverrides[joint.id] = Transform(translation: joint.restLocalTransform.translation, rotation: Quatd(axis: [0, 0, 1], angleDegrees: 20))
        } }
        doc.clips = [:]
        doc.renderSettings.activeClipID = nil
        let report = USDExporter.preflightUSDExport(snapshot: doc)
        XCTAssertTrue(report.losses.contains { $0.message.contains("Skin weights") && $0.affectedEntities == ["Tower"] })
        XCTAssertFalse(try text(doc).contains("Skel"))
    }

    /// One character that cannot be written is named, and the rest of the scene goes out.
    func testWhatCannotBeWrittenIsNamedAndTheRestGoesOut() throws {
        var (doc, id) = try chain([.solidify(thickness: 0.02, offset: 1, createRim: true)])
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

/// The same animated cages exercise both public writers. The bend has no authored midpoint.
enum AnimatedPanel {
    case bend, mix, remote, lift, splitLift

    var poses: [[Double]] {
        switch self {
        case .bend, .lift, .splitLift: [[0], [0.5], [1]]
        case .mix, .remote: [[0, 0], [1, 0], [0, 1], [1, 1]]
        }
    }

    func scene(mixed: Bool = false) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let plane = MeshHandle.plane(segX: self == .remote ? 2 : 1)
        let mesh = self == .lift ? plane : try plane.transformVertices(vertexIDs: [plane.vertices[0].id],
            transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh
        XCTAssertEqual(mesh.hasQuadSplits, self != .lift)
        let v = mesh.vertices
        let keys: [ShapeKey]
        switch self {
        case .bend:
            keys = [.init(name: "Bend", vertexDeltas: [v[1].id: [-1, 0, 1.5], v[2].id: [0, 0, -2], v[3].id: [0.5, 0, -2]])]
        case .mix:
            keys = [.init(name: "X", vertexDeltas: [v[3].id: [-1.25, 0, 0]]),
                    .init(name: "Z", vertexDeltas: [v[3].id: [0, 0, -1.25]])]
        case .remote:
            keys = [.init(name: "Near", vertexDeltas: [v[2].id: [0, 0, 1.2]]),
                    .init(name: "Far", vertexDeltas: [v[5].id: [0, 0, -1.2]])]
        case .lift, .splitLift:
            keys = [.init(name: "Lift", vertexDeltas: Dictionary(uniqueKeysWithValues: v.map { ($0.id, [0, 1, 0]) }))]
        }
        let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 0, preserveBoundaries: true))
        let object = SceneObject(name: "Panel", collectionID: doc.rootCollectionID, kind: .mesh(.init(
            meshID: mesh.meshID, modifiers: [sub], shapeKeys: keys)))
        doc.objects[object.id] = object
        doc.meshes[mesh.meshID] = mesh
        doc.objectOrder = [object.id]
        if mixed {
            let box = MeshHandle.cube()
            let other = SceneObject(name: "Box", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: box.meshID)))
            doc.meshes[box.meshID] = box
            doc.objects[other.id] = other
            doc.objectOrder.append(other.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        var clip = AnimationClip(name: "Motion", fps: 24, startFrame: 0, endFrame: poses.count - 1)
        for (i, key) in keys.enumerated() {
            let frames = keys.count == 1 ? [0, 2] : [0, 1, 2, 3]
            let weights: [Double] = keys.count == 1 ? [0, 1] : (i == 0 ? [0, 1, 0, 1] : [0, 0, 1, 1])
            let samples = zip(frames, weights).map { Keyframe(tick: clip.tick(atFrame: $0), value: .scalar($1), interpolation: .linear) }
            clip.tracks.append(.init(target: .shapeKeyWeight(object.id, key.id), keyframes: samples))
        }
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        return doc
    }

    func checkBlocked(_ format: ExchangeFormat, _ doc: DocumentSnapshot) throws {
        let id = try XCTUnwrap(doc.objectOrder.first)
        let report = ExchangeRegistry.preflight(format, snapshot: doc)
        XCTAssertTrue(report.isBlocked, "\(self) \(format)")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).\(format.rawValue)")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try ExchangeRegistry.write(format, snapshot: doc, to: url, approved: Set(ExchangeLossCode.allCases))) { error in
            guard case ExchangeError.blocked(let refusal) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(refusal.errors.contains { $0.targetEntity.flatMap(UUID.init(uuidString:)) == id.rawValue })
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let issue = try XCTUnwrap(report.errors.first { $0.targetEntity.flatMap(UUID.init(uuidString:)) == id.rawValue })
        if format == .usda || format == .usdz { XCTAssertEqual(issue.code, "EXCHANGE_UNBAKED_MOTION") }
        XCTAssertTrue(issue.message.contains("Panel"))
        XCTAssertTrue(issue.suggestedAction?.contains("Alembic") == true)
    }
}

/// One Catmull-Clark step on the original strip of one or two quads. Compute
/// the stencil directly, without invoking split restoration or Subdivide.
struct PanelSubdivision {
    typealias Point = SIMD3<Double>
    let corners: [Point]
    private let indices: [Int]

    init(_ cage: MeshHandle, keys: [ShapeKey], weights: [Double]) {
        let p = withExtendedLifetime(cage) {
            cage.vertices.map { v in
                var point = Point(v.position.x, v.position.y, v.position.z)
                for (key, weight) in zip(keys, weights) { point += (key.vertexDeltas[v.id] ?? .zero) * weight }
                return point
            }
        }
        // Row-major plane vertices, with the shared interior edge joining 1 and 4.
        let rim = p.count == 4 ? [0, 2, 3, 1] : [0, 3, 4, 5, 2, 1]
        let faces = p.count == 4 ? [[0, 2, 3, 1]] : [[0, 3, 4, 1], [1, 4, 5, 2]]
        var points = p
        for (i, v) in rim.enumerated() {
            let a = rim[(i + rim.count - 1) % rim.count], b = rim[(i + 1) % rim.count]
            points[v] = p[v] * 0.75 + (p[a] + p[b]) * 0.125
        }
        let centers = faces.map { face in face.reduce(Point.zero) { $0 + p[$1] } / 4 }
        points += centers
        var edges = [SIMD2<Int>: Int]()
        func edge(_ a: Int, _ b: Int) -> Int {
            let pair = SIMD2(min(a, b), max(a, b))
            if let index = edges[pair] { return index }
            let index = points.count
            edges[pair] = index
            if faces.count == 2 && pair == SIMD2(1, 4) {
                points.append((p[a] + p[b] + centers[0] + centers[1]) / 4)
            } else {
                points.append((p[a] + p[b]) / 2)
            }
            return index
        }
        var order = [Int]()
        for (i, face) in faces.enumerated() {
            for (j, v) in face.enumerated() {
                order += [v, edge(v, face[(j + 1) % 4]), p.count + i, edge(v, face[(j + 3) % 4])]
            }
        }
        indices = order
        corners = order.map { points[$0] }
    }

    func check(_ mesh: MeshHandle, _ note: String) throws {
        defer { withExtendedLifetime(mesh) {} }
        XCTAssertEqual(mesh.faces.map(\.cornerCount), Array(repeating: 4, count: indices.count / 4), note)
        XCTAssertEqual(mesh.vertexCount, Set(indices).count, note)
        XCTAssertEqual(mesh.cornerCount, indices.count, note)
        var ids = [Int: UInt64]()
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, Point($0.position.x, $0.position.y, $0.position.z)) })
        for (i, corner) in mesh.corners.prefix(indices.count).enumerated() {
            let id = corner.vertexID
            if let previous = ids.updateValue(id, forKey: indices[i]) { XCTAssertEqual(previous, id, note) }
            XCTAssertLessThan(simd_distance(try XCTUnwrap(points[id]), corners[i]), 1e-6, note)
        }
        XCTAssertEqual(Set(ids.values).count, mesh.vertexCount, note)
    }
}
