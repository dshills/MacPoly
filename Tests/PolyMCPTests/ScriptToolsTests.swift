import PolyCore
import PolyAutomation
@testable import PolyMCP
import XCTest

/// Scripts use the tools of agents, through the same messages a real script sends.
final class ScriptToolsTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "script-tools-\(UUID().uuidString)")
    private var asked = [ScriptRequest]()
    private var allowsFolders = true

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func session(_ scene: DocumentSnapshot, folder: URL? = nil, permissions: String = #"["document.edit","tools.run"]"#) throws -> ScriptSession {
        var session = ScriptSession(snapshot: scene, selection: .init(), label: "Tools", token: "t", services: .init(), tools: MCPScriptTools(folder: folder))
        _ = try send(&session, "session.open", #"{"token":"t","protocol":1,"permissions":\#(permissions)}"#)
        return session
    }

    private func send(_ session: inout ScriptSession, _ method: String, _ params: String) throws -> [String: Any] {
        let line = Data(#"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":\#(params)}"#.utf8)
        let reply = try XCTUnwrap(session.reply(to: line, approve: { request in
            asked.append(request)
            if case .folder = request { return allowsFolders }
            return true
        }))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    func testScriptTextWithMissingOutlineLeavesNoPartialObject() throws {
        var session = try session(.makeEmpty())
        let failure = try refusal(&session, "object_add_3d_text", #"{"text":"HI\n😀\nTX","fontName":"HelveticaNeue-Bold"}"#)
        XCTAssertTrue(failure.message.contains("😀") && failure.message.contains("line 2"), failure.message)
        _ = try send(&session, "session.finish", "{}")
        XCTAssertEqual(session.outcome()?.changesProject, false)
    }

    /// After a change, write the new text with `macpoly script describe --tools`, then run Scripts/scripting/generate.py.
    func testCheckedInToolListIsCurrent() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Schemas/tools-v1.json")
        func tools(_ data: Data) throws -> [String: JSONValue] {
            let list = try JSONDecoder().decode(JSONValue.self, from: data).objectValue?["tools"]?.arrayValue ?? []
            return Dictionary(uniqueKeysWithValues: list.map { ($0.objectValue?["name"]?.stringValue ?? "", $0) })
        }
        let saved = try Data(contentsOf: file), built = MCPScriptTools.description()
        let old = try tools(saved), new = try tools(built)
        XCTAssertEqual(Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.sorted(), [], "Scripts have an old description of these tools.")
        XCTAssertTrue(saved == built, "The text differs.")
    }

    /// The guide for agents says how many tools there are.
    func testTheGuideCountsTheTools() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "docs/MCP.md")
        let said = try XCTUnwrap(String(contentsOf: file, encoding: .utf8).firstMatch(of: /(\d+) Native MCP Tools/)).1
        XCTAssertEqual(Int(said), MCPToolRegistry.allSchemas.count, "Write the new number at the top of docs/MCP.md.")
    }

    /// The reply of one tool, or a failed test.
    @discardableResult
    private func tool(_ session: inout ScriptSession, _ name: String, _ settings: String = "{}", line: UInt = #line) throws -> [String: Any] {
        let reply = try send(&session, "session.tool", #"{"tool":"\#(name)","settings":\#(settings)}"#)
        return try XCTUnwrap(reply["result"] as? [String: Any], "\(name): \(reply["error"] ?? "")", line: line)
    }

    private func refusal(_ session: inout ScriptSession, _ name: String, _ settings: String = "{}") throws -> (code: String, message: String) {
        let reply = try send(&session, "session.tool", #"{"tool":"\#(name)","settings":\#(settings)}"#)
        let error = try XCTUnwrap(reply["error"] as? [String: Any], name)
        return ((error["data"] as? [String: Any])?["code"] as? String ?? "", error["message"] as? String ?? "")
    }

    func testEveryAreaIsOneUndoStep() throws {
        let start = DocumentSnapshot.makeDefault(), history = TransactionHistory(initialSnapshot: start)
        var session = try session(start)
        // A command and tools see each other's work.
        let id = UUID().uuidString
        let added = try send(&session, "session.run", #"{"commands":[{"op":"object.add","id":"\#(id)","meshID":"\#(UUID().uuidString)","name":"Crate","primitive":"cube"}]}"#)
        XCTAssertNotNil(added["result"], "\(added)")
        let calls: [(String, String)] = [
            ("material_create", #"{"name":"Clay"}"#), ("material_assign", #"{"object":"Crate","material":"Clay"}"#),
            ("object_paint", #"{"object":"Crate","action":"setup","unwrap":true,"size":256,"name":"Base"}"#),
            ("object_paint", #"{"object":"Crate","action":"fill","color":[1,0,0]}"#),
            ("object_duplicate", #"{"object":"Crate","newName":"Second","offset":[3,0,0]}"#),
            ("object_add_primitive", #"{"kind":"uvSphere","name":"Ball","radius":1,"segments":32,"rings":16}"#),
            ("mesh_sculpt_stroke", #"{"object":"Ball","brush":"draw","points":[[0,0,1],[0.3,0,0.95]],"radius":0.4,"strength":0.8}"#),
            ("uv_project", #"{"object":"Second","method":"box","scale":2}"#),
            ("rig_create_skeleton", #"{"preset":"twoBone","name":"Rig"}"#),
            ("object_physics", #"{"objects":["Second"],"action":"apply","kind":"rigid"}"#),
            ("clip_create", #"{"name":"Move","startFrame":0,"endFrame":24}"#),
            ("keyframe_insert", #"{"object":"Ball","clip":"Move","channel":"translation","frame":12,"value":[0,2,0]}"#),
            ("geo_nodes_edit_graph", #"{"object":"Second","steps":[{"do":"add","kind":"curveLine","name":"Line"},{"do":"add","kind":"curveToMesh","name":"Tube"},{"do":"connect","from":"Line","to":"Tube","toSocket":"Curve"},{"do":"connect","from":"Tube","to":"Group Output"}]}"#),
            ("material_create", #"{"name":"Rust"}"#),
            ("material_nodes_set", #"{"material":"Rust","resolution":256,"nodes":[{"id":"noise","kind":"noiseTexture"},{"id":"out","kind":"principledOutput"}],"links":[{"from":"noise.Color","to":"out.BaseColor"}]}"#)
        ]
        var refused = [String]()
        for (name, settings) in calls {
            let reply = try send(&session, "session.tool", #"{"tool":"\#(name)","settings":\#(settings)}"#)
            if let error = reply["error"] as? [String: Any] { refused.append("\(name): \(error["message"] ?? "")") }
        }
        XCTAssertEqual(refused, [])
        XCTAssertEqual(asked, [.permissions([.edit, .tools])], "One question covers every edit.")
        _ = try send(&session, "session.finish", "{}")
        let outcome = try XCTUnwrap(session.outcome())
        XCTAssertNil(outcome.command)
        guard case .committed? = outcome.apply(to: history) else { return XCTFail("The history refused the script.") }
        let after = history.committedSnapshot
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undoLabel, "Tools")
        XCTAssertGreaterThan(after.revision, start.revision)
        XCTAssertTrue(["Crate", "Second", "Ball"].allSatisfy { name in after.objects.values.contains { $0.name == name } })
        XCTAssertEqual(after.objects.values.first { $0.name == "Second" }?.physics?.kind, .rigid)
        XCTAssertFalse(after.paintStacks.isEmpty)
        XCTAssertFalse(after.skeletons.isEmpty)
        XCTAssertTrue(after.clips.values.contains { $0.name == "Move" && !$0.tracks.isEmpty })
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), start.semanticHash())
        guard case .success = history.redo() else { return XCTFail("Redo") }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), after.semanticHash())
    }

    /// Keys, a strip on a layer, a marker with a camera and a clip setting, all from one script.
    func testAScriptMixesAnimationsInOneUndoStep() throws {
        let start = DocumentSnapshot.makeDefault(), history = TransactionHistory(initialSnapshot: start)
        let camera = try XCTUnwrap(start.objects.values.first { $0.kind.cameraData != nil }).name
        for name in ["animation_clip", "animation_curves", "animation_edit", "animation_markers", "animation_strips", "curve_draw", "curve_edit"] {
            XCTAssertTrue(ConfinedTools.allowed.contains(name), name)
        }
        var session = ScriptSession(snapshot: start, selection: .init(), label: "Mix", token: "t", services: .init(), tools: MCPScriptTools(folder: nil, isConfined: true))
        _ = try send(&session, "session.open", #"{"token":"t","protocol":1,"permissions":["document.edit","tools.run"]}"#)
        try tool(&session, "object_add_primitive", #"{"kind":"cube","name":"Crate"}"#)
        try tool(&session, "clip_create", #"{"name":"Wave","startFrame":0,"endFrame":24}"#)
        try tool(&session, "animation_edit", #"{"clip":"Wave","operation":"insert","object":"Crate","channel":"position","frame":0,"newValue":[0,0,0]}"#)
        try tool(&session, "animation_edit", #"{"clip":"Wave","operation":"insert","object":"Crate","channel":"position","frame":24,"newValue":[0,2,0]}"#)
        try tool(&session, "clip_create", #"{"name":"Shot","startFrame":0,"endFrame":96}"#)
        try tool(&session, "animation_strips", #"{"clip":"Shot","operation":"add","source":"Wave","frame":10}"#)
        try tool(&session, "animation_markers", #"{"clip":"Shot","operation":"add","name":"Cut","frame":30,"camera":"\#(camera)"}"#)
        XCTAssertTrue(try refusal(&session, "animation_strips", #"{"clip":"Shot","operation":"add","source":"Nobody"}"#).message.contains("Nobody"))
        _ = try send(&session, "session.finish", "{}")
        guard case .committed? = try XCTUnwrap(session.outcome()).apply(to: history) else { return XCTFail("The history refused the script.") }
        let after = history.committedSnapshot, shot = try XCTUnwrap(after.clips.values.first { $0.name == "Shot" }), wave = try XCTUnwrap(after.clips.values.first { $0.name == "Wave" })
        XCTAssertEqual(wave.tracks.first?.keyframes.count, 2)
        let strip = try XCTUnwrap(shot.action?.layers.flatMap(\.strips).first { $0.clipID == wave.id })
        XCTAssertEqual(strip.start, shot.tick(atFrame: 10))
        XCTAssertEqual(shot.action?.markers.first?.name, "Cut")
        XCTAssertNotNil(shot.action?.markers.first?.camera)
        XCTAssertEqual(history.undoCount, 1)
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), start.semanticHash())
    }

    /// Each shared animation command once, as one undo step, and the reason of each refusal is the one the tool gives.
    func testAScriptAnimatesWithSharedCommands() throws {
        var start = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(start.defaultInitialSelection.activeObjectID), second = TimeClock.ticksPerSecond
        start.objects[box]?.name = "Crate"
        let keys = [Keyframe(tick: 0, value: .vec3(.zero), interpolation: .cubicHermite), Keyframe(tick: second, value: .vec3(.one))]
        let clip = AnimationClip(name: "Shot", endFrame: 96, tracks: [.init(target: .objectTranslation(box), keyframes: keys)])
        start.clips = [clip.id: clip]
        start.renderSettings.activeClipID = clip.id
        let history = TransactionHistory(initialSnapshot: start), marker = UUID()
        var session = try session(start)
        func run(_ command: String) throws -> [String: Any] { try send(&session, "session.run", #"{"commands":[\#(command)]}"#) }

        let refusals: [(command: String, tool: String, settings: String)] = [
            (#"{"op":"key.move"}"#, "animation_edit", #"{"operation":"move"}"#),
            (#"{"op":"key.scale","pivotFrame":1e12,"factor":2}"#, "animation_edit", #"{"operation":"scaleTime","pivotFrame":1e12,"factor":2}"#),
            (#"{"op":"key.handle","side":"incoming","slope":1}"#, "animation_edit", #"{"operation":"handle","side":"incoming","slope":1}"#),
            (#"{"op":"key.remove"}"#, "animation_edit", #"{"operation":"delete"}"#),
            (#"{"op":"curve.edit","operation":"insert","curves":["Position"],"frame":3,"value":1}"#, "animation_edit", #"{"operation":"insert","curves":["Position"],"frame":3,"newValue":1}"#),
            (#"{"op":"marker.edit","operation":"update","markerID":"\#(marker.uuidString)","frame":3}"#, "animation_markers", #"{"operation":"update","marker":"\#(marker.uuidString)","frame":3}"#),
            (#"{"op":"clip.set","endFrame":2000000000}"#, "animation_clip", #"{"endFrame":2000000000}"#)
        ]
        for item in refusals {
            let error = try XCTUnwrap(run(item.command)["error"] as? [String: Any], item.command)
            let message = error["message"] as? String ?? "", other = try refusal(&session, item.tool, item.settings).message
            let reason = message.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
            XCTAssertFalse(reason.isEmpty, message)
            XCTAssertTrue(other.contains(reason), "\(message) / \(other)")
        }
        for command in [
            #"{"op":"key.move","fromFrame":24,"frames":12,"value":2,"axes":[1]}"#, #"{"op":"key.scale","pivotFrame":0,"factor":0.5}"#,
            #"{"op":"key.handle","keys":["\#(keys[0].id.uuidString)"],"side":"outgoing","slope":3}"#,
            #"{"op":"curve.edit","operation":"insert","curves":["Position"],"frame":40,"vector":[0,5,0]}"#, #"{"op":"key.remove","fromFrame":1,"toFrame":30}"#,
            #"{"op":"marker.edit","operation":"add","markerID":"\#(marker.uuidString)","name":"Cut","frame":30}"#, #"{"op":"clip.set","name":"Take","endFrame":48}"#
        ] {
            let reply = try run(command)
            XCTAssertNotNil(reply["result"], "\(command): \(reply)")
        }
        _ = try send(&session, "session.finish", "{}")
        guard case .committed? = try XCTUnwrap(session.outcome()).apply(to: history) else { return XCTFail("The history refused the script.") }
        let after = history.committedSnapshot, take = try XCTUnwrap(after.clips[clip.id])
        XCTAssertEqual(take.name, "Take")
        XCTAssertEqual(take.endFrame, 48)
        XCTAssertEqual(take.action?.markers, [.init(id: marker, name: "Cut", tick: clip.tick(atFrame: 30))])
        XCTAssertEqual(take.tracks.first?.keyframes.map(\.tick), [0, clip.tick(atFrame: 40)])
        XCTAssertEqual(take.tracks.first?.keyframes.first?.outTangent?.first, 3)
        XCTAssertEqual(after.renderSettings, start.renderSettings)
        XCTAssertEqual(history.undoCount, 1)
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), start.semanticHash())
    }

    /// The compositing commands and `composite_graph` share their code, so they refuse with the same words.
    func testAScriptCompositesWithSharedCommands() throws {
        let start = DocumentSnapshot.makeDefault(), history = TransactionHistory(initialSnapshot: start), glow = NodeID().uuidString
        var session = try session(start)
        func run(_ command: String) throws -> [String: Any] { try send(&session, "session.run", #"{"commands":[\#(command)]}"#) }
        XCTAssertNotNil(try run(#"{"op":"composite.add","nodeID":"\#(glow)","operation":"glare"}"#)["result"])
        let refusals: [(command: String, settings: String)] = [
            (#"{"op":"composite.look","look":"shiny"}"#, #"{"action":"look","look":"shiny"}"#),
            (#"{"op":"composite.add","nodeID":"\#(UUID().uuidString)","operation":"shine"}"#, #"{"action":"insert","operation":"shine"}"#),
            (#"{"op":"composite.set","nodeID":"\#(glow)","settings":{"strength":99}}"#, #"{"action":"set","node":"\#(glow)","settings":{"strength":99}}"#),
            (#"{"op":"composite.edit","operation":"disconnect","nodeID":"\#(glow)","input":"Mask"}"#, #"{"action":"disconnect","node":"\#(glow)","input":"Mask"}"#),
            (#"{"op":"composite.edit","operation":"connect","fromID":"\#(glow)","nodeID":"\#(glow)"}"#, #"{"action":"connect","from":"\#(glow)","node":"\#(glow)"}"#)
        ]
        for item in refusals {
            let error = try XCTUnwrap(run(item.command)["error"] as? [String: Any], item.command)
            let message = error["message"] as? String ?? "", other = try refusal(&session, "composite_graph", item.settings).message
            let reason = message.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
            XCTAssertFalse(reason.isEmpty, message)
            XCTAssertTrue(other.contains(reason), "\(message) / \(other)")
        }
        XCTAssertNotNil(try run(#"{"op":"composite.edit","operation":"useInRenders"}"#)["result"])
        _ = try send(&session, "session.finish", "{}")
        guard case .committed? = try XCTUnwrap(session.outcome()).apply(to: history) else { return XCTFail("The history refused the script.") }
        XCTAssertEqual(history.committedSnapshot.compositeGraph?.isActive, true)
        XCTAssertEqual(history.committedSnapshot.compositeGraph?.outputs[0].node.uuidString, glow)
        XCTAssertEqual(history.undoCount, 1)
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), start.semanticHash())
    }

    func testAProjectThatMovedOnIsNotReplaced() throws {
        let start = DocumentSnapshot.makeDefault(), history = TransactionHistory(initialSnapshot: start)
        var session = try session(start)
        try tool(&session, "object_add_primitive", #"{"kind":"cube","name":"Late"}"#)
        _ = try send(&session, "session.finish", "{}")
        let outcome = try XCTUnwrap(session.outcome()), object = try XCTUnwrap(start.objectOrder.first)
        history.commit(command: .renameObject(objectID: object, newName: "Mine"))
        guard case .failed(.staleRevision)? = outcome.apply(to: history) else { return XCTFail("It replaced newer work.") }
        XCTAssertEqual(history.committedSnapshot.objects[object]?.name, "Mine")
    }

    func testRefusalsChangeNothingAndExplain() throws {
        let start = DocumentSnapshot.makeDefault()
        var session = try session(start)
        for name in ["scene_new", "scene_save", "scene_undo", "session_say", "tools_run", "no_such_tool"] {
            XCTAssertEqual(try refusal(&session, name).code, "unknown_command", name)
        }
        let typo = try refusal(&session, "object_add_primitive", #"{"kind":"cube","colour":[1,0,0]}"#)
        XCTAssertEqual(typo.code, "invalid_command")
        XCTAssertTrue(typo.message.contains("colour"), typo.message)
        XCTAssertTrue(try refusal(&session, "object_transform", #"{"object":"Nobody"}"#).message.contains("Nobody"))
        _ = try send(&session, "session.finish", "{}")
        XCTAssertEqual(session.outcome()?.changesProject, false)

        var plain = try self.session(start, permissions: #"["document.edit"]"#)
        XCTAssertEqual(try refusal(&plain, "object_add_primitive", #"{"kind":"cube"}"#).code, "not_permitted")
    }

    func testDistributedRenderingRequiresCleanAuthorizedSession() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scene = DocumentSnapshot.makeEmpty()
        let list = #"{"action":"list"}"#
        let check = #"{"action":"check","path":"job.json","workerIDs":["test"],"mode":"single","backend":"metal"}"#
        for restricted in [MCPScriptTools(folder: folder, isConfined: true), MCPScriptTools(folder: folder, preview: true)] {
            for name in ["render_workers", "render_jobs", "render_dispatch"] {
                XCTAssertThrowsError(try restricted.prepare(name, settings: Data((name == "render_dispatch" ? check : list).utf8))) {
                    XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted)
                }
            }
        }
        var denied = try session(scene, folder: folder, permissions: "[]")
        XCTAssertEqual(try refusal(&denied, "render_workers", list).code, "not_permitted")
        var granted = try session(scene, folder: folder, permissions: #"["tools.run"]"#)
        let workers = try tool(&granted, "render_workers", list)["result"] as? [String: Any]
        XCTAssertNotNil(workers?["workers"] as? [Any])
        let jobs = try tool(&granted, "render_jobs", list)["result"] as? [String: Any]
        XCTAssertNotNil(jobs?["jobs"] as? [Any])
        XCTAssertEqual(try refusal(&granted, "render_workers", #"{"action":"list","client":"mcp"}"#).code, "invalid_command")

        allowsFolders = false
        asked.removeAll()
        for action in ["status", "pause", "resume", "cancel"] {
            XCTAssertEqual(try refusal(&granted, "render_jobs", #"{"action":"\#(action)","jobID":"test"}"#).code, "not_permitted")
        }
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(try refusal(&granted, "render_dispatch", check).code, "not_permitted")
        XCTAssertEqual(try refusal(&granted, "render_jobs", #"{"action":"resume","jobID":"test","file":"job.json"}"#).code, "not_permitted")
        XCTAssertEqual(asked, [.folder(folder.standardizedFileURL), .folder(folder.standardizedFileURL)])
        _ = try send(&granted, "session.finish", "{}")
        XCTAssertEqual(granted.outcome()?.changesProject, false)

        var dirty = try session(scene, folder: folder)
        try tool(&dirty, "object_add_primitive", #"{"kind":"cube"}"#)
        asked.removeAll()
        XCTAssertEqual(try refusal(&dirty, "render_dispatch", check).code, "not_permitted")
        XCTAssertEqual(try refusal(&dirty, "render_jobs", list).code, "not_permitted")
        XCTAssertTrue(asked.isEmpty, "Staged edits must stop dispatch before asking for files.")
        XCTAssertNil(dirty.outcome(), "Discarding the unfinished script must discard the staged cube.")
    }

    func testBlendInspectionRequiresToolsAndTheSourceFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = #"{"path":"Source.blend"}"#
        let scene = DocumentSnapshot.makeDefault()
        var denied = try session(scene, folder: folder, permissions: "[]")
        XCTAssertEqual(try refusal(&denied, "inspect_blend", settings).code, "not_permitted")
        asked.removeAll()
        var granted = try session(scene, folder: folder, permissions: #"["tools.run"]"#)
        allowsFolders = false
        XCTAssertEqual(try refusal(&granted, "inspect_blend", settings).code, "not_permitted")
        XCTAssertEqual(asked.last, .folder(folder.standardizedFileURL))
        allowsFolders = true
        try tool(&granted, "export_blend", #"{"outputPath":"Source.blend","acceptLosses":true}"#)
        let inventory = try XCTUnwrap(try tool(&granted, "inspect_blend", settings)["result"] as? [String:Any])
        XCTAssertEqual((inventory["sourceSHA256"] as? String)?.count, 64)
        XCTAssertFalse(try XCTUnwrap(inventory["conversionLosses"] as? [String]).isEmpty)
        _ = try send(&granted, "session.finish", "{}")
        XCTAssertEqual(granted.outcome()?.changesProject, false)
        let confined = MCPScriptTools(folder: folder, isConfined: true)
        XCTAssertThrowsError(try confined.prepare("inspect_blend", settings: Data(settings.utf8))) {
            XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted)
        }
    }

    func testConvertBlendRequiresEveryFolderAndARegularScriptRun() throws {
        let work = folder.appendingPathComponent("Work"), other = folder.appendingPathComponent("Other")
        for dir in [work, other] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let copy = work.appendingPathComponent("Copy.macpoly")
        let scene = DocumentSnapshot.makeDefault()
        let settings = #"{"path":"Source.blend","destination":"Copy.macpoly","acceptLosses":true}"#
        var denied = try session(scene, folder: work, permissions: "[]")
        XCTAssertEqual(try refusal(&denied, "convert_blend", settings).code, "not_permitted")
        for restricted in [MCPScriptTools(folder: work, isConfined: true), MCPScriptTools(folder: work, preview: true)] {
            XCTAssertThrowsError(try restricted.prepare("convert_blend", settings: Data(settings.utf8))) {
                XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted)
            }
        }
        var granted = try session(scene, folder: work, permissions: #"["tools.run"]"#)
        try tool(&granted, "export_blend", #"{"outputPath":"Source.blend","acceptLosses":true}"#)
        try FileManager.default.createSymbolicLink(at: work.appendingPathComponent("Link"), withDestinationURL: other)
        allowsFolders = false
        for outside in [
            #"{"path":"../Other/File.blend","destination":"Copy.macpoly","acceptLosses":true}"#,
            #"{"path":"Source.blend","destination":"../Other/Copy.macpoly","acceptLosses":true}"#,
            #"{"path":"Source.blend","destination":"Link/nested/Copy.macpoly","acceptLosses":true}"#,
            #"{"path":"Source.blend","destination":"Copy.macpoly","acceptLosses":true,"libraryRoot":".."}"#
        ] {
            asked.removeAll()
            XCTAssertEqual(try refusal(&granted, "convert_blend", outside).code, "not_permitted")
            XCTAssertEqual(asked.count, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        }
        XCTAssertEqual(asked.last, .folder(folder.standardizedFileURL))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
        let receipt = try XCTUnwrap(try tool(&granted, "convert_blend", settings)["result"] as? [String: Any])
        XCTAssertEqual((receipt["sourceSHA256"] as? String)?.count, 64)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        _ = try send(&granted, "session.finish", "{}")
        XCTAssertEqual(granted.outcome()?.changesProject, false)
    }

    func testFilesAskOncePerFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var session = try session(.makeDefault(), folder: folder)
        try tool(&session, "export_stl", #"{"outputPath":"one.stl","allowLoss":["all"]}"#)
        try tool(&session, "export_stl", #"{"outputPath":"more/two.stl","allowLoss":["all"]}"#)
        XCTAssertEqual(asked.dropFirst(), [.folder(folder.standardizedFileURL)], "A folder inside an allowed one needs no new question.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "one.stl").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "more/two.stl").path))

        // A list of files asks for each folder, and short paths work in it too.
        try tool(&session, "import_scene", #"{"paths":["one.stl","more/two.stl"]}"#)
        XCTAssertEqual(asked.count, 2)

        allowsFolders = false
        XCTAssertEqual(try refusal(&session, "import_scene", #"{"paths":["one.stl","/usr/share/dict/words"]}"#).code, "not_permitted")
        let outside = folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent)-other/three.stl")
        XCTAssertEqual(try refusal(&session, "export_stl", #"{"outputPath":"\#(outside.path)","allowLoss":["all"]}"#).code, "not_permitted")
        XCTAssertEqual(try refusal(&session, "export_stl", #"{"outputPath":"../three.stl","allowLoss":["all"]}"#).code, "not_permitted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.path))

        var unsaved = try self.session(.makeDefault())
        XCTAssertTrue(try refusal(&unsaved, "export_stl", #"{"outputPath":"one.stl"}"#).message.contains("Save the script"))
    }

    /// A new tool that touches files must ask too. If this fails, add the setting to one of the lists in MCPScriptTools,
    /// or to its harmless ones when it names no place. Until then scripts cannot use it.
    func testEverySettingThatNamesAPlaceIsKnown() {
        for tool in MCPScriptTools.schemas {
            let places = MCPScriptTools.unlistedPlaces(of: tool)
            XCTAssertEqual(places.settings, [], tool.name)
            XCTAssertEqual(places.inside, [], "\(tool.name): put it at the top, where it is checked.")
        }
    }

    func testANewSettingThatLooksLikeAFileIsRefused() throws {
        func tool(_ properties: String) throws -> MCPToolSchema {
            MCPToolSchema(name: "lamp_edit", description: "", inputSchema: try JSONDecoder().decode(JSONValue.self, from: Data(#"{"type":"object","properties":\#(properties)}"#.utf8)))
        }
        func refuses(_ properties: String, _ given: String) throws -> Bool {
            let values = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(given.utf8)).objectValue)
            do { try MCPScriptTools.refuseUnlistedPlaces(in: values, of: tool(properties)) } catch let error as ScriptError { return error.code == .notPermitted }
            return false
        }
        // By its name, its description, with null, as a list, as one of several types and inside another setting.
        for (properties, given) in [
            (#"{"lampFile":{"type":"string"}}"#, #"{"lampFile":"/etc/a"}"#),
            (#"{"lamp":{"type":"string","description":"Measured light, an .ies from the maker."}}"#, #"{"lamp":"/etc/a"}"#),
            (#"{"lampPath":{"type":["string","null"]}}"#, #"{"lampPath":"/etc/a"}"#),
            (#"{"lampPath":{"type":["null","string"]}}"#, #"{"lampPath":"/etc/a"}"#),
            (#"{"lampFiles":{"type":"array","items":{"type":"string"}}}"#, #"{"lampFiles":["/etc/a"]}"#),
            (#"{"lampFolder":{"anyOf":[{"type":"number"},{"type":"string"}]}}"#, #"{"lampFolder":"/etc"}"#),
            (#"{"lamps":{"type":"array","items":{"type":"object","properties":{"path":{"type":"string"}}}}}"#, #"{"lamps":[{},{"path":"/etc/a"}]}"#)
        ] {
            XCTAssertTrue(try refuses(properties, given), properties)
            XCTAssertFalse(try refuses(properties, "{}"), properties)
        }
        XCTAssertFalse(try refuses(#"{"lampPath":{"type":["string","null"]}}"#, #"{"lampPath":null}"#))
        for (properties, given) in [(#"{"profile":{"type":"string"}}"#, #"{"profile":"Rail"}"#), (#"{"path":{"type":"array","items":{"type":"array"}}}"#, #"{"path":[[0,1]]}"#),
                                    (#"{"kind":{"type":"string","enum":["file"],"description":"A file or not."}}"#, #"{"kind":"file"}"#)] {
            XCTAssertFalse(try refuses(properties, given), properties)
        }
        // The lists work for a setting that also takes null.
        for type in [#""string""#, #"["string","null"]"#, #"["null","string"]"#] {
            let setting = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"type":\#(type)}"#.utf8))
            XCTAssertEqual(MCPScriptTools.kind(setting), "string")
            XCTAssertTrue(MCPScriptTools.holdsText(setting))
        }
    }

    func testGallerySearchRequiresAnUnconfinedScript() throws {
        let filter = #"{"collection":"learn","query":"windmill"}"#
        let confined = MCPScriptTools(folder: nil, isConfined: true)
        XCTAssertThrowsError(try confined.prepare("scene_examples", settings: Data(filter.utf8))) {
            XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted)
        }

        var regular = try session(.makeEmpty())
        let reply = try tool(&regular, "scene_examples", filter)
        let result = try XCTUnwrap(reply["result"] as? [String: Any])
        let entries = try XCTUnwrap(result["examples"] as? [[String: Any]])
        let matches = ExampleGallery.entries().filter { $0.shelf == .learn && $0.matches("windmill") }
        XCTAssertEqual(entries.compactMap { $0["id"] as? String }, matches.map(\.id))
    }

    func testAConfinedScriptGetsNoFileTools() throws {
        let names = Set(MCPScriptTools.schemas.map(\.name))
        XCTAssertEqual(names.subtracting(ConfinedTools.allowed).subtracting(ConfinedTools.refused), [], "Decide whether a confined script can use these.")
        XCTAssertEqual(ConfinedTools.allowed.union(ConfinedTools.refused).subtracting(names), [])
        XCTAssertTrue(ConfinedTools.allowed.isDisjoint(with: ConfinedTools.refused))
        let tools = MCPScriptTools(folder: folder, isConfined: true)
        for name in ConfinedTools.refused {
            XCTAssertThrowsError(try tools.prepare(name, settings: Data("{}".utf8)), name) { XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted, name) }
        }
        for (name, settings) in [("render_frame", #"{"outputPath":"a.png"}"#), ("composite_graph", #"{"action":"render","path":"a.png"}"#), ("mesh_sculpt_stroke", #"{"object":"A","brush":"draw","points":[[0,0,0]],"stampPath":"/etc/hosts"}"#),
                                 ("light_edit", #"{"action":"set","light":"Key","profilePath":"/etc/lamp.ies"}"#), ("light_edit", #"{"action":"set","light":"Key","picturePath":"a.png"}"#),
                                 ("scene_reference_picture", #"{"action":"add","path":"~/Pictures/a.png"}"#),
                                 ("move_transfer", #"{"to":"A","path":"~/Downloads/a.bvh"}"#), ("move_transfer", #"{"to":"A","path":"~/Movies/a.mov"}"#)] {
            XCTAssertThrowsError(try tools.prepare(name, settings: Data(settings.utf8)), name) { XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted, name) }
        }
        XCTAssertEqual(try tools.prepare("object_add_light", settings: Data("{}".utf8)).folders, [])
    }

    /// The tools run outside the sandbox, so every setting that names a file has to be refused before they start.
    func testAConfinedScriptGivesNoToolAPath() throws {
        let tools = MCPScriptTools(folder: folder, isConfined: true), places = MCPScriptTools.fileSettings.union(MCPScriptTools.folderSettings)
        var tried = Set<String>()
        for schema in MCPScriptTools.schemas where ConfinedTools.allowed.contains(schema.name) {
            for (name, setting) in schema.inputSchema["properties"]?.objectValue ?? [:] where places.contains(name) && MCPScriptTools.holdsText(setting) {
                tried.insert("\(schema.name).\(name)")
                for value in [#""/etc/hosts""#, #""a.png""#, #"" ""#, #"["/etc/hosts"]"#] {
                    XCTAssertThrowsError(try tools.prepare(schema.name, settings: Data(#"{"\#(name)":\#(value)}"#.utf8)), "\(schema.name).\(name) \(value)") {
                        XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted, "\(schema.name).\(name) \(value)")
                    }
                }
            }
        }
        // A tool that is new here can reach a file. Read its code before adding it.
        XCTAssertEqual(tried, ["bake_maps.outputPath", "composite_graph.path", "export_blend.outputPath", "image_add.path", "light_edit.picturePath", "light_edit.profilePath", "light_layers.outputDirectory", "light_layers.outputPath", "light_mix.outputPath",
                               "mesh_sculpt_stroke.stampPath", "motion_cache.path", "move_transfer.path",
                               "render_frame.aovDir", "render_frame.outputPath", "render_multiview_contact_sheet.outputPath", "render_pathtraced_contact_sheet.outputPath",
                               "scene_export_camera_presets_json.outputPath", "scene_reference_picture.path"])
    }

    func testAScriptWaitsForItsBake() throws {
        let tools = MCPScriptTools(folder: nil)
        XCTAssertThrowsError(try tools.prepare("volume_bake", settings: Data(#"{"action":"run","object":"Smoke","wait":false}"#.utf8))) {
            XCTAssertEqual(($0 as? ScriptError)?.code, .invalidCommand)
            XCTAssertTrue($0.localizedDescription.contains("leave out 'wait'"), $0.localizedDescription)
        }
        XCTAssertNoThrow(try tools.prepare("volume_bake", settings: Data(#"{"action":"run","object":"Smoke"}"#.utf8)))
    }

    func testStopEndsALongTool() throws {
        let tools = MCPScriptTools(folder: nil), settings = Data(#"{"kind":"uvSphere","segments":512,"rings":256}"#.utf8)
        XCTAssertThrowsError(try tools.run("object_add_primitive", settings: settings, scene: .makeDefault(), selection: .init(), cancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}

extension ScriptToolsTests {
    func testStudioRecipeFileScopeAndSingleScriptUndo() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let start = DocumentSnapshot.makeEmpty()
        var session = try session(start, folder: folder, permissions: #"["tools.run"]"#)
        let draft = try tool(&session, "character_studio_recipe", #"{"preset":"Kai","changes":{"motion":"nod","name":"Sol","wearsHair":false}}"#)
        let result = try XCTUnwrap(draft["result"] as? [String: Any])
        let recipe = try XCTUnwrap(result["recipe"] as? [String: Any])
        let text = String(decoding: try JSONSerialization.data(withJSONObject: recipe), as: UTF8.self)
        let save = #"{"recipe":\#(text),"outputPath":"Sol.mpcharacter"}"#
        allowsFolders = false
        XCTAssertEqual(try refusal(&session, "character_studio_save", save).code, "not_permitted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "Sol.mpcharacter").path))
        allowsFolders = true
        try tool(&session, "character_studio_save", save)
        let opened = try tool(&session, "character_studio_open", #"{"inputPath":"Sol.mpcharacter"}"#)
        let loaded = try XCTUnwrap((opened["result"] as? [String: Any])?["recipe"] as? [String: Any])
        XCTAssertEqual(recipe as NSDictionary, loaded as NSDictionary)
        for forbidden in ["character_studio_review", "character_studio_review_add", "character_studio_apply"] {
            XCTAssertEqual(try refusal(&session, forbidden).code, "unknown_command")
        }
        let add = try tool(&session, "character_studio_add", #"{"recipe":\#(text)}"#)
        let inserted = try XCTUnwrap(add["result"] as? [String: Any])
        XCTAssertNil(inserted["checkpoint"])
        let id = try XCTUnwrap(inserted["characterID"] as? String)
        let edit = try tool(&session, "character_studio_edit", #"{"character":"\#(id)","heightMeters":1.91}"#)
        let change = try XCTUnwrap(edit["result"] as? [String: Any])
        XCTAssertNil(change["checkpoint"])
        let inspect = try tool(&session, "character_studio_inspect", #"{"character":"Sol"}"#)
        let state = try XCTUnwrap((inspect["result"] as? [String: Any])?["state"] as? [String: Any])
        XCTAssertEqual(state as NSDictionary, change["after"] as? NSDictionary)
        let measurements = try XCTUnwrap(state["measurements"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(measurements["height"] as? Double), 1.91, accuracy: 1e-8)
        _ = try send(&session, "session.finish", "{}")
        let history = TransactionHistory(initialSnapshot: start)
        let outcome = try XCTUnwrap(session.outcome())
        guard case .committed? = outcome.apply(to: history) else { return XCTFail("The script was not applied.") }
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertTrue(history.committedSnapshot.objects.values.contains { $0.name == "Sol" })
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), start.semanticHash())
    }
}

extension ScriptToolsTests {
    func testStudioBakeCommitsWithItsScriptAndUndoesOnce() throws {
        var start = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig(upperLength: 0.12, lowerLength: 0.1)
        start.skeletons[rig.id] = rig
        let clip = AnimationClip(name: "Take", fps: 30, endFrame: 15)
        start.clips[clip.id] = clip
        let args = #"{"skeleton":"\#(rig.id.uuidString)","clip":"Take","joint":"\#(rig.joints[2].id.uuidString)","controls":{"damping":0.53}}"#
        var session = try session(start, permissions: #"["tools.run"]"#)
        XCTAssertEqual(try refusal(&session, "character_studio_review_bake", args).code, "unknown_command")
        let reply = try tool(&session, "character_studio_bake", args)
        let result = try XCTUnwrap(reply["result"] as? [String: Any])
        XCTAssertNil(result["checkpoint"])
        let after = try XCTUnwrap(result["after"] as? [String: Any])
        _ = try send(&session, "session.finish", "{}")
        let history = TransactionHistory(initialSnapshot: start)
        let outcome = try XCTUnwrap(session.outcome())
        guard case .committed? = outcome.apply(to: history) else { return XCTFail("The bake was not applied.") }
        XCTAssertEqual(history.undoCount, 1)
        let scene = history.committedSnapshot
        XCTAssertEqual(scene.clips.count, 2)
        XCTAssertEqual(scene.renderSettings.activeClipID?.uuidString, after["clipID"] as? String)
        XCTAssertEqual(scene.skeletons[rig.id]?.bodyDynamics?.first?.settings.damping, 0.53)
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.committedSnapshot.semanticHash(), start.semanticHash())
    }
}
