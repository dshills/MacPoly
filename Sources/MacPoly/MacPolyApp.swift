import PolyCore
import AppKit

@main
@MainActor
struct MacPolyBootstrapApp {
    private static var delegateStorage: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        #if DEBUG
        app.setActivationPolicy(InterfaceSnapshots.isRunning ? .accessory : .regular)
        #else
        app.setActivationPolicy(.regular)
        #endif
        let delegate = AppDelegate()
        delegateStorage = delegate
        app.delegate = delegate
        app.run()
    }
}
