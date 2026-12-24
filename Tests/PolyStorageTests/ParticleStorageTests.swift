@testable import PolyCore
@testable import PolyStorage
import XCTest
import simd

final class ParticleStorageTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ParticleStorage-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func scene() throws -> (doc: DocumentSnapshot, boxes: [ObjectID], force: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for name in ["Fountain", "Drop", "Vase"] {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try run(doc, .addObject(object: object, mesh: mesh))
            ids.append(object.id)
        }
        let force = SceneObject(name: "Swirl", collectionID: doc.rootCollectionID, kind: .empty,
                                forceField: ForceField(kind: .turbulence, strength: 1.0 / 3, radius: 7, seed: .max, affects: [.soft, .particles, .cloth]))
        doc = try run(doc, .addObject(object: force, mesh: nil))
        let emitter = ParticleEmitter(origin: .volume, look: .objects([ids[1]]), rate: 1000.0 / 7, burst: 12, sizeOverLife: [[0, 0], [0.5, 1]],
                                      colorOverLife: [.init(position: 0, color: [1, 0.5, 0, 1]), .init(position: 1, color: [0, 0, 0, 0])], hit: .stick, seed: .max)
        doc = try run(doc, .setParticles(settings: [ids[0]: emitter, ids[2]: ParticleEmitter(look: .collection(doc.rootCollectionID))]))
        let meshes = [MeshHandle.cube(), .cube()]
        let pieces = meshes.map { SceneObject(name: "Piece", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: $0.meshID)), physics: .init(startsAsleep: true)) }
        doc.objects[ids[2]]?.physics = ObjectPhysics(mass: 2.0 / 3, bounce: 0.25)
        doc = try run(doc, .shatter(ShatterResult(original: ids[2], pieces: pieces, meshes: meshes,
                                                  group: .init(original: ids[2], bonds: [.init(a: pieces[0].id, b: pieces[1].id, area: 1.0 / 3)]))))
        return (doc, ids, force.id)
    }

    func testEverythingSurvivesASave() throws {
        let (doc, boxes, force) = try scene(), url = root.appendingPathComponent("Particles.macpoly")
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["particles.v1", "physics.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.16.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
        for id in boxes { XCTAssertEqual(opened.objects[id]?.particles, doc.objects[id]?.particles) }
        XCTAssertEqual(opened.objects[force]?.forceField, doc.objects[force]?.forceField)
        XCTAssertEqual(opened.shatterGroups, doc.shatterGroups)
        XCTAssertEqual(opened.shatterGroups.count, 1)
        XCTAssertEqual(opened.shatterGroups[0].before?.physics?.mass, 2.0 / 3)
        // Sets have no order, but files do.
        let again = try PackageWriter().write(snapshot: opened, to: root.appendingPathComponent("Again.macpoly")).manifest
        XCTAssertEqual(again.inventory, manifest.inventory)
    }

    /// A project remembers the material that shattering made, and opens when that was deleted since.
    func testTheInsideMaterialSurvivesASaveEvenWhenItIsGone() throws {
        var (doc, ids, _) = try scene()
        let meshes = [MeshHandle.cube(), .cube()], inside = MaterialResource(name: "Vase Inside")
        let pieces = meshes.map { SceneObject(name: "Piece", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: $0.meshID, materialSlots: [inside.id])), physics: .init()) }
        doc = try run(doc, .shatter(ShatterResult(original: ids[1], pieces: pieces, meshes: meshes,
                                                  group: .init(original: ids[1], bonds: [.init(a: pieces[0].id, b: pieces[1].id, area: 1)]), insideMaterial: inside)))
        func reopened(_ name: String) throws -> DocumentSnapshot {
            let url = root.appendingPathComponent(name)
            _ = try PackageWriter().write(snapshot: doc, to: url)
            let opened = try PackageReader().read(at: url).snapshot
            XCTAssertFalse(opened.isReadOnly)
            XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
            XCTAssertEqual(opened.shatterGroups.last?.before, .init(physics: nil, insideMaterial: inside.id))
            return opened
        }
        XCTAssertNotNil(try reopened("Whole.macpoly").materials[inside.id])
        for piece in pieces { doc = try run(doc, .assignMaterial(objectID: piece.id, slotIndex: 0, materialID: nil)) }
        doc = try run(doc, .deleteMaterial(materialID: inside.id))
        let opened = try reopened("Gone.macpoly")
        XCTAssertNil(opened.materials[inside.id])
        XCTAssertNoThrow(try run(opened, .setShatterStrength(group: opened.shatterGroups[1].id, strength: 5)))
    }

    func testEachPartAloneAsksForTheFeature() throws {
        let base = DocumentSnapshot.makeEmpty()
        XCTAssertFalse(base.usesEffects)
        let force = SceneObject(name: "Wind", collectionID: base.rootCollectionID, kind: .empty, forceField: .init())
        let doc = try run(base, .addObject(object: force, mesh: nil))
        XCTAssertEqual(try PackageWriter().write(snapshot: doc, to: root.appendingPathComponent("Force.macpoly")).manifest.requiredFeatures, ["particles.v1"])
        let plain = try run(doc, .setForceField(settings: [force.id: nil]))
        let manifest = try PackageWriter().write(snapshot: plain, to: root.appendingPathComponent("Plain.macpoly")).manifest
        XCTAssertEqual(manifest.requiredFeatures, [])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.0.0")
    }

    func testDamagedSettingsAreRefusedByName() throws {
        let (doc, _, _) = try scene(), good = root.appendingPathComponent("Good.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: good)
        func opens(_ find: String, _ replace: String) throws -> String? {
            let copy = root.appendingPathComponent("\(UUID()).macpoly")
            try FileManager.default.copyItem(at: good, to: copy)
            let file = copy.appendingPathComponent("scene.json"), text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertTrue(text.contains(find), find)
            let data = Data(text.replacingOccurrences(of: find, with: replace).utf8)
            try data.write(to: file)
            let manifest = copy.appendingPathComponent("manifest.json")
            var json = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifest))
            json["inventory"] = .array(try XCTUnwrap(json["inventory"]?.arrayValue).map { entry in
                guard entry.objectValue?["path"]?.stringValue == "scene.json" else { return entry }
                return .object(["path": .string("scene.json"), "bytes": .uint64(UInt64(data.count)), "sha256": .string(PackageCodec.sha256Hex(data))])
            })
            try CanonicalJSONEncoder.encode(.object(json), memberName: "manifest.json").write(to: manifest)
            do { _ = try PackageReader().read(at: copy); return nil } catch { return "\(error)" + error.localizedDescription }
        }
        XCTAssertNil(try opens("\"burst\":12", "\"burst\":13"))
        XCTAssertTrue(try XCTUnwrap(opens("\"burst\":12", "\"burst\":\"many\"")).contains("Fountain"))
        XCTAssertTrue(try XCTUnwrap(opens("\"burst\":12", "\"burst\":-1")).contains("Fountain"))
        XCTAssertTrue(try XCTUnwrap(opens("\"turbulence\"", "\"magnet\"")).contains("Swirl"))
        XCTAssertNotNil(try opens("\"strength\":10000", "\"strength\":-10000"))
    }
}
