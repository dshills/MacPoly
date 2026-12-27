import XCTest
@testable import PolyCore
import PolyAutomation

final class ChangedKeyTests: XCTestCase {
    func testAChangedKeyRunsItsCommandAndFreesTheOldOne() throws {
        let registry = CommandRegistry.makeStandard()
        var keys = Keymap.makeDefault(from: registry)
        let h = KeyShortcut(key: "h"), j = KeyShortcut(key: "j", modifiers: [.option, .shift])
        for command in registry.allCommands {
            if let key = command.defaultShortcut { XCTAssertNil(keys.changedKey(key, in: [command.scope], from: registry), command.id) }
        }
        try keys.bind(commandID: VisibilityAction.hide.rawValue, shortcut: j, in: .viewport)
        XCTAssertEqual(keys.changedKey(j, from: registry), .runs(VisibilityAction.hide.rawValue))
        XCTAssertEqual(keys.changedKey(h, from: registry), .isFree)
        try keys.bind(commandID: VisibilityAction.isolate.rawValue, shortcut: h, in: .viewport)
        XCTAssertEqual(keys.changedKey(h, from: registry), .runs(VisibilityAction.isolate.rawValue))
    }

    func testASavedKeymapLearnsNewCommandsWithoutTakingKeysBack() throws {
        let registry = CommandRegistry.makeStandard()
        let hide = VisibilityAction.hide.rawValue, isolate = VisibilityAction.isolate.rawValue
        // Saved before Hide existed, with H given to Isolate.
        let all = Keymap.makeDefault(from: registry)
        var bindings = all.bindings, scopes = all.commandScopes
        for id in [hide, "edit.repeatLast"] { bindings[id] = nil; scopes[id] = nil }
        bindings[isolate] = KeyShortcut(key: "h")
        var saved = Keymap(bindings: bindings, commandScopes: scopes)
        saved.addNewCommands(from: registry)
        XCTAssertNil(saved.shortcut(for: hide))
        XCTAssertEqual(saved.shortcut(for: isolate), KeyShortcut(key: "h"))
        XCTAssertEqual(saved.shortcut(for: "edit.repeatLast"), all.shortcut(for: "edit.repeatLast"))
        // A key that the user removed stays removed.
        try saved.bind(commandID: "edit.repeatLast", shortcut: nil, in: .viewport)
        saved.addNewCommands(from: registry)
        XCTAssertNil(saved.shortcut(for: "edit.repeatLast"))
    }
}
