import PolyCore
import PolyExchange
import PolyMetal
@testable import PolyMCP
import XCTest

final class LightToolTests: XCTestCase {
    private func call(_ host: InMemoryMCPDocumentHost, _ settings: [String: JSONValue], tool: String = "light_edit") async throws -> (isError: Bool, text: String) {
        let result = await MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()).callTool(name: tool, arguments: settings)
        guard case .text(let text) = result.content.first else { throw CocoaError(.coderInvalidValue) }
        return (result.isError, text)
    }

    func testShapesALightAndRefusesWhatDoesNotFit() async throws {
        let host = InMemoryMCPDocumentHost()
        var scene = await host.readSnapshot()
        let mesh = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        _ = try await host.applyCommand(.addObject(object: SceneObject(name: "Lantern", collectionID: scene.rootCollectionID,
                                                                      kind: .light(LightData(kind: .point)))), label: "Add")
        let done = try await call(host, ["action": .string("set"), "light": .string("Lantern"), "size": .double(0.4), "temperature": .int(2700),
                                         "exposure": .int(1), "onlyObjects": .array([.string(mesh.name)]), "group": .string("Lanterns")])
        XCTAssertFalse(done.isError, done.text)
        XCTAssertTrue(done.text.contains(mesh.name))
        scene = await host.readSnapshot()
        let light = try XCTUnwrap(scene.objects.values.first { $0.name == "Lantern" }?.kind.lightData)
        XCTAssertEqual(light.shaping, LightShaping(sourceRadius: 0.2, temperatureKelvin: 2700, exposureStops: 1, reach: .only([mesh.id]), group: "Lanterns"))

        for bad: [String: JSONValue] in [["sunAngle": .int(1)], ["width": .int(1)], ["innerCone": .int(5)], ["temperature": .int(50)], ["softness": .int(1)],
                                         ["onlyObjects": .array([]), "exceptObjects": .array([])], ["onlyObjects": .array([.string("Nobody")])], [:]] {
            let reply = try await call(host, bad.merging(["action": .string("set"), "light": .string("Lantern")]) { a, _ in a })
            XCTAssertTrue(reply.isError, "\(bad)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, scene.revision)
        _ = try await call(host, ["action": .string("set"), "light": .string("Lantern"), "temperature": .null, "group": .null, "exceptObjects": .array([])])
        let end = await host.readSnapshot()
        XCTAssertEqual(end.objects.values.first { $0.name == "Lantern" }?.kind.lightData?.shaping, LightShaping(sourceRadius: 0.2, exposureStops: 1))
    }

    func testSkyByAngleAndByTime() async throws {
        let host = InMemoryMCPDocumentHost()
        let low = try await call(host, ["action": .string("set"), "elevation": .int(4), "azimuth": .int(270)], tool: "sky_edit")
        XCTAssertFalse(low.isError, low.text)
        var scene = await host.readSnapshot()
        XCTAssertEqual(scene.environment.sunSky?.placement, .angles(elevation: 4, azimuth: 270))
        XCTAssertNotNil(scene.environment.sunSky?.sunLightID)
        for bad: [String: JSONValue] in [["time": .string("18:00")], ["elevation": .int(95)], ["haze": .int(3)], ["sunLight": .string("Nobody")],
                                         ["elevation": .int(5), "time": .string("12:00")]] {
            let reply = try await call(host, bad.merging(["action": .string("set")]) { a, _ in a }, tool: "sky_edit")
            XCTAssertTrue(reply.isError, "\(bad)")
        }
        let noon: [String: JSONValue] = ["action": .string("set"), "latitude": .double(51.51), "longitude": .double(-0.13), "utcOffset": .int(1),
                                         "date": .string("2026-06-21"), "time": .string("13:02")]
        let timed = try await call(host, noon, tool: "sky_edit")
        XCTAssertFalse(timed.isError, timed.text)
        scene = await host.readSnapshot()
        XCTAssertEqual(try XCTUnwrap(scene.environment.sunSky).sunAngles.elevation, 90 - 51.51 + 23.44, accuracy: 0.05)
        let early = try await call(host, ["action": .string("set"), "stars": .bool(true)], tool: "sky_edit")
        XCTAssertTrue(early.isError, "stars at noon")
        let late = try await call(host, ["action": .string("set"), "time": .string("23:50")], tool: "sky_edit")
        XCTAssertFalse(late.isError, late.text)
        XCTAssertTrue(late.text.contains("directionToMoon"), late.text)
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.environment.sunSky?.starryNight, true)
        _ = try await call(host, ["action": .string("set"), "stars": .bool(false)], tool: "sky_edit")
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.environment.sunSky?.starryNight, false)
        let gone = try await call(host, ["action": .string("remove")], tool: "sky_edit")
        XCTAssertFalse(gone.isError)
        scene = await host.readSnapshot()
        XCTAssertNil(scene.environment.sunSky)
    }

    /// The painted sky waits under the calculated one, but the page must name the sky in its picture.
    func testTheWebPageNamesTheSkyThatShows() async throws {
        let host = InMemoryMCPDocumentHost()
        let page = FileManager.default.temporaryDirectory.appendingPathComponent("sky-\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: page) }
        func named() async throws -> String {
            let reply = try await call(host, ["outputPath": .string(page.path), "width": .int(320), "height": .int(240), "spp": .int(4)],
                                       tool: "scene_export_studio_portfolio_html")
            XCTAssertFalse(reply.isError, reply.text)
            let parts = try String(contentsOf: page, encoding: .utf8).components(separatedBy: "Sky</div><div class=\"v\">")
            XCTAssertEqual(parts.count, 2)
            return String(parts.last?.prefix { $0 != "<" } ?? "")
        }
        var environment = await host.readSnapshot().environment
        environment.preset = .alpineDawn
        _ = try await host.applyCommand(.updateEnvironment(environment), label: "Sky")
        let painted = try await named()
        XCTAssertEqual(painted, "Alpine Dawn")
        environment.sunSky = SunSky(placement: .angles(elevation: 20, azimuth: 200))
        _ = try await host.applyCommand(.updateEnvironment(environment), label: "Sky")
        let calculated = try await named()
        XCTAssertEqual(calculated, "Sun and Sky")
        environment.sunSky = nil
        environment.hdriImageID = ImageID()
        XCTAssertEqual(environment.ownSkyTitle, "Sky Picture")
    }

    /// Also when the look's own sky is already waiting under the calculated one.
    func testALookPutsTheCalculatedSkyAway() async throws {
        for before in [EnvironmentPreset.sunset, .studio] {
            let host = InMemoryMCPDocumentHost()
            var environment = await host.readSnapshot().environment
            environment.choose(before)
            _ = try await host.applyCommand(.updateEnvironment(environment), label: "Sky")
            _ = try await call(host, ["action": .string("set"), "elevation": .int(40), "azimuth": .int(90)], tool: "sky_edit")
            let calculated = await host.readSnapshot()
            XCTAssertNotNil(calculated.environment.sunSky)
            XCTAssertEqual(calculated.environment.preset, before)
            let look = try await call(host, ["look": .string("mediterraneanSunset")], tool: "scene_apply_studio_look")
            XCTAssertFalse(look.isError, look.text)
            let after = await host.readSnapshot().environment
            XCTAssertNil(after.sunSky)
            XCTAssertEqual(after.forRendering.preset, .sunset)
        }
    }

    func testAnAssetLeavesTheCalculatedSkyBehind() {
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.sunSky = SunSky()
        for engine in GameAssetConvention.allCases {
            XCTAssertEqual(MCPToolRegistry.asset(for: engine, in: scene).environment.forRendering.preset, .transparent)
        }
    }

    func testDescriptionsAreShort() {
        for schema in MCPToolRegistry.lightSchemas {
            for (name, value) in schema.inputSchema["properties"]?.objectValue ?? [:] {
                let text = value["description"]?.stringValue ?? ""
                XCTAssertTrue((1...200).contains(text.count), name)
            }
        }
    }

    func testAMixGoesBackToTheLightsInOneStep() async throws {
        let host = InMemoryMCPDocumentHost()
        let root = await host.readSnapshot().rootCollectionID
        func add(_ name: String, _ group: String?) async throws {
            let light = LightData(kind: .point, color: [1, 0.5, 0.5], intensity: 10, shaping: LightShaping(exposureStops: 1, group: group))
            _ = try await host.applyCommand(.addObject(object: SceneObject(name: name, collectionID: root, kind: .light(light))), label: "Add")
        }
        for (name, group) in [("Left", "Lamps"), ("Right", "Lamps"), ("Window", "Day.Light"), ("Loose", nil)] as [(String, String?)] { try await add(name, group) }
        func mix(_ mixes: [JSONValue]) -> [String: JSONValue] { ["action": .string("apply"), "mixes": .array(mixes)] }
        let listed = try await call(host, ["action": .string("inspect")], tool: "light_mix")
        XCTAssertTrue(listed.text.contains("Lamps") && listed.text.contains("Day_Light"), listed.text)

        let before = await host.readSnapshot()
        let done = try await call(host, mix([.object(["group": .string("Lamps"), "stops": .double(1.5), "tint": .array([.int(1), .double(0.5), .int(1)])]),
                                             .object(["group": .string("Day.Light"), "on": .bool(false)])]), tool: "light_mix")
        XCTAssertFalse(done.isError, done.text)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision + 1, "One undo step")
        func object(_ name: String) throws -> SceneObject { try XCTUnwrap(after.objects.values.first { $0.name == name }) }
        for name in ["Left", "Right"] {
            let light = try XCTUnwrap(object(name).kind.lightData)
            XCTAssertEqual(light.shaping.exposureStops, 2.5)
            XCTAssertEqual(light.color, [1, 0.25, 0.5])
        }
        XCTAssertFalse(try object("Window").renderVisible)
        XCTAssertEqual(try object("Loose").kind.lightData?.shaping.exposureStops, 1)

        for bad in [mix([]), mix([.object(["group": .string("Nobody"), "stops": .int(1)])]), mix([.object(["group": .string("Lamps"), "stops": .int(90)])]),
                    mix([.object(["group": .string("Lamps"), "strength": .int(2)])]), mix([.object(["stops": .int(1)])]),
                    ["action": .string("picture")], ["action": .string("picture"), "outputPath": .string("/nowhere/a.gif")]] {
            let reply = try await call(host, bad, tool: "light_mix")
            XCTAssertTrue(reply.isError, "\(bad)")
        }
    }

    func testGroupEachIsOneUndoAndKeepsExistingGroups() async throws {
        let initial = DocumentSnapshot.makeDefault()
        let host = InMemoryMCPDocumentHost(initialSnapshot: initial)
        let first = try await call(host, ["action": .string("groupEach")], tool: "light_mix")
        XCTAssertFalse(first.isError, first.text)
        let grouped = await host.readSnapshot()
        XCTAssertFalse(LightMix.lights(in: grouped).isEmpty)
        let second = try await call(host, ["action": .string("groupEach")], tool: "light_mix")
        XCTAssertFalse(second.isError, second.text)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.revision, grouped.revision)
        _ = try await host.undo()
        let restored = await host.readSnapshot()
        XCTAssertEqual(restored.objects, initial.objects)
    }

    func testEachLightCanGetAGroupOfItsOwn() throws {
        var scene = DocumentSnapshot.makeDefault()
        let lights = scene.objects.values.filter { $0.kind.lightData != nil && $0.renderVisible }.count
        let command = try XCTUnwrap(LightMix.commandToGroupEachLight(in: scene))
        scene = try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot
        XCTAssertEqual(LightMix.lights(in: scene).count, lights)
        XCTAssertNil(LightMix.commandToGroupEachLight(in: scene))
    }

    func testLightLayersRefuseWhatDoesNotFit() async throws {
        let host = InMemoryMCPDocumentHost(), before = await host.readSnapshot()
        for bad: [String: JSONValue] in [[:], ["outputPath": .string("/nowhere/a.png")], ["includeImages": .bool(true), "layers": .array([])],
                                         ["includeImages": .bool(true), "layers": .array([.string("sparkles")])], ["includeImages": .bool(true), "width": .int(1)],
                                         ["includeImages": .bool(true), "camera": .string("Nobody")], ["includeImages": .bool(true), "samples": .int(0)]] {
            let reply = try await call(host, bad, tool: "light_layers")
            XCTAssertTrue(reply.isError, "\(bad)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
    }

    func testLightLayersOfAPicture() async throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        let folder = FileManager.default.temporaryDirectory.appending(path: "light-layers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let registry = MCPToolRegistry(host: InMemoryMCPDocumentHost(), renderEngine: MCPRenderEngine()), film = folder.appending(path: "film.exr")
        let size: [String: JSONValue] = ["width": .int(96), "height": .int(64), "samples": .int(8)]
        let first = await registry.callTool(name: "light_layers", arguments: size.merging([
            "layers": .array([.string("matte"), .string("fog")]), "outputPath": .string(film.path), "outputDirectory": .string(folder.path), "includeImages": .bool(true)]) { $1 })
        guard case .text(let text) = first.content.first, !first.isError else { return XCTFail("\(first.content)") }
        XCTAssertTrue(text.contains("shareOfLight") && text.contains("Matte Light") && !text.contains("Reflections"), text)
        XCTAssertEqual(first.content.count, 2, "Only matte light has something to show")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Matte Light.png", "Picture.png", "film.exr"])
        let channels = try CompositeIO.read(from: film).channels.keys
        XCTAssertTrue(channels.contains("ViewLayer.Diffuse.R") && channels.contains("ViewLayer.Volume.R") && !channels.contains("ViewLayer.Glossy.R"))

        let second = await registry.callTool(name: "light_layers", arguments: size.merging(["layers": .array([.string("direct")]), "includeImages": .bool(true)]) { $1 })
        guard case .text(let again) = second.content.first, !second.isError else { return XCTFail("\(second.content)") }
        XCTAssertNotNil(again.firstMatch(of: /"tracedAgain"\s*:\s*false/), again)
    }
}
