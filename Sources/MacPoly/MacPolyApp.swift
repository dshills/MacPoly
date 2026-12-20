import PolyCore
import AppKit

@main
@MainActor
struct MacPolyBootstrapApp {
    private static var delegateStorage: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        delegateStorage = delegate
        app.delegate = delegate
        app.run()
    }
}
