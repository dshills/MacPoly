import Darwin
import Foundation
import simd
import CoreGraphics
import ImageIO
import XCTest
import PolyCore
import PolyStorage
import PolyAutomation
import PolyEvaluation
@testable import PolyMCP

final class PolyMCPTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDir(name: String = #function) throws -> URL {
        let safe = name
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: " ", with: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PolyMCPTests-\(safe)-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func sendRPC(
        server: MacPolyMCPServer,
        id: Int64? = 1,
        method: String,
        params: JSONValue? = nil
    ) async throws -> JSONValue? {
        var req: [String: JSONValue] = [
            "jsonrpc": .string("2.0"),
            "method": .string(method)
        ]
        if let id {
            req["id"] = .int(id)
        }
        if let params {
            req["params"] = params
        }
        let raw = JSONValue.object(req).toCompactJSONString()
        guard let responseStr = await server.handleJSONRPCMessage(raw) else {
            return nil
        }
        let data = try XCTUnwrap(responseStr.data(using: .utf8))
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Written again with sorted keys, the file stays the same. Without them every run would write another order.
    private func assertSortedKeys(_ url: URL, line: UInt = #line) throws {
        let data = try Data(contentsOf: url), encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(data, try encoder.encode(JSONDecoder().decode(JSONValue.self, from: data)), line: line)
    }

    private func callTool(
        server: MacPolyMCPServer,
        name: String,
        arguments: [String: JSONValue] = [:],
        id: Int64 = 1
    ) async throws -> (result: JSONValue, parsedText: JSONValue?, isError: Bool, content: [JSONValue]) {
        let maybeResp = try await sendRPC(
            server: server,
            id: id,
            method: "tools/call",
            params: .object([
                "name": .string(name),
                "arguments": .object(arguments)
            ])
        )
        let response = try XCTUnwrap(maybeResp)
        XCTAssertNil(response["error"], "Unexpected JSON-RPC error calling \(name): \(response)")
        let result = try XCTUnwrap(response["result"])
        let isError = result["isError"]?.boolValue ?? false
        let content = result["content"]?.arrayValue ?? []
        var parsedText: JSONValue? = nil
        if let firstText = content.first?["text"]?.stringValue,
           let data = firstText.data(using: .utf8) {
            parsedText = try? JSONDecoder().decode(JSONValue.self, from: data)
        }
        return (result, parsedText, isError, content)
    }

    private func decodePNG(fromBase64 base64: String) throws -> (width: Int, height: Int, byteCount: Int) {
        let data = try XCTUnwrap(Data(base64Encoded: base64))
        XCTAssertGreaterThan(data.count, 32)
        // Verify PNG magic signature
        let expectedSig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        XCTAssertEqual(Array(data.prefix(8)), expectedSig)
        let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        return (img.width, img.height, data.count)
    }

    // MARK: - 1. Protocol Handshake, Tools, Resources, Prompts & Error Handling

    func testIntegerArgumentsRejectRoundedOverflow() {
        // The upper bounds round to the next power of two as Double.
        XCTAssertNil(JSONValue.double(Double(Int.max)).intValue)
        XCTAssertNil(JSONValue.double(Double(UInt64.max)).uint64Value)
        XCTAssertEqual(JSONValue.double(Double(Int.min)).intValue, Int.min)
        XCTAssertEqual(JSONValue.string(String(UInt64.max)).uint64Value, UInt64.max)
        XCTAssertNil(JSONValue.double(-1).uint64Value)
        XCTAssertNil(JSONValue.double(1.5).intValue)
    }

    func testV95ProceduralTransformSchemas() throws {
        // The procedural tools have distinct origins, units and scale types.
        func properties(_ name: String) throws -> JSONValue {
            let tool = try XCTUnwrap(MCPToolRegistry.allSchemas.first { $0.name == name })
            return try XCTUnwrap(tool.inputSchema["properties"])
        }
        let empty = try properties("object_add_empty")
        XCTAssertEqual(empty["scale"]?["description"], .string("[sx,sy,sz] or one number."))
        for name in ["object_add_gear", "object_add_helix", "object_add_spiral_staircase", "object_add_procedural_tree"] {
            let p = try properties(name)
            XCTAssertEqual(p["translation"], MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."), name)
            XCTAssertEqual(p["rotationDegrees"], MCPSchemaBuilder.vec3("Euler XYZ rotation [rx, ry, rz] in degrees."), name)
            XCTAssertEqual(p["scale"], MCPSchemaBuilder.vec3("Scale [sx, sy, sz]."), name)
        }
        let dome = try properties("object_add_geodesic_dome")
        XCTAssertEqual(dome["translation"], MCPSchemaBuilder.vec3("World translation [x, y, z]."))
        XCTAssertNotNil(dome["scale"])
        let lamp = try properties("object_add_pendant_lamp")
        XCTAssertEqual(lamp["translation"], MCPSchemaBuilder.vec3("World translation [x, y, z] of shade bottom rim."))
        let gramophone = try properties("object_add_gramophone")
        XCTAssertEqual(gramophone["scale"]?["type"], .string("number"))
        let tower = try properties("object_add_eiffel_tower")
        XCTAssertEqual(tower["scale"], MCPSchemaBuilder.vec3("Scale [x, y, z]."))
    }

    func testASunsetNeedsOnlyItsPreset() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        func key() async -> LightData? {
            await host.readSnapshot().objects.values.lazy.compactMap { if case .light(let light) = $0.kind { light } else { nil } }.first
        }
        let answer = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("sunset")])
        XCTAssertFalse(answer.isError)
        XCTAssertEqual(answer.parsedText?["hdriVisibleInBackground"]?.boolValue, true)
        let sun = await key()
        XCTAssertEqual(sun?.color, EnvironmentPreset.sunset.light?.color)

        // What an agent asks for wins.
        let hidden = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("sunset"), "hdriVisibleInBackground": .bool(false)])
        XCTAssertEqual(hidden.parsedText?["hdriVisibleInBackground"]?.boolValue, false)
    }

    func testProceduralMeshScaleSlotsAndUndo() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let initial = await host.readSnapshot()
        let brass = try XCTUnwrap(initial.materials.values.first)
        let tool = "object_add_gramophone"
        var args: [String: JSONValue] = [
            "scale": .double(2), "translation": .array([.int(1), .int(2), .int(3)]),
            "brassMaterial": .string("missing material")
        ]
        let refused = try await callTool(server: server, name: tool, arguments: args)
        XCTAssertTrue(refused.isError)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.revision, initial.revision)
        args["brassMaterial"] = .string(brass.id.uuidString)
        let result = try await callTool(server: server, name: tool, arguments: args)
        XCTAssertFalse(result.isError)
        XCTAssertNotNil(result.parsedText?["history"])
        let snapshot = await host.readSnapshot()
        let object = try XCTUnwrap(snapshot.objects.values.first { $0.id.uuidString == result.parsedText?["objectID"]?.stringValue })
        let mesh = try XCTUnwrap(object.kind.meshData)
        XCTAssertEqual(mesh.materialSlots, [nil, brass.id, nil])
        XCTAssertEqual(object.transform.translation, [1, 2, 3])
        XCTAssertEqual(object.transform.scale, [1, 1, 1])
        let expected = try AncientCivilizationsGenerators.vintageGramophone(scale: 2)
        XCTAssertEqual(snapshot.meshes[mesh.meshID]?.bounds, expected.bounds)
        let restored = try await host.undo().snapshot
        XCTAssertEqual(restored.semanticHash(), initial.semanticHash())
    }

    func testIndividualExtrudeUsesSeparateCapsAndUndo() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let source = await host.readSnapshot()
        let cube = try XCTUnwrap(source.defaultInitialSelection.activeObjectID)
        let args: [String: JSONValue] = [
            "object": .string(cube.uuidString), "faceDirection": .string("all"),
            "distance": .double(0.25), "individual": .bool(true)
        ]
        var invalid = args
        invalid["customDirection"] = .array([.double(0), .double(1), .double(0)])
        let blocked = try await callTool(server: server, name: "mesh_extrude", arguments: invalid)
        XCTAssertTrue(blocked.isError)
        let edit = try await callTool(server: server, name: "mesh_extrude", arguments: args)
        XCTAssertFalse(edit.isError)
        XCTAssertEqual(edit.parsedText?["faceCount"]?.intValue, 30)
        XCTAssertEqual(edit.parsedText?["vertexCount"]?.intValue, 32)
        XCTAssertEqual(edit.parsedText?["selectedResultFaceIDs"]?.arrayValue?.count, 6)
        let undo = try await callTool(server: server, name: "scene_undo")
        XCTAssertFalse(undo.isError)
        let original = await host.readSnapshot()
        XCTAssertEqual(original.semanticHash(), source.semanticHash())
    }

    func testInsetGivesEachFaceItsOwnBorderAndUndoes() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let source = await host.readSnapshot()
        let cube = try XCTUnwrap(source.defaultInitialSelection.activeObjectID)
        var args: [String: JSONValue] = ["object": .string(cube.uuidString), "faceDirection": .string("all"), "thickness": .double(0.1)]
        let shared = try await callTool(server: server, name: "mesh_inset", arguments: args)
        XCTAssertTrue(shared.isError, "The faces of a cube share no plane.")
        args["individual"] = .string("yes")
        let unclear = try await callTool(server: server, name: "mesh_inset", arguments: args)
        XCTAssertTrue(unclear.isError)
        args["individual"] = .bool(true)
        let edit = try await callTool(server: server, name: "mesh_inset", arguments: args)
        XCTAssertFalse(edit.isError, "\(edit.parsedText ?? .null)")
        XCTAssertEqual(edit.parsedText?["faceCount"]?.intValue, 30)
        XCTAssertEqual(edit.parsedText?["individual"]?.boolValue, true)
        XCTAssertEqual(edit.parsedText?["selectedResultFaceIDs"]?.arrayValue?.count, 6)
        let undo = try await callTool(server: server, name: "scene_undo")
        XCTAssertFalse(undo.isError)
        let original = await host.readSnapshot()
        XCTAssertEqual(original.semanticHash(), source.semanticHash())
    }

    func testMeshCutTakesExplicitPoints() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let source = await host.readSnapshot(), selected = await host.readSelection()
        let id = try XCTUnwrap(source.defaultInitialSelection.activeObjectID)
        let mesh = try XCTUnwrap(source.objects[id]?.kind.meshData.flatMap { source.meshes[$0.meshID] })
        let high = mesh.bounds.max, low = mesh.bounds.min
        func point(_ x: Double, _ y: Double, _ z: Double) -> JSONValue {
            .object(["position": .array([.double(x), .double(y), .double(z)])])
        }
        func cut(_ points: [JSONValue], _ more: [String: JSONValue] = [:]) async throws -> (parsedText: JSONValue?, isError: Bool, content: [JSONValue]) {
            let reply = try await callTool(server: server, name: "mesh_cut",
                                           arguments: ["object": .string(id.uuidString), "points": .array(points)].merging(more) { $1 })
            return (reply.parsedText, reply.isError, reply.content)
        }
        // Refusals say which point is wrong and leave the scene alone.
        let top = (low + high) / 2
        for (points, more, text) in [
            ([point(0, high.y, 0)], [:], "2 to"),
            ([point(top.x, high.y, top.z), point(50, 50, 50)], [:], "Point 2"),
            ([point(top.x, high.y, top.z), .object(["vertexID": .int(1), "edgeID": .int(2)])], [:], "Point 2"),
            ([point(top.x, high.y, top.z), .object(["edgeID": .int(Int64(mesh.edges[0].id)), "fraction": .double(3)])], [:], "fraction"),
            ([point(top.x, high.y, top.z), .object(["vertexID": .int(987_654)])], [:], "point 2"),
            ([point(low.x, high.y, top.z), point(high.x, high.y, top.z)], ["eye": .array([.int(0), .int(5), .int(0)]), "direction": .array([.int(0), .int(-1), .int(0)])], "either"),
            ([point(low.x, high.y, top.z), point(high.x, high.y, top.z)], ["through": .string("yes")], "through must be"),
        ] as [([JSONValue], [String: JSONValue], String)] {
            let reply = try await cut(points, more)
            XCTAssertTrue(reply.isError)
            XCTAssertTrue("\(reply)".contains(text), "\(text) is not in \(reply)")
        }
        let untouched = await host.readSnapshot()
        XCTAssertEqual(untouched.revision, source.revision)
        // Side to side over the top, then the same through the bottom.
        let across = [point(low.x, high.y, top.z), point(high.x, high.y, top.z)]
        let one = try await cut(across)
        XCTAssertFalse(one.isError, "\(one)")
        XCTAssertEqual(one.parsedText?["faceCount"]?.intValue, 7)
        XCTAssertEqual(one.parsedText?["cutEdgeIDs"]?.arrayValue?.count, 1)
        _ = try await host.undo()
        let both = try await cut(across, ["through": .bool(true), "direction": .array([.int(0), .int(-1), .int(0)])])
        // The two sides lie in the line of sight, so the cut goes all the way around.
        XCTAssertEqual(both.parsedText?["faceCount"]?.intValue, 10, "\(both)")
        let after = await host.readSelection()
        XCTAssertEqual(after.mode, selected.mode, "The person's own selection stays")
        _ = try await host.undo()
        let loop = try await cut([point(top.x - 0.1, high.y, top.z - 0.1), point(top.x + 0.1, high.y, top.z - 0.1), point(top.x, high.y, top.z + 0.1)], ["closed": .bool(true)])
        XCTAssertEqual(loop.parsedText?["faceCount"]?.intValue, 8, "\(loop)")
        let restored = try await host.undo().snapshot
        XCTAssertEqual(restored.semanticHash(), source.semanticHash())
    }

    func testCollectionExportAllPreflightAndPublish() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let src = await host.readSnapshot()
        let cube = try XCTUnwrap(src.defaultInitialSelection.activeObjectID)
        let out = try makeTempDir().appendingPathComponent("Batch")
        var args: [String: JSONValue] = ["recipe": .object(["version": .int(1), "jobs": .array([
            .object(["collection": .string(src.rootCollectionID.uuidString), "format": .string("glb"),
                     "stem": .string("Cube"), "descendants": .bool(false), "only": .array([.string(cube.uuidString)])])
        ])])]
        let review = try await callTool(server: server, name: "collection_export_all", arguments: args)
        XCTAssertFalse(review.isError, "\(review.parsedText ?? .null)")
        XCTAssertEqual(review.parsedText?["published"], .bool(false))
        let row = try XCTUnwrap(review.parsedText?["batch"]?["entries"]?.arrayValue?.first)
        XCTAssertEqual(row["members"], .array([.string(cube.uuidString)]))
        let losses = try XCTUnwrap(row["conversion"]?["requiredLossCodes"])
        args["outputDirectory"] = .string(out.path)
        let denied = try await callTool(server: server, name: "collection_export_all", arguments: args)
        XCTAssertTrue(denied.isError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        args["allowLoss"] = losses
        let done = try await callTool(server: server, name: "collection_export_all", arguments: args)
        XCTAssertFalse(done.isError, "\(done.parsedText ?? .null)")
        XCTAssertEqual(done.parsedText?["published"], .bool(true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("Cube.glb").path))
        let after = await host.readSnapshot()
        XCTAssertEqual(after, src)
    }

    func testMCPProtocolHandshakeResourcesPromptsAndErrors() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host, listsAllTools: true)

        // initialize
        let initRespRaw = try await sendRPC(server: server, id: 1, method: "initialize", params: .object([
            "protocolVersion": .string("2025-03-26"),
            "clientInfo": .object(["name": .string("TestClient"), "version": .string("1.0")])
        ]))
        let initResp = try XCTUnwrap(initRespRaw)
        XCTAssertEqual(initResp["jsonrpc"]?.stringValue, "2.0")
        XCTAssertEqual(initResp["result"]?["protocolVersion"]?.stringValue, PolyMCPModule.protocolVersion)
        XCTAssertEqual(initResp["result"]?["serverInfo"]?["name"]?.stringValue, "MacPoly")
        XCTAssertEqual(initResp["result"]?["serverInfo"]?["version"]?.stringValue, PolyMCPModule.version)

        // notifications/initialized returns nil (no JSON-RPC response for notifications)
        let notifResp = try await sendRPC(server: server, id: nil, method: "notifications/initialized")
        XCTAssertNil(notifResp)

        // ping
        let pingRespRaw = try await sendRPC(server: server, id: 2, method: "ping")
        let pingResp = try XCTUnwrap(pingRespRaw)
        XCTAssertNotNil(pingResp["result"])

        // tools/list (>= 106 tools)
        let toolsRespRaw = try await sendRPC(server: server, id: 3, method: "tools/list")
        let toolsResp = try XCTUnwrap(toolsRespRaw)
        let tools = try XCTUnwrap(toolsResp["result"]?["tools"]?.arrayValue)
        XCTAssertGreaterThanOrEqual(tools.count, 106)
        for tool in tools {
            XCTAssertNotNil(tool["name"]?.stringValue)
            XCTAssertNotNil(tool["description"]?.stringValue)
            XCTAssertEqual(tool["inputSchema"]?["type"]?.stringValue, "object")
        }

        // resources/list & resources/read
        let resListRespRaw = try await sendRPC(server: server, id: 4, method: "resources/list")
        let resListResp = try XCTUnwrap(resListRespRaw)
        let resources = try XCTUnwrap(resListResp["result"]?["resources"]?.arrayValue)
        XCTAssertEqual(resources.count, 4)

        for uri in ["macpoly://scene/summary", "macpoly://scene/tree", "macpoly://scene/diagnostics", "macpoly://scene/history"] {
            let readRespRaw = try await sendRPC(
                server: server,
                id: 5,
                method: "resources/read",
                params: .object(["uri": .string(uri)])
            )
            let readResp = try XCTUnwrap(readRespRaw)
            let contents = try XCTUnwrap(readResp["result"]?["contents"]?.arrayValue)
            XCTAssertEqual(contents.count, 1)
            XCTAssertEqual(contents[0]["uri"]?.stringValue, uri)
            XCTAssertFalse((contents[0]["text"]?.stringValue ?? "").isEmpty)
        }

        // prompts/list & prompts/get
        let promptsRespRaw = try await sendRPC(server: server, id: 6, method: "prompts/list")
        let promptsResp = try XCTUnwrap(promptsRespRaw)
        let prompts = try XCTUnwrap(promptsResp["result"]?["prompts"]?.arrayValue)
        XCTAssertEqual(prompts.count, 3)

        for pName in ["build_prop_workflow", "lookdev_critique", "animate_turntable_loop"] {
            let pRespRaw = try await sendRPC(
                server: server,
                id: 7,
                method: "prompts/get",
                params: .object(["name": .string(pName), "arguments": .object(["subject": .string("Sci-Fi Crate")])])
            )
            let pResp = try XCTUnwrap(pRespRaw)
            let messages = try XCTUnwrap(pResp["result"]?["messages"]?.arrayValue)
            XCTAssertFalse(messages.isEmpty)
        }

        // Error codes: parse error (-32700), invalid request (-32600), method not found (-32601), invalid params (-32602)
        let parseErrStr = await server.handleJSONRPCMessage("{invalid json")
        let parseErrRaw = try XCTUnwrap(parseErrStr)
        let parseErr = try JSONDecoder().decode(JSONValue.self, from: Data(parseErrRaw.utf8))
        XCTAssertEqual(parseErr["error"]?["code"]?.intValue, JSONRPCErrorCode.parseError)

        let invalidReqStr = await server.handleJSONRPCMessage(#"{"jsonrpc":"1.0","id":10}"#)
        let invalidReqRaw = try XCTUnwrap(invalidReqStr)
        let invalidReq = try JSONDecoder().decode(JSONValue.self, from: Data(invalidReqRaw.utf8))
        XCTAssertEqual(invalidReq["error"]?["code"]?.intValue, JSONRPCErrorCode.invalidRequest)

        let notFoundRaw = try await sendRPC(server: server, id: 11, method: "unknown/method")
        let notFound = try XCTUnwrap(notFoundRaw)
        XCTAssertEqual(notFound["error"]?["code"]?.intValue, JSONRPCErrorCode.methodNotFound)

        let invalidParamsRaw = try await sendRPC(server: server, id: 12, method: "tools/call", params: .object([:]))
        let invalidParams = try XCTUnwrap(invalidParamsRaw)
        XCTAssertEqual(invalidParams["error"]?["code"]?.intValue, JSONRPCErrorCode.invalidParams)

        // Tool error returns MCP isError: true cleanly without crashing
        let badTool = try await callTool(server: server, name: "object_transform", arguments: ["object": .string("DoesNotExist")])
        XCTAssertTrue(badTool.isError)
        XCTAssertEqual(badTool.parsedText?["code"]?.stringValue, "OBJECT_NOT_FOUND")
        XCTAssertNotNil(badTool.parsedText?["suggestedAction"]?.stringValue)
    }

    // MARK: - 2. End-to-End AI Authoring, Visual Feedback, Undo/Redo, Export & Save

    func testRenderFrameRejectsLayerCollisionBeforeReplacingStill() async throws {
        let folder = try makeTempDir()
        let still = folder.appendingPathComponent("albedo.png")
        let original = Data("existing still".utf8)
        try original.write(to: still)
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeDefault()))
        let result = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"), "width": .int(64), "height": .int(64),
            "outputPath": .string(still.path), "aovDir": .string(folder.path)
        ])
        XCTAssertTrue(result.isError)
        XCTAssertEqual(result.parsedText?["code"]?.stringValue, "INVALID_AOV_OUTPUT")
        XCTAssertEqual(try Data(contentsOf: still), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["albedo.png"])
    }

    func testSceneDiffTracksAppearanceAndMatchesInspection() async throws {
        let scene = DocumentSnapshot.makeDefault()
        let base = scene.semanticHash()
        XCTAssertEqual(scene.comparisonHash(), base)
        let id = try XCTUnwrap(scene.materials.keys.first)
        var glass = scene
        glass.materials[id]?.transmissionFactor = 1
        var sky = scene
        sky.environment.hdriRotationDegrees = 90
        for snapshot in [scene, glass, sky] {
            // Persisted library fingerprints must remain readable.
            XCTAssertEqual(snapshot.semanticHash(), base)
            let host = InMemoryMCPDocumentHost(initialSnapshot: snapshot)
            let server = MacPolyMCPServer(host: host)
            let info = try await callTool(server: server, name: "scene_inspect")
            let hash = try XCTUnwrap(info.parsedText?["semanticHash"]?.stringValue)
            let diff = try await callTool(server: server, name: "scene_diff", arguments: ["baselineHash": .string(base)])
            XCTAssertEqual(diff.parsedText?["currentHash"]?.stringValue, hash)
            XCTAssertEqual(diff.parsedText?["changed"]?.boolValue, snapshot != scene)
            let again = try await callTool(server: server, name: "scene_diff", arguments: ["baselineHash": .string(hash)])
            XCTAssertEqual(again.parsedText?["changed"]?.boolValue, false)
        }
    }

    func testEndToEndAIAuthoringRenderMultiviewUndoExportSave() async throws {
        let tempDir = try makeTempDir()
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        // 1. scene_new(empty)
        let newRes = try await callTool(server: server, name: "scene_new", arguments: [
            "template": .string("empty"),
            "name": .string("MCP Hero Prop")
        ])
        XCTAssertFalse(newRes.isError)
        XCTAssertEqual(newRes.parsedText?["objectCount"]?.intValue, 0)
        let baselineHash = try XCTUnwrap(newRes.parsedText?["semanticHash"]?.stringValue)

        // 2. object_add_primitive(cube)
        let cubeRes = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("cube"),
            "name": .string("HeroCube"),
            "size": .array([.double(2.0), .double(2.0), .double(2.0)])
        ])
        XCTAssertFalse(cubeRes.isError)
        XCTAssertEqual(cubeRes.parsedText?["faceCount"]?.intValue, 6)

        // Add camera & key light for crisp lighting
        let camRes = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("MainCamera"),
            "position": .array([.double(4.5), .double(3.5), .double(6.0)]),
            "target": .array([.double(0.0), .double(0.5), .double(0.0)]),
            "focalLengthMM": .double(45.0),
            "setActive": .bool(true)
        ])
        XCTAssertFalse(camRes.isError)

        let lightRes = try await callTool(server: server, name: "object_add_light", arguments: [
            "name": .string("SunLight"),
            "kind": .string("directional"),
            "position": .array([.double(5.0), .double(8.0), .double(4.0)]),
            "target": .array([.double(0.0), .double(0.0), .double(0.0)]),
            "intensity": .double(5.5),
            "castsShadows": .bool(true)
        ])
        XCTAssertFalse(lightRes.isError)

        // 3. mesh_inset(+Y)
        let insetRes = try await callTool(server: server, name: "mesh_inset", arguments: [
            "object": .string("HeroCube"),
            "faceDirection": .string("+Y"),
            "thickness": .double(0.25),
            "depth": .double(0.0)
        ])
        XCTAssertFalse(insetRes.isError, "Inset failed: \(insetRes.parsedText ?? .null)")
        XCTAssertGreaterThan(insetRes.parsedText?["faceCount"]?.intValue ?? 0, 6)

        // 4. mesh_extrude(+Y)
        let extrudeRes = try await callTool(server: server, name: "mesh_extrude", arguments: [
            "object": .string("HeroCube"),
            "faceDirection": .string("+Y"),
            "distance": .double(0.6)
        ])
        XCTAssertFalse(extrudeRes.isError, "Extrude failed: \(extrudeRes.parsedText ?? .null)")
        let afterExtrudeFaceCount = extrudeRes.parsedText?["faceCount"]?.intValue ?? 0
        XCTAssertGreaterThan(afterExtrudeFaceCount, 10)

        // mesh_inspect check
        let meshInspect = try await callTool(server: server, name: "mesh_inspect", arguments: ["object": .string("HeroCube")])
        XCTAssertFalse(meshInspect.isError)
        XCTAssertEqual(meshInspect.parsedText?["isWatertight"]?.boolValue, true)
        XCTAssertEqual(meshInspect.parsedText?["isValid"]?.boolValue, true)

        // 5. modifier_add(bevel)
        let modRes = try await callTool(server: server, name: "modifier_add", arguments: [
            "object": .string("HeroCube"),
            "kind": .string("bevel"),
            "width": .double(0.05),
            "segments": .int(2),
            "filter": .string("angle"),
            "angleDegrees": .double(30.0)
        ])
        XCTAssertFalse(modRes.isError)

        // 6. material_create(preset: clearcoatRed) & material_assign
        let matRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("SportRed"),
            "preset": .string("clearcoatRed")
        ])
        XCTAssertFalse(matRes.isError)
        XCTAssertEqual(matRes.parsedText?["clearcoat"]?.doubleValue, 1.0)

        let assignRes = try await callTool(server: server, name: "material_assign", arguments: [
            "object": .string("HeroCube"),
            "material": .string("SportRed"),
            "slot": .int(0)
        ])
        XCTAssertFalse(assignRes.isError)

        // 7. environment_set(sunset)
        let envRes = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("sunset"),
            "exposureStops": .double(0.25),
            "ambientIntensity": .double(0.5),
            "hdriRotationDegrees": .double(45.0),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envRes.isError)
        XCTAssertEqual(envRes.parsedText?["preset"]?.stringValue, "sunset")

        // 8. render_frame -> verify valid inline PNG base64 returned!
        let frameOutURL = tempDir.appendingPathComponent("beauty.png")
        let renderRes = try await callTool(server: server, name: "render_frame", arguments: [
            "width": .int(256),
            "height": .int(256),
            "samples": .int(1),
            "outputPath": .string(frameOutURL.path)
        ])
        XCTAssertFalse(renderRes.isError, "render_frame failed: \(renderRes.parsedText ?? .null)")
        XCTAssertEqual(renderRes.content.count, 2)
        XCTAssertEqual(renderRes.content[1]["type"]?.stringValue, "image")
        XCTAssertEqual(renderRes.content[1]["mimeType"]?.stringValue, "image/png")
        let frameBase64 = try XCTUnwrap(renderRes.content[1]["data"]?.stringValue)
        let decodedFrame = try decodePNG(fromBase64: frameBase64)
        XCTAssertEqual(decodedFrame.width, 256)
        XCTAssertEqual(decodedFrame.height, 256)
        XCTAssertTrue(FileManager.default.fileExists(atPath: frameOutURL.path))

        // 9. render_multiview_contact_sheet -> verify valid 2x2 PNG!
        let sheetOutURL = tempDir.appendingPathComponent("contact_sheet.png")
        let sheetRes = try await callTool(server: server, name: "render_multiview_contact_sheet", arguments: [
            "width": .int(512),
            "height": .int(512),
            "outputPath": .string(sheetOutURL.path)
        ])
        XCTAssertFalse(sheetRes.isError, "render_multiview_contact_sheet failed: \(sheetRes.parsedText ?? .null)")
        XCTAssertEqual(sheetRes.content.count, 2)
        XCTAssertEqual(sheetRes.content[1]["type"]?.stringValue, "image")
        let sheetBase64 = try XCTUnwrap(sheetRes.content[1]["data"]?.stringValue)
        let decodedSheet = try decodePNG(fromBase64: sheetBase64)
        XCTAssertEqual(decodedSheet.width, 512)
        XCTAssertEqual(decodedSheet.height, 512)
        XCTAssertEqual(sheetRes.parsedText?["views"]?.arrayValue?.count, 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sheetOutURL.path))

        // 10. scene_diff & scene_validate
        let diffRes = try await callTool(server: server, name: "scene_diff", arguments: [
            "baselineHash": .string(baselineHash)
        ])
        XCTAssertFalse(diffRes.isError)
        XCTAssertEqual(diffRes.parsedText?["changed"]?.boolValue, true)

        let valRes = try await callTool(server: server, name: "scene_validate")
        XCTAssertFalse(valRes.isError)
        XCTAssertEqual(valRes.parsedText?["isValid"]?.boolValue, true)

        // 11. scene_undo & scene_redo
        let beforeUndoHash = try XCTUnwrap(diffRes.parsedText?["currentHash"]?.stringValue)
        let undoRes = try await callTool(server: server, name: "scene_undo")
        XCTAssertFalse(undoRes.isError)
        let afterUndoHash = try XCTUnwrap(undoRes.parsedText?["semanticHash"]?.stringValue)
        XCTAssertNotEqual(afterUndoHash, beforeUndoHash)
        XCTAssertEqual(undoRes.parsedText?["history"]?["canRedo"]?.boolValue, true)

        let redoRes = try await callTool(server: server, name: "scene_redo")
        XCTAssertFalse(redoRes.isError)
        XCTAssertEqual(redoRes.parsedText?["semanticHash"]?.stringValue, beforeUndoHash)

        // 12. export_glb & export_obj
        let glbURL = tempDir.appendingPathComponent("hero.glb")
        let glbRes = try await callTool(server: server, name: "export_glb", arguments: [
            "outputPath": .string(glbURL.path),
            "allowLoss": .array([.string("all")])
        ])
        XCTAssertFalse(glbRes.isError, "export_glb failed: \(glbRes.parsedText ?? .null)")
        let glbData = try Data(contentsOf: glbURL)
        XCTAssertEqual(String(decoding: glbData.prefix(4), as: UTF8.self), "glTF")

        let objURL = tempDir.appendingPathComponent("hero.obj")
        let objRes = try await callTool(server: server, name: "export_obj", arguments: [
            "outputPath": .string(objURL.path),
            "object": .string("HeroCube"),
            "allowLoss": .array([.string("all")])
        ])
        XCTAssertFalse(objRes.isError, "export_obj failed: \(objRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: objURL.path))

        // 13. scene_save & scene_open round-trip
        let pkgURL = tempDir.appendingPathComponent("HeroProp.macpoly", isDirectory: true)
        let saveRes = try await callTool(server: server, name: "scene_save", arguments: [
            "path": .string(pkgURL.path)
        ])
        XCTAssertFalse(saveRes.isError, "scene_save failed: \(saveRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pkgURL.appendingPathComponent("manifest.json").path))

        let openRes = try await callTool(server: server, name: "scene_open", arguments: [
            "path": .string(pkgURL.path)
        ])
        XCTAssertFalse(openRes.isError, "scene_open failed: \(openRes.parsedText ?? .null)")
        XCTAssertEqual(openRes.parsedText?["semanticHash"]?.stringValue, beforeUndoHash)
    }

    func testBlenderCopyRequiresLossReviewAndFreshDestination() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeDefault())
        let server = MacPolyMCPServer(host: host)
        let folder = try makeTempDir()
        let url = folder.appendingPathComponent("scene.blend")
        let review = try await callTool(server: server, name: "export_blend", arguments: [:])
        XCTAssertFalse(review.isError)
        XCTAssertEqual(review.parsedText?["blocked"], .bool(false))
        XCTAssertNil(review.parsedText?["outputPath"])
        XCTAssertFalse(try XCTUnwrap(review.parsedText?["losses"]?.arrayValue).isEmpty)
        var args: [String: JSONValue] = ["outputPath": .string(url.path)]
        for approval in [nil, .string("true"), .bool(false)] as [JSONValue?] {
            args["acceptLosses"] = approval
            let refused = try await callTool(server: server, name: "export_blend", arguments: args)
            XCTAssertTrue(refused.isError)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        args["acceptLosses"] = .bool(true)
        let saved = try await callTool(server: server, name: "export_blend", arguments: args)
        XCTAssertFalse(saved.isError)
        XCTAssertEqual(saved.parsedText?["losses"], review.parsedText?["losses"])
        XCTAssertEqual(saved.parsedText?["outputPath"], .string(url.path))
        let data = try Data(contentsOf: url)
        XCTAssertTrue(data.starts(with: "BLENDER".utf8))
        let again = try await callTool(server: server, name: "export_blend", arguments: args)
        XCTAssertTrue(again.isError)
        XCTAssertEqual(try Data(contentsOf: url), data)
        let confined = MCPScriptTools(folder: folder, isConfined: true)
        let preview = MCPScriptTools(folder: folder, preview: true)
        XCTAssertNoThrow(try preview.prepare("export_blend", settings: Data("{}".utf8)))
        for tool in ["export_blend", "export_glb", "export_obj", "export_usdz", "export_stl"] {
            XCTAssertThrowsError(try preview.prepare(tool, settings: Data(#"{"outputPath":"copy.blend"}"#.utf8))) {
                XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted)
            }
        }
        XCTAssertNoThrow(try confined.prepare("export_blend", settings: Data("{}".utf8)))
        XCTAssertThrowsError(try confined.prepare("export_blend", settings: JSONEncoder().encode(args)))
    }

    func testGLBMotionPivotsAreOptionalAndReportChangedPaths() async throws {
        let schema = try XCTUnwrap(MCPToolRegistry.allSchemas.first { $0.name == "export_glb" })
        XCTAssertEqual(schema.inputSchema["properties"]?["motionPivots"]?["type"], .string("boolean"))
        XCTAssertEqual(schema.inputSchema["required"], .array([.string("outputPath")]))

        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.name == "Cube" }?.id)
        let clip = AnimationClip(name: "Orbit", endFrame: 24)
        scene.clips[clip.id] = clip
        scene.renderSettings.activeClipID = clip.id
        scene.objects[cube]?.constraints = [ObjectConstraint(kind: .orbitAround(
            targetObjectID: nil, radius: 2, speedDegreesPerSecond: 90, axis: .z, phaseDegrees: 0))]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let server = MacPolyMCPServer(host: host)
        let url = try makeTempDir().appendingPathComponent("orbit.glb")
        var args: [String: JSONValue] = ["outputPath": .string(url.path), "allowLoss": .array([.string("all")])]
        let ordinary = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertFalse(ordinary.isError)
        XCTAssertNil(ordinary.parsedText?["motionPathChanges"])
        let original = try Data(contentsOf: url)
        let pivotName = Data("Cube_MotionPivot".utf8)
        XCTAssertNil(original.range(of: pivotName))

        args["motionPivots"] = .bool(true)
        args.removeValue(forKey: "allowLoss")
        let unapproved = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertEqual(unapproved.parsedText?["code"], .string("UNAPPROVED_EXCHANGE_LOSS"))
        XCTAssertEqual(try Data(contentsOf: url), original)

        args["allowLoss"] = .array([.string("all")])
        let pivoted = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertFalse(pivoted.isError, "\(pivoted.parsedText ?? .null)")
        XCTAssertEqual(pivoted.parsedText?["motionPathChanges"], .array([.object([
            "objectID": .string(cube.uuidString),
            "originalPath": .array([.string("Cube")]),
            "exportedPath": .array([.string("Cube_MotionPivot"), .string("Cube")])
        ])]))
        XCTAssertNotNil(try Data(contentsOf: url).range(of: pivotName))

        args["motionPivots"] = .bool(false)
        let disabled = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertFalse(disabled.isError)
        XCTAssertNil(disabled.parsedText?["motionPathChanges"])
        XCTAssertEqual(try Data(contentsOf: url), original)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.objects, scene.objects)
    }

    /// A skin in the file would bend the result of the nodes, while the scene runs the nodes on the bent shape.
    func testGLBNamesNodesOnAPosedMeshAndOffersOnePose() async throws {
        let mesh = MeshHandle.cube(size: [0.4, 2, 0.4])
        var scene = DocumentSnapshot.makeEmpty(), skeleton = SkeletonResource.makeTwoBoneRig(origin: [0, -1, 0]), move = GeometryNode.fresh(.setPosition)
        move.parameters["offset"] = .vec3([0, 0.5, 0])
        let binding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: skeleton)
        var bent = skeleton.joints[1].restLocalTransform
        bent.rotation = Quatd(axis: [0, 0, 1], angleDegrees: 90)
        skeleton.poseOverrides[skeleton.joints[1].id] = bent
        let into = GeometryNode(name: "In", kind: .groupInput), out = GeometryNode(name: "Out", kind: .groupOutput)
        let graph = GeometryNodeGraph(nodes: [into, move, out], links: [
            NodeLink(fromNodeID: into.id, fromSocket: "Geometry", toNodeID: move.id, toSocket: "Geometry"),
            NodeLink(fromNodeID: move.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")], formatVersion: 2)
        let hero = SceneObject(name: "Hero", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        scene = try DocumentReducer.apply(command: .batch(commands: [
            .addObject(object: hero, mesh: mesh), .createSkeleton(skeleton: skeleton), .bindMeshToSkeleton(objectID: hero.id, binding: binding),
            .setGeometryGraph(objectID: hero.id, graph: graph)], label: "Set up"), to: scene, selection: .init()).get().snapshot
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: scene)), url = try makeTempDir().appendingPathComponent("hero.glb")
        var args: [String: JSONValue] = ["outputPath": .string(url.path), "allowLoss": .array([.string("all")])]
        let refused = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertTrue(refused.isError)
        XCTAssertTrue("\(refused.parsedText ?? .null)".contains("geometry nodes that change the posed shape"), "\(refused.parsedText ?? .null)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        args["poseFrame"] = .int(-1)
        let wrong = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertEqual(wrong.parsedText?["code"], .string("INVALID_PARAM"))
        args["poseFrame"] = .int(0)
        let posed = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertFalse(posed.isError, "\(posed.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testGLBSelectsOneClipOrAllAndRejectsMissingNamesBeforeOverwrite() async throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.name == "Cube" }?.id)
        scene.objects[cube]?.constraints = [ObjectConstraint(kind: .orbitAround(
            targetObjectID: nil, radius: 2, speedDegreesPerSecond: 90, axis: .z, phaseDegrees: 0))]
        let walk = AnimationClip(name: "Walk", endFrame: 12), pose = AnimationClip(name: "Turn", endFrame: 24)
        scene.clips = [walk.id: walk, pose.id: pose]
        scene.renderSettings.activeClipID = pose.id
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: scene))
        let url = try makeTempDir().appendingPathComponent("walk.glb")
        var args: [String: JSONValue] = ["outputPath": .string(url.path), "allowLoss": .array([.string("all")])]
        let all = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertEqual(all.parsedText?["exportedClips"], .array([.string("Turn"), .string("Walk")]))
        for key in ["Walk", walk.id.uuidString] {
            args["clip"] = .string(key)
            let one = try await callTool(server: server, name: "export_glb", arguments: args)
            XCTAssertEqual(one.parsedText?["exportedClips"], .array([.string("Walk")]))
        }
        let original = try Data(contentsOf: url)
        for key in [JSONValue.string("Missing"), .string(" "), .int(42), .null] {
            args["clip"] = key
            let refused = try await callTool(server: server, name: "export_glb", arguments: args)
            XCTAssertTrue(refused.isError)
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testGLBMotionPivotErrorsPreserveDestination() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost())
        let url = try makeTempDir().appendingPathComponent("existing.glb")
        let sentinel = Data("Keep destination".utf8)
        try sentinel.write(to: url)
        var args: [String: JSONValue] = ["outputPath": .string(url.path), "allowLoss": .array([.string("all")])]
        for invalid in [JSONValue.string("true"), .int(1), .null, .object([:]), .array([])] {
            args["motionPivots"] = invalid
            let refused = try await callTool(server: server, name: "export_glb", arguments: args)
            XCTAssertTrue(refused.isError)
            XCTAssertEqual(refused.parsedText?["code"], .string("INVALID_PARAM"))
            XCTAssertEqual(try Data(contentsOf: url), sentinel)
        }

        // A static scene has no supported motion, even with every loss approved.
        args["motionPivots"] = .bool(true)
        let blocked = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertTrue(blocked.isError)
        XCTAssertEqual(blocked.parsedText?["code"], .string("EXCHANGE_BLOCKED"))
        XCTAssertEqual(try Data(contentsOf: url), sentinel)

        args["motionPivots"] = .bool(false)
        args["overwrite"] = .string("false")
        let malformed = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertEqual(malformed.parsedText?["code"], .string("INVALID_PARAM"))
        XCTAssertEqual(try Data(contentsOf: url), sentinel)
        args["overwrite"] = .bool(false)
        let exists = try await callTool(server: server, name: "export_glb", arguments: args)
        XCTAssertEqual(exists.parsedText?["code"], .string("FILE_EXISTS"))
        XCTAssertEqual(try Data(contentsOf: url), sentinel)
    }

    // MARK: - 3. Hierarchy, Modeling, Sculpt, UV, Modifiers & Animation Tools

    func testAdditionalModelingSculptUVAnimationAndMovieTools() async throws {
        let tempDir = try makeTempDir()
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost())

        // Empty + reparent + duplicate + rename + make_unique + transform + apply_transform
        let emptyRes = try await callTool(server: server, name: "object_add_empty", arguments: ["name": .string("RootPivot")])
        XCTAssertFalse(emptyRes.isError)

        let reparentRes = try await callTool(server: server, name: "object_reparent", arguments: [
            "object": .string("Cube"),
            "parent": .string("RootPivot"),
            "preserveWorld": .bool(true)
        ])
        XCTAssertFalse(reparentRes.isError)

        let dupRes = try await callTool(server: server, name: "object_duplicate", arguments: [
            "object": .string("Cube"),
            "linked": .bool(true),
            "newName": .string("CubeClone"),
            "offset": .array([.double(3.0), .double(0.0), .double(0.0)])
        ])
        XCTAssertFalse(dupRes.isError)

        let uniqRes = try await callTool(server: server, name: "object_make_unique", arguments: ["object": .string("CubeClone")])
        XCTAssertFalse(uniqRes.isError)

        // Loop cut + UV project + UV unwrap & pack + sculpt stroke
        let loopCutRes = try await callTool(server: server, name: "mesh_loop_cut", arguments: [
            "object": .string("CubeClone"),
            "cuts": .int(2)
        ])
        XCTAssertFalse(loopCutRes.isError, "loop_cut failed: \(loopCutRes.parsedText ?? .null)")

        let uvProjRes = try await callTool(server: server, name: "uv_project", arguments: [
            "object": .string("CubeClone"),
            "method": .string("box"),
            "scale": .double(1.0)
        ])
        XCTAssertFalse(uvProjRes.isError)

        let uvUnwrapRes = try await callTool(server: server, name: "uv_unwrap_and_pack", arguments: [
            "object": .string("CubeClone"),
            "autoMarkSeams": .bool(true)
        ])
        XCTAssertFalse(uvUnwrapRes.isError, "uv_unwrap_and_pack failed: \(uvUnwrapRes.parsedText ?? .null)")

        let sculptRes = try await callTool(server: server, name: "mesh_sculpt_stroke", arguments: [
            "object": .string("CubeClone"),
            "brush": .string("inflate"),
            "points": .array([
                .array([.double(3.0), .double(1.0), .double(0.0)]),
                .array([.double(3.2), .double(1.0), .double(0.2)])
            ]),
            "radius": .double(0.8),
            "strength": .double(0.3),
            "autoTriangulate": .bool(true)
        ])
        XCTAssertFalse(sculptRes.isError, "sculpt failed: \(sculptRes.parsedText ?? .null)")
        XCTAssertEqual(sculptRes.parsedText?["autoTriangulated"]?.boolValue, true)

        // Modifier add + apply_through
        let addSubd = try await callTool(server: server, name: "modifier_add", arguments: [
            "object": .string("Cube"),
            "kind": .string("subdivide"),
            "levels": .int(1)
        ])
        XCTAssertFalse(addSubd.isError)
        let applySubd = try await callTool(server: server, name: "modifier_apply_through", arguments: [
            "object": .string("Cube"),
            "modifierName": .string("Subdivide")
        ])
        XCTAssertFalse(applySubd.isError, "apply_through failed: \(applySubd.parsedText ?? .null)")
        XCTAssertEqual(applySubd.parsedText?["remainingModifierCount"]?.intValue, 0)

        // Animation: clip_create -> keyframe_insert -> pose_evaluate -> render_movie
        let clipRes = try await callTool(server: server, name: "clip_create", arguments: [
            "name": .string("Turntable"),
            "fps": .int(24),
            "startFrame": .int(0),
            "endFrame": .int(3)
        ])
        XCTAssertFalse(clipRes.isError)

        let k0 = try await callTool(server: server, name: "keyframe_insert", arguments: [
            "clip": .string("Turntable"),
            "object": .string("RootPivot"),
            "channel": .string("rotation"),
            "frame": .int(0),
            "value": .array([.double(0), .double(0), .double(0)])
        ])
        XCTAssertFalse(k0.isError)

        let k3 = try await callTool(server: server, name: "keyframe_insert", arguments: [
            "clip": .string("Turntable"),
            "object": .string("RootPivot"),
            "channel": .string("rotation"),
            "frame": .int(3),
            "value": .array([.double(0), .double(90), .double(0)])
        ])
        XCTAssertFalse(k3.isError)

        let poseRes = try await callTool(server: server, name: "pose_evaluate", arguments: [
            "clip": .string("Turntable"),
            "frame": .int(3),
            "object": .string("CubeClone")
        ])
        XCTAssertFalse(poseRes.isError)
        XCTAssertNotNil(poseRes.parsedText?["worldPosition"])

        let movieURL = tempDir.appendingPathComponent("turntable.mp4")
        let movieRes = try await callTool(server: server, name: "render_movie", arguments: [
            "clip": .string("Turntable"),
            "startFrame": .int(0),
            "endFrame": .int(3),
            "width": .int(160),
            "height": .int(120),
            "format": .string("mp4H264"),
            "outputPath": .string(movieURL.path)
        ])
        XCTAssertFalse(movieRes.isError, "render_movie failed: \(movieRes.parsedText ?? .null)")
        XCTAssertEqual(movieRes.parsedText?["frameCount"]?.intValue, 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: movieURL.path))
    }

    // MARK: - 4. Unix-Domain Socket Live App Bridge Test

    func testMCPLiveBridgeServerAndClientOverTempUnixSocket() async throws {
        // Keep socket path short (< 104 bytes for sockaddr_un.sun_path on macOS!)
        let sockPath = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8).lowercased()).sock"
        addTeardownBlock {
            _ = Darwin.unlink(sockPath)
        }

        let host = InMemoryMCPDocumentHost(initialSnapshot: DocumentSnapshot.makeEmpty(name: "LiveAppScene"))
        let mcpServer = MacPolyMCPServer(host: host)

        let bridgeServer = MCPLiveBridgeServer(socketPath: sockPath) { line in
            await mcpServer.handleJSONRPCMessage(line)
        }
        try bridgeServer.start()
        defer { bridgeServer.stop() }

        XCTAssertTrue(bridgeServer.isRunning)
        XCTAssertTrue(MCPLiveBridgeClient.isServerReachable(socketPath: sockPath))

        // Verify strict 0600 owner-only socket permissions
        var st = stat()
        XCTAssertEqual(stat(sockPath, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)

        let client = MCPLiveBridgeClient(socketPath: sockPath)

        // 1. initialize over live Unix socket
        let initReq = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#
        let initRespStr = try XCTUnwrap(try client.sendRequest(initReq))
        let initResp = try JSONDecoder().decode(JSONValue.self, from: Data(initRespStr.utf8))
        XCTAssertEqual(initResp["result"]?["serverInfo"]?["name"]?.stringValue, "MacPoly")

        // 2. Notification returns nil cleanly
        let notifResp = try client.sendRequest(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertNil(notifResp)

        // 3. tools/call object_add_primitive mutates the live host!
        let addReq = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"object_add_primitive","arguments":{"kind":"torus","name":"LiveTorus"}}}"#
        let addRespStr = try XCTUnwrap(try client.sendRequest(addReq))
        let addResp = try JSONDecoder().decode(JSONValue.self, from: Data(addRespStr.utf8))
        XCTAssertEqual(addResp["result"]?["isError"]?.boolValue, false)

        let liveSnapAfterAdd = await host.readSnapshot()
        XCTAssertEqual(liveSnapAfterAdd.objects.count, 1)
        XCTAssertEqual(liveSnapAfterAdd.objects.values.first?.name, "LiveTorus")

        // 4. scene_inspect over live socket
        let inspectReq = #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"scene_inspect","arguments":{}}}"#
        let inspectRespStr = try XCTUnwrap(try client.sendRequest(inspectReq))
        let inspectResp = try JSONDecoder().decode(JSONValue.self, from: Data(inspectRespStr.utf8))
        let inspectText = try XCTUnwrap(inspectResp["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue)
        XCTAssertTrue(inspectText.contains("LiveTorus"))

        // 5. scene_undo over live socket restores empty scene
        let undoReq = #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"scene_undo","arguments":{}}}"#
        let undoRespStr = try XCTUnwrap(try client.sendRequest(undoReq))
        let undoResp = try JSONDecoder().decode(JSONValue.self, from: Data(undoRespStr.utf8))
        XCTAssertEqual(undoResp["result"]?["isError"]?.boolValue, false)

        let liveSnapAfterUndo = await host.readSnapshot()
        XCTAssertEqual(liveSnapAfterUndo.objects.count, 0)

        // 6. Clean stop removes socket file and marks unreachable
        bridgeServer.stop()
        XCTAssertFalse(bridgeServer.isRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sockPath))
        XCTAssertFalse(MCPLiveBridgeClient.isServerReachable(socketPath: sockPath))
    }

    // MARK: - Hostile arguments, saves and bridge lifetime

    /// Each of these once trapped, hung, or exhausted memory.
    func testOutOfRangeArgumentsAreHandledWithoutTrapping() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost())
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4").path
        let big = JSONValue.int(.max)
        let rejected: [(String, [String: JSONValue])] = [
            ("mesh_bevel", ["object": .string("Cube"), "width": .double(0.1), "segments": big]),
            ("mesh_loop_cut", ["object": .string("Cube"), "cuts": big]),
            ("mesh_cut", ["object": .string("Cube"), "points": .array([.object(["vertexID": big]), .object(["vertexID": .int(1)])])]),
            ("object_add_primitive", ["kind": .string("sphere"), "segments": big]),
            ("object_add_primitive", ["kind": .string("plane"), "segments": big]),
            ("object_add_primitive", ["kind": .string("torus"), "segments": .int(100_000), "minorSegments": .int(100_000)]),
            ("material_assign", ["object": .string("Cube"), "slot": big]),
            ("render_movie", ["outputPath": .string(movie), "endFrame": big]),
            ("render_movie", ["outputPath": .string(movie), "startFrame": .int(.min)]),
            ("render_movie", ["outputPath": .string(movie), "endFrame": .int(1 << 32)]),
            ("render_movie", ["outputPath": .string(movie), "width": big])
        ]
        for (name, arguments) in rejected {
            let reply = try await callTool(server: server, name: name, arguments: arguments)
            XCTAssertTrue(reply.isError, "\(name) accepted \(arguments)")
        }
        let accepted: [(String, [String: JSONValue])] = [
            ("object_add_procedural_tree", ["seed": big]),
            ("object_add_terrain", ["seed": big]),
            ("object_add_coral_reef", ["seed": big]),
            ("scene_print_prep_check", ["buildVolumeMM": .array([.double(-1e308), .double(1e308), .double(0)])]),
            ("geo_nodes_create_noise_displace", ["object": .string("Cube"), "scale": .double(1e308)])
        ]
        for (name, arguments) in accepted {
            let reply = try await callTool(server: server, name: name, arguments: arguments)
            XCTAssertFalse(reply.isError, "\(name): \(reply.result)")
        }
    }

    func testLateSaveAsCannotRollBackANewerCompletedSave() async throws {
        let root = try makeTempDir()
        let scene = DocumentSnapshot.makeDefault()
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let first = try await host.beginSave()
        let id = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        _ = try await host.applyCommand(.renameObject(objectID: id, newName: "Later"))
        let second = try await host.beginSave()
        let a = try PackageWriter().write(snapshot: first.snapshot, to: root.appending(path: "A.macpoly"))
        let b = try PackageWriter().write(snapshot: second.snapshot, to: root.appending(path: "B.macpoly"))
        await second.didSave(b)
        await first.didSave(a)
        let active = await host.readFileURL()
        let undo = await host.readHistorySummary()
        XCTAssertEqual(active?.path, b.url.path)
        XCTAssertFalse(undo.isDirty)

        // Undo makes an older revision current. Its subsequent save still wins.
        _ = try await host.undo()
        let third = try await host.beginSave()
        let c = try PackageWriter().write(snapshot: third.snapshot, to: root.appending(path: "C.macpoly"))
        await third.didSave(c)
        let destination = await host.readFileURL()
        XCTAssertEqual(destination?.path, c.url.path)
    }

    func testSaveCompletionCannotAdoptAReplacementWithTheSameID() async throws {
        let root = try makeTempDir()
        let scene = DocumentSnapshot.makeDefault()
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let staged = try await host.beginSave()
        let first = root.appending(path: "First.macpoly")
        let second = root.appending(path: "Second.macpoly")
        let written = try PackageWriter().write(snapshot: staged.snapshot, to: first)
        try await host.replaceDocument(snapshot: scene, selection: .init(), fileURL: second)
        await staged.didSave(written)
        let replacement = await host.readFileURL()
        XCTAssertEqual(replacement, second)
        let current = try await host.beginSave()
        await current.didSave(written)
        let adopted = await host.readFileURL()
        XCTAssertEqual(adopted?.path, first.path)
    }

    func testSceneSaveCopyCannotReplaceTheOpenProject() async throws {
        let folder = try makeTempDir()
        let source = folder.appending(path: "Shot.macpoly"), copy = folder.appending(path: "Draft.macpoly")
        let host = InMemoryMCPDocumentHost(), server = MacPolyMCPServer(host: host)
        let first = try await callTool(server: server, name: "scene_save", arguments: ["path": .string(source.path)])
        XCTAssertFalse(first.isError)
        let manifest = source.appending(path: "manifest.json")
        let original = try Data(contentsOf: manifest)
        let snapshot = await host.readSnapshot()
        let id = try XCTUnwrap(snapshot.defaultInitialSelection.activeObjectID)
        _ = try await host.applyCommand(.renameObject(objectID: id, newName: "Draft"))
        for path in [nil, source.path, copy.path] {
            var arguments: [String: JSONValue] = ["saveCopy": .bool(true)]
            if let path { arguments["path"] = .string(path) }
            let result = try await callTool(server: server, name: "scene_save", arguments: arguments)
            XCTAssertEqual(result.isError, path != copy.path)
            XCTAssertEqual(try Data(contentsOf: manifest), original)
            let active = await host.readFileURL(), history = await host.readHistorySummary()
            XCTAssertEqual(active?.path, source.path)
            XCTAssertTrue(history.isDirty)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.appending(path: "manifest.json").path))
        let saved = try await callTool(server: server, name: "scene_save")
        XCTAssertFalse(saved.isError)
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.isDirty)
    }

    func testUnreadableInitialFileIsNotAdoptedAsSaveDestination() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).macpoly")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let server = MacPolyMCPServer(initialFileURL: url)
        let reply = try await callTool(server: server, name: "scene_save")
        XCTAssertTrue(reply.isError)
        XCTAssertEqual(reply.parsedText?["code"]?.stringValue ?? "MISSING_SAVE_PATH", "MISSING_SAVE_PATH")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.path), [])
    }

    func testStoppingBridgeDisconnectsIdleClients() throws {
        let path = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8).lowercased()).sock"
        let bridge = MCPLiveBridgeServer(socketPath: path) { $0 }
        try bridge.start()
        defer { bridge.stop() }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        defer { Darwin.close(fd) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(connected, 0)
        // A round trip proves that the client was accepted before the server stops.
        XCTAssertEqual(Darwin.write(fd, "hi\n", 3), 3)
        var bytes = [UInt8](repeating: 0, count: 16)
        XCTAssertEqual(Darwin.read(fd, &bytes, bytes.count), 3)

        bridge.stop()
        XCTAssertEqual(Darwin.read(fd, &bytes, bytes.count), 0, "The connection stayed open after stop().")
    }

    func testReleasingBridgeStopsIt() throws {
        let path = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8).lowercased()).sock"
        defer { Darwin.unlink(path) }
        var bridge: MCPLiveBridgeServer? = MCPLiveBridgeServer(socketPath: path) { $0 }
        try bridge?.start()
        weak let released = bridge
        bridge = nil
        XCTAssertNil(released)
        XCTAssertFalse(MCPLiveBridgeClient.isServerReachable(socketPath: path))
    }

    func testLineReaderSplitsLongAndUnterminatedLines() throws {
        var ends: [Int32] = [0, 0]
        XCTAssertEqual(Darwin.pipe(&ends), 0)
        let long = String(repeating: "é", count: 400_000)
        let writer = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        DispatchQueue.global().async {
            writer.write(Data("first\r\n\n\(long)\nlast".utf8))
            try? writer.close()
        }
        var lines = LineReader(fd: ends[0])
        defer { Darwin.close(ends[0]) }
        XCTAssertEqual(try lines.next(), "first")
        XCTAssertEqual(try lines.next(), "")
        XCTAssertEqual(try lines.next(), long)
        XCTAssertEqual(try lines.next(), "last")
        XCTAssertNil(try lines.next())
    }

    func testBridgeFailuresAnswerRequestsButNotNotifications() throws {
        let reply = try XCTUnwrap(MCPLiveBridgeClient.errorReply(to: #"{"jsonrpc":"2.0","id":"a","method":"ping"}"#, message: "gone"))
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(reply.utf8))
        XCTAssertEqual(value["id"]?.stringValue, "a")
        XCTAssertEqual(value["error"]?["message"]?.stringValue, "gone")
        XCTAssertNil(MCPLiveBridgeClient.errorReply(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, message: "gone"))
    }

    // MARK: - 5. V1.6 Procedural Geometry & Shader Node Graph Tools

    func testProceduralGeometryAndShaderNodeGraphTools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        // 1. geo_nodes_create_scatter: deterministic placementHashHex + triangle count
        let scatter1 = try await callTool(server: server, name: "geo_nodes_create_scatter", arguments: [
            "object": .string("Cube"),
            "seed": .int(421),
            "count": .int(16),
            "minScale": .double(0.15),
            "maxScale": .double(0.35),
            "instanceKind": .string("cone")
        ])
        XCTAssertFalse(scatter1.isError, "geo_nodes_create_scatter failed: \(scatter1.parsedText ?? .null)")
        let hash1 = try XCTUnwrap(scatter1.parsedText?["placementHashHex"]?.stringValue)
        XCTAssertFalse(hash1.isEmpty)
        XCTAssertEqual(scatter1.parsedText?["instanceCount"]?.intValue, 16)
        XCTAssertGreaterThan(scatter1.parsedText?["evaluatedTriangleCount"]?.intValue ?? 0, 12)

        // Re-running with identical seed & parameters yields the exact same placementHashHex
        let scatter2 = try await callTool(server: server, name: "geo_nodes_create_scatter", arguments: [
            "object": .string("Cube"),
            "seed": .int(421),
            "count": .int(16),
            "minScale": .double(0.15),
            "maxScale": .double(0.35),
            "instanceKind": .string("cone")
        ])
        XCTAssertFalse(scatter2.isError)
        XCTAssertEqual(scatter2.parsedText?["placementHashHex"]?.stringValue, hash1)

        // Validate attached geometry graph is a valid DAG
        let valGeo = try await callTool(server: server, name: "node_graph_validate", arguments: [
            "object": .string("Cube")
        ])
        XCTAssertFalse(valGeo.isError)
        XCTAssertEqual(valGeo.parsedText?["isValid"]?.boolValue, true)
        XCTAssertGreaterThanOrEqual(valGeo.parsedText?["topologicalOrder"]?.arrayValue?.count ?? 0, 6)
        XCTAssertEqual(valGeo.parsedText?["cyclePorts"]?.arrayValue?.count, 0)

        // Noise displace & clear
        let noiseRes = try await callTool(server: server, name: "geo_nodes_create_noise_displace", arguments: [
            "object": .string("Cube"),
            "seed": .int(42),
            "scale": .double(1.5),
            "amplitude": .double(0.25),
            "detail": .int(3)
        ])
        XCTAssertFalse(noiseRes.isError, "geo_nodes_create_noise_displace failed: \(noiseRes.parsedText ?? .null)")
        XCTAssertGreaterThan(noiseRes.parsedText?["evaluatedTriangleCount"]?.intValue ?? 0, 0)

        let clearRes = try await callTool(server: server, name: "geo_nodes_clear", arguments: [
            "object": .string("Cube")
        ])
        XCTAssertFalse(clearRes.isError)
        XCTAssertEqual(clearRes.parsedText?["hadGeometryGraph"]?.boolValue, true)

        // 2. shader_nodes_create_preset("voronoi") + shader_nodes_inspect_msl
        let shaderRes = try await callTool(server: server, name: "shader_nodes_create_preset", arguments: [
            "preset": .string("voronoi"),
            "name": .string("AlienVoronoi"),
            "resolution": .int(64),
            "object": .string("Cube")
        ])
        XCTAssertFalse(shaderRes.isError, "shader_nodes_create_preset failed: \(shaderRes.parsedText ?? .null)")
        let matID = try XCTUnwrap(shaderRes.parsedText?["materialID"]?.stringValue)
        XCTAssertFalse(matID.isEmpty)
        let mslLength = try XCTUnwrap(shaderRes.parsedText?["compiledMSLLength"]?.intValue)
        XCTAssertGreaterThan(mslLength, 0)
        let baseDigest = try XCTUnwrap(shaderRes.parsedText?["baseColorSHA256"]?.stringValue)
        let mrDigest = try XCTUnwrap(shaderRes.parsedText?["metallicRoughnessSHA256"]?.stringValue)
        XCTAssertEqual(baseDigest.count, 64)
        XCTAssertEqual(mrDigest.count, 64)
        XCTAssertEqual(shaderRes.parsedText?["assignedObjectName"]?.stringValue, "Cube")

        let valShader = try await callTool(server: server, name: "node_graph_validate", arguments: [
            "material": .string(matID)
        ])
        XCTAssertFalse(valShader.isError)
        XCTAssertEqual(valShader.parsedText?["isValid"]?.boolValue, true)
        XCTAssertEqual(valShader.parsedText?["topologicalOrder"]?.arrayValue?.count, 4)

        let inspectMSL = try await callTool(server: server, name: "shader_nodes_inspect_msl", arguments: [
            "material": .string("AlienVoronoi")
        ])
        XCTAssertFalse(inspectMSL.isError, "shader_nodes_inspect_msl failed: \(inspectMSL.parsedText ?? .null)")
        let mslSource = try XCTUnwrap(inspectMSL.parsedText?["msl"]?.stringValue)
        XCTAssertFalse(mslSource.isEmpty)
        XCTAssertEqual(mslSource.count, mslLength)

        // 3. node_graph_validate detecting an explicit cycle with exact port names
        let cycleRes = try await callTool(server: server, name: "node_graph_validate", arguments: [
            "nodes": .array([
                .object(["id": .string("nodeA"), "name": .string("NoiseA")]),
                .object(["id": .string("nodeB"), "name": .string("MixB")])
            ]),
            "links": .array([
                .object([
                    "fromNodeID": .string("nodeA"),
                    "fromSocket": .string("Fac"),
                    "toNodeID": .string("nodeB"),
                    "toSocket": .string("InputA")
                ]),
                .object([
                    "fromNodeID": .string("nodeB"),
                    "fromSocket": .string("Color"),
                    "toNodeID": .string("nodeA"),
                    "toSocket": .string("Vector")
                ])
            ])
        ])
        XCTAssertFalse(cycleRes.isError)
        XCTAssertEqual(cycleRes.parsedText?["isValid"]?.boolValue, false)
        let cyclePorts = try XCTUnwrap(cycleRes.parsedText?["cyclePorts"]?.arrayValue?.compactMap(\.stringValue))
        XCTAssertTrue(cyclePorts.contains("NoiseA.Fac -> MixB.InputA"), "Expected exact cycle port, got: \(cyclePorts)")
        XCTAssertTrue(cyclePorts.contains("MixB.Color -> NoiseA.Vector"), "Expected exact cycle port, got: \(cyclePorts)")
    }

    func testV18_AreaLightAndPostProcessMCPTools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let areaRes = try await callTool(server: server, name: "add_area_light", arguments: [
            "name": .string("KeySoftbox"),
            "position": .array([.double(3.0), .double(4.0), .double(3.0)]),
            "target": .array([.double(0.0), .double(0.0), .double(0.0)]),
            "width": .double(2.5),
            "height": .double(1.8),
            "intensity": .double(24.0)
        ])
        XCTAssertFalse(areaRes.isError, "add_area_light failed: \(areaRes.parsedText ?? .null)")
        XCTAssertEqual(areaRes.parsedText?["lightKind"]?.stringValue, "area")
        XCTAssertEqual(areaRes.parsedText?["width"]?.doubleValue, 2.5)
        XCTAssertEqual(areaRes.parsedText?["height"]?.doubleValue, 1.8)

        let ppRes = try await callTool(server: server, name: "configure_post_process", arguments: [
            "preset": .string("cinema"),
            "bloomIntensity": .double(0.45),
            "exposureStops": .double(0.25),
            "realisticSurfaces": .bool(false)
        ])
        XCTAssertFalse(ppRes.isError, "configure_post_process failed: \(ppRes.parsedText ?? .null)")
        XCTAssertEqual(ppRes.parsedText?["realisticSurfaces"]?.boolValue, false)
        XCTAssertEqual(ppRes.parsedText?["isActive"]?.boolValue, true)
        XCTAssertEqual(ppRes.parsedText?["ssaoEnabled"]?.boolValue, true)
        XCTAssertEqual(ppRes.parsedText?["bloomEnabled"]?.boolValue, true)
        XCTAssertEqual(ppRes.parsedText?["fxaaEnabled"]?.boolValue, true)
        XCTAssertEqual(ppRes.parsedText?["bloomIntensity"]?.doubleValue, 0.45)
        XCTAssertEqual(ppRes.parsedText?["exposureStops"]?.doubleValue, 0.25)

        let renderRes = try await callTool(server: server, name: "render_frame", arguments: [
            "width": .int(128),
            "height": .int(96),
            "shadingMode": .string("sceneLit"),
            "samples": .int(1)
        ])
        XCTAssertFalse(renderRes.isError, "render_frame with V1.8 Post-FX + Area Light failed: \(renderRes.parsedText ?? .null)")
        XCTAssertEqual(renderRes.content.count, 2, "Expected JSON + inline PNG image block")
    }

    func testV19_ProSculptAutoRepairAndWeightPaintMCPTools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        // 1. Subdivide + ClayStrips pro sculpt stroke via MCP
        let subRes = try await callTool(server: server, name: "modifier_add", arguments: [
            "object": .string("Cube"),
            "kind": .string("subdivide"),
            "levels": .int(2)
        ])
        XCTAssertFalse(subRes.isError)
        let modID = try XCTUnwrap(subRes.parsedText?["modifierID"]?.stringValue)
        let applyRes = try await callTool(server: server, name: "modifier_apply_through", arguments: [
            "object": .string("Cube"),
            "modifierID": .string(modID)
        ])
        XCTAssertFalse(applyRes.isError)

        let sculptRes = try await callTool(server: server, name: "mesh_sculpt_stroke", arguments: [
            "object": .string("Cube"),
            "brush": .string("clayStrips"),
            "points": .array([.array([.double(0.0), .double(1.0), .double(0.0)])]),
            "radius": .double(0.6),
            "strength": .double(0.8)
        ])
        XCTAssertFalse(sculptRes.isError, "clayStrips sculpt failed: \(sculptRes.parsedText ?? .null)")

        // 2. One-click mesh_auto_repair via MCP
        let repairRes = try await callTool(server: server, name: "mesh_auto_repair", arguments: [
            "object": .string("Cube"),
            "fillHoles": .bool(true),
            "recalculateNormals": .bool(true)
        ])
        XCTAssertFalse(repairRes.isError, "mesh_auto_repair failed: \(repairRes.parsedText ?? .null)")
        XCTAssertEqual(repairRes.parsedText?["isManifoldAfter"]?.boolValue, true)
        XCTAssertEqual(repairRes.parsedText?["isWatertightAfter"]?.boolValue, true)

        // 3. Rig + bind + 3D rig_paint_weights via MCP
        let skelRes = try await callTool(server: server, name: "rig_create_skeleton", arguments: [
            "name": .string("PaintRig"),
            "upperLength": .double(1.0),
            "lowerLength": .double(1.0)
        ])
        XCTAssertFalse(skelRes.isError)
        let skelID = try XCTUnwrap(skelRes.parsedText?["skeletonID"]?.stringValue)

        let bindRes = try await callTool(server: server, name: "rig_bind_automatic_weights", arguments: [
            "object": .string("Cube"),
            "skeleton": .string(skelID)
        ])
        XCTAssertFalse(bindRes.isError)

        let paintRes = try await callTool(server: server, name: "rig_paint_weights", arguments: [
            "object": .string("Cube"),
            "joint": .string("Lower"),
            "center": .array([.double(0.0), .double(0.9), .double(0.0)]),
            "radius": .double(1.2),
            "strength": .double(1.0),
            "mode": .string("set")
        ])
        XCTAssertFalse(paintRes.isError, "rig_paint_weights failed: \(paintRes.parsedText ?? .null)")
        XCTAssertGreaterThan(paintRes.parsedText?["affectedVertexCount"]?.intValue ?? 0, 0)
        XCTAssertGreaterThan(paintRes.parsedText?["maxWeight"]?.doubleValue ?? 0.0, 0.85)
    }

    func testV20_PhysicsUSDZImportAndDeliverAssetPackageMCPTools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        // Move default Cube up to Y = 3.5 so it drops onto Y = 0
        let moveRes = try await callTool(server: server, name: "object_transform", arguments: [
            "object": .string("Cube"),
            "translation": .array([.double(0.0), .double(3.5), .double(0.0)])
        ])
        XCTAssertFalse(moveRes.isError)

        // 1. Rigid-Body Physics Bake
        let rigidRes = try await callTool(server: server, name: "physics_simulate_rigid_bodies", arguments: [
            "frameCount": .int(48),
            "fps": .int(24),
            "groundY": .double(0.0),
            "clipName": .string("DropBake")
        ])
        XCTAssertFalse(rigidRes.isError, "physics_simulate_rigid_bodies failed: \(rigidRes.parsedText ?? .null)")
        XCTAssertEqual(rigidRes.parsedText?["dynamicObjectCount"]?.intValue, 1)
        XCTAssertGreaterThan(rigidRes.parsedText?["totalCollisionContacts"]?.intValue ?? 0, 0)

        // 2. Cloth Drape Simulation on a subdivided plane
        let planeRes = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("plane"),
            "name": .string("BannerCloth"),
            "translation": .array([.double(2.5), .double(2.5), .double(0.0)]),
            "rotationDegrees": .array([.double(90.0), .double(0.0), .double(0.0)])
        ])
        XCTAssertFalse(planeRes.isError)
        let subRes = try await callTool(server: server, name: "modifier_add", arguments: [
            "object": .string("BannerCloth"),
            "kind": .string("subdivide"),
            "levels": .int(2)
        ])
        XCTAssertFalse(subRes.isError)
        let modID = try XCTUnwrap(subRes.parsedText?["modifierID"]?.stringValue)
        _ = try await callTool(server: server, name: "modifier_apply_through", arguments: [
            "object": .string("BannerCloth"),
            "modifierID": .string(modID)
        ])

        let clothRes = try await callTool(server: server, name: "physics_simulate_cloth", arguments: [
            "object": .string("BannerCloth"),
            "wind": .array([.double(0.0), .double(0.0), .double(4.0)]),
            "steps": .int(45)
        ])
        XCTAssertFalse(clothRes.isError, "physics_simulate_cloth failed: \(clothRes.parsedText ?? .null)")
        XCTAssertGreaterThan(clothRes.parsedText?["maxDisplacementMeters"]?.doubleValue ?? 0.0, 0.02)

        // 3. One-Click Deliver Asset Package (GLB + USDZ + OBJ + 2x2 Preview PNG + SHA-256 Manifest)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly-v20-deliver-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let deliverRes = try await callTool(server: server, name: "deliver_asset_package", arguments: [
            "allowLoss": .array([.string("all")]),
            "outputDirectory": .string(tmpDir.path),
            "assetName": .string("HeroProp"),
            "previewSize": .int(256),
            "includeBase64Preview": .bool(true)
        ])
        XCTAssertFalse(deliverRes.isError, "deliver_asset_package failed: \(deliverRes.parsedText ?? .null)")
        XCTAssertEqual(deliverRes.content.count, 2, "deliver_asset_package must return JSON manifest + inline 2x2 PNG preview")
        let usdzPath = tmpDir.appendingPathComponent("HeroProp.usdz").path
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("HeroProp.glb").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: usdzPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("HeroProp.obj").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("HeroProp-preview.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("HeroProp-delivery.json").path))

        // 4. Native USDZ Round-Trip Import via import_usdz MCP tool
        let importRes = try await callTool(server: server, name: "import_usdz", arguments: [
            "path": .string(usdzPath),
            "replaceScene": .bool(true)
        ])
        XCTAssertFalse(importRes.isError, "import_usdz failed: \(importRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(importRes.parsedText?["importedMeshCount"]?.intValue ?? 0, 2)
    }

    /// FBX with a skeleton and a binary USDZ, both from Blender, through the same path as the app.
    func testImportsFBXAndBinaryUSD() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Parity")
        let host = InMemoryMCPDocumentHost(), server = MacPolyMCPServer(host: host)
        let before = await host.readSnapshot()

        let rig = JSONValue.string(fixtures.appendingPathComponent("fbx/rig.fbx").path)
        let added = try await callTool(server: server, name: "import_fbx", arguments: ["path": rig])
        XCTAssertFalse(added.isError, "\(added.parsedText ?? .null)")
        XCTAssertGreaterThan(added.parsedText?["importedClipCount"]?.intValue ?? 0, 0)
        XCTAssertEqual(added.parsedText?["importedSkeletonCount"]?.intValue, 1)
        var now = await host.readSnapshot()
        XCTAssertGreaterThan(now.objects.count, before.objects.count)
        XCTAssertFalse(now.clips.isEmpty)
        _ = try await host.undo()
        now = await host.readSnapshot()
        XCTAssertEqual(now.objects, before.objects)

        let still = try await callTool(server: server, name: "import_fbx", arguments: ["path": rig, "staticOnly": .bool(true)])
        XCTAssertEqual(still.parsedText?["importedClipCount"]?.intValue, 0)
        XCTAssertEqual(still.parsedText?["importedSkeletonCount"]?.intValue, 0)
        _ = try await host.undo()

        let scene = JSONValue.string(fixtures.appendingPathComponent("usd/layers.usdz").path)
        let joined = try await callTool(server: server, name: "import_usdz", arguments: ["path": scene, "replaceScene": .bool(false)])
        XCTAssertEqual(joined.parsedText?["importedMeshCount"]?.intValue, 9, "Eight meshes and a built-in sphere.")
        now = await host.readSnapshot()
        XCTAssertTrue(Set(before.objects.keys).isSubset(of: now.objects.keys))
        let replaced = try await callTool(server: server, name: "import_usdz", arguments: ["path": scene])
        XCTAssertEqual(replaced.parsedText?["replacedScene"]?.boolValue, true)
        let after = await host.readSnapshot()
        XCTAssertTrue(Set(before.objects.keys).isDisjoint(with: after.objects.keys))

        // Refusals leave the scene alone.
        for arguments: [String: JSONValue] in [["path": scene], ["path": .string("/no/such.fbx")], [:]] {
            let refused = try await callTool(server: server, name: "import_fbx", arguments: arguments)
            XCTAssertTrue(refused.isError)
        }
        let last = await host.readSnapshot()
        XCTAssertEqual(last.revision, after.revision)
    }

    func testV22_ParametricGeneratorsAndAutoStudioStageMCPTools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        // Start empty and build a hero mechanical assembly
        _ = try await callTool(server: server, name: "scene_new", arguments: ["template": .string("empty"), "name": .string("StudioShowcase")])

        let boxRes = try await callTool(server: server, name: "object_add_rounded_box", arguments: [
            "name": .string("Enclosure"),
            "width": .double(1.8),
            "height": .double(0.6),
            "depth": .double(1.4),
            "bevelRadius": .double(0.18),
            "segments": .int(3),
            "translation": .array([.double(0.0), .double(0.3), .double(0.0)])
        ])
        XCTAssertFalse(boxRes.isError, "object_add_rounded_box failed: \(boxRes.parsedText ?? .null)")
        XCTAssertGreaterThan(boxRes.parsedText?["faceCount"]?.intValue ?? 0, 100)

        let gearRes = try await callTool(server: server, name: "object_add_gear", arguments: [
            "name": .string("SpurGear"),
            "teeth": .int(16),
            "outerRadius": .double(0.65),
            "innerRadius": .double(0.50),
            "thickness": .double(0.22),
            "boreRadius": .double(0.18),
            "translation": .array([.double(-0.2), .double(0.71), .double(0.0)])
        ])
        XCTAssertFalse(gearRes.isError, "object_add_gear failed: \(gearRes.parsedText ?? .null)")
        XCTAssertEqual(gearRes.parsedText?["teeth"]?.intValue, 16)

        let helixRes = try await callTool(server: server, name: "object_add_helix", arguments: [
            "name": .string("CoilSpring"),
            "radius": .double(0.25),
            "pitch": .double(0.22),
            "turns": .double(3.5),
            "wireRadius": .double(0.04),
            "translation": .array([.double(0.55), .double(0.60), .double(0.25)])
        ])
        XCTAssertFalse(helixRes.isError, "object_add_helix failed: \(helixRes.parsedText ?? .null)")
        XCTAssertGreaterThan(helixRes.parsedText?["faceCount"]?.intValue ?? 0, 100)

        // Stage the entire scene in 1 atomic MCP tool call
        let stageRes = try await callTool(server: server, name: "studio_stage_scene", arguments: [
            "style": .string("darkDramatic"),
            "includeCyclorama": .bool(true)
        ])
        XCTAssertFalse(stageRes.isError, "studio_stage_scene failed: \(stageRes.parsedText ?? .null)")
        XCTAssertEqual(stageRes.parsedText?["style"]?.stringValue, "darkDramatic")
        XCTAssertEqual(stageRes.parsedText?["lightIDs"]?.arrayValue?.count, 3)

        // Render via hardware Metal Path Tracer using the auto-framed Hero Camera
        let renderRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(8),
            "bounces": .int(4),
            "denoise": .bool(true)
        ])
        XCTAssertFalse(renderRes.isError, "Path-traced render of Auto Studio Stage failed: \(renderRes.parsedText ?? .null)")
        XCTAssertEqual(renderRes.parsedText?["camera"]?.stringValue, "StudioStage_HeroCamera")
    }

    func testV23_SimpleDeformDisplaceAnd360TurntableMCPTools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        // Subdivide + Twist + Displace the default Cube non-destructively
        let subRes = try await callTool(server: server, name: "modifier_add", arguments: [
            "object": .string("Cube"),
            "kind": .string("subdivide"),
            "levels": .int(2)
        ])
        XCTAssertFalse(subRes.isError)

        let twistRes = try await callTool(server: server, name: "modifier_add", arguments: [
            "object": .string("Cube"),
            "kind": .string("simpleDeform"),
            "deformMode": .string("twist"),
            "axis": .string("y"),
            "angleDegrees": .double(120.0)
        ])
        XCTAssertFalse(twistRes.isError, "simpleDeform twist failed: \(twistRes.parsedText ?? .null)")

        let dispRes = try await callTool(server: server, name: "modifier_add", arguments: [
            "object": .string("Cube"),
            "kind": .string("displace"),
            "strength": .double(0.1),
            "noiseScale": .double(2.8),
            "octaves": .int(4)
        ])
        XCTAssertFalse(dispRes.isError, "displace failed: \(dispRes.parsedText ?? .null)")

        // Bake stack cleanly via modifier_apply_through
        let applyRes = try await callTool(server: server, name: "modifier_apply_through", arguments: [
            "object": .string("Cube")
        ])
        XCTAssertFalse(applyRes.isError, "modifier_apply_through failed: \(applyRes.parsedText ?? .null)")
        XCTAssertGreaterThan(applyRes.parsedText?["faceCount"]?.intValue ?? 0, 100)

        // Create 1-click 360° Turntable Orbit Camera clip
        let ttRes = try await callTool(server: server, name: "animation_create_turntable", arguments: [
            "mode": .string("orbitCamera"),
            "frameCount": .int(36),
            "fps": .int(24),
            "clipName": .string("ProductSpin360")
        ])
        XCTAssertFalse(ttRes.isError, "animation_create_turntable failed: \(ttRes.parsedText ?? .null)")
        XCTAssertEqual(ttRes.parsedText?["clipName"]?.stringValue, "ProductSpin360")
        XCTAssertEqual(ttRes.parsedText?["trackCount"]?.intValue, 2)
        XCTAssertNotNil(ttRes.parsedText?["cameraObjectID"]?.stringValue)

        // V2.4 One-Click Smart UV Auto-Seam, LSCM Unwrap & Texel Equalizer
        let uvRes = try await callTool(server: server, name: "uv_smart_unwrap", arguments: [
            "object": .string("Cube"),
            "angleThresholdDegrees": .double(45.0),
            "textureSize": .int(2048),
            "equalizeTexelDensity": .bool(true)
        ])
        XCTAssertFalse(uvRes.isError, "uv_smart_unwrap failed: \(uvRes.parsedText ?? .null)")
        XCTAssertGreaterThan(uvRes.parsedText?["autoSeamEdgeCount"]?.intValue ?? 0, 0)
        XCTAssertGreaterThan(uvRes.parsedText?["uvCoverageFraction"]?.doubleValue ?? 0.0, 0.05)

        // V2.5 Architectural & Organic Generators via MCP
        let colRes = try await callTool(server: server, name: "object_add_fluted_column", arguments: [
            "name": .string("DoricColumn"),
            "height": .double(3.0),
            "fluteCount": .int(16)
        ])
        XCTAssertFalse(colRes.isError, "object_add_fluted_column failed: \(colRes.parsedText ?? .null)")
        XCTAssertGreaterThan(colRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        let stairRes = try await callTool(server: server, name: "object_add_spiral_staircase", arguments: [
            "name": .string("AtriumStairs"),
            "stepCount": .int(12),
            "totalHeight": .double(2.8),
            "includeHandrail": .bool(true)
        ])
        XCTAssertFalse(stairRes.isError, "object_add_spiral_staircase failed: \(stairRes.parsedText ?? .null)")
        XCTAssertGreaterThan(stairRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        let treeRes = try await callTool(server: server, name: "object_add_procedural_tree", arguments: [
            "name": .string("CourtyardTree"),
            "height": .double(3.5),
            "branchDepth": .int(2),
            "seed": .int(421)
        ])
        XCTAssertFalse(treeRes.isError, "object_add_procedural_tree failed: \(treeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(treeRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        // V2.6 Procedural Multi-Biome Terrain & Articulated IK Character Rig via MCP
        let terrainRes = try await callTool(server: server, name: "object_add_terrain", arguments: [
            "name": .string("AlpineRange"),
            "style": .string("alpinePeaks"),
            "resolution": .int(24),
            "seed": .int(421)
        ])
        XCTAssertFalse(terrainRes.isError, "object_add_terrain failed: \(terrainRes.parsedText ?? .null)")
        XCTAssertGreaterThan(terrainRes.parsedText?["faceCount"]?.intValue ?? 0, 1000)

        let botRes = try await callTool(server: server, name: "rig_add_articulated_character", arguments: [
            "name": .string("HeroBot"),
            "pose": .string("heroWave")
        ])
        XCTAssertFalse(botRes.isError, "rig_add_articulated_character failed: \(botRes.parsedText ?? .null)")
        XCTAssertEqual(botRes.parsedText?["jointCount"]?.intValue, 15)
        XCTAssertEqual(botRes.parsedText?["ikConstraintCount"]?.intValue, 1)

        // V2.7 Precision Layout (scene_align_and_distribute) & Cinema Camera Framing (camera_frame_subject)
        let alignRes = try await callTool(server: server, name: "scene_align_and_distribute", arguments: [
            "objects": .array([.string("DoricColumn"), .string("AtriumStairs"), .string("HeroBot")]),
            "operation": .string("distributeX"),
            "spacing": .double(0.8)
        ])
        XCTAssertFalse(alignRes.isError, "scene_align_and_distribute failed: \(alignRes.parsedText ?? .null)")
        XCTAssertEqual(alignRes.parsedText?["affectedObjectCount"]?.intValue, 3)

        let frameRes = try await callTool(server: server, name: "camera_frame_subject", arguments: [
            "name": .string("MacroHeroCam"),
            "objects": .array([.string("HeroBot")]),
            "azimuthDegrees": .double(25.0),
            "elevationDegrees": .double(15.0),
            "focalLengthMM": .double(85.0),
            "distanceScale": .double(2.4)
        ])
        XCTAssertFalse(frameRes.isError, "camera_frame_subject failed: \(frameRes.parsedText ?? .null)")
        let focusDist = try XCTUnwrap(frameRes.parsedText?["focusDistance"]?.doubleValue)
        XCTAssertGreaterThan(focusDist, 1.0)

        // Verify 7-blade cinema bokeh Path Tracer renders cleanly with shallow DoF
        let bokehRender = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(8),
            "apertureFStop": .double(2.0),
            "focusDistance": .double(focusDist)
        ])
        XCTAssertFalse(bokehRender.isError, "7-blade cinema bokeh render failed: \(bokehRender.parsedText ?? .null)")

        // V2.8 Native Binary/ASCII STL Exchange & 3D Print-Prep Validator
        let stlHost = InMemoryMCPDocumentHost()
        let stlServer = MacPolyMCPServer(host: stlHost)
        _ = try await callTool(server: stlServer, name: "scene_new", arguments: ["template": .string("empty"), "name": .string("PrintPart")])
        _ = try await callTool(server: stlServer, name: "object_add_gear", arguments: [
            "name": .string("PrintGear"),
            "teeth": .int(16),
            "outerRadius": .double(0.05),
            "innerRadius": .double(0.038),
            "thickness": .double(0.015),
            "boreRadius": .double(0.012)
        ])
        let prepRes = try await callTool(server: stlServer, name: "scene_print_prep_check", arguments: [
            "buildVolumeMM": .array([.double(256), .double(256), .double(256)])
        ])
        XCTAssertFalse(prepRes.isError, "scene_print_prep_check failed: \(prepRes.parsedText ?? .null)")
        XCTAssertEqual(prepRes.parsedText?["isPrintReady"]?.boolValue, true)
        XCTAssertGreaterThan(prepRes.parsedText?["totalVolumeCubicCM"]?.doubleValue ?? 0.0, 20.0)
        XCTAssertGreaterThan(prepRes.parsedText?["estimatedPLAMassGrams"]?.doubleValue ?? 0.0, 5.0)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly-v28-stl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let binSTL = tmpDir.appendingPathComponent("gear.stl").path
        let refusedSTL = try await callTool(server: stlServer, name: "export_stl", arguments: ["outputPath": .string(binSTL)])
        XCTAssertTrue(refusedSTL.isError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: binSTL))
        let expBin = try await callTool(server: stlServer, name: "export_stl", arguments: [
            "outputPath": .string(binSTL), "unitScale": .double(1000.0), "ascii": .bool(false),
            "allowLoss": .array([.string("all")])])
        XCTAssertFalse(expBin.isError, "Binary export_stl failed: \(expBin.parsedText ?? .null)")
        XCTAssertGreaterThan(expBin.parsedText?["triangleCount"]?.intValue ?? 0, 200)

        let impBin = try await callTool(server: stlServer, name: "import_stl", arguments: ["path": .string(binSTL), "unitScale": .double(0.001), "name": .string("ReimportedGear")])
        XCTAssertFalse(impBin.isError, "Binary import_stl failed: \(impBin.parsedText ?? .null)")
        XCTAssertEqual(impBin.parsedText?["isWatertight"]?.boolValue, true)

        // V2.9 Physically-Based Exponential Height Fog (Raster + Path Tracer)
        let atmoRes = try await callTool(server: server, name: "configure_atmosphere", arguments: [
            "preset": .string("goldenMist"),
            "fogDensity": .double(0.08),
            "fogHeightFalloff": .double(0.35)
        ])
        XCTAssertFalse(atmoRes.isError, "configure_atmosphere failed: \(atmoRes.parsedText ?? .null)")
        XCTAssertEqual(atmoRes.parsedText?["isActive"]?.boolValue, true)
        XCTAssertEqual(atmoRes.parsedText?["fogDensity"]?.doubleValue ?? 0.0, 0.08, accuracy: 1e-6)

        let fogRaster = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("raster"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120)
        ])
        XCTAssertFalse(fogRaster.isError, "V2.9 height fog raster render failed: \(fogRaster.parsedText ?? .null)")

        let fogPT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(8)
        ])
        XCTAssertFalse(fogPT.isError, "V2.9 height fog path tracer render failed: \(fogPT.parsedText ?? .null)")

        // V3.0 Precision Gemstone, Archway & Geodesic Dome Generators
        let gemRes = try await callTool(server: server, name: "object_add_gemstone", arguments: [
            "name": .string("HeroDiamond"),
            "cut": .string("brilliant"),
            "radius": .double(0.45),
            "facets": .int(16),
            "restOnY0": .bool(true)
        ])
        XCTAssertFalse(gemRes.isError, "object_add_gemstone failed: \(gemRes.parsedText ?? .null)")

        let archRes = try await callTool(server: server, name: "object_add_archway", arguments: [
            "name": .string("GothicNiche"),
            "style": .string("gothic"),
            "span": .double(2.2),
            "height": .double(3.2)
        ])
        XCTAssertFalse(archRes.isError, "object_add_archway failed: \(archRes.parsedText ?? .null)")

        let domeRes = try await callTool(server: server, name: "object_add_geodesic_dome", arguments: [
            "name": .string("CrystalCloche"),
            "radius": .double(1.0),
            "subdivisions": .int(2),
            "hemisphere": .bool(true),
            "wallThickness": .double(0.03)
        ])
        XCTAssertFalse(domeRes.isError, "object_add_geodesic_dome failed: \(domeRes.parsedText ?? .null)")

        // V3.1 Spectral Optical Dispersion ("Diamond Fire") material creation + Path Tracer render
        let dispMatRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("FireDiamond"),
            "baseColor": .array([.double(0.98), .double(0.99), .double(1.0), .double(1.0)]),
            "transmission": .double(0.96),
            "ior": .double(2.417),
            "dispersion": .double(0.90)
        ])
        XCTAssertFalse(dispMatRes.isError, "Dispersion material_create failed: \(dispMatRes.parsedText ?? .null)")
        XCTAssertEqual(dispMatRes.parsedText?["dispersion"]?.doubleValue ?? 0.0, 0.90, accuracy: 1e-6)
        _ = try await callTool(server: server, name: "material_assign", arguments: [
            "object": .string("HeroDiamond"),
            "material": .string("FireDiamond")
        ])
        let dispRender = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(8),
            "bounces": .int(6)
        ])
        XCTAssertFalse(dispRender.isError, "V3.1 spectral dispersion Path Tracer render failed: \(dispRender.parsedText ?? .null)")

        // V3.2 Venetian Arched Bridge, Gondola Boat & Canal Lantern Post MCP Tools
        let bridgeRes = try await callTool(server: server, name: "object_add_arched_bridge", arguments: [
            "name": .string("CanalBridge"),
            "span": .double(5.5),
            "width": .double(2.0)
        ])
        XCTAssertFalse(bridgeRes.isError, "object_add_arched_bridge failed: \(bridgeRes.parsedText ?? .null)")

        let boatRes = try await callTool(server: server, name: "object_add_boat_hull", arguments: [
            "name": .string("Gondola"),
            "length": .double(3.6),
            "beam": .double(0.85)
        ])
        XCTAssertFalse(boatRes.isError, "object_add_boat_hull failed: \(boatRes.parsedText ?? .null)")

        let postRes = try await callTool(server: server, name: "object_add_lantern_post", arguments: [
            "name": .string("CanalLamp"),
            "height": .double(3.0)
        ])
        XCTAssertFalse(postRes.isError, "object_add_lantern_post failed: \(postRes.parsedText ?? .null)")

        // V3.3 Product Design Generators + Scatter + Batch Material Replace (100 MCP Tools Milestone!)
        let wineRes = try await callTool(server: server, name: "object_add_wine_glass", arguments: [
            "name": .string("CrystalGoblet")
        ])
        XCTAssertFalse(wineRes.isError, "object_add_wine_glass failed: \(wineRes.parsedText ?? .null)")

        let chairRes = try await callTool(server: server, name: "object_add_midcentury_chair", arguments: [
            "name": .string("LoungeChair")
        ])
        XCTAssertFalse(chairRes.isError, "object_add_midcentury_chair failed: \(chairRes.parsedText ?? .null)")

        let lampRes = try await callTool(server: server, name: "object_add_pendant_lamp", arguments: [
            "name": .string("BrassPendant")
        ])
        XCTAssertFalse(lampRes.isError, "object_add_pendant_lamp failed: \(lampRes.parsedText ?? .null)")

        let scatterRes = try await callTool(server: server, name: "scene_scatter_objects", arguments: [
            "sourceObject": .string("CrystalGoblet"),
            "count": .int(5),
            "radius": .double(1.2),
            "seed": .int(77)
        ])
        XCTAssertFalse(scatterRes.isError, "scene_scatter_objects failed: \(scatterRes.parsedText ?? .null)")
        XCTAssertEqual(scatterRes.parsedText?["scatteredCount"]?.intValue, 5)

        let swapMatA = try await callTool(server: server, name: "material_create", arguments: ["name": .string("SwapMatA")])
        let swapMatB = try await callTool(server: server, name: "material_create", arguments: ["name": .string("SwapMatB")])
        XCTAssertFalse(swapMatA.isError || swapMatB.isError)
        _ = try await callTool(server: server, name: "material_assign", arguments: ["object": .string("CrystalGoblet"), "material": .string("SwapMatA")])
        let batchSwap = try await callTool(server: server, name: "scene_batch_material_replace", arguments: [
            "fromMaterial": .string("SwapMatA"),
            "toMaterial": .string("SwapMatB")
        ])
        XCTAssertFalse(batchSwap.isError, "scene_batch_material_replace failed: \(batchSwap.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(batchSwap.parsedText?["replacedSlotCount"]?.intValue ?? 0, 1)

        // V3.4 Physical Thin-Film Iridescence (Raster + Path Tracer)
        let iridMat = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("AnodizedTi"),
            "baseColor": .array([.double(0.78), .double(0.82), .double(0.88), .double(1.0)]),
            "metallic": .double(0.95),
            "roughness": .double(0.14),
            "iridescence": .double(0.95),
            "iridescenceThicknessNM": .double(430.0)
        ])
        XCTAssertFalse(iridMat.isError, "Iridescent material_create failed: \(iridMat.parsedText ?? .null)")
        XCTAssertEqual(iridMat.parsedText?["iridescence"]?.doubleValue ?? 0.0, 0.95, accuracy: 1e-6)
        XCTAssertEqual(iridMat.parsedText?["iridescenceThicknessNM"]?.doubleValue ?? 0.0, 430.0, accuracy: 1e-6)
        _ = try await callTool(server: server, name: "material_assign", arguments: [
            "object": .string("CrystalCloche"),
            "material": .string("AnodizedTi")
        ])
        let iridRaster = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("raster"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120)
        ])
        XCTAssertFalse(iridRaster.isError, "V3.4 iridescence raster render failed: \(iridRaster.parsedText ?? .null)")
        let iridPT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(8)
        ])
        XCTAssertFalse(iridPT.isError, "V3.4 iridescence Path Tracer render failed: \(iridPT.parsedText ?? .null)")

        // V3.5 Watertight Staunton Chess Pieces & Full Atomic Chess Set (102 Tools!)
        let knightRes = try await callTool(server: server, name: "object_add_chess_piece", arguments: [
            "piece": .string("knight"),
            "name": .string("HeroKnight")
        ])
        XCTAssertFalse(knightRes.isError, "object_add_chess_piece failed: \(knightRes.parsedText ?? .null)")

        let chessHost = InMemoryMCPDocumentHost()
        let chessServer = MacPolyMCPServer(host: chessHost)
        _ = try await callTool(server: chessServer, name: "scene_new", arguments: ["template": .string("empty"), "name": .string("ChessBoard")])
        let setRes = try await callTool(server: chessServer, name: "scene_add_chess_set", arguments: [
            "style": .string("luxuryGoldObsidian"),
            "midGamePose": .bool(true)
        ])
        XCTAssertFalse(setRes.isError, "scene_add_chess_set failed: \(setRes.parsedText ?? .null)")
        XCTAssertEqual(setRes.parsedText?["pieceCount"]?.intValue, 32)

        // V3.6 Concert Grand Piano & Tufted Concert Bench (104 Tools!)
        let pianoRes = try await callTool(server: server, name: "object_add_grand_piano", arguments: [
            "name": .string("SteinwayGrand"),
            "lidAngleDegrees": .double(38.0)
        ])
        XCTAssertFalse(pianoRes.isError, "object_add_grand_piano failed: \(pianoRes.parsedText ?? .null)")
        let benchRes = try await callTool(server: server, name: "object_add_piano_bench", arguments: [
            "name": .string("ConcertBench")
        ])
        XCTAssertFalse(benchRes.isError, "object_add_piano_bench failed: \(benchRes.parsedText ?? .null)")

        // V3.7 Coastal Lighthouse & Sea-Cliff Island (106 Tools!) + Adaptive Variance Path Tracer
        let lhRes = try await callTool(server: server, name: "object_add_lighthouse", arguments: [
            "name": .string("CapeBeacon"),
            "height": .double(9.5)
        ])
        XCTAssertFalse(lhRes.isError, "object_add_lighthouse failed: \(lhRes.parsedText ?? .null)")
        let cliffRes = try await callTool(server: server, name: "object_add_cliff_island", arguments: [
            "name": .string("BasaltHeadland"),
            "radius": .double(6.0),
            "height": .double(3.0)
        ])
        XCTAssertFalse(cliffRes.isError, "object_add_cliff_island failed: \(cliffRes.parsedText ?? .null)")
        let adaptivePT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(32)
        ])
        XCTAssertFalse(adaptivePT.isError, "V3.7 adaptive variance Path Tracer render failed: \(adaptivePT.parsedText ?? .null)")

        // V3.8 Zero-Texture 3D Procedural Surface Shaders (marble/woodGrain/checker/brushedMetal/terrazzo)
        for (patName, scaleVal) in [("marble", 2.0), ("woodGrain", 3.2), ("checker", 1.5), ("brushedMetal", 5.0), ("terrazzo", 2.8)] {
            let patMat = try await callTool(server: server, name: "material_create", arguments: [
                "name": .string("Proc_\(patName)"),
                "baseColor": .array([.double(0.88), .double(0.85), .double(0.80), .double(1.0)]),
                "metallic": .double(patName == "brushedMetal" ? 0.95 : 0.0),
                "roughness": .double(0.22),
                "surfacePattern": .string(patName),
                "patternScale": .double(scaleVal)
            ])
            XCTAssertFalse(patMat.isError, "V3.8 material_create(\(patName)) failed: \(patMat.parsedText ?? .null)")
            XCTAssertEqual(patMat.parsedText?["surfacePattern"]?.stringValue, patName)
            XCTAssertEqual(patMat.parsedText?["patternScale"]?.doubleValue ?? 0.0, scaleVal, accuracy: 1e-6)
        }
        _ = try await callTool(server: server, name: "material_assign", arguments: [
            "object": .string("CapeBeacon"),
            "material": .string("Proc_marble")
        ])
        let procRaster = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("raster"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120)
        ])
        XCTAssertFalse(procRaster.isError, "V3.8 procedural surface raster render failed: \(procRaster.parsedText ?? .null)")
        let procPT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("MacroHeroCam"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(8)
        ])
        XCTAssertFalse(procPT.isError, "V3.8 procedural surface Path Tracer render failed: \(procPT.parsedText ?? .null)")

        // V3.9 Botanical Conservatory Generators (108 Tools!) + 3D Procedural Micro-Bump Normals
        let fountainRes = try await callTool(server: server, name: "object_add_fountain", arguments: [
            "name": .string("CourtyardFountain"),
            "basinRadius": .double(1.6),
            "height": .double(2.4),
            "tiers": .int(2)
        ])
        XCTAssertFalse(fountainRes.isError, "object_add_fountain failed: \(fountainRes.parsedText ?? .null)")
        let planterRes = try await callTool(server: server, name: "object_add_planter", arguments: [
            "name": .string("TerracottaUrn"),
            "radius": .double(0.5),
            "height": .double(0.75)
        ])
        XCTAssertFalse(planterRes.isError, "object_add_planter failed: \(planterRes.parsedText ?? .null)")
    }

    func testV40_To_V48_CinemaShadersLightingAndGenerators() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("V4HeroCam"),
            "position": .array([.double(5.0), .double(4.0), .double(8.0)]),
            "target": .array([.double(0.0), .double(1.0), .double(0.0)]),
            "setActive": .bool(true)
        ])

        // V4.0 Traditional East-Asian Architectural Generators (110 Native MCP Tools Milestone!)
        let pagodaRes = try await callTool(server: server, name: "object_add_pagoda_roof", arguments: [
            "name": .string("TempleRoof"),
            "width": .double(4.8),
            "depth": .double(4.8),
            "height": .double(1.5)
        ])
        XCTAssertFalse(pagodaRes.isError, "object_add_pagoda_roof failed: \(pagodaRes.parsedText ?? .null)")
        let toriiRes = try await callTool(server: server, name: "object_add_torii_gate", arguments: [
            "name": .string("ShrineTorii"),
            "span": .double(3.4),
            "height": .double(4.4)
        ])
        XCTAssertFalse(toriiRes.isError, "object_add_torii_gate failed: \(toriiRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 112, "Expected 112+ native MCP tools in V4.1")

        // V4.1 Physically-Based Subsurface Scattering (SSS) + Teapot & Beeswax Candle (112 Tools!)
        let jadeMat = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("ImperialJadeSSS"),
            "baseColor": .array([.double(0.08), .double(0.42), .double(0.24), .double(1.0)]),
            "roughness": .double(0.14),
            "subsurface": .double(0.80),
            "subsurfaceColor": .array([.double(0.20), .double(0.95), .double(0.45)])
        ])
        XCTAssertFalse(jadeMat.isError, "V4.1 SSS material_create failed: \(jadeMat.parsedText ?? .null)")
        XCTAssertEqual(jadeMat.parsedText?["subsurface"]?.doubleValue ?? 0.0, 0.80, accuracy: 1e-6)
        let teapotRes = try await callTool(server: server, name: "object_add_ceramic_teapot", arguments: [
            "name": .string("JadeTeapot"),
            "bodyMaterial": .string("ImperialJadeSSS")
        ])
        XCTAssertFalse(teapotRes.isError, "object_add_ceramic_teapot failed: \(teapotRes.parsedText ?? .null)")
        let candleRes = try await callTool(server: server, name: "object_add_pillar_candle", arguments: [
            "name": .string("BeeswaxCandle")
        ])
        XCTAssertFalse(candleRes.isError, "object_add_pillar_candle failed: \(candleRes.parsedText ?? .null)")
        let sssPT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("V4HeroCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(sssPT.isError, "V4.1 SSS Path Tracer render failed: \(sssPT.parsedText ?? .null)")

        // V4.2 AgX Cinema Filmic Tone Mapping + Concept Hypercar & Forged Alloy Wheel (114 Tools!)
        let agxPP = try await callTool(server: server, name: "configure_post_process", arguments: [
            "preset": .string("cinema"),
            "toneMapper": .string("agx")
        ])
        XCTAssertFalse(agxPP.isError, "V4.2 configure_post_process(agx) failed: \(agxPP.parsedText ?? .null)")
        XCTAssertEqual(agxPP.parsedText?["toneMapper"]?.stringValue, "agx")
        let carRes = try await callTool(server: server, name: "object_add_concept_supercar", arguments: [
            "name": .string("ApexHypercar")
        ])
        XCTAssertFalse(carRes.isError, "object_add_concept_supercar failed: \(carRes.parsedText ?? .null)")
        let wheelRes = try await callTool(server: server, name: "object_add_alloy_wheel", arguments: [
            "name": .string("ForgedWheel")
        ])
        XCTAssertFalse(wheelRes.isError, "object_add_alloy_wheel failed: \(wheelRes.parsedText ?? .null)")
        let agxPT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("V4HeroCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(agxPT.isError, "V4.2 AgX Path Tracer render failed: \(agxPT.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 116, "Expected 116+ native MCP tools in V4.3")

        // V4.3 Ashlar Brick Masonry & 2x2 Twill Carbon Weave + Castle Keep & Battlement Wall (116 Tools!)
        for pat in ["brick", "carbonWeave"] {
            let pRes = try await callTool(server: server, name: "material_create", arguments: [
                "name": .string("V43_\(pat)"),
                "baseColor": .array([.double(0.45), .double(0.42), .double(0.38), .double(1.0)]),
                "roughness": .double(0.65),
                "surfacePattern": .string(pat),
                "patternScale": .double(1.8)
            ])
            XCTAssertFalse(pRes.isError, "V4.3 material_create(\(pat)) failed: \(pRes.parsedText ?? .null)")
        }
        let towerRes = try await callTool(server: server, name: "object_add_castle_tower", arguments: [
            "name": .string("HighlandKeep"),
            "stoneMaterial": .string("V43_brick")
        ])
        XCTAssertFalse(towerRes.isError, "object_add_castle_tower failed: \(towerRes.parsedText ?? .null)")
        let wallRes = try await callTool(server: server, name: "object_add_battlement_wall", arguments: [
            "name": .string("CurtainWall"),
            "material": .string("V43_brick")
        ])
        XCTAssertFalse(wallRes.isError, "object_add_battlement_wall failed: \(wallRes.parsedText ?? .null)")

        // V4.4 Leica-style Rangefinder Camera & Prime Cinema Lens (118 Native MCP Tools!)
        let camBodyRes = try await callTool(server: server, name: "object_add_vintage_camera", arguments: [
            "name": .string("LeicaM11"),
            "gripMaterial": .string("V43_carbonWeave")
        ])
        XCTAssertFalse(camBodyRes.isError, "object_add_vintage_camera failed: \(camBodyRes.parsedText ?? .null)")
        let lensRes = try await callTool(server: server, name: "object_add_camera_lens", arguments: [
            "name": .string("Summilux50mm")
        ])
        XCTAssertFalse(lensRes.isError, "object_add_camera_lens failed: \(lensRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 118, "Expected 118+ native MCP tools in V4.4")

        // V4.5 Arctic Aurora Night HDRI + Classical Stradivarius Violin & Pernambuco Bow (120 Native MCP Tools Milestone!)
        let auroraEnv = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("auroraNight"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(auroraEnv.isError, "V4.5 auroraNight environment_set failed: \(auroraEnv.parsedText ?? .null)")
        let violinRes = try await callTool(server: server, name: "object_add_violin", arguments: [
            "name": .string("Stradivarius1715")
        ])
        XCTAssertFalse(violinRes.isError, "object_add_violin failed: \(violinRes.parsedText ?? .null)")
        let bowRes = try await callTool(server: server, name: "object_add_violin_bow", arguments: [
            "name": .string("TourteBow")
        ])
        XCTAssertFalse(bowRes.isError, "object_add_violin_bow failed: \(bowRes.parsedText ?? .null)")
        let auroraPT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("V4HeroCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(auroraPT.isError, "V4.5 Aurora Night Path Tracer render failed: \(auroraPT.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 120, "Expected 120+ native MCP tools in V4.5")

        // V4.6 Anamorphic Cinema Glare & Chromatic Aberration + Sailing Yacht & Harbor Pier (122 Tools!)
        let anamPP = try await callTool(server: server, name: "configure_post_process", arguments: [
            "preset": .string("cinema"),
            "toneMapper": .string("agx"),
            "anamorphicGlare": .double(0.65),
            "chromaticAberration": .double(0.25)
        ])
        XCTAssertFalse(anamPP.isError, "V4.6 configure_post_process failed: \(anamPP.parsedText ?? .null)")
        XCTAssertEqual(anamPP.parsedText?["anamorphicGlare"]?.doubleValue ?? 0.0, 0.65, accuracy: 1e-4)
        XCTAssertEqual(anamPP.parsedText?["chromaticAberration"]?.doubleValue ?? 0.0, 0.25, accuracy: 1e-4)
        let yachtRes = try await callTool(server: server, name: "object_add_sailing_yacht", arguments: [
            "name": .string("AegeanSloop")
        ])
        XCTAssertFalse(yachtRes.isError, "object_add_sailing_yacht failed: \(yachtRes.parsedText ?? .null)")
        let pierRes = try await callTool(server: server, name: "object_add_harbor_pier", arguments: [
            "name": .string("SantoriniJetty")
        ])
        XCTAssertFalse(pierRes.isError, "object_add_harbor_pier failed: \(pierRes.parsedText ?? .null)")
        let anamPT = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("V4HeroCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(anamPT.isError, "V4.6 Anamorphic Glare Path Tracer render failed: \(anamPT.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 122, "Expected 122+ native MCP tools in V4.6")

        // V4.7 Intelligent Scene Health Audit, One-Click Auto-Light Director & Art-Deco Metropolis (126 Tools!)
        let towerRes47 = try await callTool(server: server, name: "object_add_art_deco_skyscraper", arguments: [
            "name": .string("ChryslerSpire")
        ])
        XCTAssertFalse(towerRes47.isError, "object_add_art_deco_skyscraper failed: \(towerRes47.parsedText ?? .null)")
        let rocketRes = try await callTool(server: server, name: "object_add_retro_rocket", arguments: [
            "name": .string("LunaStarliner")
        ])
        XCTAssertFalse(rocketRes.isError, "object_add_retro_rocket failed: \(rocketRes.parsedText ?? .null)")
        let auditRes = try await callTool(server: server, name: "scene_health_audit", arguments: [:])
        XCTAssertFalse(auditRes.isError, "scene_health_audit failed: \(auditRes.parsedText ?? .null)")
        XCTAssertGreaterThan(auditRes.parsedText?["totalTriangles"]?.intValue ?? 0, 1000)
        let autoLightRes = try await callTool(server: server, name: "scene_auto_light", arguments: [
            "mood": .string("neonCyberpunk"),
            "replaceExistingLights": .bool(false)
        ])
        XCTAssertFalse(autoLightRes.isError, "scene_auto_light failed: \(autoLightRes.parsedText ?? .null)")
        XCTAssertEqual(autoLightRes.parsedText?["mood"]?.stringValue, "neonCyberpunk")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 126, "Expected 126+ native MCP tools in V4.7")

        // V4.8 Water Ripples & Hammered Metal 3D Shaders + Express Steam Locomotive & Stone Viaduct (128 Tools!)
        for pat in ["waterRipples", "hammeredMetal"] {
            let pRes = try await callTool(server: server, name: "material_create", arguments: [
                "name": .string("V48_\(pat)"),
                "baseColor": .array([.double(0.75), .double(0.45), .double(0.25), .double(1.0)]),
                "roughness": .double(0.12),
                "surfacePattern": .string(pat),
                "patternScale": .double(2.0)
            ])
            XCTAssertFalse(pRes.isError, "V4.8 material_create(\(pat)) failed: \(pRes.parsedText ?? .null)")
        }
        let locoRes = try await callTool(server: server, name: "object_add_steam_locomotive", arguments: [
            "name": .string("HighlandExpress"),
            "brassMaterial": .string("V48_hammeredMetal")
        ])
        XCTAssertFalse(locoRes.isError, "object_add_steam_locomotive failed: \(locoRes.parsedText ?? .null)")
        let viaductRes = try await callTool(server: server, name: "object_add_stone_viaduct", arguments: [
            "name": .string("GlenfinnanViaduct")
        ])
        XCTAssertFalse(viaductRes.isError, "object_add_stone_viaduct failed: \(viaductRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 128, "Expected 128+ native MCP tools in V4.8")

        // V4.9 Monumental Pyramid & Classical Granite Obelisk (130 Native MCP Tools Milestone!)
        let pyrRes = try await callTool(server: server, name: "object_add_pyramid", arguments: [
            "name": .string("KhufuPyramid")
        ])
        XCTAssertFalse(pyrRes.isError, "object_add_pyramid failed: \(pyrRes.parsedText ?? .null)")
        let obRes = try await callTool(server: server, name: "object_add_obelisk", arguments: [
            "name": .string("LuxorObelisk")
        ])
        XCTAssertFalse(obRes.isError, "object_add_obelisk failed: \(obRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 130, "Expected 130+ native MCP tools in V4.9")

        // V5.0 Hex Mosaic Shader + Montgolfier Hot-Air Balloon & Versailles Crystal Chandelier (132 Tools!)
        let hexMat = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("V50_HexMosaic"),
            "baseColor": .array([.double(0.14), .double(0.55), .double(0.62), .double(1.0)]),
            "roughness": .double(0.16),
            "surfacePattern": .string("hexMosaic"),
            "patternScale": .double(2.5)
        ])
        XCTAssertFalse(hexMat.isError, "V5.0 hexMosaic material_create failed: \(hexMat.parsedText ?? .null)")
        let balloonRes = try await callTool(server: server, name: "object_add_hot_air_balloon", arguments: [
            "name": .string("MontgolfierHero")
        ])
        XCTAssertFalse(balloonRes.isError, "object_add_hot_air_balloon failed: \(balloonRes.parsedText ?? .null)")
        let chandRes = try await callTool(server: server, name: "object_add_chandelier", arguments: [
            "name": .string("VersaillesChandelier")
        ])
        XCTAssertFalse(chandRes.isError, "object_add_chandelier failed: \(chandRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 132, "Expected 132+ native MCP tools in V5.0")
    }

    func testV51_CinemaColorGradingAndPalaceAtelier() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let ppRes = try await callTool(server: server, name: "configure_post_process", arguments: [
            "toneMapper": .string("agx"),
            "colorLook": .string("kodak2383"),
            "filmGrain": .double(0.18),
            "anamorphicGlare": .double(0.42),
            "vignetteIntensity": .double(0.18)
        ])
        XCTAssertFalse(ppRes.isError, "V5.1 configure_post_process failed: \(ppRes.parsedText ?? .null)")
        XCTAssertEqual(ppRes.parsedText?["colorLook"]?.stringValue, "kodak2383")
        XCTAssertEqual(ppRes.parsedText?["filmGrain"]?.doubleValue ?? 0.0, 0.18, accuracy: 1e-4)

        let shelfRes = try await callTool(server: server, name: "object_add_bookshelf", arguments: [
            "name": .string("VersaillesLibraryCase"),
            "translation": .array([.double(-2.8), .double(0.0), .double(-3.0)])
        ])
        XCTAssertFalse(shelfRes.isError, "object_add_bookshelf failed: \(shelfRes.parsedText ?? .null)")
        XCTAssertGreaterThan(shelfRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let hearthRes = try await callTool(server: server, name: "object_add_fireplace", arguments: [
            "name": .string("CarraraHearth"),
            "translation": .array([.double(0.0), .double(0.0), .double(-3.2)])
        ])
        XCTAssertFalse(hearthRes.isError, "object_add_fireplace failed: \(hearthRes.parsedText ?? .null)")
        XCTAssertGreaterThan(hearthRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("BallroomCam"),
            "position": .array([.double(0.0), .double(1.8), .double(4.2)]),
            "target": .array([.double(0.0), .double(1.4), .double(-3.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("BallroomCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V5.1 Kodak 2383 Path Tracer render failed: \(ptRes.parsedText ?? .null)")

        // Verify .macpoly round-trip persistence of V5.1 colorLook + filmGrain
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly-v51-\(UUID().uuidString).macpoly").path
        defer { try? FileManager.default.removeItem(atPath: tmpFile) }
        let saveRes = try await callTool(server: server, name: "scene_save", arguments: ["path": .string(tmpFile)])
        XCTAssertFalse(saveRes.isError, "V5.1 scene_save failed: \(saveRes.parsedText ?? .null)")
        let reopenHost = InMemoryMCPDocumentHost()
        let reopenServer = MacPolyMCPServer(host: reopenHost)
        let openRes = try await callTool(server: reopenServer, name: "scene_open", arguments: ["path": .string(tmpFile)])
        XCTAssertFalse(openRes.isError, "V5.1 scene_open failed: \(openRes.parsedText ?? .null)")
        let reopenedSnap = await reopenHost.readSnapshot()
        XCTAssertEqual(reopenedSnap.environment.postProcess.colorLook, .kodak2383)
        XCTAssertEqual(reopenedSnap.environment.postProcess.filmGrain, 0.18, accuracy: 1e-4)

        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 134, "Expected 134+ native MCP tools in V5.1")
    }

    func testV52_StainedGlassAndDeepSeaGenerators() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let sgMat = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("CathedralRoseGlass"),
            "baseColor": .array([.double(0.85), .double(0.45), .double(0.75), .double(1.0)]),
            "roughness": .double(0.06),
            "transmission": .double(0.88),
            "surfacePattern": .string("stainedGlass"),
            "patternScale": .double(2.0)
        ])
        XCTAssertFalse(sgMat.isError, "V5.2 stainedGlass material_create failed: \(sgMat.parsedText ?? .null)")
        XCTAssertEqual(sgMat.parsedText?["surfacePattern"]?.stringValue, "stainedGlass")

        let subRes = try await callTool(server: server, name: "object_add_submersible", arguments: [
            "name": .string("NautilusAlvin"),
            "viewportMaterial": .string("CathedralRoseGlass")
        ])
        XCTAssertFalse(subRes.isError, "object_add_submersible failed: \(subRes.parsedText ?? .null)")
        XCTAssertGreaterThan(subRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let coralRes = try await callTool(server: server, name: "object_add_coral_reef", arguments: [
            "name": .string("AbyssalReef"),
            "translation": .array([.double(2.6), .double(0.0), .double(-1.2)])
        ])
        XCTAssertFalse(coralRes.isError, "object_add_coral_reef failed: \(coralRes.parsedText ?? .null)")
        XCTAssertGreaterThan(coralRes.parsedText?["faceCount"]?.intValue ?? 0, 400)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("AbyssCam"),
            "position": .array([.double(3.0), .double(2.2), .double(5.5)]),
            "target": .array([.double(0.0), .double(1.2), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("AbyssCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V5.2 stainedGlass + DeepSea Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 136, "Expected 136+ native MCP tools in V5.2")
    }

    func testV53_140ToolsDamascusTurntableAndPaletteHarmonize() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let damMat = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("TamahaganeDamascus"),
            "baseColor": .array([.double(0.76), .double(0.80), .double(0.85), .double(1.0)]),
            "metallic": .double(0.98),
            "roughness": .double(0.14),
            "surfacePattern": .string("damascusSteel"),
            "patternScale": .double(3.0)
        ])
        XCTAssertFalse(damMat.isError, "V5.3 damascusSteel material_create failed: \(damMat.parsedText ?? .null)")
        XCTAssertEqual(damMat.parsedText?["surfacePattern"]?.stringValue, "damascusSteel")

        let katanaRes = try await callTool(server: server, name: "object_add_katana", arguments: [
            "name": .string("MasamuneKatana"),
            "bladeMaterial": .string("TamahaganeDamascus")
        ])
        XCTAssertFalse(katanaRes.isError, "object_add_katana failed: \(katanaRes.parsedText ?? .null)")
        XCTAssertGreaterThan(katanaRes.parsedText?["faceCount"]?.intValue ?? 0, 400)

        let globeRes = try await callTool(server: server, name: "object_add_antique_globe", arguments: [
            "name": .string("RenaissanceGlobe"),
            "translation": .array([.double(1.2), .double(0.0), .double(-0.4)])
        ])
        XCTAssertFalse(globeRes.isError, "object_add_antique_globe failed: \(globeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(globeRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let harmRes = try await callTool(server: server, name: "scene_palette_harmonize", arguments: [
            "palette": .string("warmMuseum"),
            "strength": .double(0.35)
        ])
        XCTAssertFalse(harmRes.isError, "scene_palette_harmonize failed: \(harmRes.parsedText ?? .null)")
        XCTAssertEqual(harmRes.parsedText?["colorLook"]?.stringValue, "kodak2383")

        // Verify 1-click Hardware Ray-Traced 360° Turntable MP4 export via MCP!
        let tmpMP4 = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly-v53-turntable-\(UUID().uuidString).mp4").path
        defer { try? FileManager.default.removeItem(atPath: tmpMP4) }
        let mp4Res = try await callTool(server: server, name: "render_turntable_mp4", arguments: [
            "outputPath": .string(tmpMP4),
            "frames": .int(8),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(2)
        ])
        XCTAssertFalse(mp4Res.isError, "render_turntable_mp4 failed: \(mp4Res.parsedText ?? .null)")
        XCTAssertEqual(mp4Res.parsedText?["frames"]?.intValue, 8)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpMP4))
        XCTAssertGreaterThan(mp4Res.parsedText?["bytes"]?.intValue ?? 0, 1024)

        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 140, "Expected 140+ native MCP tools in V5.3!")
    }

    func testV54_CircuitTraceAndOrbitalAerospace() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let pcbMat = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("SolarCircuitPCB"),
            "baseColor": .array([.double(0.04), .double(0.16), .double(0.32), .double(1.0)]),
            "metallic": .double(0.55),
            "roughness": .double(0.18),
            "surfacePattern": .string("circuitTrace"),
            "patternScale": .double(2.6)
        ])
        XCTAssertFalse(pcbMat.isError, "V5.4 circuitTrace material_create failed: \(pcbMat.parsedText ?? .null)")
        XCTAssertEqual(pcbMat.parsedText?["surfacePattern"]?.stringValue, "circuitTrace")

        let satRes = try await callTool(server: server, name: "object_add_satellite", arguments: [
            "name": .string("VoyagerRelay"),
            "solarMaterial": .string("SolarCircuitPCB")
        ])
        XCTAssertFalse(satRes.isError, "object_add_satellite failed: \(satRes.parsedText ?? .null)")
        XCTAssertGreaterThan(satRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let roverRes = try await callTool(server: server, name: "object_add_lunar_rover", arguments: [
            "name": .string("ArtemisRover"),
            "translation": .array([.double(0.0), .double(0.0), .double(3.5)])
        ])
        XCTAssertFalse(roverRes.isError, "object_add_lunar_rover failed: \(roverRes.parsedText ?? .null)")
        XCTAssertGreaterThan(roverRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("LunarCam"),
            "position": .array([.double(4.0), .double(2.5), .double(8.5)]),
            "target": .array([.double(0.0), .double(1.2), .double(1.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("LunarCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V5.4 circuitTrace + Orbital Aerospace Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 142, "Expected 142+ native MCP tools in V5.4!")
    }

    func testV55_15ShadersAndVictorianHeritage() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        for pat in ["scales", "herringbone"] {
            let pRes = try await callTool(server: server, name: "material_create", arguments: [
                "name": .string("V55_\(pat)"),
                "baseColor": .array([.double(0.32), .double(0.24), .double(0.18), .double(1.0)]),
                "roughness": .double(0.24),
                "surfacePattern": .string(pat),
                "patternScale": .double(2.2)
            ])
            XCTAssertFalse(pRes.isError, "V5.5 material_create(\(pat)) failed: \(pRes.parsedText ?? .null)")
            XCTAssertEqual(pRes.parsedText?["surfacePattern"]?.stringValue, pat)
        }

        let towerRes = try await callTool(server: server, name: "object_add_clock_tower", arguments: [
            "name": .string("ElizabethClockTower"),
            "stoneMaterial": .string("V55_scales")
        ])
        XCTAssertFalse(towerRes.isError, "object_add_clock_tower failed: \(towerRes.parsedText ?? .null)")
        XCTAssertGreaterThan(towerRes.parsedText?["faceCount"]?.intValue ?? 0, 400)

        let tramRes = try await callTool(server: server, name: "object_add_streetcar", arguments: [
            "name": .string("LisbonTram28"),
            "translation": .array([.double(4.5), .double(0.0), .double(5.0)]),
            "trimMaterial": .string("V55_herringbone")
        ])
        XCTAssertFalse(tramRes.isError, "object_add_streetcar failed: \(tramRes.parsedText ?? .null)")
        XCTAssertGreaterThan(tramRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("LondonCam"),
            "position": .array([.double(6.0), .double(3.0), .double(16.0)]),
            "target": .array([.double(0.0), .double(6.0), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("LondonCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V5.5 15-shader Victorian Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 144, "Expected 144+ native MCP tools in V5.5!")
    }

    func testV56_CosmicNebulaHDRIBiplaneAndTiffanyLamp() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let envRes = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("cosmicNebula"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envRes.isError, "V5.6 cosmicNebula environment_set failed: \(envRes.parsedText ?? .null)")

        let planeRes = try await callTool(server: server, name: "object_add_biplane", arguments: [
            "name": .string("RedBaronBiplane")
        ])
        XCTAssertFalse(planeRes.isError, "object_add_biplane failed: \(planeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(planeRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let lampRes = try await callTool(server: server, name: "object_add_tiffany_lamp", arguments: [
            "name": .string("ArtNouveauTiffany"),
            "translation": .array([.double(2.2), .double(0.0), .double(1.0)])
        ])
        XCTAssertFalse(lampRes.isError, "object_add_tiffany_lamp failed: \(lampRes.parsedText ?? .null)")
        XCTAssertGreaterThan(lampRes.parsedText?["faceCount"]?.intValue ?? 0, 400)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("NebulaCam"),
            "position": .array([.double(5.5), .double(3.0), .double(7.5)]),
            "target": .array([.double(0.0), .double(1.4), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("NebulaCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V5.6 cosmicNebula Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 146, "Expected 146+ native MCP tools in V5.6!")
    }

    func testV57_150ToolsMilestoneHarpObservatoryOrbitAndBundle() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let harpRes = try await callTool(server: server, name: "object_add_concert_harp", arguments: [
            "name": .string("LyonHealyHarp")
        ])
        XCTAssertFalse(harpRes.isError, "object_add_concert_harp failed: \(harpRes.parsedText ?? .null)")
        XCTAssertGreaterThan(harpRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let obsRes = try await callTool(server: server, name: "object_add_observatory_dome", arguments: [
            "name": .string("GriffithRotunda"),
            "translation": .array([.double(5.5), .double(0.0), .double(-6.0)])
        ])
        XCTAssertFalse(obsRes.isError, "object_add_observatory_dome failed: \(obsRes.parsedText ?? .null)")
        XCTAssertGreaterThan(obsRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let rigRes = try await callTool(server: server, name: "camera_create_orbit_ring", arguments: [
            "prefix": .string("StudioOrbit"),
            "focalLengthMM": .double(32.0)
        ])
        XCTAssertFalse(rigRes.isError, "camera_create_orbit_ring failed: \(rigRes.parsedText ?? .null)")
        XCTAssertEqual(rigRes.parsedText?["cameras"]?.arrayValue?.count, 5)

        let tmpBundle = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly-v57-bundle-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpBundle) }
        let bundleRes = try await callTool(server: server, name: "scene_export_showcase_bundle", arguments: [
            "allowLoss": .array([.string("all")]),
            "outputDirectory": .string(tmpBundle.path),
            "bundleName": .string("HarpObservatoryTest"),
            "width": .int(160),
            "height": .int(120),
            "spp": .int(4),
            "bounces": .int(4)
        ])
        XCTAssertFalse(bundleRes.isError, "scene_export_showcase_bundle failed: \(bundleRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpBundle.appendingPathComponent("HarpObservatoryTest.usdz").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpBundle.appendingPathComponent("HarpObservatoryTest.glb").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpBundle.appendingPathComponent("HarpObservatoryTest_Beauty.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpBundle.appendingPathComponent("bundle-manifest.json").path))
        try assertSortedKeys(tmpBundle.appendingPathComponent("bundle-manifest.json"))

        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 150, "Expected 150+ native MCP tools in V5.7 Milestone!")
    }

    func testV58_152ToolsAirshipGalleonFiligreeAndCrackedIce() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let filRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("BaroqueFiligree"),
            "baseColor": .array([.double(0.32), .double(0.06), .double(0.09), .double(1.0)]),
            "metallic": .double(0.60),
            "roughness": .double(0.24),
            "surfacePattern": .string("goldFiligree"),
            "patternScale": .double(1.8)
        ])
        XCTAssertFalse(filRes.isError, "goldFiligree material creation failed: \(filRes.parsedText ?? .null)")

        let iceRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("GlacialCrackedIce"),
            "baseColor": .array([.double(0.45), .double(0.82), .double(0.96), .double(1.0)]),
            "roughness": .double(0.14),
            "subsurface": .double(0.42),
            "surfacePattern": .string("crackedIce"),
            "patternScale": .double(1.5)
        ])
        XCTAssertFalse(iceRes.isError, "crackedIce material creation failed: \(iceRes.parsedText ?? .null)")

        let airRes = try await callTool(server: server, name: "object_add_airship", arguments: [
            "name": .string("JulesVerneDirigible"),
            "envelopeMaterial": .string("BaroqueFiligree"),
            "translation": .array([.double(-2.5), .double(4.5), .double(-3.0)])
        ])
        XCTAssertFalse(airRes.isError, "object_add_airship failed: \(airRes.parsedText ?? .null)")
        XCTAssertGreaterThan(airRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let galRes = try await callTool(server: server, name: "object_add_galleon", arguments: [
            "name": .string("ArcticGalleon"),
            "hullMaterial": .string("GlacialCrackedIce"),
            "translation": .array([.double(2.5), .double(0.0), .double(-2.0)])
        ])
        XCTAssertFalse(galRes.isError, "object_add_galleon failed: \(galRes.parsedText ?? .null)")
        XCTAssertGreaterThan(galRes.parsedText?["faceCount"]?.intValue ?? 0, 600)

        _ = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("auroraNight"),
            "hdriVisibleInBackground": .bool(true)
        ])
        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("ArcticCam"),
            "position": .array([.double(0.0), .double(3.5), .double(14.0)]),
            "target": .array([.double(0.0), .double(3.5), .double(-2.5)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("ArcticCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V5.8 Path Tracer render with shaders #16/#17 failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.goldFiligree.shaderCode, 16)
        XCTAssertEqual(ProceduralSurfacePattern.crackedIce.shaderCode, 17)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 152, "Expected 152+ native MCP tools in V5.8!")
    }

    func testV59_156ToolsPipeOrganRoseWindowCausticsGroundAndContactSheet() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let glassRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("CausticStainedGlass"),
            "baseColor": .array([.double(0.88), .double(0.54), .double(0.88), .double(1.0)]),
            "roughness": .double(0.04),
            "transmission": .double(0.94),
            "ior": .double(1.52),
            "surfacePattern": .string("stainedGlass"),
            "patternScale": .double(1.4)
        ])
        XCTAssertFalse(glassRes.isError)

        let knitRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("SanctuaryKnit"),
            "baseColor": .array([.double(0.56), .double(0.08), .double(0.12), .double(1.0)]),
            "roughness": .double(0.82),
            "surfacePattern": .string("knittedFabric"),
            "patternScale": .double(2.2)
        ])
        XCTAssertFalse(knitRes.isError)

        let cobbleRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("CathedralCobbles"),
            "baseColor": .array([.double(0.46), .double(0.44), .double(0.40), .double(1.0)]),
            "roughness": .double(0.46),
            "surfacePattern": .string("cobblestone"),
            "patternScale": .double(1.6)
        ])
        XCTAssertFalse(cobbleRes.isError)

        // Add floating organ, then snap cleanly to ground Y=0 via scene_auto_place_on_ground
        let organRes = try await callTool(server: server, name: "object_add_pipe_organ", arguments: [
            "name": .string("NotreDameOrgan"),
            "translation": .array([.double(0.0), .double(1.75), .double(-3.0)])
        ])
        XCTAssertFalse(organRes.isError, "object_add_pipe_organ failed: \(organRes.parsedText ?? .null)")
        XCTAssertGreaterThan(organRes.parsedText?["faceCount"]?.intValue ?? 0, 1200)

        let groundRes = try await callTool(server: server, name: "scene_auto_place_on_ground", arguments: [
            "objects": .array([.string("NotreDameOrgan")]),
            "groundY": .double(0.0)
        ])
        XCTAssertFalse(groundRes.isError)
        XCTAssertEqual(groundRes.parsedText?["adjustedCount"]?.intValue, 1)

        let roseRes = try await callTool(server: server, name: "object_add_rose_window", arguments: [
            "name": .string("WestRoseWindow"),
            "glassMaterial": .string("CausticStainedGlass"),
            "translation": .array([.double(-3.5), .double(1.2), .double(0.0)]),
            "rotationDegrees": .array([.double(0.0), .double(90.0), .double(0.0)])
        ])
        XCTAssertFalse(roseRes.isError, "object_add_rose_window failed: \(roseRes.parsedText ?? .null)")
        XCTAssertGreaterThan(roseRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("plane"),
            "name": .string("NaveFloor"),
            "size": .double(16.0),
            "material": .string("CathedralCobbles")
        ])
        _ = try await callTool(server: server, name: "object_add_light", arguments: [
            "name": .string("RoseSun"),
            "kind": .string("directional"),
            "position": .array([.double(-10.0), .double(6.0), .double(0.0)]),
            "target": .array([.double(0.0), .double(0.0), .double(0.0)]),
            "intensity": .double(4.0),
            "castsShadows": .bool(true)
        ])

        let sheetRes = try await callTool(server: server, name: "render_pathtraced_contact_sheet", arguments: [
            "width": .int(320),
            "height": .int(240),
            "spp": .int(4),
            "bounces": .int(4),
            "includeBase64Image": .bool(false)
        ])
        XCTAssertFalse(sheetRes.isError, "render_pathtraced_contact_sheet failed: \(sheetRes.parsedText ?? .null)")
        XCTAssertEqual(sheetRes.parsedText?["views"]?.arrayValue?.count, 4)
        XCTAssertEqual(ProceduralSurfacePattern.knittedFabric.shaderCode, 18)
        XCTAssertEqual(ProceduralSurfacePattern.cobblestone.shaderCode, 19)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 156, "Expected 156+ native MCP tools in V5.9!")
    }

    func testV60_160ToolsMilestoneGazeboBridgeBackdropAudit8LUTsAnd20Shaders() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let zelRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("AlhambraZellige"),
            "baseColor": .array([.double(0.10), .double(0.54), .double(0.62), .double(1.0)]),
            "roughness": .double(0.12),
            "clearcoat": .double(1.0),
            "surfacePattern": .string("moroccanZellige"),
            "patternScale": .double(1.8)
        ])
        XCTAssertFalse(zelRes.isError, "moroccanZellige material creation failed: \(zelRes.parsedText ?? .null)")

        let gazRes = try await callTool(server: server, name: "object_add_gazebo", arguments: [
            "name": .string("AlhambraPavilion"),
            "stoneMaterial": .string("AlhambraZellige")
        ])
        XCTAssertFalse(gazRes.isError, "object_add_gazebo failed: \(gazRes.parsedText ?? .null)")
        XCTAssertGreaterThan(gazRes.parsedText?["faceCount"]?.intValue ?? 0, 700)

        let brRes = try await callTool(server: server, name: "object_add_pagoda_bridge", arguments: [
            "name": .string("MoonBridge"),
            "translation": .array([.double(-5.2), .double(0.0), .double(1.0)])
        ])
        XCTAssertFalse(brRes.isError, "object_add_pagoda_bridge failed: \(brRes.parsedText ?? .null)")
        XCTAssertGreaterThan(brRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let bgRes = try await callTool(server: server, name: "scene_create_studio_backdrop", arguments: [
            "name": .string("CoveSweep")
        ])
        XCTAssertFalse(bgRes.isError, "scene_create_studio_backdrop failed: \(bgRes.parsedText ?? .null)")

        let auditRes = try await callTool(server: server, name: "scene_audit_materials", arguments: [:])
        XCTAssertFalse(auditRes.isError)
        XCTAssertGreaterThanOrEqual(auditRes.parsedText?["proceduralShaderCount"]?.intValue ?? 0, 1)

        // Verify all 8 Cinema Color Grading Film Look LUTs + 6-point starburst glare
        let ppRes = try await callTool(server: server, name: "configure_post_process", arguments: [
            "toneMapper": .string("agx"),
            "colorLook": .string("goldenHour"),
            "anamorphicGlare": .double(0.65),
            "filmGrain": .double(0.10)
        ])
        XCTAssertFalse(ppRes.isError)
        XCTAssertEqual(ppRes.parsedText?["colorLook"]?.stringValue, "goldenHour")

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("V60Cam"),
            "position": .array([.double(2.0), .double(3.5), .double(11.0)]),
            "target": .array([.double(-1.5), .double(1.8), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("V60Cam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.0 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.moroccanZellige.shaderCode, 20)
        XCTAssertEqual(ColorGradeLook.allCases.count, 9)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 160, "Expected 160+ native MCP tools in V6.0 Grand Milestone!")
    }

    func testV61_162ToolsObsidianLavaAztecCarvingMayanPyramidAndGramophone() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let lavaRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("VolcanicMagma"),
            "baseColor": .array([.double(0.22), .double(0.20), .double(0.20), .double(1.0)]),
            "roughness": .double(0.72),
            "surfacePattern": .string("obsidianLava"),
            "patternScale": .double(0.85)
        ])
        XCTAssertFalse(lavaRes.isError)

        let azRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("AztecRelief"),
            "baseColor": .array([.double(0.56), .double(0.48), .double(0.38), .double(1.0)]),
            "roughness": .double(0.74),
            "surfacePattern": .string("aztecCarving"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(azRes.isError)

        let pyrRes = try await callTool(server: server, name: "object_add_mayan_pyramid", arguments: [
            "name": .string("ElCastillo"),
            "stoneMaterial": .string("AztecRelief")
        ])
        XCTAssertFalse(pyrRes.isError, "object_add_mayan_pyramid failed: \(pyrRes.parsedText ?? .null)")
        XCTAssertGreaterThan(pyrRes.parsedText?["faceCount"]?.intValue ?? 0, 1200)

        let gramRes = try await callTool(server: server, name: "object_add_gramophone", arguments: [
            "name": .string("VictorPhonograph"),
            "translation": .array([.double(7.5), .double(0.0), .double(2.0)])
        ])
        XCTAssertFalse(gramRes.isError, "object_add_gramophone failed: \(gramRes.parsedText ?? .null)")
        XCTAssertGreaterThan(gramRes.parsedText?["faceCount"]?.intValue ?? 0, 800)

        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("plane"),
            "name": .string("MagmaCaldera"),
            "size": .double(24.0),
            "material": .string("VolcanicMagma")
        ])
        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("VolcanicCam"),
            "position": .array([.double(0.0), .double(5.0), .double(16.0)]),
            "target": .array([.double(0.0), .double(3.5), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("VolcanicCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.1 obsidianLava Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.obsidianLava.shaderCode, 21)
        XCTAssertEqual(ProceduralSurfacePattern.aztecCarving.shaderCode, 22)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 162, "Expected 162+ native MCP tools in V6.1!")
    }

    func testV62_164ToolsJukeboxEspressoCyberNeonAndArtDecoChevron() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let decoRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("GatsbyFanWall"),
            "baseColor": .array([.double(0.04), .double(0.28), .double(0.22), .double(1.0)]),
            "metallic": .double(0.45),
            "roughness": .double(0.18),
            "surfacePattern": .string("artDecoChevron"),
            "patternScale": .double(1.5)
        ])
        XCTAssertFalse(decoRes.isError)

        let neonRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("CyberMatrix"),
            "baseColor": .array([.double(0.10), .double(0.12), .double(0.18), .double(1.0)]),
            "roughness": .double(0.22),
            "surfacePattern": .string("bioluminescentCircuit"),
            "patternScale": .double(1.8)
        ])
        XCTAssertFalse(neonRes.isError)

        let jukeRes = try await callTool(server: server, name: "object_add_jukebox", arguments: [
            "name": .string("Wurlitzer1015"),
            "woodMaterial": .string("GatsbyFanWall")
        ])
        XCTAssertFalse(jukeRes.isError, "object_add_jukebox failed: \(jukeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(jukeRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let espRes = try await callTool(server: server, name: "object_add_espresso_machine", arguments: [
            "name": .string("FaemaE61"),
            "chromeMaterial": .string("CyberMatrix"),
            "translation": .array([.double(1.6), .double(0.0), .double(0.0)])
        ])
        XCTAssertFalse(espRes.isError, "object_add_espresso_machine failed: \(espRes.parsedText ?? .null)")
        XCTAssertGreaterThan(espRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("JazzCam"),
            "position": .array([.double(0.8), .double(1.2), .double(3.6)]),
            "target": .array([.double(0.8), .double(0.7), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("JazzCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.2 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.bioluminescentCircuit.shaderCode, 23)
        XCTAssertEqual(ProceduralSurfacePattern.artDecoChevron.shaderCode, 24)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 164, "Expected 164+ native MCP tools in V6.2!")
    }

    func testV63_168ToolsHoverBikeKioskRadialMirrorAnd25thShader() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let holoRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("HoloFoil"),
            "baseColor": .array([.double(0.85), .double(0.88), .double(0.98), .double(1.0)]),
            "metallic": .double(0.94),
            "roughness": .double(0.08),
            "surfacePattern": .string("holographicPrism"),
            "patternScale": .double(2.2)
        ])
        XCTAssertFalse(holoRes.isError)

        let bikeRes = try await callTool(server: server, name: "object_add_hover_bike", arguments: [
            "name": .string("KanedaSpeeder"),
            "bodyMaterial": .string("HoloFoil")
        ])
        XCTAssertFalse(bikeRes.isError, "object_add_hover_bike failed: \(bikeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(bikeRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let kioskRes = try await callTool(server: server, name: "object_add_cyber_kiosk", arguments: [
            "name": .string("RamenStall"),
            "translation": .array([.double(4.0), .double(0.0), .double(-2.0)])
        ])
        XCTAssertFalse(kioskRes.isError, "object_add_cyber_kiosk failed: \(kioskRes.parsedText ?? .null)")
        XCTAssertGreaterThan(kioskRes.parsedText?["faceCount"]?.intValue ?? 0, 400)

        let mirRes = try await callTool(server: server, name: "scene_mirror_object", arguments: [
            "object": .string("RamenStall"),
            "axis": .string("x"),
            "pivot": .double(0.0)
        ])
        XCTAssertFalse(mirRes.isError, "scene_mirror_object failed: \(mirRes.parsedText ?? .null)")

        let radRes = try await callTool(server: server, name: "scene_duplicate_radial", arguments: [
            "object": .string("KanedaSpeeder"),
            "count": .int(4),
            "radius": .double(3.5)
        ])
        XCTAssertFalse(radRes.isError, "scene_duplicate_radial failed: \(radRes.parsedText ?? .null)")
        XCTAssertEqual(radRes.parsedText?["count"]?.intValue, 4)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("CyberCam"),
            "position": .array([.double(0.0), .double(2.2), .double(8.5)]),
            "target": .array([.double(0.0), .double(1.0), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("CyberCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.3 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.holographicPrism.shaderCode, 25)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 168, "Expected 168+ native MCP tools in V6.3!")
    }

    func testV64_172ToolsMarsFrontier10HDRIDomesAndShaders26_27() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("MarsTest")])

        let regRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("MarsRegolith"),
            "baseColor": .array([.double(0.62), .double(0.22), .double(0.10), .double(1.0)]),
            "roughness": .double(0.88),
            "surfacePattern": .string("crackedEarth"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(regRes.isError, "crackedEarth material failed: \(regRes.parsedText ?? .null)")

        let ratRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("RattanWeave"),
            "baseColor": .array([.double(0.72), .double(0.52), .double(0.28), .double(1.0)]),
            "roughness": .double(0.55),
            "surfacePattern": .string("wovenRattan"),
            "patternScale": .double(2.0)
        ])
        XCTAssertFalse(ratRes.isError, "wovenRattan material failed: \(ratRes.parsedText ?? .null)")

        let habRes = try await callTool(server: server, name: "object_add_mars_habitat", arguments: [
            "name": .string("AresHab"),
            "translation": .array([.double(-2.3), .double(0.0), .double(-3.7)]),
            "hullMaterial": .string("MarsRegolith")
        ])
        XCTAssertFalse(habRes.isError, "object_add_mars_habitat failed: \(habRes.parsedText ?? .null)")
        XCTAssertGreaterThan(habRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let mechRes = try await callTool(server: server, name: "object_add_mech_walker", arguments: [
            "name": .string("TitanMech"),
            "translation": .array([.double(2.6), .double(0.0), .double(1.4)]),
            "armorMaterial": .string("RattanWeave")
        ])
        XCTAssertFalse(mechRes.isError, "object_add_mech_walker failed: \(mechRes.parsedText ?? .null)")
        XCTAssertGreaterThan(mechRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let gridRes = try await callTool(server: server, name: "scene_align_to_grid", arguments: [
            "objects": .array([.string("AresHab"), .string("TitanMech")]),
            "gridSize": .double(1.0)
        ])
        XCTAssertFalse(gridRes.isError, "scene_align_to_grid failed: \(gridRes.parsedText ?? .null)")
        XCTAssertEqual(gridRes.parsedText?["snappedCount"]?.intValue, 2)

        let rigRes = try await callTool(server: server, name: "scene_create_rim_backdrop_lights", arguments: [
            "targetObject": .string("TitanMech"),
            "style": .string("martian")
        ])
        XCTAssertFalse(rigRes.isError, "scene_create_rim_backdrop_lights failed: \(rigRes.parsedText ?? .null)")

        let envMars = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("marsDustSky"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envMars.isError, "marsDustSky environment_set failed: \(envMars.parsedText ?? .null)")

        let envForest = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("emeraldForest"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envForest.isError, "emeraldForest environment_set failed: \(envForest.parsedText ?? .null)")

        _ = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("marsDustSky"), "hdriVisibleInBackground": .bool(true)])
        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("MarsCam"),
            "position": .array([.double(0.0), .double(2.5), .double(9.0)]),
            "target": .array([.double(0.0), .double(1.6), .double(-1.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("MarsCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.4 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.crackedEarth.shaderCode, 26)
        XCTAssertEqual(ProceduralSurfacePattern.wovenRattan.shaderCode, 27)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 172, "Expected 172+ native MCP tools in V6.4!")
    }

    func testV65_176Tools30ShadersNordicLongshipHallScatterAndPushIn() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("NordicTest")])

        for (mName, pat) in [("MossStone", "emeraldMoss"), ("CelticBronze", "celticKnot"), ("NacreOrb", "motherOfPearl")] {
            let r = try await callTool(server: server, name: "material_create", arguments: [
                "name": .string(mName),
                "baseColor": .array([.double(0.45), .double(0.55), .double(0.40), .double(1.0)]),
                "surfacePattern": .string(pat),
                "patternScale": .double(1.5)
            ])
            XCTAssertFalse(r.isError, "\(pat) failed: \(r.parsedText ?? .null)")
        }

        let shipRes = try await callTool(server: server, name: "object_add_viking_longship", arguments: [
            "name": .string("Drakkar"),
            "bronzeMaterial": .string("CelticBronze")
        ])
        XCTAssertFalse(shipRes.isError, "object_add_viking_longship failed: \(shipRes.parsedText ?? .null)")
        XCTAssertGreaterThan(shipRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let hallRes = try await callTool(server: server, name: "object_add_nordic_hall", arguments: [
            "name": .string("ValhallaHall"),
            "translation": .array([.double(-5.0), .double(0.0), .double(-9.0)]),
            "roofMaterial": .string("MossStone")
        ])
        XCTAssertFalse(hallRes.isError, "object_add_nordic_hall failed: \(hallRes.parsedText ?? .null)")
        XCTAssertGreaterThan(hallRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("uvSphere"),
            "name": .string("Runestone"),
            "radius": .double(0.45),
            "material": .string("NacreOrb")
        ])
        let scatterRes = try await callTool(server: server, name: "scene_scatter_circle", arguments: [
            "object": .string("Runestone"),
            "count": .int(6),
            "innerRadius": .double(3.5),
            "outerRadius": .double(7.0)
        ])
        XCTAssertFalse(scatterRes.isError, "scene_scatter_circle failed: \(scatterRes.parsedText ?? .null)")
        XCTAssertEqual(scatterRes.parsedText?["count"]?.intValue, 6)

        let pushRes = try await callTool(server: server, name: "camera_create_dolly_zoom_clip", arguments: [
            "targetObject": .string("Drakkar"),
            "frameCount": .int(48),
            "fps": .int(24)
        ])
        XCTAssertFalse(pushRes.isError, "camera_create_dolly_zoom_clip failed: \(pushRes.parsedText ?? .null)")

        _ = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("emeraldForest"), "hdriVisibleInBackground": .bool(true)])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.5 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.emeraldMoss.shaderCode, 28)
        XCTAssertEqual(ProceduralSurfacePattern.celticKnot.shaderCode, 29)
        XCTAssertEqual(ProceduralSurfacePattern.motherOfPearl.shaderCode, 30)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 176, "Expected 176+ native MCP tools in V6.5!")
    }

    func testV66_180ToolsMilestoneAstrolabeCarouselKintsugiRunesAndPedestal() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("KintsugiTest")])

        let kinRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("KintsugiCobalt"),
            "baseColor": .array([.double(0.08), .double(0.18), .double(0.36), .double(1.0)]),
            "roughness": .double(0.10),
            "surfacePattern": .string("porcelainKintsugi"),
            "patternScale": .double(1.5)
        ])
        XCTAssertFalse(kinRes.isError, "porcelainKintsugi failed: \(kinRes.parsedText ?? .null)")

        let runeRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("ArcaneObelisk"),
            "baseColor": .array([.double(0.12), .double(0.14), .double(0.18), .double(1.0)]),
            "surfacePattern": .string("bioluminescentRunes"),
            "patternScale": .double(1.6)
        ])
        XCTAssertFalse(runeRes.isError, "bioluminescentRunes failed: \(runeRes.parsedText ?? .null)")

        let astroRes = try await callTool(server: server, name: "object_add_celestial_astrolabe", arguments: [
            "name": .string("GrandAstrolabe"),
            "pedestalMaterial": .string("KintsugiCobalt")
        ])
        XCTAssertFalse(astroRes.isError, "object_add_celestial_astrolabe failed: \(astroRes.parsedText ?? .null)")
        XCTAssertGreaterThan(astroRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let carRes = try await callTool(server: server, name: "object_add_victorian_carousel", arguments: [
            "name": .string("ParisCarousel"),
            "translation": .array([.double(5.5), .double(0.0), .double(-5.0)])
        ])
        XCTAssertFalse(carRes.isError, "object_add_victorian_carousel failed: \(carRes.parsedText ?? .null)")
        XCTAssertGreaterThan(carRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let repRes = try await callTool(server: server, name: "scene_replace_object_materials", arguments: [
            "object": .string("GrandAstrolabe"),
            "slots": .array([.string("KintsugiCobalt"), .string("ArcaneObelisk")])
        ])
        XCTAssertFalse(repRes.isError, "scene_replace_object_materials failed: \(repRes.parsedText ?? .null)")

        let pedRes = try await callTool(server: server, name: "scene_create_showcase_pedestal", arguments: [
            "targetObject": .string("GrandAstrolabe"),
            "height": .double(0.65),
            "material": .string("KintsugiCobalt")
        ])
        XCTAssertFalse(pedRes.isError, "scene_create_showcase_pedestal failed: \(pedRes.parsedText ?? .null)")

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("SanctuaryCam"),
            "position": .array([.double(0.0), .double(2.4), .double(8.0)]),
            "target": .array([.double(0.0), .double(1.8), .double(-1.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("SanctuaryCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.6 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.porcelainKintsugi.shaderCode, 31)
        XCTAssertEqual(ProceduralSurfacePattern.bioluminescentRunes.shaderCode, 32)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 180, "Expected 180+ native MCP tools in V6.6!")
    }

    func testV67_184ToolsMediterraneanVillaCarriageGridStudioLookAndShaders33_34() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("SantoriniTest")])

        let tileRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("TerracottaTiles"),
            "baseColor": .array([.double(0.74), .double(0.30), .double(0.14), .double(1.0)]),
            "surfacePattern": .string("terracottaRoofTile"),
            "patternScale": .double(1.6)
        ])
        XCTAssertFalse(tileRes.isError, "terracottaRoofTile failed: \(tileRes.parsedText ?? .null)")

        let coralRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("BioCoral"),
            "baseColor": .array([.double(0.18), .double(0.28), .double(0.36), .double(1.0)]),
            "surfacePattern": .string("bioluminescentCoral"),
            "patternScale": .double(1.5)
        ])
        XCTAssertFalse(coralRes.isError, "bioluminescentCoral failed: \(coralRes.parsedText ?? .null)")

        let villaRes = try await callTool(server: server, name: "object_add_mediterranean_villa", arguments: [
            "name": .string("AegeanVilla"),
            "domeRoofMaterial": .string("TerracottaTiles")
        ])
        XCTAssertFalse(villaRes.isError, "object_add_mediterranean_villa failed: \(villaRes.parsedText ?? .null)")
        XCTAssertGreaterThan(villaRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let coachRes = try await callTool(server: server, name: "object_add_baroque_carriage", arguments: [
            "name": .string("RoyalCoach"),
            "translation": .array([.double(3.5), .double(0.0), .double(4.0)]),
            "cabinMaterial": .string("BioCoral")
        ])
        XCTAssertFalse(coachRes.isError, "object_add_baroque_carriage failed: \(coachRes.parsedText ?? .null)")
        XCTAssertGreaterThan(coachRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        _ = try await callTool(server: server, name: "object_add_primitive", arguments: ["kind": .string("cube"), "name": .string("Bollard"), "size": .double(0.4)])
        let gridRes = try await callTool(server: server, name: "scene_clone_object_grid", arguments: [
            "object": .string("Bollard"),
            "rows": .int(2),
            "columns": .int(3),
            "spacingX": .double(2.0),
            "spacingZ": .double(2.0)
        ])
        XCTAssertFalse(gridRes.isError, "scene_clone_object_grid failed: \(gridRes.parsedText ?? .null)")
        XCTAssertEqual(gridRes.parsedText?["createdCount"]?.intValue, 6)

        let lookRes = try await callTool(server: server, name: "scene_apply_studio_look", arguments: ["look": .string("mediterraneanSunset")])
        XCTAssertFalse(lookRes.isError, "scene_apply_studio_look failed: \(lookRes.parsedText ?? .null)")

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("AegeanCam"),
            "position": .array([.double(0.0), .double(2.6), .double(11.0)]),
            "target": .array([.double(0.0), .double(2.2), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("AegeanCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.7 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.terracottaRoofTile.shaderCode, 33)
        XCTAssertEqual(ProceduralSurfacePattern.bioluminescentCoral.shaderCode, 34)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 184, "Expected 184+ native MCP tools in V6.7!")
    }

    func testV68_188ToolsAtlantisTempleGuardianDragonPatternCatalogAndDualExport() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("AtlantisTest")])

        let catRes = try await callTool(server: server, name: "material_list_patterns", arguments: [:])
        XCTAssertFalse(catRes.isError)
        XCTAssertGreaterThanOrEqual(catRes.parsedText?["count"]?.intValue ?? 0, 36)

        let plasRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("VenetianMarmorino"),
            "baseColor": .array([.double(0.84), .double(0.80), .double(0.76), .double(1.0)]),
            "surfacePattern": .string("venetianPlaster"),
            "patternScale": .double(1.4)
        ])
        XCTAssertFalse(plasRes.isError)

        let opalRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("BlackFireOpal"),
            "baseColor": .array([.double(0.10), .double(0.14), .double(0.28), .double(1.0)]),
            "surfacePattern": .string("starryOpal"),
            "patternScale": .double(2.0)
        ])
        XCTAssertFalse(opalRes.isError)

        let tempRes = try await callTool(server: server, name: "object_add_atlantis_temple", arguments: [
            "name": .string("PoseidonTholos"),
            "marbleMaterial": .string("VenetianMarmorino")
        ])
        XCTAssertFalse(tempRes.isError, "object_add_atlantis_temple failed: \(tempRes.parsedText ?? .null)")
        XCTAssertGreaterThan(tempRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        let dragRes = try await callTool(server: server, name: "object_add_guardian_dragon", arguments: [
            "name": .string("OpalGuardian"),
            "translation": .array([.double(4.2), .double(0.0), .double(2.5)]),
            "bodyMaterial": .string("BlackFireOpal")
        ])
        XCTAssertFalse(dragRes.isError, "object_add_guardian_dragon failed: \(dragRes.parsedText ?? .null)")
        XCTAssertGreaterThan(dragRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly-v68-dual-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let expRes = try await callTool(server: server, name: "scene_export_glb_and_usdz", arguments: [
            "allowLoss": .array([.string("all")]),
            "outputDirectory": .string(tmpDir.path),
            "baseName": .string("AtlantisRelic")
        ])
        XCTAssertFalse(expRes.isError, "scene_export_glb_and_usdz failed: \(expRes.parsedText ?? .null)")
        XCTAssertGreaterThan(expRes.parsedText?["glbBytes"]?.intValue ?? 0, 1000)
        XCTAssertGreaterThan(expRes.parsedText?["usdzBytes"]?.intValue ?? 0, 1000)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("AtlantisCam"),
            "position": .array([.double(0.0), .double(2.8), .double(11.0)]),
            "target": .array([.double(0.0), .double(2.4), .double(0.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("AtlantisCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.8 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.venetianPlaster.shaderCode, 35)
        XCTAssertEqual(ProceduralSurfacePattern.starryOpal.shaderCode, 36)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 188, "Expected 188+ native MCP tools in V6.8!")
    }

    func testV69_192ToolsMotorcycleChaletNormalizeScaleBatchRenameAndShaders37_38() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("AlpineTest")])

        let leathRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("QuiltedCognac"),
            "baseColor": .array([.double(0.38), .double(0.15), .double(0.06), .double(1.0)]),
            "surfacePattern": .string("quiltedLeather"),
            "patternScale": .double(2.2)
        ])
        XCTAssertFalse(leathRes.isError)

        let plankRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("AlpineTimber"),
            "baseColor": .array([.double(0.44), .double(0.24), .double(0.10), .double(1.0)]),
            "surfacePattern": .string("stainedOakPlanks"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(plankRes.isError)

        let motoRes = try await callTool(server: server, name: "object_add_vintage_motorcycle", arguments: [
            "name": .string("TriumphCafe"),
            "bodyMaterial": .string("QuiltedCognac")
        ])
        XCTAssertFalse(motoRes.isError, "object_add_vintage_motorcycle failed: \(motoRes.parsedText ?? .null)")
        XCTAssertGreaterThan(motoRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let chalRes = try await callTool(server: server, name: "object_add_swiss_chalet", arguments: [
            "name": .string("ZermattChalet"),
            "translation": .array([.double(-3.0), .double(0.0), .double(-6.0)]),
            "timberMaterial": .string("AlpineTimber")
        ])
        XCTAssertFalse(chalRes.isError, "object_add_swiss_chalet failed: \(chalRes.parsedText ?? .null)")
        XCTAssertGreaterThan(chalRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let scaleRes = try await callTool(server: server, name: "scene_normalize_scale", arguments: [
            "object": .string("TriumphCafe"),
            "targetHeightMeters": .double(1.35)
        ])
        XCTAssertFalse(scaleRes.isError, "scene_normalize_scale failed: \(scaleRes.parsedText ?? .null)")

        let renRes = try await callTool(server: server, name: "scene_rename_objects_batch", arguments: [
            "renames": .array([
                .object(["object": .string("TriumphCafe"), "newName": .string("CafeRacer_1959")]),
                .object(["object": .string("ZermattChalet"), "newName": .string("MatterhornChalet")])
            ])
        ])
        XCTAssertFalse(renRes.isError, "scene_rename_objects_batch failed: \(renRes.parsedText ?? .null)")
        XCTAssertEqual(renRes.parsedText?["renamedCount"]?.intValue, 2)

        _ = try await callTool(server: server, name: "object_add_camera", arguments: [
            "name": .string("ChaletCam"),
            "position": .array([.double(0.0), .double(2.2), .double(7.5)]),
            "target": .array([.double(0.0), .double(1.6), .double(-2.0)]),
            "setActive": .bool(true)
        ])
        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "camera": .string("ChaletCam"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V6.9 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.quiltedLeather.shaderCode, 37)
        XCTAssertEqual(ProceduralSurfacePattern.stainedOakPlanks.shaderCode, 38)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 192, "Expected 192+ native MCP tools in V6.9!")
    }

    func testV70_200NativeMCPTools40Shaders12HDRIDomesAndGrandWonders() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("GrandV70Test")])

        let cloRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("MingCloisonne"),
            "baseColor": .array([.double(0.06), .double(0.48), .double(0.56), .double(1.0)]),
            "surfacePattern": .string("cloisonneEnamel"),
            "patternScale": .double(1.6)
        ])
        XCTAssertFalse(cloRes.isError)

        let starRes = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("LapisStarVault"),
            "baseColor": .array([.double(0.06), .double(0.12), .double(0.36), .double(1.0)]),
            "surfacePattern": .string("celestialStarfield"),
            "patternScale": .double(1.5)
        ])
        XCTAssertFalse(starRes.isError)

        let tajRes = try await callTool(server: server, name: "object_add_taj_mahal", arguments: [
            "name": .string("TajMahal"),
            "goldMaterial": .string("MingCloisonne")
        ])
        XCTAssertFalse(tajRes.isError, "object_add_taj_mahal failed: \(tajRes.parsedText ?? .null)")
        XCTAssertGreaterThan(tajRes.parsedText?["faceCount"]?.intValue ?? 0, 500)

        let bridgeRes = try await callTool(server: server, name: "object_add_suspension_bridge", arguments: [
            "name": .string("GoldenGate"),
            "translation": .array([.double(0.0), .double(0.0), .double(-24.0)])
        ])
        XCTAssertFalse(bridgeRes.isError, "object_add_suspension_bridge failed: \(bridgeRes.parsedText ?? .null)")

        let gateRes = try await callTool(server: server, name: "object_add_imperial_gate", arguments: [
            "name": .string("ImperialPaifang"),
            "translation": .array([.double(-8.0), .double(0.0), .double(5.0)])
        ])
        XCTAssertFalse(gateRes.isError, "object_add_imperial_gate failed: \(gateRes.parsedText ?? .null)")

        let crownRes = try await callTool(server: server, name: "object_add_royal_crown", arguments: [
            "name": .string("ImperialCrown"),
            "translation": .array([.double(3.0), .double(0.0), .double(8.0)]),
            "velvetMaterial": .string("LapisStarVault")
        ])
        XCTAssertFalse(crownRes.isError, "object_add_royal_crown failed: \(crownRes.parsedText ?? .null)")

        let poolRes = try await callTool(server: server, name: "scene_create_reflection_pool", arguments: [
            "targetObject": .string("TajMahal"),
            "width": .double(5.0),
            "length": .double(8.0)
        ])
        XCTAssertFalse(poolRes.isError, "scene_create_reflection_pool failed: \(poolRes.parsedText ?? .null)")

        let focRes = try await callTool(server: server, name: "scene_focus_camera_on_object", arguments: [
            "object": .string("TajMahal"),
            "focalLengthMM": .double(28.0)
        ])
        XCTAssertFalse(focRes.isError, "scene_focus_camera_on_object failed: \(focRes.parsedText ?? .null)")

        let envDawn = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("alpineDawn"), "hdriVisibleInBackground": .bool(true)])
        XCTAssertFalse(envDawn.isError)
        let envDusk = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("imperialTwilight"), "hdriVisibleInBackground": .bool(true)])
        XCTAssertFalse(envDusk.isError)
        _ = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("alpineDawn"), "hdriVisibleInBackground": .bool(true)])

        let statsRes = try await callTool(server: server, name: "scene_summary_stats", arguments: [:])
        XCTAssertFalse(statsRes.isError)
        XCTAssertGreaterThan(statsRes.parsedText?["totalFaces"]?.intValue ?? 0, 1500)

        let auditRes = try await callTool(server: server, name: "scene_v7_grand_showcase_audit", arguments: [:])
        XCTAssertFalse(auditRes.isError)
        XCTAssertGreaterThanOrEqual(auditRes.parsedText?["nativeMCPToolCount"]?.intValue ?? 0, 200)
        XCTAssertGreaterThanOrEqual(auditRes.parsedText?["builtIn3DMetalShaderCount"]?.intValue ?? 0, 40)
        XCTAssertGreaterThanOrEqual(auditRes.parsedText?["proceduralHDRIDomeCount"]?.intValue ?? 0, 12)
        XCTAssertEqual(auditRes.parsedText?["activeSceneReady"]?.boolValue, true)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.0 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.cloisonneEnamel.shaderCode, 39)
        XCTAssertEqual(ProceduralSurfacePattern.celestialStarfield.shaderCode, 40)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 200, "Expected 200+ native MCP tools in MacPoly V7.0!")
    }

    func testV71DutchWindmillCrystalFountainShadersAndBatchTools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matCopper = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("VerdigrisPatina"),
            "baseColor": .array([.double(0.76), .double(0.42), .double(0.22), .double(1.0)]),
            "metallic": .double(0.72),
            "roughness": .double(0.36),
            "surfacePattern": .string("patinaCopper"),
            "patternScale": .double(1.4)
        ])
        XCTAssertFalse(matCopper.isError, "patinaCopper material failed: \(matCopper.parsedText ?? .null)")

        let matWave = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("EdoSeigaihaSilk"),
            "baseColor": .array([.double(0.06), .double(0.14), .double(0.36), .double(1.0)]),
            "metallic": .double(0.38),
            "roughness": .double(0.26),
            "surfacePattern": .string("japaneseSeigaiha"),
            "patternScale": .double(1.8)
        ])
        XCTAssertFalse(matWave.isError, "japaneseSeigaiha material failed: \(matWave.parsedText ?? .null)")

        let millRes = try await callTool(server: server, name: "object_add_dutch_windmill", arguments: [
            "name": .string("KinderdijkMill"),
            "height": .double(6.4),
            "sailSpan": .double(4.8),
            "towerMaterial": .string("VerdigrisPatina"),
            "canvasMaterial": .string("EdoSeigaihaSilk")
        ])
        XCTAssertFalse(millRes.isError, "object_add_dutch_windmill failed: \(millRes.parsedText ?? .null)")
        XCTAssertGreaterThan(millRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let fntRes = try await callTool(server: server, name: "object_add_crystal_fountain", arguments: [
            "name": .string("ArtDecoFountain"),
            "radius": .double(2.4),
            "height": .double(3.4),
            "translation": .array([.double(5.0), .double(0.0), .double(0.0)])
        ])
        XCTAssertFalse(fntRes.isError, "object_add_crystal_fountain failed: \(fntRes.parsedText ?? .null)")
        XCTAssertGreaterThan(fntRes.parsedText?["faceCount"]?.intValue ?? 0, 250)

        let lineRes = try await callTool(server: server, name: "scene_duplicate_along_line", arguments: [
            "object": .string("ArtDecoFountain"),
            "count": .int(3),
            "start": .array([.double(-6.0), .double(0.0), .double(4.0)]),
            "end": .array([.double(6.0), .double(0.0), .double(4.0)]),
            "namePrefix": .string("PromenadeFountain")
        ])
        XCTAssertFalse(lineRes.isError, "scene_duplicate_along_line failed: \(lineRes.parsedText ?? .null)")
        XCTAssertEqual(lineRes.parsedText?["createdCount"]?.intValue, 3)

        let hideRes = try await callTool(server: server, name: "scene_batch_set_visibility", arguments: [
            "prefix": .string("PromenadeFountain"),
            "visible": .bool(false)
        ])
        XCTAssertFalse(hideRes.isError, "scene_batch_set_visibility hide failed: \(hideRes.parsedText ?? .null)")
        XCTAssertEqual(hideRes.parsedText?["updatedCount"]?.intValue, 3)

        let showRes = try await callTool(server: server, name: "scene_batch_set_visibility", arguments: [
            "prefix": .string("PromenadeFountain"),
            "visible": .bool(true)
        ])
        XCTAssertFalse(showRes.isError)
        XCTAssertEqual(showRes.parsedText?["updatedCount"]?.intValue, 3)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.1 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.patinaCopper.shaderCode, 41)
        XCTAssertEqual(ProceduralSurfacePattern.japaneseSeigaiha.shaderCode, 42)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 204, "Expected 204+ native MCP tools in MacPoly V7.1!")
    }

    func testV72TulipBedAqueductBoulevardRenderCompareAnd14HDRIs() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matSand = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("PetraSandstone"),
            "baseColor": .array([.double(0.82), .double(0.52), .double(0.36), .double(1.0)]),
            "surfacePattern": .string("sandstoneCarving"),
            "patternScale": .double(0.85)
        ])
        XCTAssertFalse(matSand.isError)

        let matCaust = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("LagoonCausticWater"),
            "baseColor": .array([.double(0.04), .double(0.46), .double(0.56), .double(1.0)]),
            "surfacePattern": .string("crystalWaterCaustics"),
            "patternScale": .double(0.65)
        ])
        XCTAssertFalse(matCaust.isError)

        let tulipRes = try await callTool(server: server, name: "object_add_tulip_bed", arguments: [
            "name": .string("CrimsonTulips"),
            "width": .double(3.0),
            "depth": .double(1.6),
            "rows": .int(3)
        ])
        XCTAssertFalse(tulipRes.isError, "object_add_tulip_bed failed: \(tulipRes.parsedText ?? .null)")
        XCTAssertGreaterThan(tulipRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let aqRes = try await callTool(server: server, name: "object_add_roman_aqueduct", arguments: [
            "name": .string("PontDuGard"),
            "length": .double(14.0),
            "height": .double(6.0),
            "arches": .int(4),
            "stoneMaterial": .string("PetraSandstone"),
            "waterMaterial": .string("LagoonCausticWater"),
            "translation": .array([.double(0.0), .double(0.0), .double(-12.0)])
        ])
        XCTAssertFalse(aqRes.isError, "object_add_roman_aqueduct failed: \(aqRes.parsedText ?? .null)")
        XCTAssertGreaterThan(aqRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let blvdRes = try await callTool(server: server, name: "scene_create_boulevard", arguments: [
            "object": .string("CrimsonTulips"),
            "pairs": .int(3),
            "halfWidth": .double(4.2),
            "startZ": .double(2.0),
            "stepZ": .double(-3.0),
            "namePrefix": .string("CanalTulip")
        ])
        XCTAssertFalse(blvdRes.isError, "scene_create_boulevard failed: \(blvdRes.parsedText ?? .null)")
        XCTAssertEqual(blvdRes.parsedText?["createdCount"]?.intValue, 6)

        let envLagoon = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("tropicalLagoon"), "hdriVisibleInBackground": .bool(true)])
        XCTAssertFalse(envLagoon.isError)
        let envStorm = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("cyberRainStorm"), "hdriVisibleInBackground": .bool(true)])
        XCTAssertFalse(envStorm.isError)
        _ = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("tropicalLagoon"), "hdriVisibleInBackground": .bool(true)])

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly_v72_compare_\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: tmpDir) }
        let cmpRes = try await callTool(server: server, name: "scene_compare_render_modes", arguments: [
            "outputDirectory": .string(tmpDir),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(cmpRes.isError, "scene_compare_render_modes failed: \(cmpRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cmpRes.parsedText?["rasterPath"]?.stringValue ?? ""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cmpRes.parsedText?["pathtracerPath"]?.stringValue ?? ""))
        XCTAssertEqual(ProceduralSurfacePattern.sandstoneCarving.shaderCode, 43)
        XCTAssertEqual(ProceduralSurfacePattern.crystalWaterCaustics.shaderCode, 44)
        XCTAssertGreaterThanOrEqual(EnvironmentPreset.allCases.count, 14)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 208, "Expected 208+ native MCP tools in MacPoly V7.2!")
    }

    func testV73CyberMonorailHoloBillboardNeonSkylineAndRandomizer() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matRain = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("NeonRainCurtain"),
            "baseColor": .array([.double(0.04), .double(0.08), .double(0.16), .double(1.0)]),
            "surfacePattern": .string("neonRainStreaks"),
            "patternScale": .double(0.55)
        ])
        XCTAssertFalse(matRain.isError)

        let matTi = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("AerospaceTiHex"),
            "baseColor": .array([.double(0.64), .double(0.68), .double(0.74), .double(1.0)]),
            "metallic": .double(0.94),
            "roughness": .double(0.22),
            "surfacePattern": .string("brushedTitaniumHex"),
            "patternScale": .double(1.4)
        ])
        XCTAssertFalse(matTi.isError)

        let railRes = try await callTool(server: server, name: "object_add_cyber_monorail", arguments: [
            "name": .string("MaglevExpress"),
            "length": .double(16.0),
            "hullMaterial": .string("AerospaceTiHex")
        ])
        XCTAssertFalse(railRes.isError, "object_add_cyber_monorail failed: \(railRes.parsedText ?? .null)")
        XCTAssertGreaterThan(railRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let holoRes = try await callTool(server: server, name: "object_add_holo_billboard_tower", arguments: [
            "name": .string("ShibuyaHoloPylon"),
            "height": .double(12.0),
            "screenMaterial": .string("NeonRainCurtain"),
            "translation": .array([.double(7.5), .double(0.0), .double(-6.0)])
        ])
        XCTAssertFalse(holoRes.isError, "object_add_holo_billboard_tower failed: \(holoRes.parsedText ?? .null)")
        XCTAssertGreaterThan(holoRes.parsedText?["faceCount"]?.intValue ?? 0, 100)

        let skyRes = try await callTool(server: server, name: "scene_create_neon_skyline", arguments: [
            "count": .int(6),
            "spanWidth": .double(36.0),
            "zPosition": .double(-24.0),
            "facadeMaterial": .string("NeonRainCurtain"),
            "namePrefix": .string("NeoTower")
        ])
        XCTAssertFalse(skyRes.isError, "scene_create_neon_skyline failed: \(skyRes.parsedText ?? .null)")
        XCTAssertEqual(skyRes.parsedText?["towerCount"]?.intValue, 6)

        let rndRes = try await callTool(server: server, name: "scene_randomize_transforms", arguments: [
            "prefix": .string("NeoTower"),
            "yawJitterDegrees": .double(10.0),
            "scaleJitter": .double(0.08),
            "seed": .int(73)
        ])
        XCTAssertFalse(rndRes.isError, "scene_randomize_transforms failed: \(rndRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(rndRes.parsedText?["updatedCount"]?.intValue ?? 0, 6)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.3 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.neonRainStreaks.shaderCode, 45)
        XCTAssertEqual(ProceduralSurfacePattern.brushedTitaniumHex.shaderCode, 46)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 212, "Expected 212+ native MCP tools in MacPoly V7.3!")
    }

    func testV74VenetianPalazzoCampanileRowAlignCanalCorridorAnd48Shaders() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matMurano = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("MuranoSwirl"),
            "baseColor": .array([.double(0.10), .double(0.42), .double(0.84), .double(1.0)]),
            "surfacePattern": .string("muranoSwirlGlass"),
            "patternScale": .double(1.4)
        ])
        XCTAssertFalse(matMurano.isError)

        let matFresco = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("VenetianFresco"),
            "baseColor": .array([.double(0.84), .double(0.56), .double(0.36), .double(1.0)]),
            "surfacePattern": .string("renaissanceFresco"),
            "patternScale": .double(0.85)
        ])
        XCTAssertFalse(matFresco.isError)

        let canalRes = try await callTool(server: server, name: "scene_create_canal_corridor", arguments: [
            "canalWidth": .double(8.0),
            "length": .double(36.0)
        ])
        XCTAssertFalse(canalRes.isError, "scene_create_canal_corridor failed: \(canalRes.parsedText ?? .null)")

        let palRes1 = try await callTool(server: server, name: "object_add_venetian_palazzo", arguments: [
            "name": .string("Palazzo_A"),
            "wallMaterial": .string("VenetianFresco"),
            "translation": .array([.double(-8.0), .double(0.45), .double(-6.0)]),
            "rotationDegrees": .array([.double(0.0), .double(90.0), .double(0.0)])
        ])
        XCTAssertFalse(palRes1.isError, "object_add_venetian_palazzo failed: \(palRes1.parsedText ?? .null)")
        XCTAssertGreaterThan(palRes1.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let palRes2 = try await callTool(server: server, name: "object_add_venetian_palazzo", arguments: [
            "name": .string("Palazzo_B"),
            "wallMaterial": .string("MuranoSwirl"),
            "translation": .array([.double(-8.0), .double(0.45), .double(-16.0)]),
            "rotationDegrees": .array([.double(0.0), .double(90.0), .double(0.0)])
        ])
        XCTAssertFalse(palRes2.isError)

        let alignRes = try await callTool(server: server, name: "scene_align_objects_row", arguments: [
            "prefix": .string("Palazzo_"),
            "axis": .string("z"),
            "gap": .double(0.6)
        ])
        XCTAssertFalse(alignRes.isError, "scene_align_objects_row failed: \(alignRes.parsedText ?? .null)")
        XCTAssertEqual(alignRes.parsedText?["alignedCount"]?.intValue, 2)

        let campRes = try await callTool(server: server, name: "object_add_bell_campanile", arguments: [
            "name": .string("SanMarcoCampanile"),
            "height": .double(14.5),
            "translation": .array([.double(0.0), .double(0.4), .double(-22.0)])
        ])
        XCTAssertFalse(campRes.isError, "object_add_bell_campanile failed: \(campRes.parsedText ?? .null)")
        XCTAssertGreaterThan(campRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.4 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.muranoSwirlGlass.shaderCode, 47)
        XCTAssertEqual(ProceduralSurfacePattern.renaissanceFresco.shaderCode, 48)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 216, "Expected 216+ native MCP tools in MacPoly V7.4!")
    }

    func testV75GrandMilestone50Shaders220ToolsEiffelPortalComposerAndAllFormatsExport() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matNouveau = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("MuchaGilded"),
            "baseColor": .array([.double(0.08), .double(0.32), .double(0.34), .double(1.0)]),
            "surfacePattern": .string("gildedArtNouveau"),
            "patternScale": .double(1.4)
        ])
        XCTAssertFalse(matNouveau.isError)

        let matAurora = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("QuantumAurora"),
            "baseColor": .array([.double(0.10), .double(0.88), .double(0.74), .double(1.0)]),
            "surfacePattern": .string("auroraPlasmaCore"),
            "patternScale": .double(0.9)
        ])
        XCTAssertFalse(matAurora.isError)

        let eiffelRes = try await callTool(server: server, name: "object_add_eiffel_tower", arguments: [
            "name": .string("TourEiffel"),
            "height": .double(16.0),
            "translation": .array([.double(0.0), .double(0.0), .double(-16.0)])
        ])
        XCTAssertFalse(eiffelRes.isError, "object_add_eiffel_tower failed: \(eiffelRes.parsedText ?? .null)")
        XCTAssertGreaterThan(eiffelRes.parsedText?["faceCount"]?.intValue ?? 0, 400)

        let portalRes = try await callTool(server: server, name: "object_add_astral_portal", arguments: [
            "name": .string("ChampDeMarsPortal"),
            "radius": .double(3.0),
            "ringMaterial": .string("MuchaGilded"),
            "vortexMaterial": .string("QuantumAurora")
        ])
        XCTAssertFalse(portalRes.isError, "object_add_astral_portal failed: \(portalRes.parsedText ?? .null)")
        XCTAssertGreaterThan(portalRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let compRes = try await callTool(server: server, name: "scene_auto_compose_hero_shot", arguments: [
            "cameraName": .string("AutoParisCam"),
            "focalLengthMM": .double(28.0)
        ])
        XCTAssertFalse(compRes.isError, "scene_auto_compose_hero_shot failed: \(compRes.parsedText ?? .null)")

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly_v75_allfmt_\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: tmpDir) }
        let expRes = try await callTool(server: server, name: "scene_export_all_formats", arguments: [
            "allowLoss": .array([.string("all")]),
            "outputDirectory": .string(tmpDir),
            "baseName": .string("ParisMilestone"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(expRes.isError, "scene_export_all_formats failed: \(expRes.parsedText ?? .null)")
        XCTAssertEqual(expRes.parsedText?["formatsExported"]?.intValue, 5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expRes.parsedText?["glbPath"]?.stringValue ?? ""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: expRes.parsedText?["usdzPath"]?.stringValue ?? ""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: expRes.parsedText?["objPath"]?.stringValue ?? ""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: expRes.parsedText?["pngPath"]?.stringValue ?? ""))

        let auditRes = try await callTool(server: server, name: "scene_v7_grand_showcase_audit", arguments: [:])
        XCTAssertFalse(auditRes.isError)
        XCTAssertGreaterThanOrEqual(auditRes.parsedText?["nativeMCPToolCount"]?.intValue ?? 0, 220)
        XCTAssertGreaterThanOrEqual(auditRes.parsedText?["builtIn3DMetalShaderCount"]?.intValue ?? 0, 50)
        XCTAssertGreaterThanOrEqual(auditRes.parsedText?["proceduralHDRIDomeCount"]?.intValue ?? 0, 14)

        XCTAssertEqual(ProceduralSurfacePattern.gildedArtNouveau.shaderCode, 49)
        XCTAssertEqual(ProceduralSurfacePattern.auroraPlasmaCore.shaderCode, 50)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 220, "Expected 220+ native MCP tools in MacPoly V7.5 GRAND MILESTONE!")
    }

    func testV76IncaSunTempleRopeBridgeTerracesMaterialAuditAnd16HDRIs() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matStone = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("SacsayhuamanStone"),
            "baseColor": .array([.double(0.60), .double(0.58), .double(0.52), .double(1.0)]),
            "surfacePattern": .string("incaPolygonalStone"),
            "patternScale": .double(0.95)
        ])
        XCTAssertFalse(matStone.isError)

        let matText = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("CuscoTapestry"),
            "baseColor": .array([.double(0.84), .double(0.14), .double(0.20), .double(1.0)]),
            "surfacePattern": .string("wovenAndeanTextile"),
            "patternScale": .double(1.6)
        ])
        XCTAssertFalse(matText.isError)

        let terRes = try await callTool(server: server, name: "scene_create_terrace_steps", arguments: [
            "tiers": .int(3),
            "baseWidth": .double(20.0),
            "wallMaterial": .string("SacsayhuamanStone")
        ])
        XCTAssertFalse(terRes.isError, "scene_create_terrace_steps failed: \(terRes.parsedText ?? .null)")
        XCTAssertEqual(terRes.parsedText?["tiers"]?.intValue, 3)

        let templeRes = try await callTool(server: server, name: "object_add_inca_sun_temple", arguments: [
            "name": .string("MachuPicchuTorreon"),
            "stoneMaterial": .string("SacsayhuamanStone"),
            "terraceMaterial": .string("CuscoTapestry"),
            "translation": .array([.double(0.0), .double(2.85), .double(-8.0)])
        ])
        XCTAssertFalse(templeRes.isError, "object_add_inca_sun_temple failed: \(templeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(templeRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let bridgeRes = try await callTool(server: server, name: "object_add_rope_bridge", arguments: [
            "name": .string("QeswachakaBridge"),
            "span": .double(14.0),
            "stoneMaterial": .string("SacsayhuamanStone"),
            "translation": .array([.double(0.0), .double(0.0), .double(3.5)])
        ])
        XCTAssertFalse(bridgeRes.isError, "object_add_rope_bridge failed: \(bridgeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(bridgeRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let usageRes = try await callTool(server: server, name: "scene_inspect_material_usage", arguments: [:])
        XCTAssertFalse(usageRes.isError)
        XCTAssertGreaterThanOrEqual(usageRes.parsedText?["totalMaterials"]?.intValue ?? 0, 2)

        let envAndes = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("andeanCloudSea"), "hdriVisibleInBackground": .bool(true)])
        XCTAssertFalse(envAndes.isError)
        let envSahara = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("goldenSaharaDunes"), "hdriVisibleInBackground": .bool(true)])
        XCTAssertFalse(envSahara.isError)
        _ = try await callTool(server: server, name: "environment_set", arguments: ["preset": .string("andeanCloudSea"), "hdriVisibleInBackground": .bool(true)])

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.6 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.incaPolygonalStone.shaderCode, 51)
        XCTAssertEqual(ProceduralSurfacePattern.wovenAndeanTextile.shaderCode, 52)
        XCTAssertGreaterThanOrEqual(EnvironmentPreset.allCases.count, 16)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 224, "Expected 224+ native MCP tools in MacPoly V7.6!")
    }

    func testV77PetraTreasuryCaravanTentPurgeMaterialsCanyonAnd54Shaders() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matHier = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("KarnakHieroglyphs"),
            "baseColor": .array([.double(0.86), .double(0.74), .double(0.52), .double(1.0)]),
            "surfacePattern": .string("egyptianHieroglyphs"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(matHier.isError)

        let matSand = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("SaharaRipples"),
            "baseColor": .array([.double(0.88), .double(0.62), .double(0.34), .double(1.0)]),
            "surfacePattern": .string("desertSandRipples"),
            "patternScale": .double(0.55)
        ])
        XCTAssertFalse(matSand.isError)

        // Create an intentionally unused orphan material to verify `scene_purge_unused_materials`
        _ = try await callTool(server: server, name: "material_create", arguments: ["name": .string("OrphanTempMat")])

        let canyonRes = try await callTool(server: server, name: "scene_create_canyon_corridor", arguments: [
            "corridorWidth": .double(14.0),
            "sandMaterial": .string("SaharaRipples")
        ])
        XCTAssertFalse(canyonRes.isError, "scene_create_canyon_corridor failed: \(canyonRes.parsedText ?? .null)")

        let petraRes = try await callTool(server: server, name: "object_add_petra_treasury", arguments: [
            "name": .string("AlKhazneh"),
            "trimMaterial": .string("KarnakHieroglyphs"),
            "translation": .array([.double(0.0), .double(0.0), .double(-16.0)])
        ])
        XCTAssertFalse(petraRes.isError, "object_add_petra_treasury failed: \(petraRes.parsedText ?? .null)")
        XCTAssertGreaterThan(petraRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let tentRes = try await callTool(server: server, name: "object_add_caravan_tent", arguments: [
            "name": .string("SilkRoadPavilion"),
            "translation": .array([.double(-4.2), .double(0.0), .double(2.0)])
        ])
        XCTAssertFalse(tentRes.isError, "object_add_caravan_tent failed: \(tentRes.parsedText ?? .null)")
        XCTAssertGreaterThan(tentRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let purgeRes = try await callTool(server: server, name: "scene_purge_unused_materials", arguments: [:])
        XCTAssertFalse(purgeRes.isError, "scene_purge_unused_materials failed: \(purgeRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(purgeRes.parsedText?["purgedCount"]?.intValue ?? 0, 1)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.7 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.egyptianHieroglyphs.shaderCode, 53)
        XCTAssertEqual(ProceduralSurfacePattern.desertSandRipples.shaderCode, 54)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 228, "Expected 228+ native MCP tools in MacPoly V7.7!")
    }

    func testV78JapaneseTeahouseSakuraSteppingPathLightScalerAnd56Shaders() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matSakura = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("SakuraBlossoms"),
            "baseColor": .array([.double(0.98), .double(0.72), .double(0.82), .double(1.0)]),
            "surfacePattern": .string("cherryBlossomPetals"),
            "patternScale": .double(1.6)
        ])
        XCTAssertFalse(matSakura.isError)

        let matShoji = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("ShojiBacklit"),
            "baseColor": .array([.double(1.0), .double(0.86), .double(0.58), .double(1.0)]),
            "surfacePattern": .string("shojiPaperLattice"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(matShoji.isError)

        let teaRes = try await callTool(server: server, name: "object_add_japanese_teahouse", arguments: [
            "name": .string("KyotoChashitsu"),
            "shojiMaterial": .string("ShojiBacklit"),
            "translation": .array([.double(0.0), .double(0.0), .double(-8.0)])
        ])
        XCTAssertFalse(teaRes.isError, "object_add_japanese_teahouse failed: \(teaRes.parsedText ?? .null)")
        XCTAssertGreaterThan(teaRes.parsedText?["faceCount"]?.intValue ?? 0, 150)

        let treeRes = try await callTool(server: server, name: "object_add_sakura_tree", arguments: [
            "name": .string("WeepingSakura"),
            "blossomMaterial": .string("SakuraBlossoms"),
            "translation": .array([.double(-5.0), .double(0.0), .double(-3.0)])
        ])
        XCTAssertFalse(treeRes.isError, "object_add_sakura_tree failed: \(treeRes.parsedText ?? .null)")
        XCTAssertGreaterThan(treeRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        let pathRes = try await callTool(server: server, name: "scene_create_stepping_stone_path", arguments: [
            "start": .array([.double(0.0), .double(0.06), .double(5.0)]),
            "end": .array([.double(0.0), .double(0.06), .double(-4.0)]),
            "count": .int(7)
        ])
        XCTAssertFalse(pathRes.isError, "scene_create_stepping_stone_path failed: \(pathRes.parsedText ?? .null)")
        XCTAssertEqual(pathRes.parsedText?["stoneCount"]?.intValue, 7)

        _ = try await callTool(server: server, name: "object_add_light", arguments: ["name": .string("GardenSun"), "kind": .string("directional"), "intensity": .double(4.0)])
        let scaleRes = try await callTool(server: server, name: "scene_set_all_lights_intensity_scale", arguments: ["multiplier": .double(1.25)])
        XCTAssertFalse(scaleRes.isError, "scene_set_all_lights_intensity_scale failed: \(scaleRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(scaleRes.parsedText?["updatedCount"]?.intValue ?? 0, 1)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.8 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.cherryBlossomPetals.shaderCode, 55)
        XCTAssertEqual(ProceduralSurfacePattern.shojiPaperLattice.shaderCode, 56)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 232, "Expected 232+ native MCP tools in MacPoly V7.8!")
    }

    func testV79FairytaleCastleSnowyPineForestCameraManifestAnd58Shaders() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matSnow = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("AlpinePowderSnow"),
            "baseColor": .array([.double(0.95), .double(0.97), .double(1.0), .double(1.0)]),
            "surfacePattern": .string("frostedSnowSparkle"),
            "patternScale": .double(1.6)
        ])
        XCTAssertFalse(matSnow.isError)

        let matTudor = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("BavarianTudorWall"),
            "baseColor": .array([.double(0.91), .double(0.86), .double(0.76), .double(1.0)]),
            "surfacePattern": .string("stainedTudorTimber"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(matTudor.isError)

        let castleRes = try await callTool(server: server, name: "object_add_fairytale_castle", arguments: [
            "name": .string("NeuschwansteinHero"),
            "stoneMaterial": .string("BavarianTudorWall"),
            "translation": .array([.double(0.0), .double(0.0), .double(-12.0)])
        ])
        XCTAssertFalse(castleRes.isError, "object_add_fairytale_castle failed: \(castleRes.parsedText ?? .null)")
        XCTAssertGreaterThan(castleRes.parsedText?["faceCount"]?.intValue ?? 0, 250)

        let pineRes = try await callTool(server: server, name: "object_add_snowy_pine", arguments: [
            "name": .string("HeroSnowyPine"),
            "height": .double(6.2),
            "tiers": .int(6),
            "snowMaterial": .string("AlpinePowderSnow"),
            "translation": .array([.double(-5.5), .double(0.0), .double(-4.0)])
        ])
        XCTAssertFalse(pineRes.isError, "object_add_snowy_pine failed: \(pineRes.parsedText ?? .null)")
        XCTAssertGreaterThan(pineRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let forestRes = try await callTool(server: server, name: "scene_create_pine_forest", arguments: [
            "count": .int(8),
            "innerRadius": .double(7.0),
            "outerRadius": .double(16.0),
            "seed": .int(79),
            "snowMaterial": .string("AlpinePowderSnow")
        ])
        XCTAssertFalse(forestRes.isError, "scene_create_pine_forest failed: \(forestRes.parsedText ?? .null)")
        XCTAssertEqual(forestRes.parsedText?["treeCount"]?.intValue, 8)

        let tmpManifest = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpoly_v79_cameras_\(UUID().uuidString).json").path
        defer { try? FileManager.default.removeItem(atPath: tmpManifest) }

        let camExportRes = try await callTool(server: server, name: "scene_export_camera_presets_json", arguments: [
            "outputPath": .string(tmpManifest)
        ])
        XCTAssertFalse(camExportRes.isError, "scene_export_camera_presets_json failed: \(camExportRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(camExportRes.parsedText?["cameraCount"]?.intValue ?? 0, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpManifest))

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V7.9 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.frostedSnowSparkle.shaderCode, 57)
        XCTAssertEqual(ProceduralSurfacePattern.stainedTudorTimber.shaderCode, 58)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 236, "Expected 236+ native MCP tools in MacPoly V7.9!")
    }

    func testV80GrandMilestone240Tools60Shaders18HDRIsColosseumFloatingCitadelAndReport() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let envRes = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("bioluminescentTwilight"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envRes.isError, "bioluminescentTwilight HDRI failed: \(envRes.parsedText ?? .null)")

        let matDamask = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("RoyalDamaskBanner"),
            "baseColor": .array([.double(0.56), .double(0.09), .double(0.16), .double(1.0)]),
            "surfacePattern": .string("damaskRoyalSilk"),
            "patternScale": .double(1.4)
        ])
        XCTAssertFalse(matDamask.isError)

        let matGalaxy = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("GalaxyNebulaCore"),
            "baseColor": .array([.double(0.24), .double(0.52), .double(0.96), .double(1.0)]),
            "surfacePattern": .string("galaxyNebulaCrystal"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(matGalaxy.isError)

        let colRes = try await callTool(server: server, name: "object_add_colosseum_arena", arguments: [
            "name": .string("FlavianColosseum"),
            "radius": .double(7.5),
            "tiers": .int(3),
            "translation": .array([.double(-14.0), .double(0.0), .double(-16.0)])
        ])
        XCTAssertFalse(colRes.isError, "object_add_colosseum_arena failed: \(colRes.parsedText ?? .null)")
        XCTAssertGreaterThan(colRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        let citRes = try await callTool(server: server, name: "object_add_floating_citadel", arguments: [
            "name": .string("PandoraCitadel"),
            "crystalMaterial": .string("GalaxyNebulaCore"),
            "translation": .array([.double(0.0), .double(5.5), .double(-10.0)])
        ])
        XCTAssertFalse(citRes.isError, "object_add_floating_citadel failed: \(citRes.parsedText ?? .null)")
        XCTAssertGreaterThan(citRes.parsedText?["faceCount"]?.intValue ?? 0, 300)

        let islRes = try await callTool(server: server, name: "scene_create_floating_islands", arguments: [
            "count": .int(6),
            "innerRadius": .double(8.0),
            "outerRadius": .double(16.0),
            "crystalMaterial": .string("GalaxyNebulaCore")
        ])
        XCTAssertFalse(islRes.isError, "scene_create_floating_islands failed: \(islRes.parsedText ?? .null)")
        XCTAssertEqual(islRes.parsedText?["islandCount"]?.intValue, 6)

        let repRes = try await callTool(server: server, name: "scene_v8_milestone_report", arguments: [:])
        XCTAssertFalse(repRes.isError, "scene_v8_milestone_report failed: \(repRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(repRes.parsedText?["nativeMCPToolCount"]?.intValue ?? 0, 240)
        XCTAssertGreaterThanOrEqual(repRes.parsedText?["builtIn3DShaderCount"]?.intValue ?? 0, 60)
        XCTAssertGreaterThanOrEqual(repRes.parsedText?["selfIlluminatedShaderCount"]?.intValue ?? 0, 10)
        XCTAssertGreaterThanOrEqual(repRes.parsedText?["proceduralHDRIDomeCount"]?.intValue ?? 0, 18)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V8.0 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.damaskRoyalSilk.shaderCode, 59)
        XCTAssertEqual(ProceduralSurfacePattern.galaxyNebulaCrystal.shaderCode, 60)
        XCTAssertGreaterThanOrEqual(EnvironmentPreset.allCases.count, 18)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 240, "Expected 240+ native MCP tools in MacPoly V8.0 Grand Milestone!")
    }

    func testV81TriumphalArchOverwaterBungalowResortPierLightingContrastAnd62Shaders() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let envRes = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("sunlitCoralAtoll"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envRes.isError)

        let matBasalt = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("CausewayBasalt"),
            "baseColor": .array([.double(0.28), .double(0.30), .double(0.33), .double(1.0)]),
            "surfacePattern": .string("basaltHexColumns"),
            "patternScale": .double(1.15)
        ])
        XCTAssertFalse(matBasalt.isError)

        let matGoldLeaf = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("FlorentineGoldLeaf"),
            "baseColor": .array([.double(1.0), .double(0.82), .double(0.30), .double(1.0)]),
            "metallic": .double(0.96),
            "surfacePattern": .string("solarGoldLeaf"),
            "patternScale": .double(1.5)
        ])
        XCTAssertFalse(matGoldLeaf.isError)

        let archRes = try await callTool(server: server, name: "object_add_triumphal_arch", arguments: [
            "name": .string("ConstantineArch"),
            "stoneMaterial": .string("CausewayBasalt"),
            "goldMaterial": .string("FlorentineGoldLeaf"),
            "translation": .array([.double(0.0), .double(0.0), .double(-14.0)])
        ])
        XCTAssertFalse(archRes.isError, "object_add_triumphal_arch failed: \(archRes.parsedText ?? .null)")
        XCTAssertGreaterThan(archRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let villaRes = try await callTool(server: server, name: "object_add_overwater_bungalow", arguments: [
            "name": .string("HeroBoraBungalow"),
            "translation": .array([.double(-8.0), .double(0.0), .double(-6.0)])
        ])
        XCTAssertFalse(villaRes.isError, "object_add_overwater_bungalow failed: \(villaRes.parsedText ?? .null)")
        XCTAssertGreaterThan(villaRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        let pierRes = try await callTool(server: server, name: "scene_create_lagoon_resort_pier", arguments: [
            "pairs": .int(2),
            "spacingZ": .double(8.5)
        ])
        XCTAssertFalse(pierRes.isError, "scene_create_lagoon_resort_pier failed: \(pierRes.parsedText ?? .null)")
        XCTAssertEqual(pierRes.parsedText?["villaCount"]?.intValue, 4)

        _ = try await callTool(server: server, name: "object_add_light", arguments: ["name": .string("AtollSun"), "kind": .string("directional"), "intensity": .double(5.5), "castsShadows": .bool(true)])
        let contrastRes = try await callTool(server: server, name: "scene_analyze_lighting_contrast", arguments: [:])
        XCTAssertFalse(contrastRes.isError, "scene_analyze_lighting_contrast failed: \(contrastRes.parsedText ?? .null)")
        XCTAssertGreaterThanOrEqual(contrastRes.parsedText?["shadowCastingLightCount"]?.intValue ?? 0, 1)

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V8.1 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.basaltHexColumns.shaderCode, 61)
        XCTAssertEqual(ProceduralSurfacePattern.solarGoldLeaf.shaderCode, 62)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 244, "Expected 244+ native MCP tools in MacPoly V8.1!")
    }

    func testV83OrientalPalaceMushroomGarlandTurntableManifest64Shaders20HDRIs248Tools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let envSnow = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("snowyMountainPeak"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envSnow.isError)

        let envForest = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("enchantedBiolumForest"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envForest.isError)

        let matMycelium = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("GlowMycelium"),
            "baseColor": .array([.double(0.06), .double(0.14), .double(0.18), .double(1.0)]),
            "surfacePattern": .string("bioluminescentMycelium"),
            "patternScale": .double(1.35)
        ])
        XCTAssertFalse(matMycelium.isError)

        let matCarpet = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("SamarkandSilkRug"),
            "baseColor": .array([.double(0.58), .double(0.08), .double(0.12), .double(1.0)]),
            "surfacePattern": .string("persianCarpetWeave"),
            "patternScale": .double(1.25)
        ])
        XCTAssertFalse(matCarpet.isError)

        let palaceRes = try await callTool(server: server, name: "object_add_oriental_palace", arguments: [
            "name": .string("RegistanPalace"),
            "masonryMaterial": .string("SamarkandSilkRug"),
            "translation": .array([.double(0.0), .double(0.0), .double(-14.0)])
        ])
        XCTAssertFalse(palaceRes.isError, "object_add_oriental_palace failed: \(palaceRes.parsedText ?? .null)")
        XCTAssertGreaterThan(palaceRes.parsedText?["faceCount"]?.intValue ?? 0, 250)

        let mushRes = try await callTool(server: server, name: "object_add_fantasy_mushroom_tree", arguments: [
            "name": .string("CanopyMushroom"),
            "capMaterial": .string("GlowMycelium"),
            "translation": .array([.double(-7.0), .double(0.0), .double(-4.0)])
        ])
        XCTAssertFalse(mushRes.isError, "object_add_fantasy_mushroom_tree failed: \(mushRes.parsedText ?? .null)")
        XCTAssertGreaterThan(mushRes.parsedText?["faceCount"]?.intValue ?? 0, 250)

        let garlandRes = try await callTool(server: server, name: "scene_create_lantern_garland", arguments: [
            "namePrefix": .string("CourtyardGarland"),
            "start": .array([.double(-6.5), .double(5.5), .double(-4.0)]),
            "end": .array([.double(6.5), .double(5.5), .double(-4.0)]),
            "lanternCount": .int(7),
            "sag": .double(1.1)
        ])
        XCTAssertFalse(garlandRes.isError, "scene_create_lantern_garland failed: \(garlandRes.parsedText ?? .null)")
        XCTAssertEqual(garlandRes.parsedText?["lanternCount"]?.intValue, 7)

        let tmpManifest = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpoly_v83_turntable_\(UUID().uuidString).json").path
        defer { try? FileManager.default.removeItem(atPath: tmpManifest) }
        let manifestRes = try await callTool(server: server, name: "scene_export_turntable_frames_manifest", arguments: [
            "path": .string(tmpManifest),
            "frameCount": .int(12),
            "elevationDegrees": .double(24.0)
        ])
        XCTAssertFalse(manifestRes.isError, "scene_export_turntable_frames_manifest failed: \(manifestRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpManifest))
        try assertSortedKeys(URL(fileURLWithPath: tmpManifest))

        let ptRes = try await callTool(server: server, name: "render_frame", arguments: [
            "engine": .string("pathtracer"),
            "width": .int(128),
            "height": .int(96),
            "spp": .int(4)
        ])
        XCTAssertFalse(ptRes.isError, "V8.3 Path Tracer render failed: \(ptRes.parsedText ?? .null)")
        XCTAssertEqual(ProceduralSurfacePattern.bioluminescentMycelium.shaderCode, 63)
        XCTAssertEqual(ProceduralSurfacePattern.persianCarpetWeave.shaderCode, 64)
        XCTAssertGreaterThanOrEqual(EnvironmentPreset.allCases.count, 20, "Expected 20+ procedural HDRI sky domes in MacPoly V8.3!")
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 248, "Expected 248+ native MCP tools in MacPoly V8.3!")
    }

    func testV84HimalayanStupaCableCarPrayerFlagsHTMLPortfolio66Shaders252ToolsMilestone() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let envRes = try await callTool(server: server, name: "environment_set", arguments: [
            "preset": .string("snowyMountainPeak"),
            "hdriVisibleInBackground": .bool(true)
        ])
        XCTAssertFalse(envRes.isError)

        let matIce = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("GlacierIceMat"),
            "baseColor": .array([.double(0.24), .double(0.72), .double(0.96), .double(1.0)]),
            "surfacePattern": .string("glacierBlueIce"),
            "patternScale": .double(0.85)
        ])
        XCTAssertFalse(matIce.isError)

        let matGold = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("TibetanGoldMat"),
            "baseColor": .array([.double(0.92), .double(0.72), .double(0.22), .double(1.0)]),
            "metallic": .double(0.92),
            "surfacePattern": .string("tibetanMandalaGold"),
            "patternScale": .double(1.45)
        ])
        XCTAssertFalse(matGold.isError)

        let stupaRes = try await callTool(server: server, name: "object_add_himalayan_stupa", arguments: [
            "name": .string("BoudhanathStupa"),
            "goldMaterial": .string("TibetanGoldMat"),
            "translation": .array([.double(0.0), .double(0.0), .double(-12.0)])
        ])
        XCTAssertFalse(stupaRes.isError, "object_add_himalayan_stupa failed: \(stupaRes.parsedText ?? .null)")
        XCTAssertGreaterThan(stupaRes.parsedText?["faceCount"]?.intValue ?? 0, 250)

        let gondolaRes = try await callTool(server: server, name: "object_add_alpine_cable_car", arguments: [
            "name": .string("MatterhornGondola"),
            "hullMaterial": .string("GlacierIceMat"),
            "translation": .array([.double(7.0), .double(6.5), .double(-6.0)])
        ])
        XCTAssertFalse(gondolaRes.isError, "object_add_alpine_cable_car failed: \(gondolaRes.parsedText ?? .null)")
        XCTAssertGreaterThan(gondolaRes.parsedText?["faceCount"]?.intValue ?? 0, 100)

        let flagsRes = try await callTool(server: server, name: "scene_create_prayer_flag_canopy", arguments: [
            "apex": .array([.double(0.0), .double(10.8), .double(-12.0)]),
            "radius": .double(9.5),
            "strandCount": .int(5),
            "flagsPerStrand": .int(8)
        ])
        XCTAssertFalse(flagsRes.isError, "scene_create_prayer_flag_canopy failed: \(flagsRes.parsedText ?? .null)")
        XCTAssertEqual(flagsRes.parsedText?["totalFlagCount"]?.intValue, 40)

        let tmpHTML = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpoly_v84_portfolio_\(UUID().uuidString).html").path
        defer { try? FileManager.default.removeItem(atPath: tmpHTML) }
        let htmlRes = try await callTool(server: server, name: "scene_export_studio_portfolio_html", arguments: [
            "outputPath": .string(tmpHTML),
            "title": .string("Himalayan V8.4 Test Portfolio"),
            "usdzFilename": .string("Test.usdz"),
            "width": .int(320),
            "height": .int(240),
            "spp": .int(4)
        ])
        XCTAssertFalse(htmlRes.isError, "scene_export_studio_portfolio_html failed: \(htmlRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpHTML))
        let htmlStr = try String(contentsOfFile: tmpHTML, encoding: .utf8)
        XCTAssertTrue(htmlStr.contains("data:image/png;base64,"))
        XCTAssertTrue(htmlStr.contains("rel=\"ar\""))

        XCTAssertEqual(ProceduralSurfacePattern.glacierBlueIce.shaderCode, 65)
        XCTAssertEqual(ProceduralSurfacePattern.tibetanMandalaGold.shaderCode, 66)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 252, "Expected 252+ native MCP tools in MacPoly V8.4!")
    }

    func testV85ConservatoryJellyfishPlantersLookboard68Shaders256ToolsMilestone() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)

        let matJelly = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("MoonJellyGlow"),
            "baseColor": .array([.double(0.10), .double(0.78), .double(0.96), .double(1.0)]),
            "surfacePattern": .string("bioluminescentJellyfish"),
            "patternScale": .double(1.2)
        ])
        XCTAssertFalse(matJelly.isError)

        let matIron = try await callTool(server: server, name: "material_create", arguments: [
            "name": .string("KewWroughtIron"),
            "baseColor": .array([.double(0.12), .double(0.13), .double(0.15), .double(1.0)]),
            "metallic": .double(0.86),
            "surfacePattern": .string("wroughtIronScrollwork"),
            "patternScale": .double(1.8)
        ])
        XCTAssertFalse(matIron.isError)

        let consRes = try await callTool(server: server, name: "object_add_victorian_conservatory", arguments: [
            "name": .string("KewPalmHouse"),
            "ironMaterial": .string("KewWroughtIron"),
            "translation": .array([.double(0.0), .double(0.0), .double(-14.0)])
        ])
        XCTAssertFalse(consRes.isError, "object_add_victorian_conservatory failed: \(consRes.parsedText ?? .null)")
        XCTAssertGreaterThan(consRes.parsedText?["faceCount"]?.intValue ?? 0, 250)

        let jellyRes = try await callTool(server: server, name: "object_add_deep_sea_jellyfish", arguments: [
            "name": .string("AbyssalMoonJelly"),
            "bellMaterial": .string("MoonJellyGlow"),
            "translation": .array([.double(0.0), .double(2.2), .double(-4.0)])
        ])
        XCTAssertFalse(jellyRes.isError, "object_add_deep_sea_jellyfish failed: \(jellyRes.parsedText ?? .null)")
        XCTAssertGreaterThan(jellyRes.parsedText?["faceCount"]?.intValue ?? 0, 250)

        let plantersRes = try await callTool(server: server, name: "scene_create_hanging_botanical_planters", arguments: [
            "count": .int(4),
            "spanX": .double(10.0),
            "ceilingY": .double(6.5),
            "zPosition": .double(-6.0),
            "ironMaterial": .string("KewWroughtIron")
        ])
        XCTAssertFalse(plantersRes.isError, "scene_create_hanging_botanical_planters failed: \(plantersRes.parsedText ?? .null)")
        XCTAssertEqual(plantersRes.parsedText?["planterCount"]?.intValue, 4)

        let tmpLook = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpoly_v85_lookboard_\(UUID().uuidString).png").path
        defer { try? FileManager.default.removeItem(atPath: tmpLook) }
        let lookRes = try await callTool(server: server, name: "scene_export_lookboard_contact_sheet", arguments: [
            "outputPath": .string(tmpLook),
            "tileWidth": .int(160),
            "tileHeight": .int(90),
            "spp": .int(4)
        ])
        XCTAssertFalse(lookRes.isError, "scene_export_lookboard_contact_sheet failed: \(lookRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpLook))
        XCTAssertEqual(lookRes.parsedText?["width"]?.intValue, 320)
        XCTAssertEqual(lookRes.parsedText?["height"]?.intValue, 180)

        XCTAssertEqual(ProceduralSurfacePattern.bioluminescentJellyfish.shaderCode, 67)
        XCTAssertEqual(ProceduralSurfacePattern.wroughtIronScrollwork.shaderCode, 68)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 256, "Expected 256+ native MCP tools in MacPoly V8.5!")
    }

    func testV91BlenderParityEditModeOperationsAndProportionalEditing263Tools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("V91EditModeParity")])

        // 1. Subdivide Faces -> Poke Faces (with normal spike offset)
        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("cube"),
            "name": .string("PokedCrystal")
        ])
        let subRes = try await callTool(server: server, name: "mesh_subdivide_faces", arguments: [
            "object": .string("PokedCrystal"),
            "cuts": .int(1)
        ])
        XCTAssertFalse(subRes.isError, "mesh_subdivide_faces failed: \(subRes.parsedText ?? .null)")
        XCTAssertEqual(subRes.parsedText?["faceCount"]?.intValue, 24)

        let pokeRes = try await callTool(server: server, name: "mesh_poke_faces", arguments: [
            "object": .string("PokedCrystal"),
            "offset": .double(0.35)
        ])
        XCTAssertFalse(pokeRes.isError, "mesh_poke_faces failed: \(pokeRes.parsedText ?? .null)")
        XCTAssertEqual(pokeRes.parsedText?["faceCount"]?.intValue, 96)

        // 2. To Sphere + Shrink/Fatten + Smooth Vertices
        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("cube"),
            "name": .string("SpheredCube")
        ])
        _ = try await callTool(server: server, name: "mesh_subdivide_faces", arguments: [
            "object": .string("SpheredCube"),
            "cuts": .int(2)
        ])
        let sphereRes = try await callTool(server: server, name: "mesh_to_sphere", arguments: [
            "object": .string("SpheredCube"),
            "factor": .double(1.0),
            "radius": .double(1.2)
        ])
        XCTAssertFalse(sphereRes.isError, "mesh_to_sphere failed: \(sphereRes.parsedText ?? .null)")

        let fattenRes = try await callTool(server: server, name: "mesh_shrink_fatten", arguments: [
            "object": .string("SpheredCube"),
            "distance": .double(0.15)
        ])
        XCTAssertFalse(fattenRes.isError, "mesh_shrink_fatten failed: \(fattenRes.parsedText ?? .null)")

        let smoothRes = try await callTool(server: server, name: "mesh_smooth_vertices", arguments: [
            "object": .string("SpheredCube"),
            "factor": .double(0.5),
            "iterations": .int(3)
        ])
        XCTAssertFalse(smoothRes.isError, "mesh_smooth_vertices failed: \(smoothRes.parsedText ?? .null)")

        // 3. Proportional Transform (Smooth & Sphere falloff on subdivided plane)
        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("plane"),
            "name": .string("WaveCanopy"),
            "size": .double(6.0),
            "segments": .int(10)
        ])
        let propRes = try await callTool(server: server, name: "mesh_proportional_transform", arguments: [
            "object": .string("WaveCanopy"),
            "center": .array([.double(0.0), .double(0.0), .double(0.0)]),
            "translation": .array([.double(0.0), .double(1.4), .double(0.0)]),
            "radius": .double(2.2),
            "falloff": .string("smooth")
        ])
        XCTAssertFalse(propRes.isError, "mesh_proportional_transform failed: \(propRes.parsedText ?? .null)")

        // 4. Symmetrize (+X -> -X) & Spin
        let symRes = try await callTool(server: server, name: "mesh_symmetrize", arguments: [
            "object": .string("PokedCrystal"),
            "axis": .string("x"),
            "positiveToNegative": .bool(true)
        ])
        XCTAssertFalse(symRes.isError, "mesh_symmetrize failed: \(symRes.parsedText ?? .null)")
        XCTAssertGreaterThan(symRes.parsedText?["faceCount"]?.intValue ?? 0, 20)

        let spinCheck = try MeshHandle.cube(size: SIMD3(0.4, 0.4, 0.4))
            .applyTransform(Transform(translation: SIMD3(1.2, 0, 0)).matrix).get().mesh
            .spinFaces(faceIDs: nil, axis: .y, angleDegrees: 360.0, steps: 6).get()
        XCTAssertEqual(spinCheck.faceCount, 36)

        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 263, "Expected 263+ native MCP tools in MacPoly V9.1!")
    }

    func testV92BlenderParityObjectConstraintsAndFCurveEasingExtrapolation268Tools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("V92AnimationConstraints")])

        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("uvSphere"),
            "name": .string("SunCore"),
            "radius": .double(0.8)
        ])
        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("uvSphere"),
            "name": .string("OrbitPlanet"),
            "radius": .double(0.35)
        ])
        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("torus"),
            "name": .string("PlanetHalo"),
            "majorRadius": .double(0.6),
            "minorRadius": .double(0.05)
        ])

        // OrbitAround + CopyLocation + TrackTo Camera chain!
        let orbitRes = try await callTool(server: server, name: "constraint_add", arguments: [
            "object": .string("OrbitPlanet"),
            "kind": .string("orbitAround"),
            "targetObject": .string("SunCore"),
            "radius": .double(3.0),
            "speedDegreesPerSecond": .double(90.0),
            "phaseDegrees": .double(0.0)
        ])
        XCTAssertFalse(orbitRes.isError, "constraint_add orbitAround failed: \(orbitRes.parsedText ?? .null)")

        let copyLocRes = try await callTool(server: server, name: "constraint_add", arguments: [
            "object": .string("PlanetHalo"),
            "kind": .string("copyLocation"),
            "targetObject": .string("OrbitPlanet"),
            "offset": .array([.double(0.0), .double(0.1), .double(0.0)])
        ])
        XCTAssertFalse(copyLocRes.isError)

        let trackRes = try await callTool(server: server, name: "constraint_add", arguments: [
            "object": .string("Camera"),
            "kind": .string("trackTo"),
            "targetObject": .string("OrbitPlanet"),
            "trackAxis": .string("-Z"),
            "upAxis": .string("y")
        ])
        XCTAssertFalse(trackRes.isError)

        let listRes = try await callTool(server: server, name: "constraint_list", arguments: ["object": .string("OrbitPlanet")])
        XCTAssertEqual(listRes.parsedText?["count"]?.intValue, 1)

        for frame in [24, 0, 12, 48, 3, 24] {
            let detail = try await callTool(server: server, name: "pose_evaluate", arguments: [
                "object": .string("OrbitPlanet"), "frame": .int(Int64(frame))
            ])
            let theta = Double(frame) * Double.pi / 48
            let expected = SIMD3<Double>(3 * cos(theta), 0, 3 * sin(theta))
            let position = try XCTUnwrap(detail.parsedText?["worldPosition"]?.vec3Value)
            XCTAssertLessThan(simd_distance(position, expected), 1e-9)
            XCTAssertEqual(detail.parsedText?["rawWorldPosition"]?.vec3Value, .zero)
            let bulk = try await callTool(server: server, name: "pose_evaluate", arguments: ["frame": .int(Int64(frame))])
            let planet = try XCTUnwrap(bulk.parsedText?["objects"]?.arrayValue?.first { $0["name"]?.stringValue == "OrbitPlanet" })
            XCTAssertEqual(planet["worldMatrixColumnMajor"], detail.parsedText?["worldMatrixColumnMajor"])
            XCTAssertEqual(planet["worldPosition"], detail.parsedText?["worldPosition"])
        }

        // Verify live SceneEvaluator moves OrbitPlanet from (+3,0,0) at frame 0 to (0,0,+3) at frame 24 (t=1s, 90 deg)
        // AND PlanetHalo follows via CopyLocation AND Camera aims directly at OrbitPlanet via TrackTo!
        let snap = await host.readSnapshot()
        let eval = SceneEvaluator()
        let p0 = eval.evaluate(snapshot: snap, frame: 0, quality: .full)
        let p24 = eval.evaluate(snapshot: snap, frame: 24, quality: .full)
        let planetID = try XCTUnwrap(snap.objects.values.first { $0.name == "OrbitPlanet" }?.id)
        let haloID = try XCTUnwrap(snap.objects.values.first { $0.name == "PlanetHalo" }?.id)
        let inst0 = try XCTUnwrap(p0.instances.first { $0.objectID == planetID })
        let inst24 = try XCTUnwrap(p24.instances.first { $0.objectID == planetID })
        let halo24 = try XCTUnwrap(p24.instances.first { $0.objectID == haloID })

        XCTAssertEqual(inst0.worldMatrix.columns.3.x, 3.0, accuracy: 1e-3)
        XCTAssertEqual(inst24.worldMatrix.columns.3.x, 0.0, accuracy: 1e-2)
        XCTAssertEqual(inst24.worldMatrix.columns.3.z, 3.0, accuracy: 1e-2)
        XCTAssertEqual(halo24.worldMatrix.columns.3.z, 3.0, accuracy: 1e-2)
        XCTAssertEqual(halo24.worldMatrix.columns.3.y, 0.1, accuracy: 1e-2)

        // Verify TrackTo camera looks straight at planet at t=1s
        let camForward = simd_normalize(p24.activeCamera.forward)
        let toPlanet = simd_normalize(SIMD3<Double>(0, 0, 3) - p24.activeCamera.position)
        XCTAssertGreaterThan(simd_dot(camForward, toPlanet), 0.99, "TrackTo camera must aim directly at orbiting planet!")

        // Verify F-Curve easing + cycle extrapolation
        _ = try await callTool(server: server, name: "clip_create", arguments: [
            "name": .string("PulseClip"),
            "fps": .int(24),
            "startFrame": .int(0),
            "endFrame": .int(47)
        ])
        _ = try await callTool(server: server, name: "keyframe_insert", arguments: [
            "object": .string("SunCore"),
            "channel": .string("translation"),
            "frame": .int(0),
            "value": .array([.double(0.0), .double(0.0), .double(0.0)])
        ])
        _ = try await callTool(server: server, name: "keyframe_insert", arguments: [
            "object": .string("SunCore"),
            "channel": .string("translation"),
            "frame": .int(12),
            "value": .array([.double(0.0), .double(2.0), .double(0.0)])
        ])
        let easeRes = try await callTool(server: server, name: "fcurve_apply_easing", arguments: [
            "object": .string("SunCore"),
            "property": .string("translation"),
            "preset": .string("easeInOut")
        ])
        XCTAssertFalse(easeRes.isError)

        let extRes = try await callTool(server: server, name: "fcurve_set_extrapolation", arguments: [
            "object": .string("SunCore"),
            "property": .string("translation"),
            "extrapolation": .string("pingPong")
        ])
        XCTAssertFalse(extRes.isError)

        // Frame 24 with pingPong on [0..12] returns smoothly to y=0!
        let snapAnim = await host.readSnapshot()
        let sunID = try XCTUnwrap(snapAnim.objects.values.first { $0.name == "SunCore" }?.id)
        let pPing = eval.evaluate(snapshot: snapAnim, frame: 24, quality: .full)
        let sunInst = try XCTUnwrap(pPing.instances.first { $0.objectID == sunID })
        XCTAssertEqual(sunInst.worldMatrix.columns.3.y, 0.0, accuracy: 1e-2, "PingPong extrapolation should mirror back to y=0 at frame 24")

        // Verify constraint_remove
        if let cid = orbitRes.parsedText?["constraintID"]?.stringValue {
            let remRes = try await callTool(server: server, name: "constraint_remove", arguments: [
                "object": .string("OrbitPlanet"),
                "constraintID": .string(cid)
            ])
            XCTAssertFalse(remRes.isError)
        }

        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 268, "Expected 268+ native MCP tools in MacPoly V9.2!")
    }

    func testV93BlenderParitySplineCurvesHairFurParticleEmittersFollowPath272Tools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("V93CurvesHairParticles")])

        // 1. 3D Cyclic Beveled Spline Curve
        let splineRes = try await callTool(server: server, name: "object_add_spline_curve", arguments: [
            "name": .string("RibbonLoop"),
            "controlPoints": .array([
                .array([.double(-2), .double(0), .double(0)]),
                .array([.double(0), .double(2), .double(-1)]),
                .array([.double(2), .double(0), .double(0)]),
                .array([.double(0), .double(-1), .double(1)])
            ]),
            "bevelRadius": .double(0.12),
            "cyclic": .bool(true)
        ])
        XCTAssertFalse(splineRes.isError, "object_add_spline_curve failed: \(splineRes.parsedText ?? .null)")
        XCTAssertGreaterThan(splineRes.parsedText?["faceCount"]?.intValue ?? 0, 200)

        // 2. Live Non-Destructive Hair / Fur / Grass Modifier (#14)
        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("uvSphere"),
            "name": .string("FurryOrb"),
            "radius": .double(0.8)
        ])
        let hairRes = try await callTool(server: server, name: "object_add_hair_fur", arguments: [
            "object": .string("FurryOrb"),
            "count": .int(120),
            "length": .double(0.35),
            "curl": .double(0.18)
        ])
        XCTAssertFalse(hairRes.isError, "object_add_hair_fur failed: \(hairRes.parsedText ?? .null)")

        // 3. Live Time-Animated Physics Particle Emitter Modifier (#15)
        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("cylinder"),
            "name": .string("FountainNozzle"),
            "radius": .double(0.25),
            "height": .double(0.2)
        ])
        let partRes = try await callTool(server: server, name: "object_add_particle_emitter", arguments: [
            "object": .string("FountainNozzle"),
            "preset": .string("fountain"),
            "count": .int(80),
            "speed": .double(3.5)
        ])
        XCTAssertFalse(partRes.isError, "object_add_particle_emitter failed: \(partRes.parsedText ?? .null)")

        // 4. Follow-Path Spline Constraint on Camera
        let fpRes = try await callTool(server: server, name: "constraint_add_follow_path", arguments: [
            "object": .string("Camera"),
            "controlPoints": .array([
                .array([.double(-5), .double(2), .double(6)]),
                .array([.double(0), .double(3), .double(8)]),
                .array([.double(5), .double(2), .double(6)])
            ]),
            "cyclic": .bool(true),
            "speed": .double(0.25)
        ])
        XCTAssertFalse(fpRes.isError, "constraint_add_follow_path failed: \(fpRes.parsedText ?? .null)")

        // Evaluate across two frames: particles & follow-path camera MUST advance deterministically!
        let snap = await host.readSnapshot()
        let eval = SceneEvaluator()
        let p0 = eval.evaluate(snapshot: snap, frame: 0, quality: .full)
        let p24 = eval.evaluate(snapshot: snap, frame: 24, quality: .full)

        let furID = try XCTUnwrap(snap.objects.values.first { $0.name == "FurryOrb" }?.id)
        let furInst = try XCTUnwrap(p0.instances.first { $0.objectID == furID })
        let furMesh = try XCTUnwrap(p0.meshes[furInst.contentKey])
        XCTAssertGreaterThan(furMesh.triangleCount, 1200, "Hair/Fur modifier should generate dense strand geometry")

        let nozID = try XCTUnwrap(snap.objects.values.first { $0.name == "FountainNozzle" }?.id)
        let noz0 = try XCTUnwrap(p0.instances.first { $0.objectID == nozID })
        let noz24 = try XCTUnwrap(p24.instances.first { $0.objectID == nozID })
        XCTAssertNotEqual(noz0.contentKey, noz24.contentKey, "Animated particle emitter must update mesh cache between frames")
        XCTAssertGreaterThan(simd_length(p24.activeCamera.position - p0.activeCamera.position), 0.5, "Follow-Path camera must glide along spline")

        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 272, "Expected 272+ native MCP tools in MacPoly V9.3!")
    }

    func testV94BlenderParity14SculptBrushesRadialSymmetryAndGlobalMeshFilters274Tools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("V94SculptParity")])

        XCTAssertEqual(SculptBrushKind.allCases.count, 22)

        _ = try await callTool(server: server, name: "object_add_primitive", arguments: [
            "kind": .string("uvSphere"),
            "name": .string("SculptClayOrb"),
            "radius": .double(1.0),
            "segments": .int(24),
            "rings": .int(16)
        ])

        // Test all 5 brand-new C++20 Pro Brushes + 8-fold Radial Symmetry!
        let newBrushes: [(String, [[Double]])] = [
            ("snakeHook", [[1.0, 0.0, 0.0], [1.35, 0.25, 0.0]]),
            ("twist", [[0.0, 1.0, 0.0], [0.05, 1.0, 0.05]]),
            ("elasticGrab", [[0.0, 0.0, 1.0], [0.0, 0.2, 1.3]]),
            ("scrape", [[0.0, -1.0, 0.0], [0.15, -1.0, 0.15]]),
            ("clothFold", [[-1.0, 0.2, 0.0], [-1.0, -0.2, 0.2]])
        ]
        for (brushName, pts) in newBrushes {
            let res = try await callTool(server: server, name: "sculpt_radial_mandala", arguments: [
                "object": .string("SculptClayOrb"),
                "brush": .string(brushName),
                "points": .array(pts.map { .array($0.map { .double($0) }) }),
                "radialCount": .int(6),
                "radialAxis": .string("y"),
                "radius": .double(0.45),
                "strength": .double(0.6)
            ])
            XCTAssertFalse(res.isError, "Sculpt brush '\(brushName)' failed: \(res.parsedText ?? .null)")
        }

        // Test all 5 Global Sculpt Mesh Filters!
        for filter in ["surfaceNoise", "sharpen", "inflate", "relax", "smooth"] {
            let fRes = try await callTool(server: server, name: "mesh_sculpt_filter", arguments: [
                "object": .string("SculptClayOrb"),
                "filter": .string(filter),
                "strength": .double(0.15),
                "iterations": .int(2)
            ])
            XCTAssertFalse(fRes.isError, "Sculpt filter '\(filter)' failed: \(fRes.parsedText ?? .null)")
        }

        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 274, "Expected 274+ native MCP tools in MacPoly V9.4!")
    }

    func testV95BlenderParityNodeCompositorLiveAOVPassesAnd20GeometryNodes278Tools() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        _ = try await callTool(server: server, name: "scene_new", arguments: ["name": .string("V95GrandBlenderParity")])

        XCTAssertTrue(GeometryNodeKind.allCases.contains(.realizeInstances))

        // 1. Test all 3 V9.5 Geometry Node Presets (helixSpline, spikedTorus, grassyGrid)
        for (name, preset) in [("HelixNodeObj", "helixSpline"), ("SpikedNodeObj", "spikedTorus"), ("GrassNodeObj", "grassyGrid")] {
            _ = try await callTool(server: server, name: "object_add_primitive", arguments: ["kind": .string("cube"), "name": .string(name)])
            let gRes = try await callTool(server: server, name: "geonodes_add_v95_preset", arguments: [
                "object": .string(name),
                "preset": .string(preset)
            ])
            XCTAssertFalse(gRes.isError, "geonodes_add_v95_preset(\(preset)) failed: \(gRes.parsedText ?? .null)")
        }

        // Verify live evaluation produces dense procedural geometry for all 3 V9.5 Geometry Node objects!
        let snap = await host.readSnapshot()
        let eval = SceneEvaluator()
        let pkt = eval.evaluate(snapshot: snap, frame: 0, quality: .full)
        for name in ["HelixNodeObj", "SpikedNodeObj", "GrassNodeObj"] {
            let oid = try XCTUnwrap(snap.objects.values.first { $0.name == name }?.id)
            let inst = try XCTUnwrap(pkt.instances.first { $0.objectID == oid })
            let m = try XCTUnwrap(pkt.meshes[inst.contentKey])
            if name == "SpikedNodeObj" {
                XCTAssertEqual(m.triangleCount, 20 * 10 * 4, "Each torus quad should form a four-sided spike")
            }
            XCTAssertGreaterThan(m.triangleCount, 100, "Geometry Node preset '\(name)' should evaluate rich geometry")
        }

        // 2. Test Live AOV Pass Export + Post-Render Node Compositor!
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpoly_v95_aov_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let aovRes = try await callTool(server: server, name: "render_aov_passes", arguments: [
            "outputDirectory": .string(tmpDir.path),
            "width": .int(256),
            "height": .int(144),
            "spp": .int(4),
            "compositorPreset": .string("tealorange")
        ])
        XCTAssertFalse(aovRes.isError, "render_aov_passes failed: \(aovRes.parsedText ?? .null)")
        for fname in ["beauty.png", "albedo.png", "normal.png", "depth.png", "composited.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent(fname).path), "Missing AOV/Compositor pass: \(fname)")
        }

        // 3. Test standalone compositor_apply_graph on beauty.png
        let noirOut = tmpDir.appendingPathComponent("noir_comp.png").path
        let compRes = try await callTool(server: server, name: "compositor_apply_graph", arguments: [
            "inputPath": .string(tmpDir.appendingPathComponent("beauty.png").path),
            "outputPath": .string(noirOut),
            "preset": .string("noir")
        ])
        XCTAssertFalse(compRes.isError, "compositor_apply_graph failed: \(compRes.parsedText ?? .null)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: noirOut))

        // 4. Verify Grand Parity Report & 278+ MCP Tools!
        let reportRes = try await callTool(server: server, name: "scene_blender_parity_report", arguments: [:])
        XCTAssertFalse(reportRes.isError)
        XCTAssertEqual(reportRes.parsedText?["version"]?.stringValue, PolyCoreModule.version)
        XCTAssertEqual(reportRes.parsedText?["blenderParity"]?.stringValue, "unverified")
        XCTAssertEqual(reportRes.parsedText?["liveNonDestructiveModifiers"]?.intValue, 15)
        XCTAssertEqual(reportRes.parsedText?["cppProSculptBrushes"]?.intValue, SculptBrushKind.allCases.count)
        XCTAssertEqual(reportRes.parsedText?["geometryNodeKinds"]?.intValue, GeometryNodeKind.allCases.count)
        XCTAssertGreaterThanOrEqual(MCPToolRegistry.allSchemas.count, 278, "Expected 278+ native MCP tools in MacPoly V9.5!")
    }
}

extension PolyMCPTests {
    func testQ13ForestFieldsSpreadsheetAndRealizeViaMCP() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let created = try await callTool(server: server, name: "geo_nodes_create_forest", arguments: [
            "object": .string("Cube"), "count": .int(12), "coverage": .double(1), "growth": .bool(true)
        ])
        XCTAssertFalse(created.isError, "\(created.parsedText ?? .null)")
        let page = try await callTool(server: server, name: "geo_nodes_spreadsheet", arguments: [
            "object": .string("Cube"), "limit": .int(2), "frame": .int(1), "includeCheckpoint": .bool(true)
        ])
        XCTAssertFalse(page.isError, "\(page.parsedText ?? .null)")
        XCTAssertEqual(page.parsedText?["rows"]?.arrayValue?.count, 2)
        let key = try XCTUnwrap(page.parsedText?["rows"]?.arrayValue?.first?["stableID"]?.stringValue)
        let checkpoint = try XCTUnwrap(page.parsedText?["checkpointJSON"]?.stringValue)
        let replay = try await callTool(server: server, name: "geo_nodes_spreadsheet", arguments: [
            "object": .string("Cube"), "stableID": .string(key), "frame": .int(4), "checkpointJSON": .string(checkpoint)
        ])
        XCTAssertFalse(replay.isError, "\(replay.parsedText ?? .null)")
        let rows = try XCTUnwrap(replay.parsedText?["rows"]?.arrayValue)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["stableID"]?.stringValue, key)
        XCTAssertEqual(try XCTUnwrap(rows.first?["values"]?["density"]?.doubleValue), 1.06, accuracy: 1e-10)
        let changed = try await callTool(server: server, name: "geo_nodes_edit_fields", arguments: [
            "object": .string("Cube"), "group": .string("growth"), "socket": .string("rate"),
            "value": .double(0.02), "label": .string("Increment")
        ])
        XCTAssertFalse(changed.isError, "\(changed.parsedText ?? .null)")
        let expected = await host.readSnapshot()
        let wrongType = try await callTool(server: server, name: "geo_nodes_edit_fields", arguments: [
            "object": .string("Cube"), "socket": .string("coverage"), "value": .bool(false)
        ])
        XCTAssertTrue(wrongType.isError)
        let afterFailure = await host.readSnapshot()
        XCTAssertEqual(afterFailure, expected)
        let stale = try await callTool(server: server, name: "geo_nodes_spreadsheet", arguments: [
            "object": .string("Cube"), "frame": .int(4), "checkpointJSON": .string(checkpoint)
        ])
        XCTAssertTrue(stale.isError)
        let realized = try await callTool(server: server, name: "geo_nodes_realize", arguments: [
            "object": .string("Cube"), "start": .int(1), "count": .int(2)
        ])
        XCTAssertFalse(realized.isError, "\(realized.parsedText ?? .null)")
        XCTAssertGreaterThan(realized.parsedText?["realizedFaces"]?.intValue ?? 0, 6)
        let muted = try await callTool(server: server, name: "geo_nodes_edit_fields", arguments: [
            "object": .string("Cube"), "node": .string("Realize Instances"), "muted": .bool(true)
        ])
        XCTAssertFalse(muted.isError, "\(muted.parsedText ?? .null)")
        XCTAssertEqual(muted.parsedText?["realizedFaces"]?.intValue, 6)
    }
}

extension PolyMCPTests {
    func testPoissonAndRealizationDepthViaMCP() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let created = try await callTool(server: server, name: "geo_nodes_create_forest", arguments: [
            "object": .string("Cube"), "count": .int(200), "coverage": .double(1), "distanceMin": .double(50)
        ])
        XCTAssertEqual(created.parsedText?["instanceCount"]?.intValue, 1)
        let restored = try await callTool(server: server, name: "geo_nodes_edit_fields", arguments: [
            "object": .string("Cube"), "distanceMin": .double(0)
        ])
        XCTAssertEqual(restored.parsedText?["instanceCount"]?.intValue, 200)
        let before = await host.readSnapshot()
        let rejected = try await callTool(server: server, name: "geo_nodes_realize", arguments: [
            "object": .string("Cube"), "depth": .int(-1)
        ])
        XCTAssertTrue(rejected.isError)
        let after = await host.readSnapshot()
        XCTAssertEqual(before, after)
        let bypass = try await callTool(server: server, name: "geo_nodes_realize", arguments: [
            "object": .string("Cube"), "depth": .int(0)
        ])
        XCTAssertEqual(bypass.parsedText?["instanceCount"]?.intValue, 200)
        let partial = try await callTool(server: server, name: "geo_nodes_realize", arguments: [
            "object": .string("Cube"), "depth": .int(1), "count": .int(4)
        ])
        XCTAssertEqual(partial.parsedText?["instanceCount"]?.intValue, 196)
    }
}
