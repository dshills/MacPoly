import XCTest
@testable import PolyCore
import PolyAutomation

/// Smoke, fire and fog through the commands that scripts and agents share.
final class AutomationVolumeTests: XCTestCase {
    private let scene = DocumentSnapshot.makeDefault()
    private var cube: ObjectID { scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil }! }
    private let id = ObjectID()

    private func run(_ commands: [[String: Any]], on start: DocumentSnapshot? = nil) throws -> TransactionHistory {
        let start = start ?? scene
        let request = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands] as [String: Any])
        let plan = try AutomationRegistry.prepare(request, snapshot: start)
        let history = TransactionHistory(initialSnapshot: start)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
        return history
    }

    private func assertRefused(_ command: [String: Any], _ text: String, on start: DocumentSnapshot, line: UInt = #line) {
        XCTAssertThrowsError(try run([command], on: start), line: line) {
            XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription, line: line)
        }
    }

    private func fire(_ more: [String: Any] = [:]) -> [String: Any] {
        ["op": "volume.add", "id": id.uuidString, "name": "Campfire", "kind": "fire", "settings": ["size": [2, 4, 2], "glow": 12]].merging(more) { $1 }
    }

    func testFireIsAddedLitAndSurroundedInOneUndoStep() throws {
        let history = try run([
            fire(),
            ["op": "volume.emitter", "id": id.uuidString, "sourceID": cube.uuidString, "settings": ["fuel": 3, "endFrame": 20]],
            ["op": "volume.set", "id": id.uuidString, "settings": ["flameDetail": 0, "firelight": 2, "openSides": ["top"], "seed": 7, "endFrame": 47]]
        ])
        let object = try XCTUnwrap(history.currentSnapshot.objects[id]), volume = try XCTUnwrap(object.volume), gas = try XCTUnwrap(volume.simulation)
        XCTAssertEqual(object.name, "Campfire")
        XCTAssertEqual(object.transform.translation, [0, 2, 0], "It stands on the ground.")
        XCTAssertEqual([volume.look.glow, volume.look.flameDetail, volume.look.firelight, volume.look.temperature], [12, 0, 2, VolumeLook(for: .fire).temperature])
        XCTAssertEqual(gas.openSides, [.top])
        XCTAssertEqual([gas.seed, UInt32(gas.endFrame)], [7, 47])
        XCTAssertEqual(gas.emitters.map(\.objectID), [cube])
        XCTAssertEqual(gas.emitters.first?.fuel, 3)
        XCTAssertEqual(gas.emitters.first?.endFrame, 20)
        XCTAssertEqual(gas.emitters.first?.heat, GasEmitter(objectID: cube, for: .fire).heat, "The rest keeps its default.")
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    /// Scripts make the same smoke and fire as the app.
    func testNewVolumesHaveTheDefaultsOfTheApp() throws {
        for kind in ["smoke", "fire"] {
            let made = try run([["op": "volume.add", "id": id.uuidString, "name": "New", "kind": kind]]).currentSnapshot.objects[id]?.volume
            let usual = GasSettings(for: kind == "fire" ? .fire : .smoke)
            XCTAssertEqual([made?.simulation?.swirl, made?.simulation?.turbulence], [usual.swirl, usual.turbulence], kind)
            XCTAssertEqual(made?.size, [2.5, 3, 2.5], kind)
        }
        let gas = try run([fire(), ["op": "volume.set", "id": id.uuidString, "kind": "smoke"]]).currentSnapshot.objects[id]?.volume?.simulation
        XCTAssertEqual([gas?.swirl, gas?.turbulence], [0.8, 1], "Another kind brings its own movement.")
    }

    func testAnUpdateChangesOnlyWhatIsNamed() throws {
        let start = try run([fire(), ["op": "volume.emitter", "id": id.uuidString, "sourceID": cube.uuidString, "settings": ["fuel": 3]]]).currentSnapshot
        let own: [String: Any] = ["id": id.uuidString], source = own.merging(["sourceID": cube.uuidString]) { $1 }

        let taller = try run([own.merging(["op": "volume.set", "keep": ["bottom"], "settings": ["size": [2, 6, 2]]]) { $1 }], on: start).currentSnapshot
        XCTAssertEqual(taller.objects[id]?.volume?.size, [2, 6, 2])
        XCTAssertEqual(taller.objects[id]?.transform.translation, [0, 3, 0], "The bottom stays.")
        XCTAssertEqual(taller.objects[id]?.volume?.look, start.objects[id]?.volume?.look)

        let smoke = try run([own.merging(["op": "volume.set", "kind": "smoke"]) { $1 }], on: start).currentSnapshot
        XCTAssertEqual(smoke.objects[id]?.volume?.kind, .smoke)
        XCTAssertEqual(smoke.objects[id]?.volume?.simulation?.emitters.count, 1)

        let off = try run([source.merging(["op": "volume.emitter", "enabled": false]) { $1 }], on: start).currentSnapshot
        XCTAssertEqual(off.objects[id]?.volume?.simulation?.emitters.map(\.isEnabled), [false])
        XCTAssertEqual(off.objects[id]?.volume?.simulation?.emitters.map(\.fuel), [3])

        let none = try run([source.merging(["op": "volume.removeSource"]) { $1 }], on: start).currentSnapshot
        XCTAssertEqual(none.objects[id]?.volume?.simulation?.emitters, [])
        let wall = try run([source.merging(["op": "volume.obstacle"]) { $1 }], on: none).currentSnapshot
        XCTAssertEqual(wall.objects[id]?.volume?.simulation?.obstacles, [GasObstacle(objectID: cube)])
    }

    func testWrongRequestsAreRefusedWithTheReason() throws {
        let start = try run([fire()]).currentSnapshot, fog = ObjectID()
        let both = try run([["op": "volume.add", "id": fog.uuidString, "name": "Haze", "kind": "fog", "translation": [1, 2, 3], "settings": ["noise": 0.5]]], on: start).currentSnapshot
        XCTAssertEqual(both.objects[fog]?.transform.translation, [1, 2, 3])
        func set(_ settings: [String: Any], id: ObjectID? = nil) -> [String: Any] { ["op": "volume.set", "id": (id ?? self.id).uuidString, "settings": settings] }
        assertRefused(fire(), "'id' must be a new UUID", on: both)
        assertRefused(fire(["id": UUID().uuidString, "kind": "steam"]), "smoke, fire or fog", on: both)
        assertRefused(set([:]), "at least one thing", on: both)
        assertRefused(set(["glowing": 1]), "unknown setting 'glowing'", on: both)
        assertRefused(set(["glow": "bright"]), "Give 'glow' as a number", on: both)
        assertRefused(set(["glow": -1]), "glow from 0", on: both)
        assertRefused(set(["flameDetail": 2]), "flame detail from 0 to 1", on: both)
        assertRefused(set(["flameDetail": 0.5], id: fog), "Only fire", on: both)
        assertRefused(set(["firelight": 4]), "firelight from 0 to 3", on: both)
        assertRefused(set(["firelight": 1], id: fog), "Only fire", on: both)
        assertRefused(set(["swirl": 1], id: fog), "Fog has no 'swirl'", on: both)
        assertRefused(set(["noise": 1]), "Only fog has 'noise'", on: both)
        assertRefused(set(["cells": 64, "detail": "fine"]), "not both", on: both)
        assertRefused(set(["cells": 64.5]), "a whole number", on: both)
        assertRefused(set(["openSides": ["up"]]), "is not a side", on: both)
        assertRefused(set(["endFrame": 1e18]), "2,000 frames", on: both)
        assertRefused(set(["size": [2, 6, 2]]).merging(["keep": ["top", "bottom"]]) { $1 }, "across from each other", on: both)
        assertRefused(set(["glow": 1]).merging(["keep": ["top"]]) { $1 }, "needs a new 'size'", on: both)
        assertRefused(set(["glow": 1], id: cube), "existing smoke, fire or fog", on: both)
        assertRefused(["op": "volume.emitter", "id": fog.uuidString, "sourceID": cube.uuidString], "Fog has no emitters", on: both)
        assertRefused(["op": "volume.emitter", "id": id.uuidString, "sourceID": fog.uuidString], "existing mesh object", on: both)
        assertRefused(["op": "volume.removeSource", "id": id.uuidString, "sourceID": cube.uuidString], "an emitter or obstacle of this volume", on: both)
        var locked = both
        locked.objects[id]?.locked = true
        XCTAssertThrowsError(try run([set(["glow": 1])], on: locked))
    }
}
