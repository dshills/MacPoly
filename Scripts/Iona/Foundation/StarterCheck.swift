// Run against testable MacPoly with isolated defaults and MACPOLY_OFFSCREEN=1.
import AppKit
import PolyCore
import PolyStorage
@testable import MacPoly

@main @MainActor struct PortraitStarterCheck {
    // The optional second argument records the gallery before the press.
    static func parseStarter() throws -> StudioStarter {
        guard let name = CommandLine.arguments.dropFirst().first,
              let starter = StudioStarter(rawValue: name.lowercased()) else {
            throw PolyCoreError.invalidOperation("Supply a portrait name.")
        }
        return starter
    }

    static func main() async throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_OFFSCREEN"] == "1")
        let requested = try parseStarter()
        let broken = CommandLine.arguments.last == "--expect-refusal"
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
        let window = CharacterStudioWindow(owner: owner, choosePortrait: true)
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
        let view = panel.contentView!
        precondition(find(view, "studio.newIona") == nil)
        if requested == .iona {
            // Older local kits can load the original without featuring it.
            await window.session.newPortrait(.iona)
            if !window.session.starterError.isEmpty {
                throw PolyCoreError.invalidOperation(window.session.starterError)
            }
        } else {
            for starter in StudioStarter.featured {
                precondition(find(view, "studio.new" + starter.title) != nil)
            }
            if CommandLine.arguments.count > (broken ? 3 : 2) {
                let path = URL(fileURLWithPath: CommandLine.arguments[2])
                for (size, name) in [(NSSize(width: 940, height: 630), "Compact"), (NSSize(width: 1280, height: 800), "Gallery")] {
                    panel.setContentSize(size)
                    view.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(300))
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: path.appendingPathComponent(name + ".png"))
                }
                guard find(view, "studio.bodyPresets")?.accessibilityPerformPress?() == true else {
                    throw PolyCoreError.invalidOperation("Missing body presets.")
                }
                try await Task.sleep(for: .milliseconds(400))
                let draft = window.session.recipe
                guard find(view, "studio.portraits")?.accessibilityPerformPress?() == true else {
                    throw PolyCoreError.invalidOperation("Could not return to portraits.")
                }
                try await Task.sleep(for: .milliseconds(400))
                precondition(window.session.recipe == draft)
            }
            guard find(view, "studio.new" + requested.title)?.accessibilityPerformPress?() == true else {
                throw PolyCoreError.invalidOperation("Missing portrait button.")
            }
            for _ in 0..<1200 {
                try await Task.sleep(for: .milliseconds(100))
                let failure = window.session.starterError
                if !failure.isEmpty {
                    guard broken, failure.contains(requested.title), failure.contains("different version") else {
                        throw PolyCoreError.invalidOperation(failure)
                    }
                    precondition(controller.documents.count == 1 && window.session.choosingPortrait)
                    precondition(source.editorState.committedSnapshot.semanticHash() == original)
                    print("PASS refused mismatched template, original intact", requested.title)
                    return
                }
                if controller.documents.count == 2 && window.session.loadingPortrait == nil { break }
            }
        }
        precondition(!broken, "Mismatched template should not open")
        guard let copy = controller.documents.first(where: { $0 !== source }) as? MacPolyDocument,
              let next = copy.windowControllers.first as? StudioWindowController,
              let studio = next.characterStudio else {
            throw PolyCoreError.invalidOperation("Did not open the independent portrait.")
        }
        let scene = copy.editorState.committedSnapshot
        precondition(copy.fileURL == nil && scene.documentID != source.editorState.committedSnapshot.documentID)
        let digest = scene.semanticHash()
        let sculpt = try StudioScenePortrait(copy.editorState)
        let detail = ProcessInfo.processInfo.environment["MACPOLY_CHECK_DETAIL"] == "1" && requested != .iona
        let contact = detail || (ProcessInfo.processInfo.environment["MACPOLY_CHECK_CONTACT"] == "1" && requested != .iona)
        if requested == .iona {
            precondition(sculpt.baseCount == 27 && digest == "1901f019c8ad4d13f043176ebadc746708c7c1859812336b9814461921c2d344")
        } else {
            precondition(sculpt.keys.count == (contact ? 53 : 45) && sculpt.angleCameras.count == 3)
            if detail {
                precondition(sculpt.isStudy && sculpt.quick == (sculpt.canTracePreview ? .traced : .film) && sculpt.skinLightMode == .detail)
                precondition(scene.objects[sculpt.camera]?.name == "Front")
            }
            if contact {
                precondition(sculpt.keys.contains { $0.name == "Brow finesse" })
                precondition(!sculpt.keys.contains { $0.name == "Lid contact" })
                precondition(sculpt.photoIndices.count == 4 && sculpt.canAttachBody)
            }
        }
        precondition(scene.generation == 0 && scene.revision == 0)
        precondition(source.editorState.committedSnapshot.semanticHash() == original)
        try await Task.sleep(for: .milliseconds(500))
        guard let sheet = studio.window?.attachedSheet?.contentView,
              find(sheet, contact ? "studio.profile.pages" : "studio.profile.region") != nil else {
            throw PolyCoreError.invalidOperation("No portrait sculpt sheet.")
        }
        print("PASS", requested.title, "untitled project, original unchanged, sculpt sheet", digest)
    }
}
