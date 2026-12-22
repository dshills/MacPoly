import AppKit
import SwiftUI
import PolyCore

/// Every way out of the app, named by where the work is going.
struct ExportPanel: View {
    let editor: DocumentEditorState
    let chrome: StudioChrome

    private struct Destination: Identifiable {
        let title: String
        let detail: String
        let symbol: String
        let action: Selector
        var id: String { title }
    }

    private static let models = [
        Destination(title: "Game Engine or Web", detail: "GLB, with materials and animation", symbol: "gamecontroller",
                    action: #selector(StudioWindowController.exportGLBAction(_:))),
        Destination(title: "Apple Devices and AR", detail: "USDZ, opens on iPhone, iPad and Vision Pro", symbol: "arkit",
                    action: #selector(StudioWindowController.exportUSDZAction(_:))),
        Destination(title: "Blender", detail: "BLEND, saved as a copy", symbol: "cube.transparent",
                    action: #selector(StudioWindowController.saveBlenderSceneCopy(_:))),
        Destination(title: "Other 3D Apps", detail: "OBJ, shapes and basic materials", symbol: "square.stack.3d.up",
                    action: #selector(StudioWindowController.exportOBJAction(_:))),
        Destination(title: "3D Printing", detail: "STL, in millimetres, with a print check", symbol: "printer",
                    action: #selector(StudioWindowController.exportSTLAction(_:))),
        Destination(title: "Delivery Folder", detail: "GLB, USDZ and OBJ together", symbol: "shippingbox",
                    action: #selector(StudioWindowController.deliverAssetPackageAction(_:)))
    ]

    var body: some View {
        StudioPanelFrame("Export", subtitle: "Where is it going?", width: 372) {
            VStack(alignment: .leading, spacing: 4) {
                StudioCaption("3D Model").padding(.bottom, 2)
                ForEach(Self.models) { item in
                    StudioActionRow(title: item.title, detail: item.detail, symbol: item.symbol) { send(item.action) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                StudioCaption("Picture or Movie").padding(.bottom, 2)
                StudioActionRow(title: "Image", detail: "Render the shot at full quality", symbol: "photo") { render(movie: false) }
                StudioActionRow(title: "Movie", detail: "Render the animation", symbol: "film") { render(movie: true) }
            }
        }
    }

    private func send(_ action: Selector) {
        chrome.panel = nil
        // Let the panel close first, so that the document window receives the command and shows its sheet.
        DispatchQueue.main.async { NSApp.sendAction(action, to: nil, from: nil) }
    }

    private func render(movie: Bool) {
        chrome.panel = nil
        chrome.rendersMovie = movie
        chrome.hidesRenderControls = false
        editor.setWorkspace(.render)
    }
}

/// A large row that does one thing, with a line that says what will happen.
struct StudioActionRow: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void
    @Environment(\.studioColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(colors.accent)
                    .frame(width: 34, height: 34)
                    .background(colors.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(Color.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}
