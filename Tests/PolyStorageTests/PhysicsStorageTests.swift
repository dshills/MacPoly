@testable import PolyCore
@testable import PolyStorage
import XCTest
import simd

final class PhysicsStorageTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PhysicsStorage-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func fixed(_ number: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", number))! }

    /// A cloth with solved motion, a body on a hinge and the clip of the last run.
    private func scene() throws -> (doc: DocumentSnapshot, cloth: ObjectID, body: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for name in ["Flag", "Door", "Frame"] {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try run(doc, .addObject(object: object, mesh: mesh))
            ids.append(doc.objectOrder.last!)
        }
        let pins = doc.meshes[doc.objects[ids[0]]!.kind.meshData!.meshID]!.vertices.prefix(2).map(\.id).sorted()
        doc = try run(doc, .setObjectPhysics(settings: [
            ids[0]: ObjectPhysics(kind: .cloth, mass: 0.3, fabric: .init(thickness: 0.02, pinnedVertexIDs: pins, pinTarget: ids[2])),
            ids[1]: ObjectPhysics(shape: .box, mass: 12.5, velocity: [0, 1.0 / 3, 0], releaseFrame: 3, collisionGroups: .max),
        ]))
        doc = try run(doc, .setScenePhysics(world: .init(wind: [1, 0, 0.1], groundHeight: nil, endFrame: 2), joints: [
            PhysicsJoint(name: "Hinge", kind: .hinge, first: ids[1], second: ids[2], rotation: Quatd(axis: [1, 2, 3], angleRadians: 0.7),
                         lowerLimit: -1, breakForce: 90),
            PhysicsJoint(name: "Rope", kind: .distance, first: ids[1], second: ids[2], position: [0, 0.5, 0], secondPosition: [0.1, -1.0 / 3, 2]),
            PhysicsJoint(name: "Spring", kind: .spring, first: ids[1], secondPosition: [0, 4, 0])]))
        let mesh = doc.meshes[doc.objects[ids[0]]!.kind.meshData!.meshID]!
        let rest = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        let frames = (0..<3).map { frame in rest.enumerated().map { $1 + [0, Double(frame) * 0.1, Double($0 * frame) * 0.013] } }
        let motion = try MeshMotion(mesh: mesh, fps: 24000.0 / 1001, startFrame: 0, frames: frames)
        doc = try run(doc, .setPhysicsResult(PhysicsBake(clip: AnimationClip(name: "Physics", endFrame: 2), inputs: "abc", motions: [ids[0]: motion])))
        return (doc, ids[0], ids[1])
    }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    func testEverythingSurvivesASave() throws {
        let (doc, cloth, body) = try scene()
        let url = root.appendingPathComponent("Physics.macpoly")
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["physics.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.15.0")
        XCTAssertEqual(PolyStorageModule.currentReaderVersion, "1.17.0")
        XCTAssertEqual(manifest.inventory.filter { $0.path.hasPrefix("motions/") }.map(\.path), ["motions/\(cloth.uuidString).mpmotion"])
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
        XCTAssertEqual(opened.physics, doc.physics)
        XCTAssertEqual(opened.physics?.joints.map(\.secondPosition), [nil, [0.1, -1.0 / 3, 2], [0, 4, 0]])
        // Joints without a second attachment point store no value for it.
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url.appendingPathComponent("scene.json"))) as? [String: Any])
        let joints = try XCTUnwrap((stored["physics"] as? [String: Any])?["joints"] as? [[String: Any]])
        XCTAssertEqual(joints.map { $0["secondPosition"] != nil }, [false, true, true])
        XCTAssertEqual(opened.meshMotions, doc.meshMotions)
        XCTAssertEqual(opened.objects[cloth]?.physics, doc.objects[cloth]?.physics)
        XCTAssertEqual(opened.objects[body]?.physics, doc.objects[body]?.physics)
        XCTAssertNotNil(opened.meshMotion(for: cloth, clipID: opened.renderSettings.activeClipID))
        // Saving again writes the same members.
        let again = try PackageWriter().write(snapshot: opened, to: root.appendingPathComponent("Again.macpoly")).manifest
        XCTAssertEqual(again.inventory, manifest.inventory)
        // Settings without a result need the same reader, and no motion folder.
        let plain = try PackageWriter().write(snapshot: run(doc, .setPhysicsResult(nil)), to: root.appendingPathComponent("Plain.macpoly")).manifest
        XCTAssertEqual(plain.requiredFeatures, ["physics.v1"])
        XCTAssertFalse(plain.inventory.contains { $0.path.hasPrefix("motions/") })
    }

    /// The digest was recorded with the writer from before physics existed. The manifest holds the digest of every other member.
    func testDocumentWithoutPhysicsKeepsItsBytes() throws {
        let top = CollectionID(fixed(1)), box = ObjectID(fixed(2)), handle = ObjectID(fixed(3)), mesh = MeshHandle.cube(id: MeshID(fixed(4)))
        let paint = MaterialResource(id: MaterialID(fixed(5)), name: "Paint")
        let clip = AnimationClip(id: ClipID(fixed(6)), name: "Move", tracks: [
            AnimationTrack(id: TrackID(fixed(7)), target: .objectTranslation(box), keyframes: [
                Keyframe(id: KeyID(fixed(8)), tick: 0, value: .vec3([0, 0, 0])), Keyframe(id: KeyID(fixed(9)), tick: 48_000, value: .vec3([1, 2, 3]))])])
        let doc = DocumentSnapshot(
            documentID: DocumentID(fixed(10)), name: "Plain", rootCollectionID: top,
            collections: [top: CollectionNode(id: top, name: "Scene", objectIDs: [box, handle])],
            objects: [box: SceneObject(id: box, name: "Box", collectionID: top, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id]))),
                      handle: SceneObject(id: handle, name: "Handle", collectionID: top, parentID: box, kind: .empty)],
            objectOrder: [box, handle], meshes: [mesh.meshID: mesh], materials: [paint.id: paint], clips: [clip.id: clip])
        let url = root.appendingPathComponent("Plain.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: url, options: PackageWriteOptions(appVersion: "test"))
        let manifest = try Data(contentsOf: url.appendingPathComponent("manifest.json"))
        XCTAssertEqual(PackageCodec.sha256Hex(manifest), "4d6ed7f7c03dd8a7189ff9fe691ae8beb3a411731dd74bb10d8616155d82e0fd",
                       String(decoding: manifest, as: UTF8.self))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathComponent("motions").path))
    }

    /// Rewrites one member and, if asked, its inventory entry.
    private func tamper(_ url: URL, _ path: String, fixInventory: Bool = true, _ change: (inout Data) throws -> Void) throws {
        let file = url.appendingPathComponent(path)
        var data = try Data(contentsOf: file)
        try change(&data)
        try data.write(to: file)
        guard fixInventory else { return }
        let manifest = url.appendingPathComponent("manifest.json")
        var json = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifest))
        json["inventory"] = .array(try XCTUnwrap(json["inventory"]?.arrayValue).map { entry in
            guard entry.objectValue?["path"]?.stringValue == path else { return entry }
            return .object(["path": .string(path), "bytes": .uint64(UInt64(data.count)), "sha256": .string(PackageCodec.sha256Hex(data))])
        })
        try CanonicalJSONEncoder.encode(.object(json), memberName: "manifest.json").write(to: manifest)
    }

    func testDamagedMotionIsRefusedByName() throws {
        let (doc, cloth, body) = try scene()
        let good = root.appendingPathComponent("Good.macpoly"), path = MotionMember.path(for: cloth)
        _ = try PackageWriter().write(snapshot: doc, to: good)
        func refuses(_ label: String, _ change: (URL) throws -> Void) throws {
            let copy = root.appendingPathComponent("\(UUID()).macpoly")
            try FileManager.default.copyItem(at: good, to: copy)
            try change(copy)
            XCTAssertThrowsError(try PackageReader().read(at: copy), label) {
                XCTAssertTrue($0.localizedDescription.contains("‘Flag’"), "\(label): \($0.localizedDescription)")
            }
        }
        func patch<T>(_ value: T, at offset: Int) -> (inout Data) -> Void {
            { data in withUnsafeBytes(of: value) { data.replaceSubrange(offset..<offset + $0.count, with: $0) } }
        }
        try refuses("missing") { try FileManager.default.removeItem(at: $0.appendingPathComponent(path)) }
        try refuses("flipped byte") { try tamper($0, path, fixInventory: false) { $0[$0.count - 1] ^= 1 } }
        try refuses("cut short") { try tamper($0, path, fixInventory: false) { $0.removeLast(5) } }
        let changes: [(String, (inout Data) throws -> Void)] = [
            ("other contents", { $0[$0.count - 1] ^= 1 }), ("truncated", { $0.removeLast(5) }), ("longer", { $0.append(0) }),
            ("empty", { $0 = Data() }), ("header only", { $0 = $0.prefix(96) }), ("magic", patch(UInt32(0), at: 0)),
            ("version", patch(UInt16(2), at: 4)), ("flags", patch(UInt32(1), at: 8)), ("no frames", patch(UInt32(0), at: 12)),
            ("many frames", patch(UInt32.max, at: 12)), ("many vertices", patch(UInt32.max, at: 56)), ("fewer vertices", patch(UInt32(7), at: 56)),
            ("another object", patch(body.rawValue.uuid, at: 16)), ("length", patch(UInt64.max, at: 32)), ("frame rate", patch(Double.nan, at: 40)),
            ("first frame", patch(Int64.min, at: 48)), ("topology", patch(UInt8(1), at: 64)), ("bounds", patch(Float.nan, at: 96)),
        ]
        for (label, change) in changes { try refuses(label) { try tamper($0, path, change) } }
        // A size that no motion can have is refused before the file is read.
        try refuses("oversized") { url in
            let manifest = url.appendingPathComponent("manifest.json")
            var json = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifest))
            json["inventory"] = .array(json["inventory"]!.arrayValue!.map { entry in
                guard var row = entry.objectValue, row["path"]?.stringValue == path else { return entry }
                row["bytes"] = .uint64(3 << 30)
                return .object(row)
            })
            try CanonicalJSONEncoder.encode(.object(json), memberName: "manifest.json").write(to: manifest)
        }
    }

    func testSceneAndMotionFilesMustAgree() throws {
        let (doc, cloth, body) = try scene()
        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: doc))
        let digest = try XCTUnwrap(doc.meshMotions[cloth]).digest
        func decode() throws -> PackageCodec.DecodedScenePayload {
            var unknown = [String: Data]()
            return try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown)
        }
        let listed = try decode()
        XCTAssertEqual(listed.motionDigests, [cloth: digest])
        let file = MotionMember.path(for: cloth), other = MotionMember.path(for: body)
        XCTAssertEqual(try listed.motions(from: [file: .motion(doc.meshMotions[cloth]!)]), [file: doc.meshMotions[cloth]!])
        XCTAssertThrowsError(try listed.motions(from: [:]))
        XCTAssertThrowsError(try listed.motions(from: [file: .motion(doc.meshMotions[cloth]!), other: .motion(doc.meshMotions[cloth]!)])) {
            XCTAssertTrue($0.localizedDescription.contains("‘Door’"))
        }
        func row(_ id: String, _ digest: String) -> CanonicalJSONValue { .object(["objectID": .string(id), "digest": .string(digest)]) }
        for bad in [[], [row(cloth.uuidString, "x")], [row(ObjectID().uuidString, digest)], [row(cloth.uuidString, digest), row(cloth.uuidString, digest)]] {
            json["meshMotions"] = .array(bad)
            XCTAssertThrowsError(try decode())
        }
        json["meshMotions"] = nil
        json["physics"] = .object(["world": .string("heavy")])
        XCTAssertThrowsError(try decode())
    }

    func testMalformedSettingsNameTheObjectAndNewFieldsOpenReadOnly() throws {
        let (doc, cloth, _) = try scene()
        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: doc))
        func edit(_ change: (inout [String: CanonicalJSONValue]) -> Void) throws {
            var rows = try XCTUnwrap(json["objects"]?.arrayValue)
            let index = try XCTUnwrap(rows.firstIndex { $0.objectValue?["id"]?.stringValue == cloth.uuidString })
            var row = try XCTUnwrap(rows[index].objectValue), physics = try XCTUnwrap(row["physics"]?.objectValue)
            change(&physics)
            row["physics"] = .object(physics)
            rows[index] = .object(row)
            json["objects"] = .array(rows)
        }
        var unknown = [String: Data]()
        XCTAssertTrue(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown).losslessUnknowns)
        try edit { $0["buoyancy"] = .double(2) }
        XCTAssertFalse(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown).losslessUnknowns)
        try edit { $0["kind"] = .string("plasma") }
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown)) {
            XCTAssertTrue($0.localizedDescription.contains("Flag"))
        }
        // Values that decode but break a rule are refused on opening and on saving.
        var broken = doc
        broken.objects[cloth]?.physics?.mass = -1
        XCTAssertThrowsError(try PackageWriter().write(snapshot: broken, to: root.appendingPathComponent("Broken.macpoly"))) {
            XCTAssertTrue($0.localizedDescription.contains("‘Flag’"))
        }
    }

    func testRecoveryKeepsPhysicsAndReusesUnchangedMotion() async throws {
        var (doc, cloth, _) = try scene()
        let manager = RecoveryManager(baseDirectory: root)
        _ = try await manager.writeCheckpoint(for: doc)
        func blobs() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("blobs"), includingPropertiesForKeys: nil)
        }
        let first = try XCTUnwrap(try blobs().first)
        let number = try FileManager.default.attributesOfItem(atPath: first.path)[.systemFileNumber] as? Int
        doc = try run(doc, .renameObject(objectID: cloth, newName: "Banner"))
        _ = try await manager.writeCheckpoint(for: doc)
        XCTAssertEqual(try blobs().map(\.lastPathComponent), [first.lastPathComponent])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: first.path)[.systemFileNumber] as? Int, number)
        let found = try await manager.discoverRecoverableDocuments(), info = try XCTUnwrap(found.first)
        let opened = try await manager.openRecoveredCopy(from: info).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.physics, doc.physics)
        XCTAssertEqual(opened.meshMotions, doc.meshMotions)
        XCTAssertEqual(opened.objects, doc.objects)
        // A damaged blob is noticed, not opened.
        var data = try Data(contentsOf: first)
        data[data.count - 1] ^= 1
        try data.write(to: first)
        do {
            _ = try await manager.openRecoveredCopy(from: info)
            XCTFail("Opened a damaged motion.")
        } catch {}
    }

    /// A failed save leaves the previous package whole.
    func testFailedSaveKeepsThePreviousPackage() throws {
        let (doc, _, _) = try scene()
        let url = root.appendingPathComponent("Atomic.macpoly")
        _ = try PackageWriter().write(snapshot: run(doc, .setPhysicsResult(nil)), to: url)
        let before = try PackageReader().read(at: url).snapshot.semanticHash()
        var small = StorageLimits.default
        small.maxTotalPayloadBytes = 4_000
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: url, options: PackageWriteOptions(expectedGeneration: 1, limits: small)))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.semanticHash(), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Atomic.macpoly"])
    }
}
