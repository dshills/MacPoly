import PolyCore
import AppKit
import PolyMetal

@main
@MainActor
struct MacPolyBootstrapApp {
    private static var delegateStorage: AppDelegate?

    static func main() {
        SharedShaders.prepare()
        let app = NSApplication.shared
        #if DEBUG
        app.setActivationPolicy(InterfaceSnapshots.isRunning || InterfaceSnapshots.isOffScreen ? .accessory : .regular)
        #else
        app.setActivationPolicy(.regular)
        #endif
        let delegate = AppDelegate()
        delegateStorage = delegate
        app.delegate = delegate
        app.run()
    }
}
