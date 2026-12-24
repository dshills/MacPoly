import PolyCore
@testable import PolyMCP
import XCTest

final class AnimationToolTests: XCTestCase {
    private var host: InMemoryMCPDocumentHost!, registry: MCPToolRegistry!
    private var box = ObjectID(), camera = ObjectID(), clip = ClipID()

    override func setUp() async throws {
        var doc = DocumentSnapshot.makeDefault()
        box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }).id
        doc.objects[box]?.name = "Crate"
        doc.objects[camera]?.name = "Wide"
        for name in ["Other", "Close"] {
            let source = doc.objects[name == "Other" ? box : camera]!
            let object = SceneObject(name: name, collectionID: source.collectionID, kind: source.kind)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
        }
        let second = TimeClock.ticksPerSecond
        let shot = AnimationClip(name: "Shot", endFrame: 96, tracks: [
            .init(target: .objectTranslation(box), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: second, value: .vec3(.one))]),
            .init(target: .objectRotation(box), keyframes: [.init(tick: 0, value: .quat(.identity)), .init(tick: second, value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: 50)))])])
        clip = shot.id
        doc.clips = [shot.id: shot]
        doc.renderSettings.activeClipID = shot.id
        doc.renderSettings.activeCameraID = camera
        host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    }

    private func call(_ tool: String, _ args: [String: JSONValue], fails: Bool = false, line: UInt = #line) async throws -> [String: JSONValue] {
        let before = await host.readSnapshot().semanticHash()
        let result = await registry.callTool(name: tool, arguments: args)
        XCTAssertEqual(result.isError, fails, "\(result.content)", line: line)
        if fails {
            let after = await host.readSnapshot().semanticHash()
            XCTAssertEqual(after, before, "A refused call changed the document.", line: line)
        }
        guard case .text(let text) = try XCTUnwrap(result.content.first) else { return [:] }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
    }

    private func curve(_ label: String, _ owner: String = "Crate") async -> AnimationCurve? {
        let doc = await host.readSnapshot()
        return doc.animationCurves(clipID: clip).first { $0.label == label && doc.objects[ObjectID(rawValue: $0.owner)]?.name == owner }
    }

    func testASolvedClipIsReadOnlyAndCanBeCopied() async throws {
        let before = await host.readSnapshot()
        let solved = AnimationClip(name: "Physics", tracks: before.clips[clip]!.tracks)
        _ = try await host.applyCommand(.setPhysicsResult(PhysicsBake(clip: solved, sourceClipID: clip, inputs: "x")), label: nil)
        let list = try await call("animation_curves", [:])
        XCTAssertEqual(list["clipName"]?.stringValue, "Physics")
        XCTAssertTrue(list["readOnly"]?.stringValue?.contains("‘Shot’") == true)
        XCTAssertEqual(list["sourceClip"]?.stringValue, clip.uuidString)
        _ = try await call("animation_edit", ["operation": .string("move"), "frames": .int(3)], fails: true)
        _ = try await call("keyframe_insert", ["object": .string("Crate"), "channel": .string("translation"), "frame": .int(3), "value": .array([.int(1), .int(1), .int(1)])], fails: true)
        _ = try await call("clip_action", ["operation": .string("clear")])
        _ = try await call("clip_action", ["operation": .string("migrate")], fails: true)
        _ = try await call("animation_markers", ["operation": .string("add"), "name": .string("Cut"), "frame": .int(6)])
        var doc = await host.readSnapshot()
        XCTAssertEqual(doc.clips[clip]?.action?.markers.map(\.name), ["Cut"])
        XCTAssertEqual(doc.clips[solved.id]?.action?.markers, doc.clips[clip]?.action?.markers)
        let copy = try await call("animation_edit", ["operation": .string("editableCopy")])
        XCTAssertNil(copy["readOnly"])
        XCTAssertNil(copy["note"])
        doc = await host.readSnapshot()
        XCTAssertEqual(doc.renderSettings.activeClipID?.uuidString, copy["clip"]?.stringValue)
        _ = try await call("animation_edit", ["operation": .string("move"), "frames": .int(3)])
    }

    func testInspectAndEveryEdit() async throws {
        let list = try await call("animation_curves", ["object": .string("Crate")])
        let rows = try XCTUnwrap(list["curves"]?.arrayValue)
        XCTAssertEqual(rows.compactMap { $0.objectValue?["label"]?.stringValue }, ["Position", "Rotation"])
        XCTAssertEqual(rows[1].objectValue?["keys"]?.arrayValue?.last?.objectValue?["frame"]?.doubleValue, 24)
        let position: [String: JSONValue] = ["object": .string("Crate"), "curves": .array([.string("position")])]
        func edit(_ more: [String: JSONValue]) async throws -> [String: JSONValue] {
            try await call("animation_edit", position.merging(more) { _, b in b })
        }
        _ = try await edit(["operation": .string("move"), "fromFrame": .int(24), "frames": .int(12), "value": .double(2), "axes": .array([.int(1)])])
        var keys = await curve("Position")!.keys
        XCTAssertEqual(keys.map(\.tick), [0, TimeClock.frameToTicks(frame: 36, fps: 24)])
        XCTAssertEqual(keys[1].value, .vec3([1, 3, 1]))
        _ = try await edit(["operation": .string("scaleTime"), "pivotFrame": .int(0), "factor": .double(0.5)])
        _ = try await edit(["operation": .string("handle"), "keys": .array([.string(keys[1].id.uuidString)]), "side": .string("incoming"), "slope": .double(3), "weight": .double(0.5)])
        _ = try await edit(["operation": .string("modifiers"), "modifiers": .array([.object(["type": .string("noise"), "amplitude": .double(1), "hertz": .double(2), "seed": .int(4)]),
                                                                                     .object(["type": .string("stepped"), "frames": .int(2)])])])
        _ = try await edit(["operation": .string("extrapolation"), "extrapolation": .string("cycleOffset")])
        let state = await curve("Position")!
        keys = state.keys
        XCTAssertEqual(keys[1].tick, TimeClock.frameToTicks(frame: 18, fps: 24))
        XCTAssertEqual(keys[1].inTangent?[0], 3)
        XCTAssertEqual(state.channel?.modifiers, [.noise(amplitude: 1, hertz: 2, seed: 4), .stepped(ticks: TimeClock.frameToTicks(frame: 2, fps: 24))])
        XCTAssertEqual(state.extrapolation, .cycleOffset)
        _ = try await edit(["operation": .string("ease"), "toFrame": .int(0), "ease": .string("back"), "direction": .string("easeOut")])
        let eased = await curve("Position")!
        XCTAssertEqual(eased.channel?.eases?.first?.curve, .init(.back, .easeOut))
        _ = try await edit(["operation": .string("interpolation"), "interpolation": .string("step")])
        _ = try await edit(["operation": .string("delete"), "fromFrame": .int(1)])
        let left = await curve("Position")!
        XCTAssertEqual(left.keys.count, 1)
        XCTAssertNil(left.channel?.eases)
    }

    func testCopyDuplicateAndCutAreOneStepEach() async throws {
        let copied = try await call("animation_edit", ["operation": .string("copy"), "object": .string("Crate"), "toTimeFrame": .int(48), "toObject": .string("Other")])
        XCTAssertEqual(copied["keysAdded"]?.arrayValue?.count, 4)
        _ = try await call("animation_edit", ["operation": .string("duplicate"), "object": .string("Crate"), "frames": .int(48)])
        var position = await curve("Position")
        XCTAssertEqual(position?.keys.count, 4)
        let before = await host.readSnapshot().semanticHash()
        _ = try await call("animation_edit", ["operation": .string("cut"), "object": .string("Crate"), "toTimeFrame": .int(0), "toObject": .string("Close")])
        position = await curve("Position")
        XCTAssertNil(position)
        let moved = await curve("Position", "Close")
        XCTAssertEqual(moved?.keys.count, 4)
        _ = try await host.undo()
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
        // Cutting into another clip reports the keys that left this one.
        let next = AnimationClip(name: "Next", endFrame: 48)
        _ = try await host.applyCommand(.createClip(clip: next), label: nil)
        let cut = try await call("animation_edit", ["clip": .string("Shot"), "operation": .string("cut"), "object": .string("Crate"),
                                                    "curves": .array([.string("Position")]), "toTimeFrame": .int(4), "toClip": .string("Next")])
        XCTAssertEqual(cut["keysRemoved"]?.intValue, 4)
        XCTAssertEqual(cut["keysAdded"]?.arrayValue?.count, 4)
        position = await curve("Position")
        XCTAssertNil(position)
    }

    func testMarkersChangeTheShotCamera() async throws {
        _ = try await call("animation_markers", ["operation": .string("add"), "name": .string("Cut"), "frame": .int(24), "camera": .string("Close")])
        func shot(_ frame: Int64) async throws -> String? {
            try await call("animation_markers", ["operation": .string("inspect"), "frame": .int(frame)])["shotCameraName"]?.stringValue
        }
        var name = try await shot(23)
        XCTAssertEqual(name, "Wide")
        name = try await shot(24)
        XCTAssertEqual(name, "Close")
        _ = try await call("animation_markers", ["operation": .string("update"), "marker": .string("Cut"), "camera": .string("")])
        name = try await shot(24)
        XCTAssertEqual(name, "Wide")
        _ = try await call("animation_markers", ["operation": .string("add"), "name": .string("Bad"), "frame": .int(2), "camera": .string("Crate")], fails: true)
        _ = try await call("animation_markers", ["operation": .string("remove"), "marker": .string("Cut")])
        let doc = await host.readSnapshot()
        XCTAssertNil(doc.clips[clip]?.action)
        _ = try await call("animation_markers", ["operation": .string("remove"), "marker": .string("Cut")], fails: true)
    }

    func testBadRequestsChangeNothing() async throws {
        let bad: [[String: JSONValue]] = [
            ["operation": .string("sideways")],
            ["operation": .string("delete")],
            ["operation": .string("move")],
            ["operation": .string("move"), "frames": .string("two")],
            ["operation": .string("move"), "frames": .double(1e300)],
            ["operation": .string("move"), "value": .double(1), "axes": .array([.int(5)])],
            ["operation": .string("move"), "frames": .int(1), "keys": .array([.string("nope")])],
            ["operation": .string("move"), "frames": .int(1), "curves": .array([.string("Smile")])],
            ["operation": .string("move"), "frames": .int(1), "fromFrame": .int(500)],
            ["operation": .string("scaleTime"), "pivotFrame": .int(0), "factor": .int(0)],
            ["operation": .string("handle"), "side": .string("incoming"), "slope": .int(1)],
            ["operation": .string("extrapolation"), "extrapolation": .string("cycle")],
            ["operation": .string("extrapolation"), "extrapolation": .string("cycleOffset"), "curves": .array([.string("Rotation")])],
            ["operation": .string("modifiers"), "curves": .array([.string("Position")]), "modifiers": .array([.object(["type": .string("magic")])])],
            ["operation": .string("copy"), "toTimeFrame": .int(0), "toObject": .string("Nobody")],
            ["operation": .string("ease"), "ease": .string("springy")]
        ]
        for args in bad { _ = try await call("animation_edit", args, fails: true) }
        _ = try await call("animation_curves", ["object": .string("Nobody")], fails: true)
    }

    func testAnAnimatedObjectCanBeDeleted() async throws {
        var doc = await host.readSnapshot()
        let speed = CustomProperty(objectID: box, key: "Speed", value: 2)
        let other = try XCTUnwrap(doc.objects.values.first { $0.name == "Other" }).id
        doc.propertyAnimation = .init(curves: [box, other].map { .init(clipID: clip, target: .init($0.rawValue, .scaleX), keys: [.init(tick: 0, value: .scalar(2))]) },
                                      drivers: [.init(target: .init(box.rawValue, .locationY), expression: "s", variables: ["s": speed.path])], custom: [speed])
        doc.propertyAnimation?.drivers.append(.init(target: .init(other.rawValue, .locationZ), expression: "x", variables: ["x": .init(box.rawValue, .locationX)]))
        host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let refused = await registry.callTool(name: "object_delete", arguments: ["object": .string("Crate")])
        XCTAssertTrue(refused.isError)
        XCTAssertTrue("\(refused.content)".contains("‘Other’ reads Position X of ‘Crate’ in a driver. Remove that driver first, then delete ‘Crate’."), "\(refused.content)")
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.semanticHash(), doc.semanticHash())
        doc.propertyAnimation?.drivers.removeLast()
        host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let reply = try await call("object_delete", ["object": .string("Crate")])
        XCTAssertEqual(reply["deletedObjectID"]?.stringValue, box.uuidString)
        let made = await host.readSnapshot()
        XCTAssertNil(made.objects[box])
        XCTAssertEqual(made.propertyAnimation, .init(curves: [doc.propertyAnimation!.curves[1]]))
        XCTAssertEqual(made.clips[clip]?.tracks, [])
        _ = try await host.undo()
        let back = await host.readSnapshot()
        XCTAssertEqual(back.semanticHash(), doc.semanticHash())
    }

    func testDeletingTellsWhatChangedOnOthers() async throws {
        var doc = await host.readSnapshot()
        let other = try XCTUnwrap(doc.objects.values.first { $0.name == "Other" }).id
        doc.objects[other]?.constraints = [.init(kind: .copyLocation(targetObjectID: box, useX: true, useY: true, useZ: true, offset: .zero))]
        host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let reply = try await call("object_delete", ["object": .string("Crate")])
        XCTAssertEqual(reply["notes"]?.arrayValue?.compactMap(\.stringValue), ["‘Other’ no longer follows ‘Crate’."])
        let link = reply["changedLinks"]?.arrayValue?.first?.objectValue
        XCTAssertEqual(link?["kind"]?.stringValue, "constraint")
        XCTAssertEqual(link?["owner"]?.stringValue, "Other")
        XCTAssertEqual(link?["removed"]?.boolValue, true)
    }
}
