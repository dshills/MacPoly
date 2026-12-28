import AppKit
import PolyCore
import PolyStorage
@testable import MacPoly

/// Run the native copy action on an isolated document. Supply the two modal
/// responses directly so this never presses keys or targets a user's window.
@main @MainActor
struct BlendSurfaceProbe {
    static func main() throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1")
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let scene = DocumentSnapshot.makeDefault(name: "Study")
        _ = try PackageWriter().write(snapshot: scene, to: folder.appendingPathComponent("Study.macpoly"))
        let document = MacPolyDocument(imported: scene)
        let controller = StudioWindowController(document: document)
        let output = folder.appendingPathComponent("native.blend")
        var reviews = 0
        for accept in [false, true] {
            try controller.saveBlenderCopy(review: { alert in
                precondition(alert.messageText == "Review Blender scene copy")
                let scroll = alert.accessoryView as? NSScrollView
                let words = (scroll?.documentView as? NSTextView)?.string ?? ""
                precondition(words.contains("Blender supplies workspace"))
                reviews += 1
                return accept ? .alertFirstButtonReturn : .alertSecondButtonReturn
            }, choose: { name in
                precondition(accept && name == "Study.blend")
                return output
            })
            precondition(FileManager.default.fileExists(atPath: output.path) == accept)
        }
        precondition(reviews == 2)
    }
}
