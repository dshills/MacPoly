import Foundation
import XCTest
@testable import PolyCore
@testable import PolyAutomation

final class ScriptingTests: XCTestCase {
    private typealias Record = [String: Any]
    private let scene = DocumentSnapshot.makeDefault()
    private var cube: ObjectID { scene.objectOrder[0] }
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    // MARK: Helpers

    private func session(_ document: DocumentSnapshot? = nil) -> ScriptSession {
        .init(snapshot: document ?? scene, selection: .init(), label: "stool", token: "secret")
    }

    private func send(_ session: inout ScriptSession, _ method: String, _ params: Record = [:], allow: Bool = true,
                      cancelled: Bool = false) throws -> Record {
        let line = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 7, "method": method, "params": params] as Record)
        let reply = try XCTUnwrap(session.reply(to: line, approve: { _ in allow }, cancelled: { cancelled }))
        XCTAssertFalse(reply.contains(10), "One reply is one line")
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? Record)
        XCTAssertEqual(value["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(value["id"] as? Int, 7)
        return value
    }

    private func opened(_ permissions: [ExtensionPermission] = ScriptingAPI.permissions, _ document: DocumentSnapshot? = nil) throws -> ScriptSession {
        var session = session(document)
        let reply = try send(&session, "session.open", ["token": "secret", "protocol": 1, "permissions": permissions.map(\.rawValue)])
        XCTAssertNotNil(reply["result"], "\(reply)")
        return session
    }

    private func run(_ session: inout ScriptSession, _ commands: [Record]) throws -> [Record] {
        let reply = try send(&session, "session.run", ["commands": commands])
        return try XCTUnwrap((reply["result"] as? Record)?["results"] as? [Record], "\(reply)")
    }

    private func assertError(_ reply: Record, _ code: ScriptError.Code, command: Int? = nil,
                             file: StaticString = #filePath, line: UInt = #line) {
        let error = reply["error"] as? Record, data = error?["data"] as? Record
        XCTAssertEqual(data?["code"] as? String, code.rawValue, "\(reply)", file: file, line: line)
        XCTAssertEqual(data?["command"] as? Int, command, "\(reply)", file: file, line: line)
        XCTAssertFalse((error?["message"] as? String ?? "").isEmpty, file: file, line: line)
    }

    // MARK: Sessions

    func testAScriptIsOneUndoStepAcrossBatches() throws {
        var session = try opened()
        let id = UUID().uuidString, material = UUID().uuidString.lowercased()
        _ = try run(&session, [["op": "object.add", "id": id, "meshID": UUID().uuidString, "name": "Seat", "primitive": "cube"]])
        let read = try run(&session, [["op": "object.get", "id": id]])
        XCTAssertEqual(read[0]["name"] as? String, "Seat")
        XCTAssertEqual(read[0]["scale"] as? [Double], [1, 1, 1])
        _ = try run(&session, [["op": "object.transform", "id": id, "translation": [1, 2, 3]],
                               ["op": "material.add", "materialID": material, "name": "Oak"],
                               ["op": "material.assign", "id": id, "materialID": material]])
        XCTAssertEqual(try run(&session, [["op": "material.slots", "id": id]])[0]["slots"] as? [String], [material])
        // "result" reaches back into an earlier batch of the same script.
        _ = try run(&session, [["op": "mesh.edit", "id": id, "operation": "inset", "faces": [0], "settings": ["thickness": 0.1]]])
        _ = try run(&session, [["op": "mesh.edit", "id": id, "operation": "extrude", "target": "result", "settings": ["distance": 0.2]]])
        _ = try run(&session, [["op": "selection.set", "ids": [id]]])
        XCTAssertNil(session.outcome(), "Nothing changes before session.finish")
        let finish = try send(&session, "session.finish", ["label": "Make a stool"])
        XCTAssertEqual((finish["result"] as? Record)?["undoSteps"] as? Int, 1)
        assertError(try send(&session, "session.run", ["commands": [["op": "capabilities"]]]), .invalidRequest)

        let outcome = try XCTUnwrap(session.outcome())
        XCTAssertNil(session.outcome(), "An outcome is given once")
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(outcome.command)).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undoLabel, "Make a stool")
        let object = try XCTUnwrap(history.currentSnapshot.objects[try XCTUnwrap(ObjectID(uuidString: id))])
        XCTAssertEqual(object.transform.translation, SIMD3(1, 2, 3))
        XCTAssertEqual(history.effectiveSelection.activeObjectID, object.id)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    func testARefusedBatchLeavesTheSessionUsable() throws {
        var session = try opened()
        let reply = try send(&session, "session.run", ["commands": [
            ["op": "object.rename", "id": cube.uuidString, "name": "Changed"],
            ["op": "object.rename", "id": UUID().uuidString, "name": "Missing"]]])
        assertError(reply, .invalidCommand, command: 1)
        XCTAssertNotEqual(try run(&session, [["op": "object.get", "id": cube.uuidString]])[0]["name"] as? String, "Changed")
        _ = try run(&session, [["op": "object.rename", "id": cube.uuidString, "name": "Kept"]])
        _ = try send(&session, "session.finish")
        let outcome = try XCTUnwrap(session.outcome())
        XCTAssertEqual(outcome.label, "stool")
        guard case .batch(let commands, _) = outcome.command else { return XCTFail("Expected one batch") }
        XCTAssertEqual(commands.count, 2)
    }

    func testSelectionAloneIsNotAnUndoStep() throws {
        var session = try opened()
        _ = try run(&session, [["op": "selection.set", "ids": [cube.uuidString]]])
        XCTAssertEqual((try send(&session, "session.finish")["result"] as? Record)?["undoSteps"] as? Int, 0)
        let outcome = try XCTUnwrap(session.outcome())
        XCTAssertNil(outcome.command)
        XCTAssertEqual(outcome.selection.selectedObjectIDs, [cube])
    }

    func testAnEditedProjectRefusesTheOutcome() throws {
        var session = try opened()
        _ = try run(&session, [["op": "object.rename", "id": cube.uuidString, "name": "Script"]])
        _ = try send(&session, "session.finish")
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: .renameObject(objectID: cube, newName: "Person")).isCommitted)
        XCTAssertFalse(history.commit(command: try XCTUnwrap(session.outcome()?.command)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.objects[cube]?.name, "Person")
    }

    func testDiscardAndSilenceChangeNothing() throws {
        for method in ["session.discard", nil] {
            var session = try opened()
            _ = try run(&session, [["op": "object.rename", "id": cube.uuidString, "name": "Script"]])
            if let method { _ = try send(&session, method) }
            XCTAssertNil(session.outcome())
        }
    }

    func testLiveStepsAreUndoneOneAtATime() throws {
        let history = TransactionHistory(initialSnapshot: scene)
        var live = LiveSession(permissions: [.read, .edit, .meshEdit])
        func step(_ commands: [Record]) throws {
            let data = try JSONSerialization.data(withJSONObject: commands)
            let step = try live.plan(data, label: "Step", snapshot: history.currentSnapshot, selection: history.effectiveSelection)
            guard let command = step.outcome?.command else { return }
            XCTAssertTrue(history.commit(command: command).isCommitted)
            live.applied(revision: history.currentSnapshot.revision)
        }
        let inset: Record = ["op": "mesh.edit", "id": cube.uuidString, "operation": "inset", "faces": [0], "settings": ["thickness": 0.1]]
        let extrude: Record = ["op": "mesh.edit", "id": cube.uuidString, "operation": "extrude", "target": "result", "settings": ["distance": 0.2]]
        try step([inset])
        try step([extrude])
        try step([["op": "objects.list"]])
        XCTAssertEqual(history.undoCount, 2)
        // After a person's edit, "result" is forgotten rather than guessed.
        XCTAssertTrue(history.commit(command: .renameObject(objectID: cube, newName: "Person")).isCommitted)
        XCTAssertThrowsError(try step([extrude])) { XCTAssertEqual(($0 as? ScriptError)?.command, 0) }
        XCTAssertThrowsError(try step([["op": "materials.list"]])) { XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted) }
        for _ in 0..<3 { _ = try history.undo().get() }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    // MARK: Permissions

    func testEveryCommandNeedsItsPermission() throws {
        for command in ScriptingAPI.commands {
            guard let permission = command.permission else { continue }
            var session = try opened(ScriptingAPI.permissions.filter { $0 != permission })
            assertError(try send(&session, "session.run", ["commands": [["op": command.name]]]), .notPermitted, command: 0)
        }
    }

    func testNothingIsGrantedByDefault() throws {
        var bare = session()
        let reply = try send(&bare, "session.open", ["token": "secret", "protocol": 1])
        XCTAssertEqual((reply["result"] as? Record)?["commands"] as? [String], ["capabilities"])
        assertError(try send(&bare, "session.run", ["commands": [["op": "objects.list"]]]), .notPermitted, command: 0)

        var refused = session()
        assertError(try send(&refused, "session.open", ["token": "secret", "protocol": 1, "permissions": ["mesh.edit"]], allow: false), .notPermitted)
        XCTAssertTrue(refused.isClosed)
        for name in ["network", "file.read", "image.read", "document.export", "everything"] {
            var session = session()
            assertError(try send(&session, "session.open", ["token": "secret", "protocol": 1, "permissions": [name]]), .notPermitted)
        }
    }

    func testAWrongTokenEndsTheSession() throws {
        for token in ["guess", "", 1] as [Any] {
            var session = session()
            assertError(try send(&session, "session.open", ["token": token, "protocol": 1]), .notPermitted)
            assertError(try send(&session, "session.open", ["token": "secret", "protocol": 1]), .invalidRequest)
            XCTAssertTrue(session.isClosed)
        }
    }

    // MARK: Bad messages

    func testNonsenseIsRefusedWithoutEndingTheSession() throws {
        var session = try opened()
        for text in ["", "hello", "[]", "{}", #"{"jsonrpc":"1.0","id":1,"method":"session.run"}"#,
                     String(repeating: "[", count: 100_000), #"{"jsonrpc":"2.0","id":[1],"method":"session.run"}"#,
                     #"{"jsonrpc":"2.0","method":"session.finish"}"#] {
            let reply = try XCTUnwrap(session.reply(to: Data(text.utf8), approve: { _ in true }))
            let value = try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? Record)
            assertError(value, .invalidRequest)
            XCTAssertTrue(value["id"] is NSNull)
        }
        assertError(try send(&session, "session.apply"), .invalidRequest)
        assertError(try send(&session, "session.run", ["commands": []]), .invalidRequest)
        assertError(try send(&session, "session.run", ["commands": [["op": "capabilities"]], "revision": 1]), .invalidRequest)
        assertError(try send(&session, "session.run", ["commands": [["op": "object.explode"]]]), .unknownCommand, command: 0)
        assertError(try send(&session, "session.run", ["commands": [["op": "objects.list", "color": 1]]]), .invalidCommand)
        assertError(try send(&session, "session.finish", ["label": "two\nlines"]), .invalidRequest)
        XCTAssertEqual(try run(&session, [["op": "objects.list"]]).count, 1)
    }

    func testOrderVersionAndStopping() throws {
        var early = session()
        assertError(try send(&early, "session.run", ["commands": [["op": "capabilities"]]]), .invalidRequest)
        assertError(try send(&early, "session.open", ["token": "secret", "protocol": 2]), .unsupportedProtocol)
        var session = try opened()
        assertError(try send(&session, "session.run", ["commands": [["op": "objects.list"]]], cancelled: true), .cancelled)
    }

    // MARK: The description

    func testDescriptionListsEveryCommandAndField() {
        XCTAssertEqual(ScriptingAPI.commands.map(\.name).sorted(), AutomationRegistry.operations)
        for command in ScriptingAPI.commands {
            XCTAssertEqual(Set(command.fields.map(\.name)), AutomationRegistry.fieldNames(command.name), command.name)
        }
    }

    /// Every command has a method, or is on the list of those that do not need one.
    func testModelFitsTheCommands() {
        let commands = Dictionary(uniqueKeysWithValues: ScriptingAPI.commands.map { ($0.name, $0) })
        let methods = ScriptingModel.concepts.flatMap(\.methods)
        let used = Set(methods.map(\.command)).union(ScriptingModel.byKind.keys)
        XCTAssertEqual(used.union(ScriptingModel.plain), Set(commands.keys))
        XCTAssertTrue(used.isDisjoint(with: ScriptingModel.plain))
        for concept in ScriptingModel.concepts {
            XCTAssertEqual(Set(concept.methods.map(\.name)).count, concept.methods.count, concept.name)
        }
        for method in methods {
            guard let command = commands[method.command] else { return XCTFail(method.command) }
            let filled = method.bindings.flatMap { binding -> [String] in
                guard binding.source == .value else { return [binding.field] }
                return (ScriptingModel.values[binding.field] ?? [:]).values.flatMap { $0.split(separator: " ").map(String.init) }
            }
            let known = Set(command.fields.map(\.name)), required = Set(command.fields.filter(\.required).map(\.name))
            XCTAssertEqual(Set(filled).count, filled.count, method.name)
            XCTAssertTrue(Set(filled).isSubset(of: known), "\(method.name): \(Set(filled).subtracting(known))")
            XCTAssertTrue(required.isSubset(of: filled), "\(method.name): \(required.subtracting(filled))")
            switch method.reply {
            case .pages(_, let field), .named(_, let field), .list(_, let field), .ids(_, let field):
                XCTAssertTrue(command.result.contains { $0.name == field }, method.name)
            case .new: XCTAssertTrue(method.bindings.contains { $0.source == .new }, method.name)
            default: break
            }
        }
    }

    func testDescriptionAgreesWithExtensionPermissions() throws {
        for permission in ScriptingAPI.permissions {
            let manifest = ExtensionManifest(version: 2, id: "a", title: "A", kind: .operation, permissions: [permission],
                                             controls: [], timeoutMS: 100, script: "x")
            for name in ExtensionPolicy.operations(for: manifest) {
                XCTAssertEqual(ScriptingAPI.permissionByCommand[name], permission, name)
            }
        }
    }

    /// An unknown setting is refused with the list of known ones.
    private func supported(_ message: String) -> Set<String>? {
        if message.contains("It has no settings.") { return [] }
        guard let list = message.components(separatedBy: "Supported: ").last, list != message else { return nil }
        return Set(list.dropLast().components(separatedBy: ", "))
    }

    private func sample(_ field: ScriptingAPI.Field) -> Any {
        switch field.type {
        case "id": UUID().uuidString
        case "vector3": [1, 1, 1]
        case "points": [-0.5, 1, 1, 0.5, 1, 1]
        default: 0.1
        }
    }

    func testDescriptionListsEveryModifierSetting() throws {
        XCTAssertEqual(ScriptingAPI.modifiers.map(\.name), AutomationModifiers.kinds)
        for modifier in ScriptingAPI.modifiers {
            func refusal(_ fields: [ScriptingAPI.Field], extra: Bool = true) -> String {
                var settings: [String: AutomationValue] = extra ? ["zz": .flag(true)] : [:]
                for field in fields { settings[field.name] = .text(UUID().uuidString) }
                do {
                    _ = try AutomationModifiers.make(modifier.name, settings: settings, context: "test", target: { _ in ObjectID() })
                    return ""
                } catch { return error.localizedDescription }
            }
            let required = modifier.settings.filter(\.required)
            XCTAssertEqual(supported(refusal(required)), Set(modifier.settings.map(\.name)), modifier.name)
            XCTAssertEqual(refusal(required, extra: false), "", modifier.name)
            if !required.isEmpty { XCTAssertTrue(refusal([], extra: false).contains("is required"), modifier.name) }
        }
    }

    func testDescriptionListsEveryMeshSetting() throws {
        XCTAssertEqual(ScriptingAPI.meshOperations.map(\.name), AutomationAuthoring.meshOperations)
        for operation in ScriptingAPI.meshOperations {
            func refusal(_ settings: Record) throws -> String {
                let data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [
                    ["op": "mesh.edit", "id": cube.uuidString, "operation": operation.name, "target": "all", "settings": settings] as Record]] as Record)
                do { _ = try AutomationRegistry.prepare(data, snapshot: scene); return "" } catch { return error.localizedDescription }
            }
            var settings = Record()
            for field in operation.settings where field.required { settings[field.name] = sample(field) }
            for field in operation.settings where field.required {
                XCTAssertTrue(try refusal(settings.filter { $0.key != field.name }).contains("'\(field.name)' is required"), operation.name)
            }
            settings["zz"] = 1
            let message = try refusal(settings)
            XCTAssertEqual(supported(message), Set(operation.settings.map(\.name)), "\(operation.name): \(message)")
        }
    }

    func testMaterialSettingsDistinguishOmittedValuesFromFalseAndZero() throws {
        var material = MaterialResource(name: "Sample")
        try AutomationAuthoring.configure(&material, settings: ["roughness": .number(0.3)], context: "material.set")
        XCTAssertNil(material.skinProfile)
        try AutomationAuthoring.configure(&material, settings: ["skinMask": .flag(false), "skinDetail": .number(0)], context: "material.set")
        let profile = try XCTUnwrap(material.skinProfile)
        XCTAssertFalse(profile.mask)
        XCTAssertEqual(profile.detail, 0)
        try AutomationAuthoring.configure(&material, settings: ["metallic": .number(0.2)], context: "material.set")
        XCTAssertEqual(material.skinProfile, profile)
    }

    func testDescriptionListsEveryMaterialSetting() throws {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [
            ["op": "material.add", "materialID": UUID().uuidString, "name": "A", "settings": ["zz": 1]] as Record]] as Record)
        XCTAssertThrowsError(try AutomationRegistry.prepare(data, snapshot: scene)) {
            XCTAssertEqual(supported($0.localizedDescription), Set(ScriptingAPI.materialSettings.map(\.name)))
        }
    }

    /// After a change, write the new text with `macpoly script describe`.
    func testCheckedInDescriptionIsCurrent() throws {
        let file = Self.root.appending(path: "Schemas/scripting-v1.json")
        XCTAssertEqual(String(decoding: try Data(contentsOf: file), as: UTF8.self), String(decoding: ScriptingAPI.description(), as: UTF8.self))
    }

    func testAMessageWithoutAnIDIsRefusedOutLoud() throws {
        var session = try opened()
        let line = Data(#"{"jsonrpc":"2.0","method":"session.run","params":{"commands":[{"op":"capabilities"}]}}"#.utf8)
        let reply = try XCTUnwrap(session.reply(to: line, approve: { _ in true }))
        assertError(try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? Record), .invalidRequest)
        _ = try send(&session, "session.finish")
        XCTAssertTrue(session.isClosed)
        XCTAssertNotNil(session.outcome())
    }
}
