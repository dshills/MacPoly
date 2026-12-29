// Run against testable MacPoly with isolated defaults and MACPOLY_OFFSCREEN=1.
import AppKit
import PolyCore
import PolyStorage
@testable import MacPoly

@main @MainActor struct IonaStarterCheck {
    static func main() async throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_OFFSCREEN"] == "1")
        let controller = MacPolyDocumentController()
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        precondition(NSDocumentController.shared === controller)
        let source = MacPolyDocument(template: .emptyScene)
        let original = source.editorState.committedSnapshot.semanticHash()
        controller.addDocument(source)
        let owner = StudioWindowController(document: source)
        source.addWindowController(owner)
        let window = CharacterStudioWindow(owner: owner)
        owner.characterStudio = window
        let panel = window.window!
        panel.setFrameOrigin(NSPoint(x: -12000, y: -12000))
        panel.contentView!.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        func find(_ view: NSView, _ id: String) -> AnyObject? {
            var seen = Set<ObjectIdentifier>(), pending: [AnyObject] = [view]
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == id { return node }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            return nil
        }
        guard find(panel.contentView!, "studio.newIona")?.accessibilityPerformPress?() == true else {
            throw PolyCoreError.invalidOperation("Missing Iona starter.")
        }
        for _ in 0..<1200 {
            try await Task.sleep(for: .milliseconds(100))
            if !window.session.error.isEmpty { throw PolyCoreError.invalidOperation(window.session.error) }
            if controller.documents.count == 2 && !window.session.loadingIona { break }
        }
        guard let copy = controller.documents.first(where: { $0 !== source }) as? MacPolyDocument,
              let next = copy.windowControllers.first as? StudioWindowController,
              let studio = next.characterStudio else {
            throw PolyCoreError.invalidOperation("Did not open the independent portrait.")
        }
        let scene = copy.editorState.committedSnapshot
        precondition(copy.fileURL == nil && scene.documentID != source.editorState.committedSnapshot.documentID)
        precondition(scene.semanticHash() == "1901f019c8ad4d13f043176ebadc746708c7c1859812336b9814461921c2d344")
        precondition(source.editorState.committedSnapshot.semanticHash() == original)
        try await Task.sleep(for: .milliseconds(500))
        guard let sheet = studio.window?.attachedSheet?.contentView,
              find(sheet,"studio.profile.region") != nil else {
            throw PolyCoreError.invalidOperation("No portrait sculpt sheet.")
        }
        print("PASS New Iona press, unsaved new document, original unchanged, sculpt sheet")
    }
}
