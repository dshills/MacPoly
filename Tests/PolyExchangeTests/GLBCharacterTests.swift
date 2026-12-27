import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

/// A small game character as GLB. It works out every point from the glTF rules alone:
/// weight × bone in the world × inverse bind × point, wherever the mesh node is.
private struct GLBCharacter {
    struct Node {
        var name: String, parent: Int?
        var move = SIMD3<Double>.zero, turn = Quatd.identity, size = SIMD3<Double>.one
        var mesh: Int?, skin: Int?
        var matrix: simd_double4x4 { Transform(translation: move, rotation: turn, scale: size).matrix }
    }
    struct Part { var name: String, points: [SIMD3<Double>], weights: [[Double]] }
    struct Skin { var joints: [Int], name = "Body", binds: [simd_double4x4]? = nil }
    /// What a node does at a time in seconds.
    typealias Pose = (inout Node, Double) -> Void
    struct Move { var name = "Walk", length = 1.0, poses = [Int: Pose]() }

    var nodes = [Node](), parts = [Part](), skins = [Skin](), moves = [Move]()
    var rate = 30.0, curved = false, extra = [String: Any](), sampler = "LINEAR"
    /// Weight of the only shape key, which lifts every point by 20 cm.
    var smile: ((Double) -> Double)?
    /// Holes that leave two fans of faces on one point, and a face without area, as in many game characters.
    var pinched = false
    static let quarter = Quatd(axis: [1, 0, 0], angleDegrees: -90)

    /// A holder, four bones and a body. `unit` is the file's size of a metre, which the holder takes back.
    init(unit: Double = 1) {
        nodes = [Node(name: "Armature", parent: nil, size: SIMD3(repeating: 1 / unit)), Node(name: "Hips", parent: 0, move: [0, unit, 0]),
                 Node(name: "Spine", parent: 1, move: [0, 0.3 * unit, 0]), Node(name: "Head", parent: 2, move: [0, 0.3 * unit, 0]),
                 Node(name: "Arm", parent: 2, move: [0.2 * unit, 0.2 * unit, 0])]
        add("Body", Self.column(), joints: [1, 2, 3, 4]) { p in
            let a = min(1, max(0, (p.y - 1) / 0.4)), b = min(1, max(0, (p.y - 1.4) / 0.2)), arm = p.x > 0 && p.y > 1.3 && p.y < 1.7
            return [1 - a, a * (1 - b), a * b, 0].map { arm ? $0 / 2 : $0 }.dropLast() + [arm ? 0.5 : 0]
        }
        moves = [Move(poses: [
            1: { $0.move.y += 0.05 * unit * sin(6 * $1); $0.turn = Quatd(axis: [0, 1, 0], angleDegrees: 10 * sin(6 * $1)) },
            2: { $0.turn = Quatd(axis: [0, 0, 1], angleDegrees: 25 * sin(6 * $1)) }, 3: { $0.turn = Quatd(axis: [1, 0, 0], angleDegrees: -30 * sin(6 * $1)) },
            4: { $0.turn = Quatd(axis: [0, 0, 1], angleDegrees: 60 * sin(6 * $1)) },
        ])]
    }

    static func column(_ size: SIMD3<Double> = [0.15, 1.8, 0.15], from low: Double = 0) -> [SIMD3<Double>] {
        (0...6).flatMap { i in [[-1, -1], [1, -1], [1, 1], [-1, 1]].map { [size.x * $0[0], low + size.y * Double(i) / 6, size.z * $0[1]] } }
    }

    mutating func add(_ name: String, _ points: [SIMD3<Double>], joints: [Int]? = nil, skin: Int? = nil, _ weights: (SIMD3<Double>) -> [Double] = { _ in [] }) {
        if let joints { skins.append(Skin(joints: joints, name: name)) }
        parts.append(Part(name: name, points: points, weights: points.map(weights)))
        nodes.append(Node(name: name, parent: nil, mesh: parts.count - 1, skin: joints != nil ? skins.count - 1 : skin))
    }

    private func world(_ i: Int, _ pose: [Node]) -> simd_double4x4 { (pose[i].parent.map { world($0, pose) } ?? matrix_identity_double4x4) * pose[i].matrix }
    private func pose(_ move: Move, _ time: Double) -> [Node] {
        var result = nodes
        for (i, change) in move.poses { change(&result[i], time) }
        return result
    }
    private func binds(_ skin: Skin) -> [simd_double4x4] { skin.binds ?? skin.joints.map { world($0, nodes).inverse } }

    /// Where every point has to be.
    func points(_ time: Double, move: Int = 0, boneLimit: Int = 8) -> [String: [SIMD3<Double>]] {
        let now = moves.isEmpty ? nodes : pose(moves[move], time)
        var result = [String: [SIMD3<Double>]]()
        for (i, node) in nodes.enumerated() {
            guard let mesh = node.mesh else { continue }
            let part = parts[mesh], lift = SIMD3(0, 0, 0.2 * (smile?(time) ?? 0))
            guard let skin = node.skin.map({ skins[$0] }) else { result[node.name] = part.points.map { world(i, now).transformPoint($0 + lift) }; continue }
            let bones = zip(skin.joints, binds(skin)).map { world($0, now) * $1 }
            result[node.name] = zip(part.points, part.weights).map { point, weights in
                // A loose point follows the first bone, and only the strongest supported weights count.
                let strong = weights.enumerated().sorted { $0.element > $1.element }.prefix(boneLimit).filter { $0.element > 0 }, total = strong.reduce(0) { $0 + $1.element }
                return strong.isEmpty ? bones[0].transformPoint(point + lift) : strong.reduce(.zero) { $0 + bones[$1.offset].transformPoint(point + lift) * ($1.element / total) }
            }
            // The copy of the shared point moves with it.
            if pinched, let shared = result[node.name]?[13] { result[node.name]?.append(shared) }
        }
        return result
    }

    func data() throws -> Data {
        var bin = Data(), views = [[String: Any]](), accessors = [[String: Any]](), json = extra
        func add(_ values: [Double], _ kind: String, _ width: Int, type: Int = 5126, bounds: Bool = false) -> Int {
            while bin.count % 4 != 0 { bin.append(0) }
            let start = bin.count
            for v in values {
                if type == 5126 { withUnsafeBytes(of: Float(v).bitPattern.littleEndian) { bin.append(contentsOf: $0) } } else { withUnsafeBytes(of: UInt16(v).littleEndian) { bin.append(contentsOf: $0) } }
            }
            views.append(["buffer": 0, "byteOffset": start, "byteLength": bin.count - start])
            var item: [String: Any] = ["bufferView": views.count - 1, "componentType": type, "count": values.count / width, "type": kind]
            if bounds {
                let columns = (0..<width).map { c in stride(from: c, to: values.count, by: width).map { Double(Float(values[$0])) } }
                (item["min"], item["max"]) = (columns.map { $0.min()! }, columns.map { $0.max()! })
            }
            accessors.append(item)
            return accessors.count - 1
        }
        func flat(_ v: [SIMD3<Double>]) -> [Double] { v.flatMap { [$0.x, $0.y, $0.z] } }
        json["asset"] = ["version": "2.0"]
        json["scene"] = 0
        json["scenes"] = [["nodes": nodes.indices.filter { nodes[$0].parent == nil }]]
        json["nodes"] = nodes.enumerated().map { i, node in
            var item: [String: Any] = ["name": node.name, "translation": flat([node.move]), "rotation": [node.turn.x, node.turn.y, node.turn.z, node.turn.w], "scale": flat([node.size])]
            let children = nodes.indices.filter { nodes[$0].parent == i }
            if !children.isEmpty { item["children"] = children }
            if let mesh = node.mesh { item["mesh"] = mesh }
            if let skin = node.skin { item["skin"] = skin }
            return item
        }
        if !parts.isEmpty {
            json["meshes"] = parts.map { part in
                var attributes = ["POSITION": add(flat(part.points), "VEC3", 3, bounds: true)], count = part.points.count
                let width = part.weights.first?.count ?? 0
                for set in 0..<((width + 3) / 4) {
                    let four = (set * 4)..<(set * 4 + 4)
                    attributes["JOINTS_\(set)"] = add((0..<count).flatMap { _ in four.map { $0 < width ? Double($0) : 0 } }, "VEC4", 4, type: 5123)
                    attributes["WEIGHTS_\(set)"] = add(part.weights.flatMap { w in four.map { $0 < width ? w[$0] : 0 } }, "VEC4", 4)
                }
                count /= 4
                let empty: [Double] = pinched ? [0, 0, 1] : []
                let faces = empty + (1..<count).flatMap { i in (0..<4).flatMap { k -> [Double] in
                    if pinched, i == 3 && k == 0 || i == 4 && k == 1 { return [] }
                    let a = Double(i * 4 - 4 + k), b = Double(i * 4 - 4 + (k + 1) % 4)
                    return [a, a + 4, b, b, a + 4, b + 4]
                } }
                var primitive: [String: Any] = ["attributes": attributes, "indices": add(faces, "SCALAR", 1, type: 5123)]
                if smile != nil { primitive["targets"] = [["POSITION": add(flat(part.points.map { _ in [0, 0, 0.2] }), "VEC3", 3, bounds: true)]] }
                return ["name": part.name, "primitives": [primitive]]
            }
        }
        if !skins.isEmpty {
            json["skins"] = skins.map { skin in
                ["name": skin.name, "joints": skin.joints, "inverseBindMatrices": add(binds(skin).flatMap { m in (0..<4).flatMap { c in (0..<4).map { m[c][$0] } } }, "MAT4", 16)]
            }
        }
        if !moves.isEmpty {
            json["animations"] = moves.map { move in
                let times = (0...Int((move.length * rate).rounded())).map { Double($0) / rate }
                let input = add(times, "SCALAR", 1, bounds: true), poses = times.map { pose(move, $0) }
                var channels = [[String: Any]](), samplers = [[String: Any]]()
                func track(_ node: Int, _ path: String, _ kind: String, _ width: Int, _ values: [Double], curved: Bool = false) {
                    let still = [Double](repeating: 0, count: width)
                    let rows = curved ? stride(from: 0, to: values.count, by: width).flatMap { still + values[$0..<($0 + width)] + still } : values
                    channels.append(["sampler": samplers.count, "target": ["node": node, "path": path]])
                    samplers.append(["input": input, "output": add(rows, kind, width), "interpolation": curved ? "CUBICSPLINE" : sampler])
                }
                for node in move.poses.keys.sorted() {
                    // Like most programs: everything, moving or not.
                    track(node, "translation", "VEC3", 3, flat(poses.map { $0[node].move }))
                    track(node, "scale", "VEC3", 3, flat(poses.map { $0[node].size }))
                    track(node, "rotation", "VEC4", 4, poses.flatMap { p in [p[node].turn.x, p[node].turn.y, p[node].turn.z, p[node].turn.w] }, curved: curved)
                }
                if let smile { track(nodes.firstIndex { $0.mesh == 0 }!, "weights", "SCALAR", 1, times.map(smile)) }
                return ["name": move.name, "channels": channels, "samplers": samplers]
            }
        }
        while bin.count % 4 != 0 { bin.append(0) }
        json["accessors"] = accessors
        json["bufferViews"] = views
        json["buffers"] = [["byteLength": bin.count]]
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        var result = Data()
        for word in [0x46546C67, 2, 28 + text.count + bin.count, text.count, 0x4E4F534A] as [Int] { withUnsafeBytes(of: UInt32(word).littleEndian) { result.append(contentsOf: $0) } }
        result += text
        for word in [bin.count, 0x004E4942] as [Int] { withUnsafeBytes(of: UInt32(word).littleEndian) { result.append(contentsOf: $0) } }
        return result + bin
    }
}

final class GLBCharacterTests: XCTestCase {
    func testStaticImportPreservesAuthoredNamesWhenOneSiblingDisappears() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).glb")
        defer { try? FileManager.default.removeItem(at: file) }
        var pair = GLBCharacter()
        pair.add("Bolt", GLBCharacter.column([0.5, 1, 0.5]))
        pair.add("Bolt", GLBCharacter.column([1, 1, 1]))
        try pair.data().write(to: file)
        let original = try SceneImportSettings().read(file).snapshot
        var settings = SceneImportSettings()
        settings.staticOnly = true
        let frozen = try settings.read(file)
        XCTAssertTrue(frozen.snapshot.skeletons.isEmpty)
        XCTAssertTrue(frozen.snapshot.clips.isEmpty)
        var survivor = GLBCharacter()
        survivor.add("Bolt", GLBCharacter.column([1.25, 1, 1.25]))
        try survivor.data().write(to: file)
        let changed = try settings.read(file)
        for scene in [original, frozen.snapshot] {
            XCTAssertThrowsError(try changed.replacement(in: scene)) { error in
                XCTAssertTrue(error.localizedDescription.contains("siblings"), "\(error)")
            }
            XCTAssertThrowsError(try SceneImportPlan.add([changed], to: scene, replacing: [.init()]))
        }
        let single = try SceneImportSettings().read(file).snapshot
        XCTAssertNotNil(try changed.replacement(in: single))
    }

    /// Reads the character and compares every point, at rest and in every move.
    /// `shown` is what should move on screen when that differs from the file.
    @discardableResult private func check(_ character: GLBCharacter, _ options: GLBImportOptions = .init(), shown: GLBCharacter? = nil, within limit: Double = 1e-3,
                                          file: StaticString = #filePath, line: UInt = #line) throws -> ExchangeImportResult {
        let result = try GLBImporter.importGLB(data: character.data(), name: "Test", options: options)
        for skeleton in result.snapshot.skeletons.values { try skeleton.validateRig() }
        for (index, move) in character.moves.enumerated() {
            let clip = try XCTUnwrap(result.snapshot.clips.values.first { $0.name == move.name }, file: file, line: line)
            for part in [0, 0.2, 0.5, 0.9] {
                let frame = Int((part * move.length * Double(clip.fps)).rounded()), time = Double(frame) / Double(clip.fps)
                let got = try FBXFixture.points(result.snapshot, clip: clip.id, frame: frame)
                for (name, want) in (shown ?? character).points(time, move: index) {
                    XCTAssertLessThan(FBXFixture.distance(want, got[name] ?? []), limit, "\(name) in \(move.name) at \(time) s", file: file, line: line)
                }
            }
        }
        return result
    }
    private func codes(_ result: ExchangeImportResult) -> [String] { result.report.warnings.map(\.code).sorted() }

    func testExportOnlyTheChosenSkeletalAnimationWithoutChangingTheActiveClip() throws {
        var person = GLBCharacter()
        var wave = person.moves[0]
        wave.name = "Wave"
        person.moves.append(wave)
        var scene = try check(person).snapshot
        let walk = try XCTUnwrap(scene.clips.values.first { $0.name == "Walk" })
        let other = try XCTUnwrap(scene.clips.values.first { $0.name == "Wave" })
        scene.renderSettings.activeClipID = walk.id
        var options = GLBExportOptions(approvedLosses: [.animation, .lighting, .materials])
        let all = try GLBExporter.exportGLB(snapshot: scene, options: options)
        XCTAssertEqual(all.report.exportedClipNames, ["Walk", "Wave"])
        options.clipID = other.id
        let review = GLBExporter.preflightGLBExport(snapshot: scene, options: options)
        XCTAssertEqual(review.exportedClipNames, ["Wave"])
        let single = try GLBExporter.exportGLB(snapshot: scene, options: options)
        XCTAssertEqual(single.report.exportedClipNames, review.exportedClipNames)
        let back = try GLBImporter.importGLB(data: single.data, name: "Result").snapshot
        XCTAssertEqual(back.clips.values.map(\.name), ["Wave"])
        XCTAssertEqual(back.skeletons.count, 1)
        XCTAssertEqual(scene.renderSettings.activeClipID, walk.id)
        options.currentPoseFrame = 7
        let still = try GLBExporter.exportGLB(snapshot: scene, options: options)
        XCTAssertEqual(still.report.exportedClipNames, [])
        options.currentPoseFrame = nil
        options.clipID = ClipID()
        XCTAssertTrue(GLBExporter.preflightGLBExport(snapshot: scene, options: options).isBlocked)
        XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: scene, options: options))
    }

    func testAPlainCharacterNeedsNoNotes() throws {
        let result = try check(GLBCharacter()), skeleton = try XCTUnwrap(result.snapshot.skeletons.values.first)
        XCTAssertEqual(codes(result), [])
        XCTAssertEqual(skeleton.joints.map(\.name), ["Hips", "Spine", "Head", "Arm"])
        XCTAssertEqual(result.snapshot.objects.values.map(\.name), ["Body"], "The holder has nothing left to hold.")
        XCTAssertFalse(result.snapshot.clips.values.contains { $0.tracks.contains { if case .jointScale = $0.target { true } else { false } } }, "Sizes that never change need no track.")
    }

    func testTheHolderOfTheBonesCounts() throws {
        var centimetres = GLBCharacter(unit: 100)
        let skeleton = try XCTUnwrap(check(centimetres).snapshot.skeletons.values.first)
        XCTAssertEqual(skeleton.joints[1].restLocalTransform.translation.y, 0.3, accuracy: 1e-6, "Bones stand in metres.")
        XCTAssertEqual(skeleton.joints[1].restLocalTransform.scale, .one)
        centimetres.nodes[0].turn = GLBCharacter.quarter
        centimetres.nodes[0].move = [1, 0, -2]
        XCTAssertEqual(try check(centimetres).snapshot.skeletons.values.first?.joints.count, 4)
        // Two holders, and one that stretches.
        centimetres.nodes.append(.init(name: "Root", parent: nil, move: [0, 0.5, 0], turn: Quatd(axis: [0, 1, 0], angleDegrees: 30), size: [2, 2, 2]))
        centimetres.nodes[0].parent = centimetres.nodes.count - 1
        try check(centimetres)
        centimetres.nodes[0].size = [0.01, 0.02, 0.01]
        XCTAssertEqual(try check(centimetres).snapshot.skeletons.values.first?.joints.count, 5)
    }

    func testAHolderThatMovesBecomesABone() throws {
        var character = GLBCharacter(unit: 100)
        character.moves[0].poses[0] = { $0.move = [0, 0, 2 * $1]; $0.turn = Quatd(axis: [0, 1, 0], angleDegrees: 90 * $1) }
        var result = try check(character), skeleton = try XCTUnwrap(result.snapshot.skeletons.values.first)
        XCTAssertEqual(skeleton.joints.map(\.name), ["Hips", "Spine", "Head", "Arm", "Armature"])
        XCTAssertEqual(skeleton.joints[0].parentJointID, skeleton.joints[4].id)
        XCTAssertEqual(skeleton.joints[0].restLocalTransform.translation.y, 1, accuracy: 1e-6)
        // The body is often below the holder too. Then it must not move twice.
        character.nodes[5].parent = 0
        result = try check(character)
        skeleton = try XCTUnwrap(result.snapshot.skeletons.values.first)
        XCTAssertNil(result.snapshot.objects.values.first { $0.name == "Body" }?.parentID)
        XCTAssertEqual(codes(result), ["GLB_SKELETON"])
    }

    func testPlainNodesBetweenBonesAreBones() throws {
        var character = GLBCharacter()
        character.nodes.append(.init(name: "Neck", parent: 2, move: [0, 0.1, 0], turn: Quatd(axis: [0, 0, 1], angleDegrees: 20)))
        character.nodes[3].parent = character.nodes.count - 1
        character.moves[0].poses[character.nodes.count - 1] = { $0.turn = Quatd(axis: [1, 0, 0], angleDegrees: 40 * $1) }
        XCTAssertEqual(try check(character).snapshot.skeletons.values.first?.joints.map(\.name), ["Hips", "Spine", "Head", "Arm", "Neck"])
    }

    func testAFileWithOnlyMotionHasASkeleton() throws {
        var character = GLBCharacter(unit: 100)
        (character.parts, character.skins) = ([], [])
        character.nodes.removeLast()
        let result = try GLBImporter.importGLB(data: character.data(), name: "Walk"), skeleton = try XCTUnwrap(result.snapshot.skeletons.values.first)
        XCTAssertTrue(result.snapshot.objects.isEmpty)
        XCTAssertEqual(skeleton.name, "Armature")
        XCTAssertEqual(skeleton.joints.map(\.name), ["Hips", "Spine", "Head", "Arm"])
        XCTAssertEqual(skeleton.joints[0].restLocalTransform.translation.y, 1, accuracy: 1e-6)
        XCTAssertEqual(result.snapshot.clips.values.first?.tracks.isEmpty, false)
        // It goes out as motion again.
        let (data, report) = try GLBExporter.exportGLB(snapshot: result.snapshot, options: .init(approvedLosses: [.lighting]))
        XCTAssertTrue(report.informationalNotes.contains { $0.contains("only bones and their moves") }, "\(report.informationalNotes)")
        let again = try GLBImporter.importGLB(data: data, name: "Walk").snapshot, bones = try XCTUnwrap(again.skeletons.values.first)
        XCTAssertEqual(bones.joints.map(\.name), skeleton.joints.map(\.name))
        let clip = try XCTUnwrap(result.snapshot.clips.values.first), other = try XCTUnwrap(again.clips.values.first)
        XCTAssertEqual([other.fps, other.endFrame], [clip.fps, clip.endFrame])
        for frame in [0, 7, 19] {
            func heads(_ doc: DocumentSnapshot, _ clip: AnimationClip) throws -> [SIMD3<Double>] {
                try XCTUnwrap(SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full).skeletons.first).bones.map(\.headWorld)
            }
            XCTAssertLessThan(try FBXFixture.distance(heads(result.snapshot, clip), heads(again, other)), 1e-4)
        }
        // One thing that moves on its own is not a skeleton.
        character.moves[0].poses = [1: character.moves[0].poses[1]!]
        let alone = try GLBImporter.importGLB(data: character.data(), name: "Lift")
        XCTAssertTrue(alone.snapshot.skeletons.isEmpty)
        XCTAssertEqual(alone.snapshot.objects.count, 5)
    }

    func testClothesShareTheSkeleton() throws {
        for own in [false, true] {
            var character = GLBCharacter()
            character.add("Hat", GLBCharacter.column([0.2, 0.3, 0.2], from: 1.7), joints: own ? [3, 2] : nil, skin: own ? nil : 0) { _ in own ? [0.8, 0.2] : [0, 0.2, 0.8, 0] }
            // Where a skinned mesh stands in the file makes no difference.
            character.nodes[character.nodes.count - 1].move = [0, 0, 3]
            let result = try check(character)
            XCTAssertEqual(result.snapshot.skeletons.count, 1)
            XCTAssertEqual(codes(result), [])
        }
        // A hat made at the origin and bound there.
        var character = GLBCharacter()
        character.add("Hat", GLBCharacter.column([0.2, 0.3, 0.2]), joints: [3]) { _ in [1] }
        character.skins[1].binds = [matrix_identity_double4x4]
        XCTAssertEqual(try check(character).snapshot.skeletons.count, 1)
        // Two bones that were bound in another pose need a copy.
        character.add("Glove", GLBCharacter.column([0.2, 0.3, 0.2]), joints: [3, 4]) { _ in [0.5, 0.5] }
        character.skins[2].binds = [matrix_identity_double4x4, Transform(translation: [0.1, 0, 0], rotation: GLBCharacter.quarter).matrix]
        let copied = try check(character)
        XCTAssertEqual(copied.snapshot.skeletons.count, 2)
        XCTAssertEqual(codes(copied), ["GLB_SKELETON"])
    }

    func testPointsMayHaveManyBonesOrNone() throws {
        var character = GLBCharacter()
        character.skins[0].joints = [1, 2, 3, 4, 0]
        character.parts[0].weights = character.parts[0].weights.map { $0.map { $0 * 0.9 } + [0.1] }
        character.parts[0].weights[9] = [0.3, 0.25, 0.2, 0.15, 0.1]
        character.parts[0].weights[5] = [0, 0, 0, 0, 0]
        let result = try check(character)
        XCTAssertEqual(codes(result), ["GLB_LOOSE_VERTICES"], "Five bones are all kept.")
        XCTAssertTrue(result.report.warnings.contains { $0.message.hasPrefix("1 vertices of ‘Body’ had no bone") })
        XCTAssertEqual(crowded(result.snapshot), 1, "Only the point with five shares above zero follows more than four.")

        let ten = try check(face(bones: 10))
        XCTAssertEqual(codes(ten), ["GLB_EXTRA_INFLUENCES"])
        XCTAssertTrue(ten.report.warnings.contains { $0.message.contains("followed more than eight bones. The eight strongest were kept.") }, "\(ten.report.warnings)")
    }

    /// A body whose points follow many bones, as on a face. No two shares of a point are equal.
    private func face(bones: Int) -> GLBCharacter {
        var character = GLBCharacter()
        for i in 4..<bones {
            character.nodes.append(.init(name: "Face \(i)", parent: 3, move: [0.03 * Double(i - 7), 0.05, 0.1]))
            character.moves[0].poses[character.nodes.count - 1] = { $0.turn = Quatd(axis: [1, 0.3, 0], angleDegrees: Double(12 * i) * sin(5 * $1)) }
        }
        character.skins[0].joints = [1, 2, 3, 4] + (0..<(bones - 4)).map { 6 + $0 }
        character.parts[0].weights = character.parts[0].points.indices.map { p in
            let raw = (0..<bones).map { 1 + Double(($0 * 7 + p * 3) % 11) * 0.3 + Double($0) * 0.01 }, sum = raw.reduce(0, +)
            return raw.map { $0 / sum }
        }
        return character
    }
    private func crowded(_ doc: DocumentSnapshot) -> Int { doc.objects.values.reduce(0) { $0 + ($1.kind.meshData?.skinBinding?.pointsWithMoreBones ?? 0) } }

    /// Every point is compared with the file it came from, after reading it and after writing it again.
    func testEightBonesComeInAndGoOutOnlyWhenChosen() throws {
        let character = face(bones: 8), doc = try check(character).snapshot, count = character.parts[0].points.count
        XCTAssertEqual(crowded(doc), count)
        let folder = FileManager.default.temporaryDirectory.appending(path: "eight-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func worst(_ copy: DocumentSnapshot, eight: Bool) throws -> Double {
            let clip = try XCTUnwrap(copy.clips.values.first)
            let body = try XCTUnwrap(copy.objects.values.first { $0.name == "Body" }?.kind.meshData)
            let skin = try XCTUnwrap(body.skinBinding), rig = try XCTUnwrap(copy.skeletons[skin.skeletonID])
            // FBX reorders control points. glTF can split a point across corners with different normals or UVs.
            // The fixture has distinct bind positions. Match once at frame zero and hold that mapping for every pose.
            let rest = try XCTUnwrap(FBXFixture.points(copy, clip: clip.id, frame: 0)["Body"])
            let original = character.parts[0]
            let sources = try rest.map { point in
                let matches = original.points.indices.filter { simd_distance(original.points[$0], point) < 1e-4 }
                XCTAssertEqual(matches.count, 1)
                return try XCTUnwrap(matches.first)
            }
            XCTAssertEqual(Set(sources), Set(original.points.indices))
            XCTAssertEqual(crowded(copy), eight ? sources.count : 0)
            // Check every split corner too, including the normalized strongest four in compatibility mode.
            let weights = skin.vertexWeights.sorted { $0.key < $1.key }
            XCTAssertEqual(weights.count, sources.count)
            for (entry, source) in zip(weights, sources) {
                let expected = original.weights[source].enumerated().sorted { $0.element > $1.element }.prefix(eight ? 8 : 4)
                let total = expected.reduce(0) { $0 + $1.element }
                let actual = entry.value.shares.sorted { $0.share > $1.share }
                XCTAssertEqual(actual.count, expected.count)
                for (got, want) in zip(actual, expected) {
                    guard rig.joints.indices.contains(Int(got.bone)) else { XCTFail("Missing bone"); continue }
                    XCTAssertEqual(rig.joints[Int(got.bone)].name, character.nodes[character.skins[0].joints[want.offset]].name)
                    XCTAssertEqual(Double(got.share), want.element / total, accuracy: 1e-5)
                }
            }
            return try [0, 6, 15, 27].map { frame in
                let time = Double(frame) / Double(clip.fps)
                let got = try XCTUnwrap(FBXFixture.points(copy, clip: clip.id, frame: frame)["Body"])
                if !eight {
                    let reduced = try XCTUnwrap(character.points(time, boneLimit: 4)["Body"])
                    XCTAssertLessThan(FBXFixture.distance(sources.map { reduced[$0] }, got), 1e-3)
                }
                let expected = try XCTUnwrap(character.points(time)["Body"])
                return FBXFixture.distance(sources.map { expected[$0] }, got)
            }.max()!
        }
        for format in [ExchangeFormat.glb, .gltf, .fbx] {
            for eight in [false, true] {
                let url = folder.appending(path: "\(eight).\(format.rawValue)")
                let report = try ExchangeRegistry.write(format, snapshot: doc, to: url, approved: Set(ExchangeLossCode.allCases), eightBones: eight)
                XCTAssertEqual(report.pointsWithMoreBones, count)
                let said = report.warnings.filter { $0.code == "SKIN_FOUR_BONES" }.map(\.message)
                XCTAssertEqual(said.count, eight ? 0 : 1, "\(format)")
                if !eight { XCTAssertTrue(said[0].contains("\(count) points follow more than four bones (Body)") && said[0].contains("keeps the four strongest"), said[0]) }
                XCTAssertEqual(report.informationalNotes.contains { $0.contains("keeps up to eight") }, eight)
                if format == .glb { XCTAssertEqual(try Data(contentsOf: url).range(of: Data("JOINTS_1".utf8)) != nil, eight) }
                let copy = try ExchangeRegistry.read(format, from: url, authorizedRoot: folder).snapshot, error = try worst(copy, eight: eight)
                print("Exchange \(format.rawValue) eight \(eight): largest error \(error * 1000) mm")
                if eight { XCTAssertLessThan(error, 1e-3, "\(format)") } else { XCTAssertGreaterThan(error, 1e-3, "Four bones cannot be the same here.") }
            }
        }
        XCTAssertTrue(ExchangeRegistry.preflight(.obj, snapshot: doc, eightBones: true).isBlocked)
    }

    /// The choice changes nothing for a character that needs only four.
    func testTheChoiceLeavesOtherCharactersAlone() throws {
        let doc = try check(GLBCharacter()).snapshot, all = Set(ExchangeLossCode.allCases)
        var options = GLBExportOptions(approvedLosses: all)
        let plain = try GLBExporter.exportGLB(snapshot: doc, options: options)
        options.eightBones = true
        let chosen = try GLBExporter.exportGLB(snapshot: doc, options: options)
        XCTAssertEqual(plain.data, chosen.data)
        XCTAssertNil(plain.report.pointsWithMoreBones)
        XCTAssertNil(chosen.report.pointsWithMoreBones)
    }

    func testFansThatShareAPointComeApart() throws {
        var character = GLBCharacter()
        character.pinched = true
        character.smile = { $0 }
        let result = try check(character), mesh = try XCTUnwrap(result.snapshot.meshes.values.first)
        XCTAssertFalse(mesh.isReadOnlyPreview)
        XCTAssertEqual(mesh.faceCount, 2 * (6 * 4 - 2), "Only the face without area is gone.")
        XCTAssertEqual(mesh.vertexCount, 7 * 4 + 1, "Only the shared point is doubled.")
        XCTAssertEqual(codes(result), ["GLB_EMPTY_FACES"])
        XCTAssertFalse(result.isPartialPreview)
        let object = try XCTUnwrap(result.snapshot.objects.values.first { $0.kind.meshData != nil }?.kind.meshData)
        XCTAssertEqual(object.shapeKeys.first?.vertexDeltas.count, 29, "The smile moves both copies.")
    }

    func testBonesChangeSize() throws {
        for unit in [1.0, 100] {
            var character = GLBCharacter(unit: unit)
            character.nodes[2].size = [1.5, 1.5, 1.5]
            character.moves[0].poses[4] = { $0.size = SIMD3(repeating: 1 + $1) }
            character.moves[0].poses[2] = { $0.size = SIMD3(1.5, 1.5 + $1, 1.5) }
            XCTAssertEqual(codes(try check(character)), [])
        }
        // Hidden things often shrink to nothing.
        var character = GLBCharacter()
        character.moves[0].poses[4] = { $0.size = $1 > 0.4 ? .zero : .one }
        character.sampler = "STEP"
        try check(character)
        character.moves[0].poses[4] = { $0.size = SIMD3(1 - 2 * $1, 1, 1) }
        character.sampler = "LINEAR"
        XCTAssertEqual(codes(try GLBImporter.importGLB(data: character.data(), name: "Test")), ["GLB_JOINT_SCALE_OMITTED"])
    }

    func testCurvedTurns() throws {
        var character = GLBCharacter()
        character.curved = true
        XCTAssertEqual(codes(try check(character)), [])
        // Two keys a second apart: halfway, a curve without slope is halfway too, and at a quarter it lags behind.
        character.rate = 1
        character.moves[0].poses = [2: { $0.turn = Quatd(axis: [0, 0, 1], angleDegrees: 60 * $1) }]
        let doc = try GLBImporter.importGLB(data: character.data(), name: "Test", options: .init(projectFPS: 24)).snapshot, clip = try XCTUnwrap(doc.clips.values.first)
        let track = try XCTUnwrap(clip.tracks.first { if case .jointRotation = $0.target { true } else { false } })
        XCTAssertEqual(track.keyframes.count, 25)
        func angle(_ frame: Int) -> Double { if case .quat(let q) = track.keyframes[frame].value { 2 * asin(abs(q.z)) * 180 / .pi } else { .nan } }
        XCTAssertEqual(angle(12), 30, accuracy: 0.01)
        XCTAssertEqual(angle(6), 8.95, accuracy: 0.2)
    }

    func testTheRateComesFromTheFile() throws {
        for rate in [24, 25, 30, 60] {
            var character = GLBCharacter()
            character.rate = Double(rate)
            character.moves.append(.init(name: "Pose", length: 0, poses: character.moves[0].poses))
            let clips = try check(character).snapshot.clips.values
            XCTAssertEqual(Set(clips.map(\.fps)), [rate])
            XCTAssertEqual(clips.first { $0.name == "Walk" }?.terminalKeyFrame, rate, "The last key is the first of the next round.")
        }
        XCTAssertEqual(try check(GLBCharacter(), .init(defaultFPS: 60)).snapshot.clips.values.first?.fps, 60)
        XCTAssertNil(GLBFrameRate.find([0, 0.0137, 0.031]))
        // Keys between the frames, as our own export writes them for curved paths.
        XCTAssertEqual(GLBFrameRate.find((0...90).map { Double($0) / 90 }), 30)
        XCTAssertEqual(GLBFrameRate.find((0...900).map { Double(Float($0) / 30) }), 30)
        XCTAssertEqual(GLBFrameRate.find([0, 1.0 / 12, 1]), 24)
    }

    /// A straight move keeps only its first and last key, which fit several rates.
    func testRunsComeBackOnTheirOwnFrames() throws {
        for rate in [24, 30, 60] { for frames in [15, 20, 24] {
            var scene = DocumentSnapshot.makeDefault()
            let object = try XCTUnwrap(scene.objects.values.first { if case .mesh = $0.kind { true } else { false } }?.id)
            func key(_ frame: Int) -> Keyframe {
                Keyframe(tick: TimeClock.frameToTicks(frame: frame, fps: rate), value: .vec3([Double(frame) / 10, 0, 0]), interpolation: .linear)
            }
            let clip = AnimationClip(id: ClipID(), name: "Run", fps: rate, startFrame: 0, endFrame: frames - 1, terminalKeyFrame: frames,
                                     tracks: [AnimationTrack(target: .objectTranslation(object), keyframes: [key(0), key(frames)])])
            scene.clips = [clip.id: clip]
            scene.renderSettings.activeClipID = clip.id
            // Another project's rate must not win over the one in our own file.
            for project in [nil, 24, 30, 60] {
                let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: [.lighting])).data, name: "Run", options: .init(projectFPS: project))
                let got = try XCTUnwrap(back.snapshot.clips.values.first)
                XCTAssertEqual([got.fps, got.endFrame, got.terminalKeyFrame], [rate, frames - 1, frames], "\(frames) frames at \(rate)")
            }
            // Files of other programs carry no rate. The project's own fits, and without one 30 comes first.
            let times = [0, Double(Float(frames) / Float(rate))]
            XCTAssertEqual(GLBFrameRate.find(times, project: rate), rate)
            XCTAssertEqual(GLBFrameRate.find(times), [30, 24, 60].first { frames * $0 % rate == 0 }, "\(frames) frames at \(rate)")
        } }
        XCTAssertEqual(GLBFrameRate.find((0...15).map { Double($0) / 30 }, project: 24), 30, "A project's rate that does not fit loses.")
    }

    func testShapeKeysPastFullStrengthGetAWiderRange() throws {
        var character = GLBCharacter()
        character.smile = { $0 }
        XCTAssertEqual(codes(try check(character)), [])
        character.smile = { 1.5 * $0 }
        let strong = try check(character)
        XCTAssertEqual(codes(strong), [])
        XCTAssertEqual(strong.snapshot.objects.values.flatMap { $0.kind.meshData?.shapeKeys ?? [] }.map(\.range.upperBound).max() ?? 0, 1.5, accuracy: 1e-5)
        character.smile = { 20 * $0 }
        // Past ten times its strength a shape stays at that limit, and a note names the move.
        var limited = character
        limited.smile = { min(20 * $0, ShapeKey.limits.upperBound) }
        let wild = try check(character, shown: limited)
        XCTAssertEqual(codes(wild), ["GLB_SHAPE_KEY_LIMITED"])
        let key = try XCTUnwrap(wild.snapshot.objects.values.flatMap { $0.kind.meshData?.shapeKeys ?? [] }.first), note = try XCTUnwrap(wild.report.warnings.first?.message)
        XCTAssertEqual(key.range.upperBound, ShapeKey.limits.upperBound)
        XCTAssertTrue(note.contains("Walk") && note.contains("were limited"), note)
    }

    func testAThingInTheHandFollowsItsBone() throws {
        var character = GLBCharacter(unit: 100)
        character.add("Sword", GLBCharacter.column([3, 60, 3]))
        character.nodes[character.nodes.count - 1].parent = 4
        character.nodes[character.nodes.count - 1].move = [10, 0, 0]
        character.moves[0].poses[0] = { $0.move = [0, 0, 2 * $1] }
        XCTAssertEqual(try check(character).snapshot.skeletons.count, 1)
    }

    func testRequiredExtensions() throws {
        for (name, notes) in [("KHR_mesh_quantization", []), ("KHR_texture_transform", []), ("KHR_materials_unlit", ["GLB_UNSUPPORTED_EXTENSION_USED"])] {
            var character = GLBCharacter()
            character.extra = ["extensionsUsed": [name], "extensionsRequired": [name]]
            XCTAssertEqual(codes(try check(character)), notes)
        }
        var character = GLBCharacter()
        character.extra = ["extensionsRequired": ["ACME_secret"]]
        XCTAssertThrowsError(try GLBImporter.importGLB(data: character.data(), name: "Test"))
    }
}
