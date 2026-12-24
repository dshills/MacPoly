import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange

/// Motion from files, with the names, axes, units and rest poses that capture tools really write.
final class MotionFileTests: XCTestCase {
    /// A walk of a person written as BVH text. The skeleton is made here, so every tool's habits can be tried.
    private struct Capture {
        var names = ["Hips", "Spine", "Spine1", "Neck", "Head", "LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand", "RightShoulder", "RightArm", "RightForeArm", "RightHand",
                     "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "RightUpLeg", "RightLeg", "RightFoot", "RightToeBase"]
        /// Units per meter.
        var unit = 100.0
        var zUp = false, toesHang = false, startsWithRest = false, hipsAtZero = true
        /// The way the person walks, in degrees around the vertical.
        var heading = 0.0
        var speed = 1.3, seconds = 3.0, rate = 60.0
        /// Every bone rests with axes of its own, so at rest the chest points out of the side of the hips and the arms point up along it.
        var ownAxes = false
        /// How far the feet are tilted at rest, left and right, in degrees, and how fast the floor of the recording rises.
        var tilt = (left: 0.0, right: 0.0), climb = 0.0

        /// The turn from the axes of a bone in the file to those of the person who stands.
        func axes(_ i: Int) -> Quatd {
            func own(left: SIMD3<Double>, up: SIMD3<Double>) -> Quatd { Quatd.fromRotationMatrix(simd_double3x3(columns: (left, up, simd_cross(left, up)))).inverse }
            if i == 15 || i == 16 { return Quatd(axis: [1, 0, 0], angleDegrees: tilt.left) }
            if i == 19 || i == 20 { return Quatd(axis: [1, 0, 0], angleDegrees: tilt.right) }
            guard ownAxes else { return .identity }
            switch i {
            case 0: return own(left: [0, 0, -1], up: [1, 0, 0])
            case 1...5, 9: return own(left: [0, 0, 1], up: [1, 0, 0])
            case 6...8: return own(left: [1, 0, 0], up: [0, 0, 1])
            case 10...12: return own(left: [-1, 0, 0], up: [0, 0, 1])
            default: return .identity
            }
        }
        static let parents = [-1, 0, 1, 2, 3, 2, 5, 6, 7, 2, 9, 10, 11, 0, 13, 14, 15, 0, 17, 18, 19]

        var offsets: [SIMD3<Double>] {
            let ball: SIMD3<Double> = toesHang ? [0, -0.16, 0.01] : [0, -0.07, 0.13]
            return [hipsAtZero ? .zero : [0, 0.95, 0], [0, 0.12, 0], [0, 0.18, 0], [0, 0.2, 0], [0, 0.1, 0], [0.05, 0.15, 0], [0.13, 0, 0], [0.28, 0, 0], [0.26, 0, 0], [-0.05, 0.15, 0], [-0.13, 0, 0], [-0.28, 0, 0], [-0.26, 0, 0],
                    [0.09, -0.03, 0], [0, -0.42, 0], [0, -0.42, 0], ball, [-0.09, -0.03, 0], [0, -0.42, 0], [0, -0.42, 0], ball]
        }

        /// World turns and the place of the hips. The feet really stand while they stand.
        func pose(_ t: Double) -> (hips: SIMD3<Double>, turns: [Quatd]) {
            let cycle = 1.1
            func pitch(_ degrees: Double) -> Quatd { Quatd(axis: [1, 0, 0], angleDegrees: degrees) }
            var turns = [Quatd](repeating: .identity, count: 21)
            let hips = SIMD3(0, 0.90 + 0.015 * cos(4 * .pi * t / cycle), speed * t)
            for side in 0..<2 {
                let phase = (t / cycle + (side == 0 ? 0 : 0.5)).truncatingRemainder(dividingBy: 1), stride = speed * cycle
                // Stands for 60 % of the cycle under the hips that move on.
                let ankle: SIMD3<Double>
                if phase < 0.6 { ankle = [0, 0.07, stride * (0.3 - phase)] } else {
                    let u = (phase - 0.6) / 0.4, e = u * u * (3 - 2 * u)
                    ankle = [0, 0.07 + 0.1 * sin(.pi * u), stride * (-0.3 + 0.6 * e)]
                }
                let hip = hips.y - 0.03, way = SIMD2(ankle.z, ankle.y - hip), d = min(simd_length(way), 0.8399), bend = acos(d / 0.84) * 180 / .pi, lean = atan2(way.x, -way.y) * 180 / .pi
                let first = 13 + side * 4
                turns[first] = pitch(-lean - bend)
                turns[first + 1] = pitch(-lean + bend)
                if toesHang { turns[first + 2] = pitch(-62); turns[first + 3] = pitch(-62) }
                let swing = (side == 0 ? -1.0 : 1) * 25 * cos(2 * .pi * t / cycle), drop = Quatd(axis: [0, 0, 1], angleDegrees: side == 0 ? -75 : 75)
                for k in 1...3 { turns[5 + side * 4 + k] = pitch(k == 1 ? swing : swing - 20) * drop }
            }
            let spin = Quatd(axis: [0, 1, 0], angleDegrees: heading)
            return (spin.rotate(hips + [0, climb * t, 0]), turns.map { spin * $0 })
        }

        var text: String {
            var out = "HIERARCHY\n"
            let offs = offsets.enumerated().map { i, way in i == 0 ? way : axes(Self.parents[i]).inverse.rotate(way) }, basis = zUp ? Quatd(axis: [1, 0, 0], angleDegrees: 90) : .identity
            func write(_ v: SIMD3<Double>) -> String { let p = basis.rotate(v) * unit; return String(format: "%.6f %.6f %.6f", p.x, p.y, p.z) }
            func visit(_ i: Int) {
                out += (i == 0 ? "ROOT " : "JOINT ") + names[i] + "\n{\nOFFSET " + write(offs[i]) + "\nCHANNELS " + (i == 0 ? "6 Xposition Yposition Zposition " : "3 ") + "Zrotation Yrotation Xrotation\n"
                let next = Self.parents.indices.filter { Self.parents[$0] == i }
                if next.isEmpty { out += "End Site\n{\nOFFSET " + write(axes(i).inverse.rotate(toesHang && i > 13 ? [0, -0.06, 0] : i > 13 ? [0, 0, 0.06] : [0, 0.1, 0])) + "\n}\n" } else { next.forEach(visit) }
                out += "}\n"
            }
            visit(0)
            let count = Int(seconds * rate) + 1
            out += "MOTION\nFrames: \(count)\nFrame Time: \(1 / rate)\n"
            for f in 0..<count {
                var p = pose(Double(f) / rate)
                p.turns = p.turns.enumerated().map { $1 * axes($0) }
                let rest = startsWithRest && f == 0
                var row = [write(rest ? [0, 0.95, 0] : p.hips)]
                func numbers(_ i: Int) {
                    let over = Self.parents[i] < 0 ? Quatd.identity : p.turns[Self.parents[i]], local = rest ? Quatd.identity : basis * (over.inverse * p.turns[i]) * basis.inverse, m = local.toMatrix3x3()
                    // At a right angle about Y the other two are one.
                    let isUpright = hypot(m[0].x, m[0].y) < 1e-6
                    let a = (isUpright ? SIMD3(atan2(-m[2].y, m[1].y), atan2(-m[0].z, 0), 0) : SIMD3(atan2(m[1].z, m[2].z), atan2(-m[0].z, hypot(m[0].x, m[0].y)), atan2(m[0].y, m[0].x))) * (180 / .pi)
                    row.append(String(format: "%.6f %.6f %.6f", a.z, a.y, a.x))
                    Self.parents.indices.filter { Self.parents[$0] == i }.forEach(numbers)
                }
                numbers(0)
                out += row.joined(separator: " ") + "\n"
            }
            return out
        }
    }

    private func bring(_ file: MotionFile, to build: CharacterBody.Build, _ settings: MotionTransferSettings = .init()) throws -> (check: MotionCheck, motion: TransferredMotion, match: BoneMatch, made: SkeletonMotion, source: SkeletonMotion) {
        let empty = DocumentSnapshot.makeEmpty(), hero = try empty.characterCommand(CharacterBody(build), name: "Hero", moves: .init(moves: []))
        let scene = try DocumentReducer.apply(command: hero.command, to: empty, selection: .init()).get().snapshot, rig = try XCTUnwrap(scene.skeletons[hero.skeletonID])
        let source = try file.motion(), match = BoneMatch(from: source.skeleton, to: rig)
        let motion = try MotionTransfer.transfer(source, to: rig, match: match, size: BodyMeasure(of: rig, in: scene), settings: settings)
        let made = try scene.transferCommand(motion, to: rig.id, name: "Hero Take"), after = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        let clip = try XCTUnwrap(after.clips[made.clip.clipID])
        return (try MotionCheck(clip, of: rig.id, in: after), motion, match, try SkeletonMotion(clip, of: rig.id, in: after), source)
    }

    private let cmu = ["hip", "abdomen", "chest", "neckDummy", "head", "lCollar", "lShldr", "lForeArm", "lHand", "rCollar", "rShldr", "rForeArm", "rHand", "lThigh", "lShin", "lFoot", "lToe", "rThigh", "rShin", "rFoot", "rToe"]
    private let biped = ["Bip01", "Bip01_Spine", "Bip01_Spine1", "Bip01_Neck", "Bip01_Head", "Bip01_L_Clavicle", "Bip01_L_UpperArm", "Bip01_L_Forearm", "Bip01_L_Hand", "Bip01_R_Clavicle", "Bip01_R_UpperArm", "Bip01_R_Forearm", "Bip01_R_Hand",
                         "Bip01_L_Thigh", "Bip01_L_Calf", "Bip01_L_Foot", "Bip01_L_Toe0", "Bip01_R_Thigh", "Bip01_R_Calf", "Bip01_R_Foot", "Bip01_R_Toe0"]

    private var captures: [(String, Capture)] {
        [("plain", Capture()), ("CMU in inches, first frame at rest", Capture(names: cmu, unit: 39.37, startsWithRest: true)), ("Z up in meters", Capture(names: biped, unit: 1, zUp: true, hipsAtZero: false)),
         ("walks sideways", Capture(heading: 90)), ("toes hang", Capture(toesHang: true, hipsAtZero: false)), ("nameless", Capture(names: (0..<21).map { "b\($0)" }, unit: 1000)), ("odd unit", Capture(unit: 17))]
    }

    private func run(_ picks: ClosedRange<Int>) throws {
        for (title, capture) in captures[picks] {
            let file = try MotionFile.bvh(Data(capture.text.utf8), name: "take")
            for build in [CharacterBody.Build.hero, .small, .realistic] {
                let got = try bring(file, to: build), place = "\(title) on \(build)"
                XCTAssertEqual(got.match.targetParts.bones.count - got.match.targetParts.bones.values.filter { got.match.sources[$0] == nil }.count, got.match.targetParts.bones.count, place)
                XCTAssertEqual(got.check.findings.map(\.message), [], place)
                XCTAssertTrue(got.motion.plantsFeet, place)
                XCTAssertEqual(got.check.speed ?? 9, 0, accuracy: 0.02, place)
                XCTAssertEqual(got.motion.speed, capture.speed * (got.made.size!.leg / 0.84).squareRoot(), accuracy: 0.12, place)
                // It walks the way the figure faces.
                let hips = got.made.poses.map { $0.places[got.made.skeleton.joints.firstIndex { $0.id == got.match.targetParts[.hips] }!] }
                XCTAssertGreaterThan(simd_normalize(hips.last! - hips[0]).z, 0.99, place)
            }
        }
    }
    func testCapturesWithKnownNames() throws { try run(0...1) }
    func testCapturesWithOtherAxes() throws { try run(2...3) }
    func testCapturesWithHangingToes() throws { try run(4...4) }
    func testCapturesWithOddNamesAndUnits() throws { try run(5...6) }

    /// Some studios write bones whose axes have nothing to do with how a person stands. Only the motion shows what is up and ahead.
    func testCapturesWhoseBonesHaveAxesOfTheirOwn() throws {
        for heading in [0.0, 200] {
            let plain = try MotionFile.bvh(Data(Capture(heading: heading).text.utf8), name: "plain"), odd = try MotionFile.bvh(Data(Capture(heading: heading, ownAxes: true).text.utf8), name: "odd")
            for build in [CharacterBody.Build.hero, .small, .tall] {
                let a = try bring(plain, to: build), b = try bring(odd, to: build), place = "\(build) heading \(heading)"
                XCTAssertEqual(b.check.findings.map(\.message), [], place)
                XCTAssertTrue(b.motion.plantsFeet, place)
                XCTAssertEqual(a.made.poses.count, b.made.poses.count, place)
                let high = try XCTUnwrap(a.made.poses[0].places.map(\.y).max())
                for (part, id) in a.match.targetParts.bones {
                    let i = try XCTUnwrap(a.made.skeleton.joints.firstIndex { $0.id == id })
                    var far = 0.0, turned = 0.0
                    for (p, q) in zip(a.made.poses, b.made.poses) { far = max(far, simd_distance(p.places[i], q.places[i])); turned = max(turned, p.turns[i].angularDistanceRadians(to: q.turns[i]) * 180 / .pi) }
                    XCTAssertLessThan(far, high * 0.06, "\(part) on \(place)")
                    XCTAssertLessThan(turned, 30, "\(part) on \(place)")
                }
            }
        }
    }

    /// Real skeletons rest with tilted feet, and the floor of a studio is not always level.
    func testCapturesWithTiltedFeetAndARisingFloor() throws {
        for (title, capture) in [("tilted", Capture(tilt: (25, 25))), ("each its own way", Capture(tilt: (30, 12))), ("rising floor", Capture(climb: 0.015)), ("all of it", Capture(ownAxes: true, tilt: (12, 28), climb: 0.015))] {
            let file = try MotionFile.bvh(Data(capture.text.utf8), name: "take")
            for build in [CharacterBody.Build.hero, .small, .tall] {
                let got = try bring(file, to: build), place = "\(title) on \(build)"
                XCTAssertEqual(got.check.findings.map(\.message), [], place)
                XCTAssertTrue(got.motion.plantsFeet, place)
                XCTAssertLessThan(got.check.slide ?? 9, 0.02, place)
            }
        }
    }

    func testReferenceFrameIsLeftOutOfOtherFilesToo() throws {
        for startsWithRest in [true, false] {
            let file = try MotionFile.bvh(Data(Capture(startsWithRest: startsWithRest).text.utf8), name: "a")
            var scene = file.scene
            scene.clips[file.clips[0].id]?.startFrame = 1
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), url = folder.appendingPathComponent("a.glb")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).0.write(to: url)
            let again = try MotionFile.read(url)
            XCTAssertEqual(again.notes.contains { $0.contains("reference pose") }, startsWithRest)
            XCTAssertEqual(try again.motion().seconds, 3, accuracy: 0.05, "\(startsWithRest)")
        }
    }

    func testReferenceFrameIsLeftOut() throws {
        XCTAssertEqual(try MotionFile.bvh(Data(Capture(startsWithRest: true).text.utf8), name: "a").clips[0].startFrame, 2)
        XCTAssertEqual(try MotionFile.bvh(Data(Capture().text.utf8), name: "a").clips[0].startFrame, 1)
    }

    func testOtherFilesAreReadToo() throws {
        XCTAssertThrowsError(try MotionFile.read(URL(fileURLWithPath: "/tmp/none.png")))
        let fbx = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Fixtures/Parity/fbx/rig.fbx").standardizedFileURL
        let file = try MotionFile.read(fbx, authorizedRoot: fbx.deletingLastPathComponent())
        XCTAssertFalse(file.clips.isEmpty)
        XCTAssertGreaterThan(try file.motion().poses.count, 1)
        // This one is no person. Its bones still move those of the same names, and the notes say what was left out.
        let rig = try XCTUnwrap(file.scene.skeletons[file.skeletonID])
        let motion = try MotionTransfer.transfer(try file.motion(), to: rig, match: BoneMatch(from: rig, to: rig))
        XCTAssertFalse(motion.plantsFeet)
        XCTAssertFalse(motion.notes.isEmpty)
    }

    /// A whole person with a walk and a flip leaves through a file and comes back on another body.
    private func person() throws -> DocumentSnapshot {
        let empty = DocumentSnapshot.makeEmpty(), guest = try empty.characterCommand(CharacterBody(.tall), name: "Guest", moves: .init(moves: [.walk, .frontFlip]))
        return try DocumentReducer.apply(command: guest.command, to: empty, selection: .init()).get().snapshot
    }

    private func returns(_ data: Data, as name: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        let file = try MotionFile.read(url)
        XCTAssertFalse(file.clips.isEmpty, name)
        for clip in file.clips {
            let only = MotionFile(name: file.name, scene: file.scene, skeletonID: file.skeletonID, clips: [clip], notes: [])
            for build in [CharacterBody.Build.hero, .small] {
                let got = try bring(only, to: build), place = "\(name), \(clip.name) on \(build)"
                XCTAssertEqual(got.match.missing, [], place)
                XCTAssertEqual(got.check.findings.map(\.message), [], place)
                XCTAssertTrue(got.motion.plantsFeet, place)
            }
        }
    }

    func testAPersonComesBackThroughFBX() throws {
        try returns(FBXExporter(person(), options: .init()).scene.encoded(), as: "guest.fbx")
    }

    func testAPersonComesBackThroughGLB() throws {
        try returns(GLBExporter.exportGLB(snapshot: person(), options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).0, as: "guest.glb")
    }

    /// Libraries of moves hand out files with bones and no body.
    func testAMoveComesFromAFileWithoutABody() throws {
        let whole = try GLBExporter.exportGLB(snapshot: person(), options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).0
        func number(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(whole[whole.startIndex + at + $1]) << (8 * $1) } }
        let length = number(12), start = whole.startIndex + 20
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: whole[start..<start + length]) as? [String: Any])
        for key in ["meshes", "skins", "materials"] { json[key] = nil }
        json["nodes"] = try XCTUnwrap(json["nodes"] as? [[String: Any]]).map { $0.filter { !["mesh", "skin"].contains($0.key) } }
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        func bytes(_ n: Int) -> Data { Data((0..<4).map { UInt8(n >> (8 * $0) & 255) }) }
        let rest = whole[(start + length)...]
        try returns(Data("glTF".utf8) + bytes(2) + bytes(20 + text.count + rest.count) + bytes(text.count) + Data("JSON".utf8) + text + rest, as: "moves.glb")
    }

    func testBrokenFilesAreExplainedInPlainWords() throws {
        XCTAssertThrowsError(try MotionFile.bvh(Data("HIERARCHY\nROOT Hips\n{\n".utf8), name: "Cut")) {
            let words = MotionFile.words(for: $0)
            XCTAssertTrue(words.title.hasPrefix("This motion file is incomplete."), words.title)
            XCTAssertTrue(words.detail.hasPrefix("BVH"), words.detail)
        }
        XCTAssertThrowsError(try MotionFile.bvh(Data("a shopping list".utf8), name: "Other")) { XCTAssertEqual(MotionFile.words(for: $0).title, "MacPoly cannot use this motion file.") }
    }
}
