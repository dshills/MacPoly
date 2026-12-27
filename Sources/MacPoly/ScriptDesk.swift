import AppKit
import Observation
import PolyCore
import PolyAutomation
import PolyEvaluation

/// The script a window is working on, and its latest run.
@MainActor
@Observable
final class ScriptDesk {
    enum Language: String, CaseIterable, Codable {
        case python = "py", typescript = "ts", go, rust = "rs", cpp, c
        var title: String {
            switch self {
            case .python: "Python"
            case .typescript: "TypeScript"
            case .go: "Go"
            case .rust: "Rust"
            case .cpp: "C++"
            case .c: "C"
            }
        }
        var coloring: TextLineMap.Language {
            switch self {
            case .python: .python
            case .typescript: .typescript
            case .go: .go
            case .rust: .rust
            case .cpp: .cpp
            case .c: .c
            }
        }

        init?(file name: String) {
            guard let match = Self.allCases.first(where: { name.lowercased().hasSuffix("." + $0.rawValue) }) else { return nil }
            self = match
        }
    }

    enum Question: Equatable {
        /// The file came from outside this window.
        case trust
        case permissions([ExtensionPermission])
        /// A tool wants to use files in this folder.
        case folder(URL)
    }

    enum Result: Equatable {
        case changed(String, revision: UInt64)
        case unchanged(String)
        case failed(String, line: Int?)
    }

    struct Output: Equatable {
        let isError: Bool
        var text: String
    }

    var text: String { didSet { if text != oldValue { textChanged() } } }
    private(set) var name: String
    private(set) var file: URL?
    private(set) var savedText: String?
    private(set) var isRunning = false
    private(set) var question: Question?
    /// What the text says the script needs, as of the last start.
    private(set) var needs: ScriptNeeds?
    private(set) var result: Result?
    private(set) var output = [Output]()
    /// Every Python on this Mac. The first runs scripts when nobody chose. Nil while looking.
    private(set) var pythons: [InstalledPython]?
    /// Nil means automatic.
    private(set) var python: InstalledPython?

    @ObservationIgnored let commands = TextStudioCommands()
    @ObservationIgnored private weak var editor: DocumentEditorState?
    @ObservationIgnored private var run: ScriptRun?
    @ObservationIgnored private var ranText = ""
    /// What this script may do in each project. Opening another script clears it.
    @ObservationIgnored private var allowed = [DocumentID: Set<ExtensionPermission>]()
    @ObservationIgnored private var folders = [URL]()
    /// False for a file from outside until the person agrees to run it.
    @ObservationIgnored private var isTrusted: Bool
    @ObservationIgnored private var keeping: Task<Void, Never>?

    var language: Language? { Language(file: name) }
    var isEdited: Bool { file == nil ? text != Self.starter(language ?? .python) && !text.isEmpty : text != savedText }
    var canUndoResult: Bool {
        guard case .changed(_, let revision) = result, let editor else { return false }
        // The history does not tell anyone when it changes. The scene does, and it follows every edit and undo.
        _ = editor.snapshot
        return editor.committedSnapshot.revision == revision && editor.canUndo
    }
    /// The latest result, as long as it is true. The script can be undone and redone anywhere in the app.
    var shownResult: Result? {
        guard case .changed(_, let revision) = result, let editor else { return result }
        _ = editor.snapshot
        switch editor.history.step(to: revision) {
        case .made: return result
        case .undone: return .unchanged("Undone.")
        case .gone: return nil
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let libraries: URL?
    @ObservationIgnored private let isSafeMode: @MainActor () -> Bool
    @ObservationIgnored private let services: AutomationServices
    /// The tools for one run. Short paths in it start in the given folder.
    @ObservationIgnored private let tools: (URL?) -> (any ScriptTools)?

    init(editor: DocumentEditorState, defaults: UserDefaults, libraries: URL? = Bundle.main.resourceURL?.appending(path: "Scripting"),
         services: AutomationServices = .evaluated(),
         isSafeMode: @escaping @MainActor () -> Bool = { ExtensionHost.shared.safeMode },
         tools: @escaping (URL?) -> (any ScriptTools)? = { _ in nil }) {
        self.tools = tools
        self.services = services
        self.editor = editor
        self.defaults = defaults
        self.libraries = libraries
        self.isSafeMode = isSafeMode
        let draft = Draft.load(defaults)
        file = draft?.file
        name = draft?.name ?? "Untitled.py"
        text = draft?.text ?? Self.starter(.python)
        isTrusted = draft?.file == nil
        savedText = draft?.file.flatMap { try? Self.read($0) }
    }

    // MARK: Python

    private static let pythonPlace = "macpoly.scripts.python"

    /// Looks for Pythons, and for the one chosen earlier.
    func findPythons() async {
        let chosen = defaults.string(forKey: Self.pythonPlace).map { URL(filePath: $0) }
        let (all, earlier) = await Task.detached {
            let all = InstalledPython.all()
            return (all, chosen.flatMap { place in all.first { $0.program.path == place.path } ?? (try? InstalledPython(program: place)) })
        }.value
        pythons = all
        // A choice made while looking wins. One that is gone falls back to automatic.
        if defaults.string(forKey: Self.pythonPlace) == chosen?.path { choose(earlier) }
    }

    func choose(_ python: InstalledPython?) {
        self.python = python
        defaults.set(python?.program.path, forKey: Self.pythonPlace)
    }

    /// Takes any Python the person points at, such as one in a virtual environment.
    func choosePython(at program: URL) async {
        do { choose(try await Task.detached { try InstalledPython(program: program) }.value) } catch { fail(error) }
    }

    // MARK: Files

    static func starter(_ language: Language) -> String {
        switch language {
        case .python: """
            import macpoly

            with macpoly.script("Add a sphere", needs=["document.edit"]) as scene:
                scene.add("Sphere", "sphere", position=(0, 1, 0))
                print("Added a sphere")

            """
        case .typescript: """
            import { run } from "macpoly";

            await run("Add a sphere", ["document.edit"], async (scene) => {
              const ball = await scene.add("Sphere", "sphere");
              await ball.place({ position: [0, 1, 0] });
              console.log("Added a sphere");
            });

            """
        case .go: """
            package main

            import (
            \t"fmt"

            \tmacpoly "macpoly.com/scripting"
            )

            func main() {
            \tmacpoly.Main("Add a sphere", build, macpoly.EditDocument)
            }

            func build(scene *macpoly.Scene) error {
            \tball, err := scene.Add("Sphere", "sphere")
            \tif err != nil {
            \t\treturn err
            \t}
            \tfmt.Println("Added a sphere")
            \treturn ball.Place(macpoly.Place{Position: &macpoly.Vector{0, 1, 0}})
            }

            """
        case .rust: """
            use macpoly::*;

            fn main() {
                run("Add a sphere", &[Permission::EditDocument], |scene| {
                    let ball = scene.add("Sphere", "sphere")?;
                    ball.place(Place { position: Some([0.0, 1.0, 0.0]), ..Default::default() })?;
                    println!("Added a sphere");
                    Ok(())
                });
            }

            """
        case .cpp: """
            #include <iostream>

            #include "macpoly.hpp"

            int main() {
                return macpoly::run("Add a sphere", macpoly::EditDocument, [](macpoly::Scene &scene) {
                    auto ball = scene.add("Sphere", "sphere");
                    ball.move({.position = {0, 1, 0}});
                    std::cout << "Added a sphere" << std::endl;
                });
            }

            """
        case .c: """
            #include <stdio.h>

            #include "macpoly.h"

            int main(void) {
                mp_scene *scene = mp_open(MP_EDIT_DOCUMENT);
                mp_object ball = mp_add(scene, "Sphere", "sphere");
                mp_move(ball, (mp_place){.position = mp_vec(0, 1, 0)});
                printf("Added a sphere\\n");
                return mp_finish(scene, "Add a sphere");
            }

            """
        }
    }

    /// Example scripts that come with the app.
    static var examples: [URL] {
        guard let folder = Bundle.main.resourceURL?.appending(path: "Examples/Scripting") else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return Language.allCases.flatMap { language in
            files.filter { Language(file: $0.lastPathComponent) == language }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    func start(_ language: Language) { show(Self.starter(language), name: "Untitled.\(language.rawValue)", file: nil) }

    /// Opens a copy, so the example inside the app stays as it is.
    func openExample(_ example: URL) {
        do { show(try Self.read(example), name: example.lastPathComponent, file: nil) } catch { fail(error) }
    }

    func open(_ file: URL) {
        do { show(try Self.read(file), name: file.lastPathComponent, file: file) } catch { fail(error) }
    }

    @discardableResult
    func save(to destination: URL? = nil) -> Bool {
        guard let target = destination ?? file else { return false }
        do {
            if target == file, let current = try? Self.read(target), current != savedText {
                throw ScriptRunError.start("\(name) was changed in another app. Save a copy under a new name, or open it again to see the change.")
            }
            try Data(text.utf8).write(to: target, options: .atomic)
            file = target
            name = target.lastPathComponent
            savedText = text
            keep()
            return true
        } catch {
            fail(error)
            return false
        }
    }

    private func show(_ text: String, name: String, file: URL?) {
        stop()
        self.name = name
        self.file = file
        savedText = file == nil ? nil : text
        self.text = text
        output = []
        result = nil
        isTrusted = file == nil
        allowed = [:]
        folders = []
        keep()
    }

    private static func read(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.count <= TextBlock.maximumBytes, !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw ScriptRunError.start("\(file.lastPathComponent) is not a text file, or it is larger than \(TextBlock.maximumBytes >> 10) KB.")
        }
        return text
    }

    private func textChanged() {
        keeping?.cancel()
        keeping = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.keep() }
        }
    }

    /// Remembers unsaved words, so closing a window never loses them.
    func keep() {
        keeping?.cancel()
        Draft(file: file, name: name, text: text).store(defaults)
    }

    // MARK: Running

    /// Runs what is in the window. A script with its own file is saved first,
    /// because it can use other files beside it.
    func start() {
        guard !isRunning, question == nil, let editor else { return }
        output = []
        result = nil
        guard !isSafeMode() else {
            result = .failed("Safe mode is on, so scripts cannot run. You can turn it off in Extensions.", line: nil)
            return
        }
        guard !editor.hasActivePreview else {
            result = .failed("Finish or cancel the change you are making in the scene first.", line: nil)
            return
        }
        // Another editor may have saved a newer version.
        if let file, text == savedText, let current = try? Self.read(file), current != text {
            savedText = current
            text = current
        }
        proceed(editor)
    }

    /// Asks for everything at once, before the script does anything. The text can change while the question shows, so an answer comes back here.
    private func proceed(_ editor: DocumentEditorState) {
        needs = ScriptLanguage(rawValue: language?.rawValue ?? "").map { ScriptNeeds(text: text, language: $0) }
        guard isTrusted else {
            question = .trust
            return
        }
        // MacPoly wrote this one itself, so there is nothing to ask. The yes ends with the run: words added later are asked about.
        if file == nil, let language, text == Self.starter(language) { return launch(editor, granted: Set(needs?.permissions ?? [])) }
        if let needs, needs.isCertain, !Set(needs.permissions).isSubset(of: allowed[editor.committedSnapshot.documentID] ?? []) {
            question = .permissions(needs.permissions)
            return
        }
        launch(editor)
    }

    func answer(_ yes: Bool) {
        guard let asked = question else { return }
        question = nil
        switch asked {
        case .trust:
            guard yes, let editor else { return }
            isTrusted = true
            if let needs, needs.isCertain { allowed[editor.committedSnapshot.documentID, default: []].formUnion(needs.permissions) }
            proceed(editor)
        case .permissions(let permissions):
            guard let run else {
                guard yes, let editor else {
                    result = .unchanged("The script was not run.")
                    return
                }
                allowed[editor.committedSnapshot.documentID, default: []].formUnion(permissions)
                return proceed(editor)
            }
            if yes { allowed[run.project, default: []].formUnion(permissions) }
            run.answer(yes)
        case .folder(let folder):
            if yes { folders.append(folder) }
            run?.answer(yes)
        }
    }

    func stop() {
        run?.stop()
        question = nil
    }

    func undoResult() {
        guard canUndoResult else { return }
        editor?.performUndo()
    }

    func clearOutput() { output = [] }

    private func launch(_ editor: DocumentEditorState, granted: Set<ExtensionPermission> = []) {
        if file != nil, isEdited, !save() { return }
        let snapshot = editor.committedSnapshot
        let run = ScriptRun(project: snapshot.documentID, services: services)
        run.changed = { [weak self, weak run] in
            guard let self, let run, self.run === run else { return }
            self.output = run.output()
        }
        run.ask = { [weak self, weak run] wanted in
            guard let self, let run, self.run === run else { return }
            switch wanted {
            case .permissions(let names):
                if Set(names).isSubset(of: granted.union(self.allowed[run.project] ?? [])) {
                    run.answer(true)
                } else if self.needs?.isCertain ?? false {
                    // A yes covers the list that was shown, and nothing more.
                    run.answer(false)
                } else {
                    self.question = .permissions(names)
                }
            case .folder(let folder):
                if self.folders.contains(where: { ScriptSession.holds($0, folder) }) { run.answer(true) } else { self.question = .folder(folder) }
            }
        }
        run.ended = { [weak self, weak run] ending in
            guard let self, let run, self.run === run else { return }
            self.output = run.output()
            self.run = nil
            self.isRunning = false
            self.question = nil
            self.finish(ending)
        }
        self.run = run
        ranText = text
        isRunning = true
        run.start(file: file, name: name, text: text, snapshot: snapshot, selection: editor.selection, libraries: libraries,
                  python: python?.program, tools: tools(file?.deletingLastPathComponent()), needs: needs)
    }

    private func finish(_ ending: Swift.Result<ScriptResult, any Error>) {
        do {
            switch try ending.get() {
            case .stopped, .outOfTime, .outOfMemory, .outOfSpace: result = .unchanged("Stopped. Nothing in the project changed.")
            case .nothing: result = .unchanged("The script ended without changing the project.")
            case .failed(let status):
                let printed = output.filter(\.isError).map(\.text).joined()
                let line = ScriptReport.line(in: printed, file: name)
                result = .failed("The script stopped with an error\(line.map { " at line \($0)" } ?? " (code \(status))"). Nothing in the project changed.",
                                 line: line)
            case .finished(let outcome):
                guard let editor else { return }
                let before = editor.committedSnapshot
                try editor.applyScript(outcome)
                let summary = ScriptReport.changes(from: before, to: editor.committedSnapshot)
                result = !outcome.changesProject ? .unchanged(summary) : .changed(summary, revision: editor.committedSnapshot.revision)
                // Undo means the objects now, unless the person went on typing.
                if outcome.changesProject, text == ranText { commands.release() }
            }
        } catch { fail(error) }
    }

    private func fail(_ error: any Error) { result = .failed(error.localizedDescription, line: nil) }

    // MARK: Place

    /// Where the person put the window, from the top right corner of its project. Nil until they move it.
    struct Place: Codable, Equatable {
        var x, y, width, height: Double
        static let key = "macpoly.scripts.place"
    }

    var place: Place? {
        get { defaults.data(forKey: Place.key).flatMap { try? JSONDecoder().decode(Place.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Place.key) }
    }

    static let smallest = NSSize(width: 480, height: 420)

    /// At the lower left, or where the person put it, and always on a screen. The middle of the view, where new objects appear,
    /// and the inspector stay free. `sidebar` and `inspector` are the widths at the left and right of the view.
    static func frame(_ place: Place?, size: NSSize, project: NSRect, sidebar: Double, inspector: Double, screens: [NSRect]) -> NSRect {
        let middle = (sidebar + project.width - inspector) / 2, margin = 16.0, room = middle - 160
        let width = min(size.width, max(smallest.width, room - margin))
        let right = max(margin + width, min(room, sidebar + margin + width))
        let place = place ?? Place(x: right - project.width, y: size.height + 40 - project.height, width: width, height: size.height)
        var frame = NSRect(x: project.maxX + place.x - place.width, y: project.maxY + place.y - place.height, width: place.width, height: place.height)
        func shared(_ screen: NSRect, _ other: NSRect) -> Double {
            let part = screen.intersection(other)
            return part.width * part.height
        }
        let best = screens.max { shared($0, frame) < shared($1, frame) }.flatMap { shared($0, frame) > 0 ? $0 : nil }
        // A project that is on no screen, as in the interface pictures, keeps its script window there.
        guard let screen = best ?? screens.first(where: { shared($0, project) > 0 }) else { return frame }
        frame.size = NSSize(width: min(frame.width, screen.width), height: min(frame.height, screen.height))
        frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
        return frame
    }

    /// One unfinished script, kept outside any project.
    private struct Draft: Codable {
        var file: URL?
        var name: String
        var text: String
        static let place = "macpoly.scripts.draft"

        static func load(_ defaults: UserDefaults) -> Draft? {
            defaults.data(forKey: place).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
        }
        func store(_ defaults: UserDefaults) {
            if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.place) }
        }
    }
}

extension DocumentEditorState {
    /// Makes a finished script's changes, as one undo step.
    func applyScript(_ outcome: ScriptOutcome, author: String? = nil, label: String? = nil) throws {
        guard !hasActivePreview, outcome.documentID == committedSnapshot.documentID, outcome.revision == committedSnapshot.revision else {
            throw ScriptError(.projectChanged, "The project changed while the script was running, so its changes were left out. Run it again.")
        }
        if outcome.changesProject {
            try execute(outcome, author: author, label: label)
        } else if selection != outcome.selection {
            setSelectionDirectly(outcome.selection)
        }
    }
}

/// One run on a thread of its own. The script waits there for the person's
/// answer, and the app stays free.
private final class ScriptRun: @unchecked Sendable {
    static let shownBytes = 64 << 10

    let project: DocumentID
    @MainActor var changed: () -> Void = {}
    @MainActor var ask: (ScriptRequest) -> Void = { _ in }
    @MainActor var ended: (Result<ScriptResult, any Error>) -> Void = { _ in }

    private let lock = NSCondition()
    // All below are guarded by `lock`.
    private var stopped = false
    private var reply: Bool?
    private var log = ScriptLog(limit: shownBytes)
    private var isTold = false

    private let services: AutomationServices

    init(project: DocumentID, services: AutomationServices) { (self.project, self.services) = (project, services) }

    func stop() { lock.withLock { stopped = true; lock.broadcast() } }
    func answer(_ yes: Bool) { lock.withLock { reply = yes; lock.broadcast() } }

    @MainActor
    func start(file: URL?, name: String, text: String, snapshot: DocumentSnapshot, selection: SelectionState,
               libraries: URL?, python: URL?, tools: (any ScriptTools)?, needs: ScriptNeeds?) {
        let thread = Thread { [self] in
            let ending = Result { try work(file: file, name: name, text: text, snapshot: snapshot, selection: selection, libraries: libraries, python: python, tools: tools, needs: needs) }
            DispatchQueue.main.async { self.ended(ending) }
        }
        thread.name = "MacPoly script"
        // Commands such as remeshing need more than the usual 512 KB.
        thread.stackSize = 8 << 20
        thread.start()
    }

    private func work(file: URL?, name: String, text: String, snapshot: DocumentSnapshot, selection: SelectionState,
                      libraries: URL?, python: URL?, tools: (any ScriptTools)?, needs: ScriptNeeds?) throws -> ScriptResult {
        let folder = FileManager.default.temporaryDirectory.appending(path: "macpoly-script-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var script = file
        if script == nil {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            script = folder.appending(path: name)
            try Data(text.utf8).write(to: script!)
        }
        let program = try ScriptProgram(script: script!, libraries: libraries, python: python)
        return try ScriptRunner.run(program, snapshot: snapshot, selection: selection,
                                    label: (name as NSString).deletingPathExtension, services: services, tools: tools, needs: needs,
                                    approve: approve, output: note, cancelled: { self.lock.withLock { self.stopped } })
    }

    private func approve(_ request: ScriptRequest) -> Bool {
        // An earlier answer never counts for a new question.
        lock.withLock { reply = nil }
        DispatchQueue.main.async { self.ask(request) }
        return lock.withLock {
            while reply == nil, !stopped { lock.wait() }
            return reply == true && !stopped
        }
    }

    private func note(_ stream: ScriptRunner.Stream, _ data: Data) {
        let tell = lock.withLock {
            log.add(stream, data)
            defer { isTold = true }
            return !isTold
        }
        // A script that prints without end must not flood the app.
        if tell { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.changed() } }
    }

    func output() -> [ScriptDesk.Output] {
        lock.withLock {
            isTold = false
            return (log.isCut ? [.init(isError: false, text: "Earlier lines are not shown.\n")] : [])
                + log.pieces.map { .init(isError: $0.stream == .error, text: $0.text) }
        }
    }
}
