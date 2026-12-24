import PolyCore
import PolyEvaluation
@testable import PolyMCP
import simd
import XCTest

final class MotionKeysToolTests: XCTestCase {
    private func setup() -> (MCPToolRegistry, InMemoryMCPDocumentHost) {
        var doc = DocumentSnapshot.makeEmpty()
        let truck = SceneObject(name: "Truck", collectionID: doc.rootCollectionID, kind: .empty)
        let crate = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1, 0]), kind: .empty,
                                constraints: [.init(kind: .childOf(targetObjectID: truck.id))])
        doc.objects = [truck.id: truck, crate.id: crate]
        doc.objectOrder = [truck.id, crate.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        var clip = AnimationClip(name: "Drive", endFrame: 24)
        clip.tracks = [AnimationTrack(target: .objectTranslation(truck.id), keyframes: [Keyframe(tick: 0, value: .vec3(.zero), interpolation: .cubicHermite),
                                                                                        Keyframe(tick: clip.tick(atFrame: 24), value: .vec3([5, 0, 2]))])]
        doc.clips = [clip.id: clip]
        doc.renderSettings.activeClipID = clip.id
        doc.propertyAnimation = .init(drivers: [.init(target: .init(crate.id.rawValue, .scaleY), expression: "1 + time")])
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host)
    }

    private func call(_ registry: MCPToolRegistry, _ args: [String: JSONValue], fails: Bool = false, line: UInt = #line) async throws -> (JSONValue, String) {
        let response = await registry.callTool(name: "motion_to_keys", arguments: args)
        XCTAssertEqual(response.isError, fails, "\(response.content)", line: line)
        guard case .text(let text) = response.content.first else { throw PolyCoreError.invalidOperation("No payload") }
        return ((try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .null, text)
    }

    func testListPreviewApplyAndOneUndo() async throws {
        let (registry, host) = setup(), crate = JSONValue.array([.string("Crate")]), start = await host.readSnapshot()
        let list = try await call(registry, ["action": .string("list"), "objects": crate]).0
        XCTAssertEqual(list["sources"]?.arrayValue?.compactMap { $0["kind"]?.stringValue }, ["rules", "drivers"])

        let preview = try await call(registry, ["action": .string("preview"), "objects": crate]).0, untouched = await host.readSnapshot()
        XCTAssertEqual(untouched.semanticHash(), start.semanticHash(), "A preview changes nothing.")
        XCTAssertEqual(preview["changed"]?.boolValue, false)

        let done = try await call(registry, ["action": .string("apply"), "objects": crate]).0, after = await host.readSnapshot()
        XCTAssertEqual(done["keys"], preview["keys"])
        XCTAssertLessThanOrEqual(try XCTUnwrap(done["largestErrorMM"]?.doubleValue), 1)
        XCTAssertLessThan(try XCTUnwrap(done["keys"]?.doubleValue), try XCTUnwrap(done["keysOnEveryFrame"]?.doubleValue))
        XCTAssertEqual(done["afterwards"]?.stringValue, "switched off")
        XCTAssertEqual(done["driversRemoved"]?.doubleValue, 1)
        XCTAssertTrue(done["notes"]?.arrayValue?.contains { $0.stringValue?.contains("driver was removed") == true } == true)
        XCTAssertEqual(after.objects.values.first { $0.name == "Crate" }?.constraints.map(\.enabled), [false])
        XCTAssertNil(after.propertyAnimation)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), start.semanticHash(), "One undo step.")
    }

    func testRefusalsSayWhatToDo() async throws {
        let (registry, host) = setup(), start = await host.readSnapshot(), crate = JSONValue.array([.string("Crate")])
        for (args, word) in [
            (["action": .string("apply")], "objects"), (["action": .string("bake"), "objects": crate], "apply"),
            (["action": .string("apply"), "objects": .array([.string("Truck")])], "Nothing moves"),
            (["action": .string("apply"), "objects": crate, "startFrame": .int(3)], "endFrame"),
            (["action": .string("apply"), "objects": crate, "toleranceMM": .double(0)], "0.01"),
            (["action": .string("apply"), "objects": crate, "sources": .array([.string("magic")])], "rules"),
            (["action": .string("apply"), "objects": crate, "speed": .int(1)], "speed")
        ] as [([String: JSONValue], String)] {
            let text = try await call(registry, args, fails: true).1
            XCTAssertTrue(text.contains(word), "\(word): \(text)")
        }
        let end = await host.readSnapshot()
        XCTAssertEqual(end.semanticHash(), start.semanticHash())
    }
}
