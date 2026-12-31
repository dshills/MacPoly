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
        let deadline = Date().addingTimeInterval(10)
        while find("Windmill") == nil {
            precondition(Date() < deadline, "Missing Windmill card")
            try await Task.sleep(for: .milliseconds(100))
        }
        precondition(find("Windmill")?.accessibilityPerformPress?() == true)
        try await Task.sleep(for: .milliseconds(200))
        guard let url = selected, url.lastPathComponent == "Windmill.macpoly" else {
            fatalError("Wrong gallery selection")
        }
        let project = try PackageReader().read(at: url)
        print("Windmill", project.snapshot.comparisonHash())
        view.rootView = ExampleGalleryView(search: "GrandChessAtelier") { _ in fatalError("Unexpected open") }
        try await Task.sleep(for: .milliseconds(300))
        precondition(find("Windmill") == nil && find("GrandChessAtelier") == nil)
        print("Retired project hidden")
    }
}
