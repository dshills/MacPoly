import AppKit
import PolyExchange
import SwiftUI

/// The switch of both export windows that lets plain colors share one material, with what it saves.
struct JoinColorsOption: View {
    @Binding var isOn: Bool
    /// Nil while the scene is checked.
    let report: MaterialJoinReport?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle("Join plain colors into one material", isOn: $isOn)
                .help("Puts all plain colors into one small picture, so a game has less to draw. Objects stay separate: a street of houses then shares one material, "
                    + "and the game engine can draw them together. Only the file changes, not your project.")
                .accessibilityIdentifier("macpoly.exchange.joinColors")
            if let report, report.saves || report.isJoined {
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.sentence).foregroundStyle(report.saves && !report.isJoined ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    if report.isJoined, !report.kept.isEmpty {
                        Text("Kept apart: " + report.kept.prefix(3).joined(separator: " ") + (report.kept.count > 3 ? " And \(report.kept.count - 3) more." : ""))
                            .foregroundStyle(.secondary).help(report.kept.joined(separator: "\n"))
                    }
                }
                .font(.caption).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 21) // Below the switch's text.
                .accessibilityIdentifier("macpoly.exchange.joinColors.saves")
            }
        }
    }
}

#if DEBUG
extension InterfacePicture {
    /// The GLB sheet with the switch on. A sheet off screen does not answer a press.
    static func joinColors(_ controller: StudioWindowController) {
        let sheet = NSWindow()
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: ExchangeSheetContainerView(editorState: controller.macPolyDocument.editorState, kind: .exportGLB(currentPose: false),
                                                                                              joinsColors: true, dismiss: {}))
        controller.window?.beginSheet(sheet)
    }
}
#endif
