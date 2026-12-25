import CryptoKit
import XCTest
import simd
@testable import PolyCore

final class CADLinkMotionTests: XCTestCase {
    // +90 degrees about CAD Z, then translation in assembled coordinates.
    private let turn: [Double] = [0,1,0,0, -1,0,0,0, 0,0,1,0, 120,230,340,1]

    func testConvertsRigidMotionAndKeysSparseRestIntervals() throws {
        let part = UUID(), object = ObjectID(), id = ClipID()
        let frames: [CADLink.Frame] = (0...7).map { index in
            let moves = index == 1 || index == 6
            return .init(time: Double(index) / 24, poses: moves ? [.init(id: part, matrix: turn)] : [])
        }
        let clip = try XCTUnwrap(CADLink.motion(frames, objects: [part: object], clipID: id))
        XCTAssertEqual(clip.id, id)
        XCTAssertEqual(clip.fps, 24)
        XCTAssertEqual(clip.endFrame, 7)
        XCTAssertEqual(clip.tracks.map(\.target), [.objectTranslation(object), .objectRotation(object)])
        let times = [0, 1, 2, 5, 6, 7].map { TimeClock.frameToTicks(frame: $0, fps: 24) }
        for track in clip.tracks { XCTAssertEqual(track.keyframes.map(\.tick), times) }
        let t = clip.tracks[0].keyframes, r = clip.tracks[1].keyframes
        for i in [0, 2, 3, 5] {
            XCTAssertEqual(t[i].value, .vec3(.zero))
            XCTAssertEqual(r[i].value, .quat(.identity))
        }
        for i in [1, 4] {
            guard case .vec3(let shift) = t[i].value, case .quat(let rotation) = r[i].value else {
                return XCTFail("Missing MacCad transform")
            }
            XCTAssertLessThan(simd_distance(shift, SIMD3<Double>(0.12, 0.34, -0.23)), 1e-12)
            XCTAssertLessThan(simd_distance(rotation.rotate([1,0,0]), SIMD3<Double>(0,0,-1)), 1e-12)
        }
    }

    func testMotionRefusesInvalidSamplesAndAmbiguousTimes() throws {
        let part = UUID()
        func decode(_ frames: [CADLink.Frame]) throws -> AnimationClip? {
            try CADLink.motion(frames, objects: [part: ObjectID()], clipID: ClipID())
        }
        let pose = CADLink.Pose(id: part, matrix: turn)
        XCTAssertNil(try decode([]))
        XCTAssertNil(try decode([.init(time: 0, poses: [])]))
        XCTAssertThrowsError(try decode([.init(time: 0, poses: [pose, pose])]))
        XCTAssertThrowsError(try decode([.init(time: 0, poses: [.init(id: UUID(), matrix: turn)])]))
        for time: Double in [-1, 0, 1e-12, .nan, .infinity, .greatestFiniteMagnitude] {
            XCTAssertThrowsError(try decode([.init(time: 0, poses: []), .init(time: time, poses: [pose])]))
        }
        XCTAssertThrowsError(try decode([.init(time: 0, poses: [.init(id: part, matrix: [])])]))
        for (index, value) in [(0, 0.2), (1, -1.0), (1, 2.0), (3, 0.1), (14, .nan)] {
            var matrix = turn
            matrix[index] = value
            XCTAssertThrowsError(try decode([.init(time: 0, poses: [.init(id: part, matrix: matrix)])]))
        }
    }
}

extension CADLinkMotionTests {
    func testSculptRefreshAndGuardedReview() throws {
        let id = UUID(), assembly = UUID()
        func source(_ x: Double, limit: Double = 2, editable: Bool = true, roughness: Double = 0.4) -> CADLink {
            let mask = CADLink.Sculpt(axis: [0,-1,0], weights: [0,0.5,1], limitMM: limit)
            let finish = CADLink.Finish(color: [0.2,0.3,0.8], metallic: 0.1, roughness: roughness, opacity: 1)
            return CADLink(version: 1, linkID: assembly, revision: UUID(), units: "mm", up: "Z",
                parts: [.init(id:id, name:"Pad", positions:[x,0,0, x+10,0,0, x,0,30], indices:[0,1,2],
                              editable:editable, finish:finish, sculpt:editable ? mask : nil)], frames:[])
        }
        func applying(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        let empty = DocumentSnapshot.makeEmpty()
        let linked = try applying(empty.cadLinkCommand(source(0)), empty)
        let part = ObjectID(id)
        XCTAssertThrowsError(try applying(.setLocked(objectIDs:[part],locked:false),linked))
        XCTAssertThrowsError(try applying(.replaceMesh(meshID:MeshID(id),newMesh:.cube(id: MeshID(id)),label:"Replace"),linked))
        XCTAssertThrowsError(try linked.cadSculptCommand(id:id,amountMM:3))
        XCTAssertThrowsError(try linked.cadLinkCommand(source(0,limit:0)))
        var finish = try linked.cadFinish(id:id)
        finish.metallic = 0.9
        let painted = try applying(linked.cadFinishCommand(id:id,finish:finish),linked)
        let sculpted = try applying(painted.cadSculptCommand(id:id,amountMM:1.5), painted)
        XCTAssertThrowsError(try sculpted.cadLinkCommand(source(0,limit:1)))
        XCTAssertThrowsError(try sculpted.cadLinkCommand(source(0,editable:false)))
        let latest = source(10,roughness:0.7)
        let refreshed = try applying(sculpted.cadLinkCommand(latest),sculpted)
        let look = try refreshed.cadFinish(id:id)
        XCTAssertEqual(look.metallic,0.9)
        XCTAssertEqual(look.roughness,0.7)
        let mesh = try XCTUnwrap(refreshed.meshes[MeshID(id)])
        XCTAssertEqual(mesh.vertices[2].position.y,0.03,accuracy:1e-8)
        XCTAssertEqual(mesh.vertices[2].position.z,0.0015,accuracy:1e-8)
        struct Review: Decodable {
            struct Edit: Decodable { let id: UUID; let positions:[Double] }
            let revision: UUID
            let edits:[Edit]
        }
        let review = try JSONDecoder().decode(Review.self,from:refreshed.cadReturnData())
        XCTAssertEqual(review.revision,latest.revision)
        XCTAssertEqual(review.edits.first?.positions,[10,0,0,20,-0.75,0,10,-1.5,30])
        let submitted = try XCTUnwrap(review.edits.first?.positions)
        let old = latest.parts[0]
        let receipt = SHA256.hash(data: try refreshed.cadReturnData()).map { String(format: "%02x", $0) }.joined()
        let accepted = CADLink(version:1, linkID:assembly, revision:UUID(), acceptedRevision:latest.revision, acceptedSHA256:receipt,
                               units:"mm", up:"Z", parts:[.init(id:id, name:old.name, positions:submitted,
                                indices:old.indices, editable:true, finish:look, sculpt:old.sculpt)], frames:[])
        let confirmed = try applying(refreshed.cadLinkCommand(accepted),refreshed)
        XCTAssertEqual(try confirmed.cadSculptAmount(id:id),0)
        XCTAssertEqual(confirmed.meshes[MeshID(id)],refreshed.meshes[MeshID(id)])
        XCTAssertTrue(try JSONDecoder().decode(Review.self, from:confirmed.cadReturnData()).edits.isEmpty)
        let newer = try applying(refreshed.cadSculptCommand(id:id, amountMM:0.5), refreshed)
        XCTAssertThrowsError(try newer.cadLinkCommand(accepted))
        let restored = try applying(refreshed.cadSculptCommand(id:id, amountMM:0), refreshed)
        XCTAssertEqual(try restored.cadSculptAmount(id:id),0)
    }
}

extension CADLinkMotionTests {
    func testCornerMasksAndReceiptAcrossRetessellation() throws {
        let id = UUID(), assembly = UUID()
        let basis: [Double] = [0,0,0,0, 0.25,0,0.25,0, 0,0.75,0,0.25]
        let controls = [2.0, -1, 0, 1]
        func source(_ weights: [Double]?, reordered: Bool = false) -> CADLink {
            let mask = CADLink.Sculpt(axis: [0,0,1], weights: [0,0.5,1], limitMM: 2, basis: weights)
            let finish = CADLink.Finish(color: [0.2,0.3,0.8], metallic: 0.1, roughness: 0.4, opacity: 1)
            return CADLink(version: 1, linkID: assembly, revision: UUID(), units: "mm", up: "Z",
                parts: [.init(id: id, name: "Grip", positions: [0,0,0, 10,0,0, 0,10,0],
                              indices: reordered ? [2,0,1] : [0,1,2], editable: true, finish: finish, sculpt: mask)], frames: [])
        }
        func apply(_ scene: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        let empty = DocumentSnapshot.makeEmpty()
        let old = try apply(empty, empty.cadLinkCommand(source(nil)))
        XCTAssertThrowsError(try old.cadSculptCommand(id: id, controlsMM: controls))
        XCTAssertThrowsError(try old.cadLinkCommand(source([])))
        for (i, invalid) in [(0, 1e-9), (4, -0.25), (8, 0.2)] {
            var bad = basis
            bad[i] = invalid
            XCTAssertThrowsError(try old.cadLinkCommand(source(bad)))
        }
        let link = source(basis)
        let linked = try apply(old, old.cadLinkCommand(link))
        let shaped = try apply(linked, linked.cadSculptCommand(id: id, controlsMM: controls))
        XCTAssertThrowsError(try shaped.cadLinkCommand(source(nil)))
        XCTAssertThrowsError(try shaped.cadLinkCommand(source(basis, reordered: true)))
        var accepted = source(basis, reordered: true)
        accepted.acceptedRevision = link.revision
        accepted.acceptedSHA256 = SHA256.hash(data: try shaped.cadReturnData()).map { String(format: "%02x", $0) }.joined()
        let newer = try apply(shaped, shaped.cadSculptCommand(id: id, controlsMM: [2,-1,1,1]))
        XCTAssertThrowsError(try newer.cadLinkCommand(accepted))
        let approved = try apply(shaped, shaped.cadLinkCommand(accepted))
        XCTAssertNil(try approved.cadSculptControls(id: id))
        XCTAssertEqual(try approved.cadSculptAmount(id: id), 0)
    }
}

extension CADLinkMotionTests {
    func testCornerNormalsJoinSplitSeamsAndRespectMachinedEdges() throws {
        // Each triangle has its own vertex indices. Two span a shallow curve,
        // and one forms a sharp return along the same edge.
        let points: [SIMD3<Double>] = [
            [0,0,0], [1,0,0], [0,1,0],
            [0,0,0], [0,-1,0.2], [1,0,0],
            [0,0,0], [0,0,1], [1,0,0]
        ]
        let normals = try XCTUnwrap(CADLink.Part.cornerNormals(points, Array(0..<points.count)))
        XCTAssertEqual(normals[0], normals[3])
        XCTAssertEqual(normals[1], normals[5])
        XCTAssertGreaterThan(normals[0].y, 0.05)
        XCTAssertEqual(normals[6], [0,1,0])
        XCTAssertTrue(normals.allSatisfy { abs(simd_length($0) - 1) < 1e-6 })
        XCTAssertNil(CADLink.Part.cornerNormals(points, [0,1,2,6,7,8]))
        XCTAssertNil(CADLink.Part.cornerNormals(points, [0,1,2,0,0,2]))
    }
}

extension CADLinkMotionTests {
    /// Two triangles that meet at a shallow angle, so that their shading is smooth.
    private func smoothScene() throws -> (DocumentSnapshot, UUID) {
        let id = UUID()
        let finish = CADLink.Finish(color: [0.2,0.3,0.8], metallic: 0.1, roughness: 0.4, opacity: 1)
        let link = CADLink(version: 1, linkID: UUID(), revision: UUID(), units: "mm", up: "Z",
            parts: [.init(id: id, name: "Curve", positions: [0,0,0, 10,0,0, 0,10,0, 0,0,0, 0,-10,2, 10,0,0],
                          indices: [0,1,2,3,4,5], editable: false, finish: finish, sculpt: nil)], frames: [])
        let empty = DocumentSnapshot.makeEmpty()
        return (try DocumentReducer.apply(command: empty.cadLinkCommand(link), to: empty, selection: .init()).get().snapshot, id)
    }

    func testSavedShadingMayDifferOnlyInItsLastDigits() throws {
        let (scene, id) = try smoothScene()
        XCTAssertNoThrow(try scene.validateCADBinding())
        let mesh = try XCTUnwrap(scene.meshes[MeshID(id)])
        let points = mesh.vertices.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        let normals = mesh.corners.map { SIMD3<Float>($0.splitNormal.x, $0.splitNormal.y, $0.splitNormal.z) }
        XCTAssertGreaterThan(simd_distance(normals[0], simd_normalize(SIMD3<Float>(0, 1, 0))), 0.01)
        func changed(_ normalShift: Float, _ pointShift: Double = 0) throws -> DocumentSnapshot {
            var next = scene, moved = normals, shape = points
            moved[0] = simd_normalize(moved[0] + SIMD3<Float>(normalShift, 0, 0))
            shape[2].y += pointShift
            next.meshes[MeshID(id)] = try MeshHandle.buildFromRaw(id: MeshID(id), positions: shape, faceCornerCounts: [3,3],
                faceVertexIndices: [0,1,2,3,4,5], cornerNormals: moved).get().mesh
            XCTAssertNotEqual(next.meshes[MeshID(id)]?.contentHashHex, mesh.contentHashHex)
            return next
        }
        XCTAssertNoThrow(try changed(1e-6).validateCADBinding())
        XCTAssertThrowsError(try changed(0.05).validateCADBinding())
        XCTAssertThrowsError(try changed(1e-6, 1e-7).validateCADBinding())
    }

    func testRefusesAnAssemblyThatAProjectCannotHold() throws {
        let binding = try XCTUnwrap(smoothScene().0.cadBinding)
        let size = try binding.encoded().count
        XCTAssertNoThrow(try binding.checkSize(limit: size))
        XCTAssertThrowsError(try binding.checkSize(limit: size - 1))
        XCTAssertLessThan(CADBinding.largestSize, 64 * 1024 * 1024)
    }
}

extension CADLinkMotionTests {
    /// The made-up pair of the panel test, and files that are no snapshots.
    func testReadsTheBoxPairAndRefusesBrokenFilesInPlainWords() throws {
        let pair = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/Parity/cad")
        let before = try CADLink.read(from: pair.appending(path: "Before.cadlink"))
        let teal = try CADLink.read(from: pair.appending(path: "Teal.cadlink"))
        XCTAssertEqual(before.parts.map(\.name), ["Dial", "Box", "Pad"])
        XCTAssertEqual(before.linkID, teal.linkID)
        XCTAssertNotEqual(before.revision, teal.revision)
        let empty = DocumentSnapshot.makeEmpty()
        let linked = try DocumentReducer.apply(command: empty.cadLinkCommand(before), to: empty, selection: .init()).get().snapshot
        let newer = try DocumentReducer.apply(command: linked.cadLinkCommand(teal), to: linked, selection: .init()).get().snapshot
        XCTAssertEqual(try newer.cadFinish(id: teal.parts[1].id).metallic, 0.67)

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let whole = try Data(contentsOf: pair.appending(path: "Before.cadlink")), file = folder.appending(path: "Broken.cadlink")
        for data in [Data(), Data("not json".utf8), Data("{}".utf8), Data([0xff, 0, 1]), whole.prefix(whole.count / 2)] {
            try data.write(to: file)
            XCTAssertThrowsError(try CADLink.read(from: file)) { error in
                XCTAssertTrue(error.localizedDescription.contains("“Broken.cadlink” isn’t a MacCad snapshot"), error.localizedDescription)
            }
        }
        // Whole, but one part moves to two places at once.
        var text = try XCTUnwrap(JSONSerialization.jsonObject(with: whole) as? [String: Any])
        var frames = try XCTUnwrap(text["frames"] as? [[String: Any]])
        let poses = try XCTUnwrap(frames[0]["poses"] as? [Any])
        frames[0]["poses"] = poses + poses
        text["frames"] = frames
        try JSONSerialization.data(withJSONObject: text).write(to: file)
        XCTAssertThrowsError(try CADLink.read(from: file))
    }
}
