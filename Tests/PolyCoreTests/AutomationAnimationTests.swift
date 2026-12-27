import XCTest
@testable import PolyCore
@testable import PolyAutomation

/// The script commands for keys, curves, markers and clips.
final class AutomationAnimationTests: XCTestCase {
    private var scene = DocumentSnapshot.makeDefault()
    private var box = ObjectID(), camera = ObjectID(), clip = ClipID()

    override func setUpWithError() throws {
        box = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        camera = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }).id
        let shot = AnimationClip(name: "Shot", endFrame: 96, tracks: [
            .init(target: .objectTranslation(box), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: TimeClock.ticksPerSecond, value: .vec3(.one))])])
        clip = shot.id
        scene.clips = [shot.id: shot]
        scene.renderSettings.activeClipID = shot.id
    }

    private func plan(_ commands: [[String: Any]]) throws -> (command: DocumentCommand?, results: [[String: Any]]) {
        let plan = try AutomationRegistry.prepare(JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands]), snapshot: scene)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        return (plan.command, try XCTUnwrap(reply["results"] as? [[String: Any]]))
    }

    private func run(_ commands: [String: Any]...) throws -> DocumentSnapshot {
        let selection = SelectionState(selectedObjectIDs: [camera], activeObjectID: camera)
        let command = try plan(commands).command
        let next = try DocumentReducer.apply(command: try XCTUnwrap(command), to: scene, selection: selection).get()
        XCTAssertEqual(next.selection, selection)
        XCTAssertEqual(next.snapshot.renderSettings, scene.renderSettings)
        return next.snapshot
    }

    private func position(_ scene: DocumentSnapshot, of owner: ObjectID? = nil) -> AnimationCurve? {
        scene.animationCurves(clipID: clip).first { $0.target == .track(.objectTranslation(owner ?? box)) }
    }

    private func tick(_ frame: Int) -> Int64 { scene.clips[clip]!.tick(atFrame: frame) }

    /// The script works on a copy and the same edits run again on the project, so new keys need the same IDs both times.
    func testANewKeyCanBeEditedInTheSameScript() throws {
        let owner = box.uuidString
        let made = try run(["op": "curve.edit", "operation": "insert", "ownerID": owner, "channel": "scale", "frame": 0, "vector": [1, 1, 1]],
                           ["op": "curve.edit", "operation": "insert", "ownerID": owner, "channel": "scale", "frame": 10, "vector": [2, 2, 2], "interpolation": "cubicHermite"],
                           ["op": "key.move", "ownerID": owner, "curves": ["scale"], "fromFrame": 5, "frames": 10, "value": 1, "axes": [1]],
                           ["op": "curve.edit", "operation": "duplicate", "ownerID": owner, "curves": ["scale"], "frames": 40],
                           ["op": "key.remove", "ownerID": owner, "curves": ["scale"], "fromFrame": 40, "toFrame": 40],
                           ["op": "curve.edit", "operation": "addModifier", "ownerID": owner, "curves": ["scale"], "kind": "limit", "settings": ["minimum": 0, "maximum": 5]])
        let curve = try XCTUnwrap(made.animationCurves(clipID: clip).first { $0.target == .track(.objectScale(box)) })
        XCTAssertEqual(curve.keys.map(\.tick), [0, 20, 60].map(tick))
        XCTAssertEqual(curve.keys[1].value, .vec3([2, 3, 2]))
        XCTAssertEqual(Set(curve.keys.map(\.id)).count, 3)
        XCTAssertEqual(curve.channel?.modifiers, [.limit(minimum: 0, maximum: 5)])
        let light = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil }).id
        let lit = try run(["op": "curve.edit", "operation": "insert", "ownerID": light.uuidString, "channel": "lightIntensity", "frame": 0, "value": 3],
                          ["op": "key.move", "ownerID": light.uuidString, "value": 2])
        XCTAssertEqual(lit.animationCurves(clipID: clip).first { $0.owner == light.rawValue }?.keys.map(\.value), [.scalar(5)])
    }

    func testModifiersAreAddedInOrderAndCleared() throws {
        func edit(_ more: [String: Any]) -> [String: Any] { ["op": "curve.edit", "ownerID": box.uuidString, "curves": ["Position"]].merging(more) { $1 } }
        for modifier in ScriptingAPI.curveModifiers {
            let all = Dictionary(uniqueKeysWithValues: modifier.settings.map { ($0.name, 1) })
            func made(_ settings: [String: Any]) throws -> [ActionModifier] {
                position(try run(edit(["operation": "addModifier", "kind": "affine"]), edit(["operation": "addModifier", "kind": modifier.name, "settings": settings])))?.channel?.modifiers ?? []
            }
            let settings = modifier.name == "limit" ? ["minimum": 1, "maximum": 2] : all
            XCTAssertEqual(try made(settings).count, 2, modifier.name)
            XCTAssertEqual(try made(settings).first, .affine(scale: 1, offset: 0))
            XCTAssertThrowsError(try made(settings.merging(["zz": 1]) { $1 })) {
                XCTAssertTrue($0.localizedDescription.hasSuffix("Supported: \(all.keys.sorted().joined(separator: ", "))."), $0.localizedDescription)
            }
            for field in modifier.settings where field.required { XCTAssertThrowsError(try made(settings.filter { $0.key != field.name }), "\(modifier.name) \(field.name)") }
        }
        let none = try run(edit(["operation": "addModifier", "kind": "affine"]), edit(["operation": "clearModifiers"]))
        XCTAssertEqual(position(none)?.channel?.modifiers ?? [], [])
    }

    func testCopiedKeysSayWhatFoundNoPlace() throws {
        let copy: [String: Any] = ["op": "curve.edit", "operation": "copy", "ownerID": box.uuidString, "toTimeFrame": 48, "toObjectID": camera.uuidString]
        XCTAssertEqual(try plan([copy]).results.first?["skipped"] as? [String], [])
        XCTAssertEqual(position(try run(copy), of: camera)?.keys.map(\.tick), [48, 72].map(tick))
        let cut = try run(copy.merging(["operation": "cut"]) { $1 })
        XCTAssertNil(position(cut))
        XCTAssertEqual(position(cut, of: camera)?.keys.count, 2)
    }

    func testMarkersAndClips() throws {
        let id = UUID().uuidString
        let add: [String: Any] = ["op": "marker.edit", "operation": "add", "markerID": id, "name": "Cut", "frame": 24, "cameraID": camera.uuidString]
        XCTAssertEqual(try run(add).clips[clip]?.action?.markers, [.init(id: UUID(uuidString: id)!, name: "Cut", tick: tick(24), camera: camera)])
        let changed = try run(add, ["op": "marker.edit", "operation": "update", "markerID": id, "frame": 30, "clearCamera": true])
        XCTAssertEqual(changed.clips[clip]?.action?.markers, [.init(id: UUID(uuidString: id)!, name: "Cut", tick: tick(30))])
        XCTAssertEqual(try run(add, ["op": "marker.edit", "operation": "remove", "markerID": id]).clips, scene.clips)
        XCTAssertThrowsError(try plan([add, add]))
        let renamed = try run(["op": "clip.set", "clipID": clip.uuidString, "name": "Long", "startFrame": 2, "endFrame": 120]).clips[clip]
        XCTAssertEqual(renamed?.name, "Long")
        XCTAssertEqual([renamed?.startFrame, renamed?.endFrame], [2, 120])
    }

    func testBadRequestsAreRefusedWithTheReason() throws {
        let owner = box.uuidString
        let bad: [([String: Any], String)] = [
            (["op": "key.move"], "frames, value or both"), (["op": "key.move", "frames": 1e300], "100,000,000"), (["op": "key.move", "frames": 1, "clipID": UUID().uuidString], "'clipID'"),
            (["op": "key.move", "frames": 1, "keys": ["nope"]], "NOPE"), (["op": "key.scale", "pivotFrame": 0], "factor"), (["op": "key.remove"], "Choose what to delete"),
            (["op": "key.remove", "fromFrame": 5, "toFrame": 1], "must not be after"), (["op": "key.handle", "side": "left", "slope": 1, "toFrame": 0], "incoming or outgoing"),
            (["op": "key.handle", "side": "incoming", "slope": 1], "exactly one key"), (["op": "curve.edit", "operation": "move", "frames": 1], "'operation'"),
            (["op": "curve.edit", "operation": "insert", "ownerID": owner, "channel": "smell", "frame": 1, "value": 1], "smell"),
            (["op": "curve.edit", "operation": "insert", "ownerID": owner, "channel": "position", "frame": 1, "value": 1], "[x, y, z]"),
            (["op": "curve.edit", "operation": "insert", "ownerID": owner, "channel": "position", "frame": 1, "value": 1, "vector": [1, 1, 1]], "not both"),
            (["op": "curve.edit", "operation": "insert", "ownerID": owner, "channel": "position", "boneID": UUID().uuidString, "frame": 1, "vector": [1, 1, 1]], "no skeleton"),
            (["op": "curve.edit", "operation": "addModifier", "curves": ["Position"], "kind": "magic"], "affine"),
            (["op": "curve.edit", "operation": "addModifier", "curves": ["Position"], "kind": "affine", "settings": ["scale": "big"]], "must be a number"),
            (["op": "curve.edit", "operation": "copy", "toTimeFrame": 0, "toClipID": UUID().uuidString], ""),
            (["op": "marker.edit", "operation": "add", "name": "A", "frame": 1], "'markerID'"), (["op": "marker.edit", "operation": "update", "markerID": owner, "frame": 1], "No marker"),
            (["op": "marker.edit", "operation": "add", "markerID": owner, "name": "A", "frame": 1, "cameraID": owner], ""),
            (["op": "clip.set"], "'endFrame'"), (["op": "clip.set", "startFrame": 500], ""), (["op": "clip.set", "endFrame": 1 << 40], "1,000,000,000")
        ]
        for (command, reason) in bad {
            XCTAssertThrowsError(try plan([command]), "\(command)") { XCTAssertTrue(reason.isEmpty || $0.localizedDescription.contains(reason), "\(command): \($0.localizedDescription)") }
        }
        scene.clips[clip]?.endFrame = -2
        scene.clips[clip]?.terminalKeyFrame = .max
        XCTAssertThrowsError(try plan([["op": "clip.set", "endFrame": 5]])) { XCTAssertTrue($0.localizedDescription.contains("loop key"), $0.localizedDescription) }
        // The slowest rate reaches the end of the clock long before the last frame.
        scene.clips[clip]?.action = ActionSettings()
        scene.clips[clip]?.action?.frameRate = try RationalRate(1, 1_000_000)
        for frames in [90_000_000, 90_000_000.5, -90_000_000.5] {
            XCTAssertThrowsError(try plan([["op": "key.move", "frames": frames]])) { XCTAssertTrue($0.localizedDescription.contains("outside the time range"), $0.localizedDescription) }
        }
        scene.renderSettings.activeClipID = nil
        XCTAssertThrowsError(try plan([["op": "key.move", "frames": 1]])) { XCTAssertTrue($0.localizedDescription.contains("no active clip")) }
    }
}
