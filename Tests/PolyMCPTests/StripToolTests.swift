import PolyCore
@testable import PolyMCP
import XCTest

/// Strips, clips and exact keys through the tools, with the same edits the panels make.
final class StripToolTests: XCTestCase {
    private var host: InMemoryMCPDocumentHost!, registry: MCPToolRegistry!
    private var box = ObjectID(), shot = ClipID(), wave = ClipID(), rig = SkeletonID(), bone = JointID()

    override func setUp() async throws {
        var doc = DocumentSnapshot.makeDefault()
        box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        doc.objects[box]?.name = "Crate"
        let second = TimeClock.ticksPerSecond
        doc.skeletons[rig] = SkeletonResource(id: rig, name: "Rig", joints: [JointNode(id: bone, name: "Arm")])
        let main = AnimationClip(name: "Shot", endFrame: 96, tracks: [
            .init(target: .jointRotation(rig, bone), keyframes: [.init(tick: 0, value: .quat(.identity)), .init(tick: second, value: .quat(.identity))])])
        let source = AnimationClip(name: "Wave", endFrame: 23, terminalKeyFrame: 24, tracks: [
            .init(target: .objectTranslation(box), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: second, value: .vec3(.one))])])
        (shot, wave) = (main.id, source.id)
        doc.clips = [main.id: main, source.id: source]
        doc.renderSettings.activeClipID = main.id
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

    private func strips(_ operation: String, _ args: [String: JSONValue] = [:], fails: Bool = false, line: UInt = #line) async throws -> [String: JSONValue] {
        try await call("animation_strips", args.merging(["operation": .string(operation)]) { a, _ in a }, fails: fails, line: line)
    }

    private func layers() async -> [ActionLayer] { await host.readSnapshot().clips[shot]?.action?.layers ?? [] }

    func testStripsGoThroughTheEditsOfThePanel() async throws {
        // Own keys stay as the bottom layer, the new strip goes on top.
        let added = try await strips("add", ["source": .string("Wave"), "frame": .int(10)])
        var now = await layers()
        XCTAssertEqual(now.count, 2)
        let id = try XCTUnwrap(added["changed"]?.arrayValue?.first?.stringValue)
        var strip = try XCTUnwrap(now[1].strips.first)
        XCTAssertEqual(strip.id.uuidString, id)
        let doc = await host.readSnapshot(), clip = try XCTUnwrap(doc.clips[shot])
        let one: [String: JSONValue] = ["strips": .array([.string(id)])]
        func with(_ more: [String: JSONValue]) -> [String: JSONValue] { one.merging(more) { a, _ in a } }

        _ = try await strips("set", with(["speed": .int(2), "repeats": .int(3), "backwards": .bool(true), "blend": .string("add"), "strength": .double(0.5), "fadeIn": .int(4), "rises": .bool(true)]))
        now = await layers()
        strip = now[1].strips[0]
        XCTAssertEqual(clip.frame(atTick: strip.end), 46, accuracy: 1e-9)
        XCTAssertEqual([strip.repeats, strip.influenceKeys.count], [3, 2])
        XCTAssertTrue(strip.reversed)
        XCTAssertEqual(strip.mix, .add)
        XCTAssertEqual(strip.influence, 0.5)
        XCTAssertEqual(strip.blendIn, clip.tick(atFrame: 4))
        let listed = try await strips("inspect")
        let row = listed["layers"]?.arrayValue?[1].objectValue?["strips"]?.arrayValue?[0].objectValue
        XCTAssertEqual(row?["speed"]?.doubleValue ?? 0, 2, accuracy: 1e-9)

        // A new length keeps the strength rising over the whole strip.
        for end in [90, 30, 46] {
            _ = try await strips("set", with(["end": .int(Int64(end))]))
            strip = await layers()[1].strips[0]
            XCTAssertEqual(strip.influenceKeys.map(\.offset), [0, strip.end - strip.start])
        }
        _ = try await strips("set", with(["rises": .bool(false), "start": .int(20)]))
        _ = try await strips("trim", with(["edge": .string("end"), "frame": .int(44)]))
        _ = try await strips("fade", with(["edge": .string("end"), "frames": .int(5)]))
        now = await layers()
        XCTAssertEqual(clip.frame(atTick: now[1].strips[0].start), 20, accuracy: 1e-9)
        XCTAssertEqual(clip.frame(atTick: now[1].strips[0].end), 44, accuracy: 1e-9)
        XCTAssertEqual(now[1].strips[0].blendOut, clip.tick(atFrame: 5))

        // A crossfade: the copy overlaps the first strip and fades in.
        let copy = try await strips("duplicate", with(["frames": .int(18)]))
        let second = try XCTUnwrap(copy["changed"]?.arrayValue?.first)
        _ = try await strips("fade", ["strips": .array([second]), "edge": .string("start"), "frames": .int(6)])
        now = await layers()
        let pair = now.flatMap(\.strips).filter { $0.clipID == wave }.sorted { $0.start < $1.start }
        XCTAssertEqual(pair.count, 2)
        XCTAssertGreaterThan(pair[0].end, pair[1].start)
        XCTAssertEqual(pair[1].blendIn, clip.tick(atFrame: 6))

        _ = try await strips("mute", ["strips": .array([second])])
        _ = try await strips("move", ["strips": .array([second]), "layers": .int(1)])
        now = await layers()
        XCTAssertEqual(now.count, 3)
        XCTAssertTrue(now[2].strips[0].muted)
        _ = try await strips("renameLayer", ["layer": .string(now[2].id.uuidString), "name": .string("Extra")])
        _ = try await strips("soloLayer", ["layer": .string("Extra")])
        _ = try await strips("muteLayer", ["layer": .string("Extra")])
        now = await layers()
        XCTAssertEqual(now[2].name, "Extra")
        XCTAssertTrue(now[2].solo && now[2].muted)
        _ = try await strips("split", with(["frame": .int(30)]))
        _ = try await strips("delete", ["strips": .array([second])])
        now = await layers()
        XCTAssertEqual(now.flatMap(\.strips).filter { $0.clipID == wave }.count, 2)

        let open = try await strips("editKeys", one)
        XCTAssertEqual(open["editingKeysOf"]?.stringValue, id)
        let done = try await strips("editKeys")
        XCTAssertNil(done["editingKeysOf"])
    }

    func testRefusedStripEditsLeaveTheDocumentAlone() async throws {
        let added = try await strips("add", ["source": .string("Wave"), "frame": .int(0)])
        let one = try XCTUnwrap(added["changed"])
        _ = try await strips("set", ["strips": one], fails: true)
        _ = try await strips("set", ["strips": one, "speed": .int(0)], fails: true)
        _ = try await strips("set", ["strips": one, "speed": .int(2), "end": .int(9)], fails: true)
        _ = try await strips("set", ["strips": one, "strength": .int(7)], fails: true)
        _ = try await strips("set", ["strips": one, "repeats": .int(0)], fails: true)
        _ = try await strips("set", ["strips": one, "start": .double(1e300)], fails: true)
        _ = try await strips("set", ["strips": one, "toObject": .string("Crate")], fails: true)
        _ = try await strips("move", ["strips": one], fails: true)
        _ = try await strips("move", ["strips": one, "layers": .int(.min)], fails: true)
        _ = try await strips("delete", ["strips": .array([.string(UUID().uuidString)])], fails: true)
        _ = try await strips("muteLayer", ["layer": .string("Nowhere")], fails: true)
        _ = try await strips("mute", ["strips": one, "surprise": .int(1)], fails: true)
    }

    /// A strip plays the keys of its source and never the strips there, so two clips may play each other.
    func testTwoClipsPlayEachOthersKeys() async throws {
        _ = try await strips("add", ["source": .string("Wave"), "frame": .int(0)])
        _ = try await strips("add", ["clip": .string("Wave"), "source": .string("Shot"), "frame": .int(0)])
        let doc = await host.readSnapshot()
        try doc.validateActions()
        let middle = try XCTUnwrap(doc.clips[shot]).tick(atFrame: 12)
        XCTAssertEqual(doc.clips[shot]?.actionSamples(at: middle).map(\.clipID), [shot, wave])
        XCTAssertEqual(doc.clips[wave]?.actionSamples(at: middle).map(\.clipID), [wave, shot])
    }

    func testAClipIsRenamedRetimedAndChosenInOneStep() async throws {
        let before = await host.readSnapshot()
        let answer = try await call("animation_clip", ["clip": .string("Wave"), "name": .string("Hello"), "startFrame": .int(2), "endFrame": .int(47), "frameRate": .int(30000), "frameRateDenominator": .int(1001), "activate": .bool(true)])
        let doc = await host.readSnapshot(), clip = try XCTUnwrap(doc.clips[wave])
        XCTAssertEqual(clip.name, "Hello")
        XCTAssertEqual([clip.startFrame, clip.endFrame, clip.terminalKeyFrame], [2, 47, 48])
        XCTAssertEqual(clip.preciseFPS, 30000.0 / 1001, accuracy: 1e-9)
        XCTAssertEqual(clip.tracks, before.clips[wave]?.tracks)
        XCTAssertEqual(doc.renderSettings.activeClipID, wave)
        XCTAssertEqual(doc.revision, before.revision + 1, "One undo step")
        XCTAssertEqual(answer["clips"]?.arrayValue?.count, 2)
        _ = try await call("animation_clip", ["frameRate": .int(0)], fails: true)
        _ = try await call("animation_clip", ["name": .string("  ")], fails: true)
        _ = try await call("animation_clip", ["startFrame": .int(500)], fails: true)
    }

    func testAnExactKeyOnABone() async throws {
        let doc = await host.readSnapshot()
        let curve = try XCTUnwrap(doc.animationCurves(clipID: shot).first)
        let args: [String: JSONValue] = ["operation": .string("insert"), "curves": .array([.string(curve.id.trackID.uuidString)]), "frame": .int(12), "newValue": .array([.int(0), .int(0), .int(90)])]
        _ = try await call("animation_edit", args)
        _ = try await call("animation_edit", args)
        let after = await host.readSnapshot()
        let keys = try XCTUnwrap(after.clips[shot]?.tracks.first?.keyframes)
        XCTAssertEqual(keys.count, 3, "The second call replaces the key")
        XCTAssertEqual(keys[1].tick, doc.clips[shot]?.tick(atFrame: 12))
        guard case .quat(let turn) = keys[1].value else { return XCTFail("A rotation key") }
        XCTAssertEqual(abs(turn.w), 0.5.squareRoot(), accuracy: 1e-9)
        _ = try await call("animation_edit", args.merging(["newValue": .int(3)]) { _, b in b }, fails: true)
        _ = try await call("animation_edit", args.merging(["channel": .string("rotation")]) { _, b in b }, fails: true)
    }

    func testTheFirstKeyOfABoneAndOfAProperty() async throws {
        func insert(_ args: [String: JSONValue], fails: Bool = false) async throws {
            _ = try await call("animation_edit", args.merging(["operation": .string("insert"), "frame": .int(6)]) { a, _ in a }, fails: fails)
        }
        try await insert(["object": .string("Rig"), "bone": .string("Arm"), "channel": .string("position"), "newValue": .array([.int(1), .int(2), .int(3)])])
        try await insert(["object": .string("Crate"), "channel": .string("locationX"), "newValue": .double(2.5)])
        let doc = await host.readSnapshot(), clip = try XCTUnwrap(doc.clips[shot])
        XCTAssertEqual(clip.tracks.first { $0.target == .jointTranslation(rig, bone) }?.keyframes.map(\.value), [.vec3([1, 2, 3])])
        let curve = try XCTUnwrap(doc.propertyAnimation?.curves.first)
        XCTAssertEqual(curve.target, AnimatedPath(box.rawValue, .locationX))
        XCTAssertEqual(curve.keys.map(\.value), [.scalar(2.5)])
        XCTAssertEqual(curve.keys.map(\.tick), [clip.tick(atFrame: 6)])
        try await insert(["object": .string("Rig"), "bone": .string("Leg"), "channel": .string("position"), "newValue": .array([.int(1), .int(2), .int(3)])], fails: true)
        try await insert(["object": .string("Crate"), "bone": .string("Arm"), "channel": .string("position"), "newValue": .array([.int(1), .int(2), .int(3)])], fails: true)
        try await insert(["object": .string("Crate"), "channel": .string("shapeWeight"), "newValue": .int(1)], fails: true)
        try await insert(["object": .string("Crate"), "channel": .string("cameraFocalLength"), "newValue": .int(35)], fails: true)
    }
}
