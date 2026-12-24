#if DEBUG
import AppKit
import SwiftUI

/// The comparison window with quick pictures in both places. Nothing is traced.
@MainActor
extension InterfacePicture {
    static var comparisons: [InterfacePicture] {[
        comparison("compare-split", .splitWipe, light: false), comparison("compare-split-light", .splitWipe, light: true),
        comparison("compare-looks", .lookboard, light: false), comparison("compare-looks-light", .lookboard, light: true),
        comparison("compare-angles", .studioSheet, light: false), comparison("compare-angles-light", .studioSheet, light: true),
    ]}

    private static func comparison(_ name: String, _ mode: RenderCompareSheetView.PreviewMode, light: Bool) -> InterfacePicture {
        InterfacePicture(name, size: NSSize(width: 1024, height: 700), appearance: light ? .light : .dark, settle: 2500) { controller in
            let state = controller.macPolyDocument.editorState
            RenderCompareSheetView.isStaged = true
            let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let window = NSWindow(contentViewController: NSHostingController(rootView: RenderCompareSheetView(editorState: state, mode: mode)
                .environment(\.studioColors, colors)))
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.isReleasedWhenClosed = false
            window.setFrameOrigin(NSPoint(x: InterfaceSnapshots.origin.x + 32, y: InterfaceSnapshots.origin.y + 20))
            window.orderFront(nil)
        }
    }
}
#endif
