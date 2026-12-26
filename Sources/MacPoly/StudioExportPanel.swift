import AppKit
import UniformTypeIdentifiers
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
        Destination(title: "Blender Geometry Nodes", detail: "Send or bring back editable starter controls", symbol: "arrow.left.arrow.right",
                    action: #selector(StudioWindowController.exchangeGeometryNodes(_:))),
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

extension StudioWindowController {
    @objc func exchangeGeometryNodes(_ sender: Any?) {
        let document = macPolyDocument
        let notice = NSAlert()
        guard let source = document.fileURL, source.pathExtension.lowercased() == "macpoly",
              !document.isDocumentEdited else {
            notice.messageText = "Save the project first"
            notice.informativeText = "Use the same saved project when sending a copy and bringing back edits."
            notice.runModal()
            return
        }
        notice.messageText = "Blender Geometry Nodes"
        notice.informativeText = "Adjust Radial Array, Cable or Vine, Fence, Scatter and Building controls in Blender. Keep this project unchanged. Bringing back edits creates a new project with just those slider changes. Other geometry is a preview."
        notice.addButton(withTitle: "Send a Copy…")
        notice.addButton(withTitle: "Bring Edits Back…")
        notice.addButton(withTitle: "Cancel")
        let edited: URL?
        switch notice.runModal() {
        case .alertFirstButtonReturn: edited = nil
        case .alertSecondButtonReturn:
            let panel = NSOpenPanel()
            panel.title = "Choose the edited Blender copy"
            panel.allowedContentTypes = [UTType(filenameExtension: "blend") ?? .data]
            guard panel.runModal() == .OK, let file = panel.url else { return }
            edited = file
        default: return
        }
        let save = NSSavePanel()
        let ext = edited == nil ? "blend" : "macpoly"
        save.title = "Choose a new file name"
        save.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        save.nameFieldStringValue = source.deletingPathExtension().lastPathComponent
            + (edited == nil ? ".blend" : " Edited.macpoly")
        guard save.runModal() == .OK, let output = save.url else { return }
        document.editorState.statusBannerMessage = "Exchanging Geometry Nodes with Blender…"
        Task { @MainActor in
            let failure = await Task.detached(priority: .userInitiated) {
                Self.runGeometryBridge(source: source, edited: edited, output: output)
            }.value
            if let failure {
                document.editorState.statusBannerMessage = "Geometry Nodes exchange stopped"
                let message = NSAlert()
                message.messageText = "Couldn’t exchange Geometry Nodes"
                message.informativeText = failure
                message.runModal()
            } else {
                document.editorState.statusBannerMessage = "Saved \(output.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([output])
            }
        }
    }

    /// Run the bundled bridge with Blender's own Python, independent of PATH and user Python packages.
    private nonisolated static func runGeometryBridge(source: URL, edited: URL?, output: URL) -> String? {
        let contents = URL(fileURLWithPath: "/Applications/Blender.app/Contents")
        let bin = contents.appendingPathComponent("Resources/5.3/python/bin")
        let files = FileManager.default
        guard let python = (try? files.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil))?
            .first(where: { $0.lastPathComponent.hasPrefix("python3.") && files.isExecutableFile(atPath: $0.path) }),
              let resources = Bundle.main.resourceURL else {
            return "Install Blender 5.3 in Applications to exchange starter controls."
        }
        let task = Process()
        task.executableURL = python
        task.arguments = ["-IB", resources.appendingPathComponent("Scripting/geometry_bridge.py").path,
                          source.path, output.path, "--blender", contents.appendingPathComponent("MacOS/Blender").path,
                          "--cli", Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/macpoly").path]
            + (edited.map { ["--edited", $0.path] } ?? [])
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        do {
            try task.run()
            let log = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus != 0 else { return nil }
            let lines = String(decoding: log, as: UTF8.self).split(separator: "\n")
            let reason = lines.last(where: { $0.contains("geometry_bridge.py: error:") })
            return reason.map { String($0.replacingOccurrences(of: "geometry_bridge.py: error: ", with: "").prefix(600)) }
                ?? String(lines.suffix(4).joined(separator: "\n").suffix(600))
        } catch { return error.localizedDescription }
    }
}
