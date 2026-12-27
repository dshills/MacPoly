// Exercise the real SwiftUI controls inside this process only. The window
// stays offscreen. No user document, global input event or active app is used.
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
@testable import MacPoly

@main @MainActor struct DynamicsPanelCheck {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let listening = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        app.accessibilitySetValue(true, forAttribute: listening)
        defer { app.accessibilitySetValue(false, forAttribute: listening) }
        let session = CharacterStudioSession()
        defer { session.stop() }
        session.recipe = StudioCharacter(.theo)
        session.recipe.fittings.outerwear = .shirt
        let before = session.recipe
        let expected = try before.applyingDynamicsPreset(.naturalV1)
        let root = StudioBodyDynamicsView(session: session)
            .frame(width: 312, alignment: .leading).padding(16).background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: root)
        let panel = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 344, height: 350),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        func inspect(_ label: String) async throws -> [String: AnyObject] {
            try await Task.sleep(for: .milliseconds(250))
            panel.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            var elements = [String: AnyObject](), seen = Set<ObjectIdentifier>()
            var pending: [AnyObject] = [host]
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if let id = node.accessibilityIdentifier?(), id.hasPrefix("studio.") { elements[id] = node }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            let bounds = NSRect(x: 0, y: host.isFlipped ? 0 : max(0,host.bounds.height - 500),
                                width: host.bounds.width, height: min(host.bounds.height,500))
            if let rep = host.bitmapImageRepForCachingDisplay(in: bounds) {
                host.cacheDisplay(in: bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: output.appending(path: label + ".png"))
            }
            print(label, elements.keys.sorted())
            return elements
        }
        let add = "studio.dynamics.naturalV1"
        let controls = try await inspect("before")
        guard let button = controls[add], button.accessibilityPerformPress?() == true else {
            throw PolyCoreError.invalidOperation("Could not activate the Natural v1 button.")
        }
        let after = try await inspect("after")
        guard session.recipe == expected, session.canUndo, after[add]?.isAccessibilityEnabled?() == false,
              after["studio.upper.enabled"] != nil, after["studio.lower.enabled"] != nil,
              after["studio.dynamics.enabled"] != nil else {
            throw PolyCoreError.invalidOperation("Natural v1 did not expose all three motion groups.")
        }
        session.undo()
        let restored = try await inspect("undo")
        guard session.recipe == before, restored[add]?.isAccessibilityEnabled?() == true else {
            throw PolyCoreError.invalidOperation("Undo did not restore the original draft.")
        }
        session.redo()
        precondition(session.recipe == expected)
        print("PASS Natural v1 via an offscreen Studio Dynamics panel, undo and redo.")
    }
}
