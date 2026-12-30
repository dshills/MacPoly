// Build with -D DISTRIBUTED_PANEL_TEST, DistributedPanel.swift and StudioHint.
// Capture actual SwiftUI layout and click only inside this test's NSWindow.
import AppKit
import PolyJobs
import SwiftUI

extension View {
    func recordControl(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("panel")) } action: { frame in
            PanelTest.controls[name] = frame
        }
    }
}

@main @MainActor
struct PanelTest {
    static var controls = [String: CGRect]()
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            await exercise(app)
            exit(0)
        }
        app.run()
    }

    static func exercise(_ app: NSApplication) async {
        let path = URL(fileURLWithPath: CommandLine.arguments[1])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 1000),
                              styleMask: [.titled], backing: .buffered, defer: false)
        var chosen = false
        let view = NSHostingView(rootView: DistributedPanel { pairing in
            precondition(!pairing)
            chosen = true
            return path
        }.padding().frame(width: 420, height: 1000, alignment: .topLeading).coordinateSpace(name: "panel"))
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        window.display()
        defer { window.orderOut(nil) }

        func wait(_ text: String, seconds: Double = 6, until condition: () -> Bool) async {
            let limit = Date().addingTimeInterval(seconds)
            repeat {
                try? await Task.sleep(for: .seconds(0.1))
                if condition() { return }
            } while Date() < limit
            print("Missing", text, controls)
            exit(1)
        }
        func click(_ name: String) async {
            await wait(name) { controls[name] != nil }
            try? await Task.sleep(for: .seconds(0.3))
            let bounds = controls[name]!
            let point = view.convert(CGPoint(x: name.hasPrefix("worker-") ? bounds.minX + 7 : bounds.midX, y: bounds.midY), to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                  context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            app.postEvent(event(.leftMouseDown), atStart: false)
            app.postEvent(event(.leftMouseUp), atStart: false)
            try? await Task.sleep(for: .seconds(0.25))
        }
        await click("check")
        guard !chosen else { exit(2) }
        for id in CommandLine.arguments.dropFirst(2) { await click("worker-" + id) }
        await click("check")
        await wait("job selection") { chosen }
        await click("submit")
        let job = try? JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any]
        let largeFrame = (job?["width"] as? Int ?? 0) >= 3840
        await wait("publication", seconds: largeFrame ? 240 : 60) {
            FileManager.default.fileExists(atPath: path.deletingLastPathComponent().appendingPathComponent("Proof/delivery.json").path)
        }
        print("SwiftUI submitted and published the reviewed fixture.")
    }
}
