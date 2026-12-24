import PolyCore
import XCTest

/// The rest of the editor that `ScriptDesk` uses, on the same real history.
extension DocumentEditorState {
    var selection: SelectionState { history.currentSelection }
    var canUndo: Bool { history.canUndo }
    func performUndo() { _ = history.undo() }
    func setSelectionDirectly(_ selection: SelectionState) { history.updateSelection(selection) }
    func execute(_ outcome: ScriptOutcome, author: String? = nil, label: String? = nil) throws {
        if case .failed(let error)? = outcome.apply(to: history) { throw error }
    }
}

/// Runs real Python scripts. No graphics.
@MainActor final class ScriptDeskTests: XCTestCase {
    private var editor: DocumentEditorState!
    private var defaults: UserDefaults!
    private var folder: URL!
    private var place = ""
    private static let libraries = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Scripts")

    override func setUp() async throws {
        editor = DocumentEditorState(.makeDefault())
        place = "macpoly.scriptdesk.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: place)
        folder = FileManager.default.temporaryDirectory.appending(path: place)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: place)
        try FileManager.default.removeItem(at: folder)
    }

    private func desk(safe: Bool = false) -> ScriptDesk {
        ScriptDesk(editor: editor, defaults: defaults, libraries: Self.libraries, isSafeMode: { safe })
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(30)
        while !done() {
            guard ContinuousClock.now < end else { return XCTFail("Waited too long: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testRunAsksOnceAppliesOneStepAndUndoes() async throws {
        let desk = desk(), before = editor.committedSnapshot
        desk.start()
        try await wait("question") { desk.question != nil }
        XCTAssertEqual(desk.question, .permissions([.edit]))
        XCTAssertEqual(editor.committedSnapshot.revision, before.revision)
        desk.answer(true)
        try await wait("end") { !desk.isRunning }
        XCTAssertEqual(desk.result, .changed("Added 1 object.", revision: editor.committedSnapshot.revision))
        XCTAssertEqual(desk.output.map(\.text), ["Added a sphere\n"])
        XCTAssertEqual(editor.committedSnapshot.objects.count, before.objects.count + 1)
        // The same script in the same project does not ask again, even after typing.
        desk.text += "# more\n"
        desk.start()
        try await wait("second run") { !desk.isRunning }
        XCTAssertNil(desk.question)
        XCTAssertEqual(editor.committedSnapshot.objects.count, before.objects.count + 2)
        XCTAssertTrue(desk.canUndoResult)
        desk.undoResult()
        XCTAssertEqual(editor.committedSnapshot.objects.count, before.objects.count + 1)
        XCTAssertFalse(desk.canUndoResult)
        // Another script starts with nothing allowed.
        desk.start(.python)
        desk.start()
        try await wait("new question") { desk.question != nil }
        desk.stop()
        try await wait("stop") { !desk.isRunning }
        XCTAssertNil(desk.question)
        XCTAssertEqual(editor.committedSnapshot.objects.count, before.objects.count + 1)
    }

    func testEveryLanguageStartsWithAScriptThatRuns() async throws {
        let desk = desk()
        let ready = Set(ScriptRunner.languages().filter(\.isReady).map(\.language.rawValue))
        for language in ScriptDesk.Language.allCases {
            guard ready.contains(language.rawValue) else { print("\(language.title) is not on this Mac."); continue }
            let count = editor.committedSnapshot.objects.count
            desk.start(language)
            XCTAssertFalse(desk.isEdited)
            desk.start()
            try await wait("\(language.title) question") { desk.question != nil || !desk.isRunning }
            desk.answer(true)
            try await wait("\(language.title) end") { !desk.isRunning }
            XCTAssertEqual(desk.output.map(\.text), ["Added a sphere\n"], language.title)
            XCTAssertEqual(editor.committedSnapshot.objects.count, count + 1, language.title)
        }
        // A mistake shows its line in the script, not in the library.
        desk.start(.c)
        desk.text = desk.text.replacingOccurrences(of: "mp_move(ball", with: "mp_move(bell")
        desk.start()
        try await wait("mistake") { !desk.isRunning }
        guard case .failed(_, line: 8) = desk.result else { return XCTFail("\(String(describing: desk.result))") }
    }

    func testRefusedFailedAndLateScriptsChangeNothing() async throws {
        let desk = desk(), before = editor.committedSnapshot
        desk.start()
        try await wait("question") { desk.question != nil }
        desk.answer(false)
        try await wait("end") { !desk.isRunning }
        guard case .failed = desk.result else { return XCTFail("\(String(describing: desk.result))") }
        XCTAssertEqual(editor.committedSnapshot.revision, before.revision)

        desk.text = "import macpoly\nwith macpoly.script('A', needs=['document.edit']) as scene:\n    scene.add('B')\n    nothing()\n"
        desk.start()
        try await wait("question") { desk.question != nil }
        desk.answer(true)
        try await wait("end") { !desk.isRunning }
        guard case .failed(let message, let line) = desk.result else { return XCTFail("\(String(describing: desk.result))") }
        XCTAssertEqual(line, 4, message)
        XCTAssertEqual(editor.committedSnapshot.revision, before.revision)

        // The person edits the project while the script is still busy.
        desk.text = "import macpoly, time\nwith macpoly.script('A', needs=['document.edit']) as scene:\n    scene.add('B')\n    print('ready')\n    time.sleep(0.5)\n"
        desk.start()
        try await wait("output") { !desk.output.isEmpty }
        let object = try XCTUnwrap(editor.committedSnapshot.objectOrder.first)
        editor.commit(.renameObject(objectID: object, newName: "Mine"))
        try await wait("end") { !desk.isRunning }
        guard case .failed(let late, nil) = desk.result else { return XCTFail("\(String(describing: desk.result))") }
        XCTAssertTrue(late.contains("project changed"), late)
        XCTAssertEqual(editor.committedSnapshot.objects.count, before.objects.count)
        XCTAssertEqual(editor.committedSnapshot.objects[object]?.name, "Mine")
    }

    func testFilesFromOutsideNeedTrustAndFollowOtherEditors() async throws {
        let file = folder.appending(path: "hello.py"), desk = desk()
        try Data("print('one')\n".utf8).write(to: file)
        desk.open(file)
        desk.start()
        XCTAssertEqual(desk.question, .trust)
        desk.answer(false)
        XCTAssertFalse(desk.isRunning)
        XCTAssertTrue(desk.output.isEmpty)
        desk.start()
        desk.answer(true)
        try await wait("end") { !desk.isRunning }
        XCTAssertEqual(desk.output.map(\.text), ["one\n"])
        // A newer version from another editor runs.
        try Data("print('two')\n".utf8).write(to: file)
        desk.start()
        try await wait("end") { !desk.isRunning }
        XCTAssertEqual(desk.output.map(\.text), ["two\n"])
        XCTAssertEqual(desk.text, "print('two')\n")
        // Two different edits are never merged or overwritten.
        try Data("print('theirs')\n".utf8).write(to: file)
        desk.text = "print('mine')\n"
        desk.start()
        XCTAssertFalse(desk.isRunning)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "print('theirs')\n")
        guard case .failed = desk.result else { return XCTFail("\(String(describing: desk.result))") }
        XCTAssertTrue(desk.save(to: folder.appending(path: "mine.py")))
        XCTAssertFalse(desk.isEdited)
    }

    func testUnsavedWordsComeBackAndSafeModeStops() {
        let first = desk()
        XCTAssertFalse(first.isEdited)
        first.text = "print('draft')\n"
        first.keep()
        let second = desk(safe: true)
        XCTAssertEqual(second.text, "print('draft')\n")
        XCTAssertTrue(second.isEdited)
        second.start()
        XCTAssertFalse(second.isRunning)
        guard case .failed(let message, _) = second.result else { return XCTFail() }
        XCTAssertTrue(message.contains("Safe mode"))
    }

    func testTheChosenPythonRunsAndIsRemembered() async throws {
        let program = folder.appending(path: "mine")
        try Data("#!/bin/sh\n[ \"$1\" = --version ] && echo Python 3.12.1 && exit\necho mine\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let first = desk()
        await first.findPythons()
        XCTAssertNil(first.python)
        XCTAssertEqual(first.pythons?.isEmpty, false)
        await first.choosePython(at: program)
        XCTAssertEqual(first.python?.version, "3.12.1")
        first.start()
        try await wait("end") { !first.isRunning }
        XCTAssertEqual(first.output.map(\.text), ["mine\n"])

        let second = desk()
        await second.findPythons()
        XCTAssertEqual(second.python, first.python)
        // One that was removed since then falls back to automatic.
        try FileManager.default.removeItem(at: program)
        let third = desk()
        await third.findPythons()
        XCTAssertNil(third.python)
        await third.choosePython(at: folder)
        guard case .failed = third.result else { return XCTFail() }
        XCTAssertNil(third.python)
    }

    func testEndlessPrintingStaysSmallAndStops() async throws {
        let desk = desk()
        desk.text = "while True: print('x' * 99)\n"
        desk.start()
        try await wait("output") { desk.output.count > 1 }
        desk.stop()
        try await wait("stop") { !desk.isRunning }
        XCTAssertLessThan(desk.output.map(\.text.utf8.count).reduce(0, +), 70_000)
        XCTAssertEqual(desk.result, .unchanged("Stopped. Nothing in the project changed."))
    }
}
