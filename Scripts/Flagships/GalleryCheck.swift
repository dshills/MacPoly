// Exercise the same cards as Library and Help without opening a window on the desktop.
import AppKit
import SwiftUI
import PolyCore
import PolyStorage
@testable import MacPoly

@main @MainActor struct GalleryCheck {
    static func main() async throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_OFFSCREEN"] == "1")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        // SwiftUI omits offscreen accessibility children unless enhanced UI is enabled.
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        var selected: URL?
        let view = NSHostingView(rootView: ExampleGalleryView(search: "windmill") { selected = $0 })
        let panel = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 900, height: 680),
                             styleMask: [.titled], backing: .buffered, defer: false)
        panel.contentView = view
        view.layoutSubtreeIfNeeded()
        func find(_ id: String) -> AnyObject? {
            var seen = Set<ObjectIdentifier>(), pending: [AnyObject] = [view]
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "macpoly.example." + id { return node }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            return nil
        }
        func select(_ name: String) async throws {
            selected = nil
            view.rootView = ExampleGalleryView(search: name) { selected = $0 }
            let deadline = Date().addingTimeInterval(10)
            while find(name) == nil {
                precondition(Date() < deadline, "Missing card for " + name)
                try await Task.sleep(for: .milliseconds(100))
            }
            precondition(find(name)?.accessibilityPerformPress?() == true)
            try await Task.sleep(for: .milliseconds(200))
            guard let url = selected, url.lastPathComponent == name + ".macpoly" else {
                fatalError("Wrong gallery selection")
            }
            let project = try PackageReader().read(at: url)
            // The CLI envelope preserves the original hash. MCP also fingerprints appearance.
            print(name, project.snapshot.semanticHash(), project.snapshot.comparisonHash(), separator: "\t")
        }
        try await select("Windmill")
        if let study = ProcessInfo.processInfo.environment["MACPOLY_CHECK_STUDY"] {
            for name in study == "all" ? ExampleGallery.studies : [study] {
                try await select(name)
            }
        }
        for name in ["Velocity", "GrandChessAtelier"] {
            view.rootView = ExampleGalleryView(search: name) { _ in fatalError("Unexpected open") }
            try await Task.sleep(for: .milliseconds(300))
            precondition(find("Windmill") == nil && find(name) == nil)
        }
        print("Retired project hidden")
    }
}
