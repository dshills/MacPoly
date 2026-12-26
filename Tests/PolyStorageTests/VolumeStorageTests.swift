@testable import PolyCore
@testable import PolyStorage
import XCTest

final class VolumeStorageTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("VolumeStorage-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    /// A baked plume with an emitter, a baked fire, and fog.
    private func scene() throws -> (doc: DocumentSnapshot, plume: ObjectID, fire: ObjectID, fog: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        let coal = ObjectID(), mesh = MeshHandle.cube(), ids = [ObjectID(), ObjectID(), ObjectID()]
        doc = try run(doc, .addObject(object: SceneObject(id: coal, name: "Coal", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        for (id, kind) in zip(ids, [SceneVolume.Kind.smoke, .fire, .fog]) {
            doc = try run(doc, .addObject(object: SceneObject(id: id, name: ["Plume", "Blaze", "Mist"][ids.firstIndex(of: id)!], collectionID: doc.rootCollectionID, kind: .empty)))
            var volume = SceneVolume(kind: kind)
            // As in projects from before fire lit its surroundings. `VolumeSettingsStorageTests` covers new fires.
            volume.look.firelight = 0
            volume.simulation?.emitters = [GasEmitter(objectID: coal, for: kind)]
            doc = try run(doc, .setVolume(objectID: id, volume))
        }
        for (index, id) in ids.prefix(2).enumerated() {
            doc = try run(doc, .setVolumeBake(objectID: id, .synthetic(dimensions: [9, 12, 8], frameCount: 3, startFrame: -2) { frame, place in
                (Double(frame + index) + place.y, place.z, place.x)
            }))
        }
        return (doc, ids[0], ids[1], ids[2])
    }

    func testBakesSurviveSaveAndReopen() throws {
        let (doc, plume, fire, _) = try scene()
        let url = root.appendingPathComponent("Smoke.macpoly")
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["scene-volumes.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.16.0")
        XCTAssertEqual(Set(manifest.inventory.map(\.path).filter { $0.hasPrefix("volumes/") }), [VolumeMember.path(for: plume), VolumeMember.path(for: fire)])
        // The file is exactly the bake.
        XCTAssertEqual(try Data(contentsOf: url.appendingPathComponent(VolumeMember.path(for: plume))), doc.volumeBakes[plume]?.encoded)
        let loaded = try PackageReader().read(at: url), opened = loaded.snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertTrue(loaded.diagnostics.isEmpty, "\(loaded.diagnostics)")
        XCTAssertEqual(opened.volumeBakes, doc.volumeBakes)
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
        XCTAssertEqual(try PackageWriter().write(snapshot: opened, to: root.appendingPathComponent("Again.macpoly")).manifest.inventory, manifest.inventory)
        // Saving over the package that the bakes are mapped from keeps them readable.
        let saved = try run(opened, .setVolumeBake(objectID: fire, nil))
        _ = try PackageWriter().write(snapshot: saved, to: url, options: PackageWriteOptions(expectedGeneration: manifest.generation))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.volumeBakes, [plume: doc.volumeBakes[plume]!])
        XCTAssertEqual(try VolumeBake(validating: opened.volumeBakes[fire]!.encoded), doc.volumeBakes[fire])
        // No bakes, no folder.
        let plain = root.appendingPathComponent("Plain.macpoly")
        _ = try PackageWriter().write(snapshot: run(saved, .setVolumeBake(objectID: plume, nil)), to: plain)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.appendingPathComponent("volumes").path))
    }

    func testFogKeepsTheShapeOfAMeshAndNeedsTheNewReader() throws {
        var (doc, _, _, fog) = try scene()
        var volume = try XCTUnwrap(doc.objects[fog]?.volume)
        volume.fog?.isShaped = true
        doc = try run(doc, .setVolume(objectID: fog, volume))
        doc = try run(doc, .setVolumeBake(objectID: fog, .synthetic(dimensions: [9, 9, 9]) { _, place in (place.x, 0, 0) }))
        let url = root.appendingPathComponent("Shape.macpoly"), manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(Set(manifest.requiredFeatures), ["scene-volumes.v1", "shaped-fog.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let opened = try PackageReader().read(at: url)
        XCTAssertTrue(opened.diagnostics.isEmpty, "\(opened.diagnostics)")
        XCTAssertEqual(opened.snapshot.objects[fog]?.volume, volume)
        XCTAssertEqual(opened.snapshot.volumeBakes, doc.volumeBakes)
    }

    private func editInventory(_ url: URL, _ path: String, _ change: (inout [String: CanonicalJSONValue]) -> Void) throws {
        let manifest = url.appendingPathComponent("manifest.json")
        var json = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifest))
        json["inventory"] = .array(try XCTUnwrap(json["inventory"]?.arrayValue).map { entry in
            guard var row = entry.objectValue, row["path"]?.stringValue == path else { return entry }
            change(&row)
            return .object(row)
        })
        try CanonicalJSONEncoder.encode(.object(json), memberName: "manifest.json").write(to: manifest)
    }

    func testDamagedBakeIsLeftOutByNameAndTheSceneOpens() throws {
        let (doc, plume, fire, _) = try scene()
        let good = root.appendingPathComponent("Good.macpoly"), path = VolumeMember.path(for: plume)
        _ = try PackageWriter().write(snapshot: doc, to: good)
        func check(_ label: String, _ change: (URL) throws -> Void) throws {
            let copy = root.appendingPathComponent("\(UUID()).macpoly")
            try FileManager.default.copyItem(at: good, to: copy)
            try change(copy)
            let loaded = try PackageReader().read(at: copy)
            XCTAssertEqual(loaded.snapshot.volumeBakes, [fire: doc.volumeBakes[fire]!], label)
            XCTAssertEqual(loaded.snapshot.objects, doc.objects, label)
            XCTAssertFalse(loaded.snapshot.isReadOnly, label)
            XCTAssertFalse(loaded.requiresRepair, label)
            XCTAssertEqual(loaded.diagnostics.map(\.code), ["STORAGE_VOLUME_DAMAGED"], label)
            XCTAssertTrue(loaded.diagnostics.first?.message.contains("‘Plume’") == true, label)
        }
        func tamper(_ url: URL, fixInventory: Bool = true, _ change: (inout Data) -> Void) throws {
            let file = url.appendingPathComponent(path)
            var data = try Data(contentsOf: file)
            change(&data)
            try data.write(to: file)
            guard fixInventory else { return }
            try editInventory(url, path) { $0["bytes"] = .uint64(UInt64(data.count)); $0["sha256"] = .string(PackageCodec.sha256Hex(data)) }
        }
        try check("missing") { try FileManager.default.removeItem(at: $0.appendingPathComponent(path)) }
        try check("not allowed to read") { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: $0.appendingPathComponent(path).path) }
        for error in [StorageError.ioError(operation: "read", path: path, underlying: "Input/output error"), .permissionDenied(path: path)] {
            let loaded = try PackageReader(fileSystem: UnreadableFile(path: path, error: error)).read(at: good)
            XCTAssertEqual(loaded.snapshot.volumeBakes, [fire: doc.volumeBakes[fire]!])
            XCTAssertEqual(loaded.snapshot.objects, doc.objects)
            XCTAssertTrue(loaded.diagnostics.first?.message.contains("Saving now drops this bake for good.") == true)
            XCTAssertTrue(loaded.diagnostics.first?.suggestedAction?.contains("before you save") == true)
        }
        try check("flipped byte") { try tamper($0, fixInventory: false) { $0[$0.count - 1] ^= 1 } }
        try check("cut short") { try tamper($0, fixInventory: false) { $0.removeLast(5) } }
        let changes: [(String, (inout Data) -> Void)] = [
            ("valid but different", { $0[24] ^= 1 }), ("truncated", { $0.removeLast(5) }), ("longer", { $0.append(0) }), ("empty", { $0 = Data() }),
            ("header only", { $0 = $0.prefix(80) }), ("magic", { $0[0] = 0 }), ("version", { $0[4] = 2 }), ("cells", { $0[11] = 0xFF }),
            ("frames", { $0[23] = 0xFF }), ("table", { $0[87] = 0xFF }),
        ]
        for (label, change) in changes { try check(label) { try tamper($0, change) } }
        // A size that no bake can have is refused before the file is read.
        try check("oversized") { try editInventory($0, path) { $0["bytes"] = .uint64(3 << 30) } }
    }

    func testSceneAndFilesMustAgree() throws {
        let (doc, plume, fire, fog) = try scene()
        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: doc))
        func decode() throws -> PackageCodec.DecodedScenePayload {
            var unknown = [String: Data]()
            return try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown)
        }
        let listed = try decode(), smoke = doc.volumeBakes[plume]!
        XCTAssertTrue(listed.losslessUnknowns)
        let extra = listed.bakes(from: [plume: .bake(smoke), fire: .bake(doc.volumeBakes[fire]!), fog: .bake(smoke), ObjectID(): .bake(smoke)])
        XCTAssertEqual(extra.bakes, doc.volumeBakes)
        XCTAssertEqual(extra.problems.count, 2)
        XCTAssertTrue(extra.problems.contains { $0.message.contains("‘Mist’") })
        XCTAssertEqual(listed.bakes(from: [plume: .bake(smoke), fire: .bake(smoke)]).bakes, [plume: smoke])
        func row(_ id: ObjectID, _ digest: String) -> CanonicalJSONValue { .object(["objectID": .string(id.uuidString), "digest": .string(digest)]) }
        for bad in [[], [row(plume, "x")], [row(ObjectID(), smoke.digest)], [row(fog, smoke.digest)], [row(plume, smoke.digest), row(plume, smoke.digest)]] {
            json["volumeBakes"] = .array(bad)
            XCTAssertThrowsError(try decode())
        }
    }

    func testRecoveryKeepsBakesReusesThemAndSurvivesDamage() async throws {
        var (doc, plume, fire, _) = try scene()
        // Two objects with the same smoke share one file.
        doc = try run(doc, .setVolumeBake(objectID: fire, doc.volumeBakes[plume]))
        let manager = RecoveryManager(baseDirectory: root)
        _ = try await manager.writeCheckpoint(for: doc)
        func blobs() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("blobs"), includingPropertiesForKeys: nil)
        }
        let blob = try XCTUnwrap(try blobs().first)
        let number = try FileManager.default.attributesOfItem(atPath: blob.path)[.systemFileNumber] as? Int
        doc = try run(doc, .renameObject(objectID: plume, newName: "Chimney"))
        _ = try await manager.writeCheckpoint(for: doc)
        XCTAssertEqual(try blobs().map(\.lastPathComponent), [blob.lastPathComponent])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: blob.path)[.systemFileNumber] as? Int, number)
        func open() async throws -> PackageLoadResult {
            let found = try await manager.discoverRecoverableDocuments()
            return try await manager.openRecoveredCopy(from: XCTUnwrap(found.first))
        }
        let opened = try await open()
        XCTAssertEqual(opened.snapshot.volumeBakes, doc.volumeBakes)
        XCTAssertEqual(opened.snapshot.objects, doc.objects)
        XCTAssertTrue(opened.diagnostics.isEmpty)
        // A damaged or missing bake still recovers the newest scene.
        var data = try Data(contentsOf: blob)
        data[data.count - 1] ^= 1
        try data.write(to: blob)
        for step in ["damaged", "missing"] {
            let rest = try await open()
            XCTAssertTrue(rest.snapshot.volumeBakes.isEmpty, step)
            XCTAssertEqual(rest.snapshot.objects, doc.objects, step)
            XCTAssertEqual(rest.diagnostics.count, 2, step)
            XCTAssertTrue(rest.diagnostics.contains { $0.message.contains("‘Chimney’") }, step)
            try? FileManager.default.removeItem(at: blob)
        }
    }

    func testFailedSaveKeepsThePreviousPackage() throws {
        let (doc, plume, _, _) = try scene()
        let url = root.appendingPathComponent("Atomic.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let bigger = try run(doc, .setVolumeBake(objectID: plume, .synthetic(dimensions: [32, 32, 32]) { _, _ in (1, 0, 0) }))
        var small = StorageLimits.default
        small.maxTotalPayloadBytes = 60_000
        XCTAssertThrowsError(try PackageWriter().write(snapshot: bigger, to: url, options: PackageWriteOptions(expectedGeneration: 1, limits: small)))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.volumeBakes, doc.volumeBakes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Atomic.macpoly"])
    }
}

/// A disk on which one file cannot be read.
private final class UnreadableFile: StorageFileSystem {
    private let base = LocalFileSystem(), path: String, error: StorageError
    init(path: String, error: StorageError) { (self.path, self.error) = (path, error) }

    func readData(at url: URL) throws -> Data {
        if url.path.hasSuffix(path) { throw error }
        return try base.readData(at: url)
    }
    func writeData(_ data: Data, to url: URL) throws { try base.writeData(data, to: url) }
    func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws {
        try base.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories)
    }
    func removeItem(at url: URL) throws { try base.removeItem(at: url) }
    func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws { try base.replaceItem(at: destinationURL, withItemAt: sourceURL) }
    func publishNewPackage(at destinationURL: URL, from stagingURL: URL) throws { try base.publishNewPackage(at: destinationURL, from: stagingURL) }
    func itemExists(at url: URL) -> Bool { base.itemExists(at: url) }
    func attributes(at url: URL) throws -> FileAttributes { try base.attributes(at: url) }
    func fileIdentity(at url: URL) throws -> FileIdentity { try base.fileIdentity(at: url) }
    func fsync(at url: URL) throws { try base.fsync(at: url) }
    func isSymlink(at url: URL) throws -> Bool { try base.isSymlink(at: url) }
    func contentsOfDirectory(at url: URL) throws -> [URL] { try base.contentsOfDirectory(at: url) }
    func availableSpaceBytes(at url: URL) throws -> UInt64 { try base.availableSpaceBytes(at: url) }
}
