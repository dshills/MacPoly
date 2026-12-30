import AppKit
import PolyCore
import PolyExchange
import PolyStorage
@testable import MacPoly

// Only this disposable executable installs the replacement. Capture the
// controller's real alert before AppKit can put it on screen.
private extension NSAlert {
    @objc dynamic func macPolyProbeCancelInspection() -> NSApplication.ModalResponse {
        InspectionProbe.reviews.append(self)
        guard buttons.count == 3, buttons[1].title == "Cancel" else { return .abort }
        return .alertSecondButtonReturn
    }
}

@main @MainActor
struct InspectionProbe {
    static var reviews = [NSAlert]()

    static func require(_ condition: Bool, _ message: String) {
        if !condition {
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }

    static func inspect(_ source: URL, with controller: StudioWindowController) {
        guard let original = class_getInstanceMethod(NSAlert.self, #selector(NSAlert.runModal)),
              let cancel = class_getInstanceMethod(NSAlert.self, #selector(NSAlert.macPolyProbeCancelInspection)) else {
            require(false, "Missing alert methods")
            return
        }
        method_exchangeImplementations(original, cancel)
        defer { method_exchangeImplementations(original, cancel) }
        controller.inspectBlend(source)
    }

    static func convert(_ source: URL, to destination: URL, with controller: StudioWindowController) throws {
        let project = try BlendProject(from:source)
        let folder = source.deletingLastPathComponent()
        let buttons = ["Continue Without Libraries", "Cancel", "Choose Library Folder…"]
        var folders = 0, destinations = 0
        func save(_ choice: NSApplication.ModalResponse, root: URL?, target: URL?) throws -> URL? {
            try controller.saveBlendConversion(project,from:source,review:{ alert in
                require(alert.buttons.map(\.title) == buttons, "Expected the library access decision")
                return choice
            },chooseLibrary:{
                folders += 1
                return root
            },chooseDestination:{ name in
                destinations += 1
                require(name == source.deletingPathExtension().lastPathComponent + ".macpoly", "Wrong package name")
                return target
            })
        }

        let cancelled = try save(.alertSecondButtonReturn,root:nil,target:nil)
        require(cancelled == nil && folders == 0 && destinations == 0, "Cancel advanced to a picker")
        let declined = try save(.alertFirstButtonReturn,root:nil,target:nil)
        require(declined == nil && folders == 0 && destinations == 1, "Skipping libraries requested folder access")
        let cancelledFolder = try save(.alertThirdButtonReturn,root:nil,target:nil)
        require(cancelledFolder == nil && folders == 1 && destinations == 1, "Cancel chose a package destination")
        guard !FileManager.default.fileExists(atPath:destination.path) else {
            throw StorageError.readOnlyDocument(reason:"Choose a fresh destination for the probe.")
        }
        let saved = try save(.alertThirdButtonReturn,root:folder,target:destination)
        require(saved == destination && folders == 2 && destinations == 2, "Missing authorized conversion")
        let reopened = try PackageReader().read(at:destination).snapshot
        do {
            _ = try save(.alertThirdButtonReturn,root:folder,target:destination)
            require(false,"Overwrote an existing package")
        } catch StorageError.readOnlyDocument { }
        let preserved = try PackageReader().read(at:destination).snapshot
        require(reopened.semanticHash() == preserved.semanticHash(), "Refusal changed the existing package")
    }

    static func main() throws {
        let env = ProcessInfo.processInfo.environment
        require((2...3).contains(CommandLine.arguments.count) && env["MACPOLY_ISOLATED_DEFAULTS"] == "1"
                && env["MACPOLY_SIMULATE_NO_METAL"] == "1" && env["MACPOLY_RECOVERY_DIR"] != nil,
                "Run with blend_inspect.py and its isolated environment")
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        NSApplication.shared.setActivationPolicy(.prohibited)
        let center = NotificationCenter.default
        let observer = center.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                          object: NSApp, queue: nil) { _ in
            FileHandle.standardError.write(Data("Unexpected application activation\n".utf8))
            exit(1)
        }
        defer { center.removeObserver(observer) }
        NSApp.finishLaunching()
        require(UserPreferences.shared.isIsolated && !NSApp.isActive && NSApp.activationPolicy() == .prohibited,
                "Expected an isolated nonactivating application")
        let document = MacPolyDocument(imported: DocumentSnapshot.makeDefault(name: "Disposable"))
        let controller = StudioWindowController(document: document)
        let editor = document.editorState
        let digest = editor.snapshot.semanticHash(), revision = editor.snapshot.revision
        let selection = editor.selection, undos = editor.history.undoCount
        let edited = document.isDocumentEdited

        inspect(source, with: controller)

        require(!NSApp.isActive && !NSApp.windows.contains(where: { $0.isVisible }),
                "The inspection displayed a window or activated the application")
        require(reviews.count == 1, "Expected one Blender inspection alert")
        let alert = reviews[0]
        require(alert.messageText == source.lastPathComponent
                && alert.buttons.map(\.title) == ["Convert to MacPoly…", "Cancel", "Save Blender Copy…"],
                "Unexpected inspection or Cancel action")
        guard let scroll = alert.accessoryView as? NSScrollView,
              let text = scroll.documentView as? NSTextView, !text.isEditable, scroll.hasVerticalScroller else {
            require(false, "Missing read-only, scrollable inspection text")
            return
        }
        var result = ["inspection":text.string]
        if CommandLine.arguments.count == 3 {
            let destination = URL(fileURLWithPath:CommandLine.arguments[2])
            do {
                try convert(source,to:destination,with:controller)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
            result["destination"] = destination.path
            result["folderCancel"] = "unchanged"
            require(!NSApp.isActive && !NSApp.windows.contains(where: { $0.isVisible }),
                    "Conversion displayed a window or activated the application")
        }
        require(document.editorState === editor && editor.snapshot.semanticHash() == digest
                && editor.snapshot.revision == revision && editor.history.undoCount == undos
                && editor.selection == selection && document.isDocumentEdited == edited,
                "The Blender probe changed the open document")
        let output = try JSONEncoder().encode(result)
        print(String(decoding: output, as: UTF8.self))
    }
}
