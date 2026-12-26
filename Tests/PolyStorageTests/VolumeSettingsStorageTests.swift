import PolyCore
@testable import PolyStorage
import XCTest

final class VolumeSettingsStorageTests: XCTestCase {
    func testSettingsSurviveAndNeedTheNewReader() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let id = ObjectID()
        var volume = SceneVolume(kind: .fire, size: [1.5, 2, 1])
        volume.simulation!.openSides = [.top, .left]
        doc.objects[id] = SceneObject(id: id, name: "Fire", collectionID: doc.rootCollectionID, kind: .empty, volume: volume)
        doc.objectOrder.append(id)
        doc.collections[doc.rootCollectionID]!.objectIDs.append(id)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Fire.macpoly")
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(Set(manifest.requiredFeatures), ["scene-volumes.v1", "firelight.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.objects[id]?.volume, volume)
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
    }

    /// A fire without firelight, as every fire from an older project, keeps its bytes. So the versions that could open it still can.
    func testFireWithoutItsLightIsSavedAsBefore() throws {
        var doc = DocumentSnapshot.makeEmpty()
        var volume = SceneVolume(kind: .fire)
        volume.look.firelight = 0
        let fire = SceneObject(name: "Fire", collectionID: doc.rootCollectionID, kind: .empty, volume: volume)
        doc.objects[fire.id] = fire
        doc.objectOrder.append(fire.id)
        doc.collections[doc.rootCollectionID]!.objectIDs.append(fire.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["scene-volumes.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.16.0")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(fire), as: UTF8.self).contains("firelight"))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.objects[fire.id]?.volume, volume)
    }

    /// Objects write their properties by hand, once for the clipboard and libraries and once for packages, so a forgotten one would vanish without a word.
    func testEverySettingSurvivesBothWaysOfSaving() throws {
        var look = VolumeLook(density: 7.5, color: [0.1, 0.2, 0.3], anisotropy: -0.4, glow: 21, temperature: 3_100, flameDetail: 0.15, firelight: 2.5)
        var emitter = GasEmitter(objectID: ObjectID(), isEnabled: false, smoke: 1.5, heat: 2.5, fuel: 3.5, speed: 4.5, inheritsMotion: 0.25, startFrame: 3, endFrame: 9)
        emitter.name = "Pot"
        var obstacle = GasObstacle(objectID: ObjectID(), isEnabled: false)
        obstacle.name = "Lid"
        let gas = GasSettings(cells: 48, startFrame: 2, endFrame: 31, buoyancy: 5.5, weight: 0.75, swirl: 1.25, turbulence: 1.75, fade: 0.35, cooling: 0.45,
                              burn: 2.25, emitters: [emitter], obstacles: [obstacle], openSides: [.left, .bottom], seed: 77)
        let fire = SceneVolume(kind: .fire, size: [1.5, 2.5, 1.25], look: look, simulation: gas)
        look.density = 0.4
        let shape = FogShape(falloff: .height, height: 2.5, edge: 0.6, noise: 0.7, noiseSize: 3.5, drift: [0.1, 0.2, 0.3], seed: 78, isShaped: true)
        let fog = SceneVolume(kind: .fog, size: [5, 4, 3], look: look, fog: shape)

        // A new setting has its usual value here until this test gives it another one, and so does one that nobody saves.
        for (set, usual) in [(fire, SceneVolume(kind: .fire)), (fog, SceneVolume(kind: .fog))] {
            var plain = usual
            plain.simulation?.emitters = [GasEmitter(objectID: ObjectID(), for: .fire)]
            plain.simulation?.obstacles = [GasObstacle(objectID: ObjectID())]
            let given = Self.leaves(set), ordinary = Self.leaves(plain)
            XCTAssertEqual(Set(given.keys), Set(ordinary.keys))
            XCTAssertEqual(given.filter { ordinary[$0.key] == $0.value }.keys.sorted().filter { !["kind", "fog", "simulation"].contains($0) }, [],
                           "Give these another value than usual, so that this test covers them.")
        }

        var doc = DocumentSnapshot.makeEmpty()
        for (name, volume) in [("Fire", fire), ("Fog", fog)] {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .empty, volume: volume)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]!.objectIDs.append(object.id)
            let copy = try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(object))
            XCTAssertEqual(copy, object)
            XCTAssertEqual(copy.volume.map(Self.leaves), Self.leaves(volume))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let opened = try PackageReader().read(at: url).snapshot
        for (id, object) in doc.objects {
            XCTAssertEqual(opened.objects[id], object)
            XCTAssertEqual(opened.objects[id]?.volume.map(Self.leaves), object.volume.map(Self.leaves))
        }
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
    }

    /// Every setting by its path, such as `simulation.emitters.0.fuel`.
    private static func leaves(_ value: Any) -> [String: String] {
        var found = [String: String]()
        func walk(_ value: Any, _ path: String) {
            let mirror = Mirror(reflecting: value)
            let isGroup = switch value {
            case is SceneVolume, is VolumeLook, is GasSettings, is FogShape, is GasEmitter, is GasObstacle, is [GasEmitter], is [GasObstacle]: true
            default: false
            }
            if !isGroup, mirror.displayStyle == .optional, let inside = mirror.children.first?.value { return walk(inside, path) }
            guard isGroup else {
                // A set has no order of its own.
                found[path] = (value as? Set<GasSettings.Side>).map { $0.map(\.rawValue).sorted().joined(separator: " ") } ?? String(describing: value)
                return
            }
            for (index, child) in mirror.children.enumerated() { walk(child.value, (path.isEmpty ? "" : path + ".") + (child.label ?? String(index))) }
        }
        walk(value, "")
        return found
    }
}
