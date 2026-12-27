import AppKit
import UniformTypeIdentifiers
import SwiftUI
import PolyCore
import PolyStorage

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
        Destination(title: "Blender Geometry Nodes", detail: "Exchange starter sliders or animation keys", symbol: "arrow.left.arrow.right",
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

/// The panel and both exchange directions use the same saved names and argument builder.
struct GeometryExchange: Sendable {
    enum Mode: String, CaseIterable, Sendable {
        case starters = "Starter Sliders"
        case nestedRing = "Static Nested Ring"
        case animatedScale = "Animated Copy Scale"
        case animatedCopies = "Animated Copies"

        var flag: String? {
            switch self {
            case .starters: nil
            case .nestedRing: "--nested-ring"
            case .animatedScale: "--animated-scale"
            case .animatedCopies: "--animated-copies"
            }
        }

        var guidance: String {
            switch self {
            case .starters:
                "Adjust constant sliders on Radial Array, Cable or Vine, Fence, Scatter and Building starters. Other geometry is a preview."
            case .nestedRing:
                "Change only Copy Scale on a static Ring inside Marked Ring. Keep the original cube, wiring and height_m face field."
            case .animatedScale:
                "On a nested ring, change only interior values of 3–8 linear Copy Scale keys at 24 fps. Keep both endpoints, key times and the height_m face field."
            case .animatedCopies:
                "On a stock Radial Array, change only the integer values of existing linear Copies keys (1–4096) at 24 fps. Keep key times and other sliders fixed."
            }
        }
    }

    let names: [String]
    private let savedManifest: FileIdentity?

    init(snapshot: DocumentSnapshot, savedManifest: FileIdentity?) {
        self.savedManifest = savedManifest
        // The bridge resolves a name against every object, including non-mesh objects.
        let objects = snapshot.objects.values
        let counts = objects.reduce(into: [String: Int]()) { $0[$1.name, default: 0] += 1 }
        names = objects.compactMap { object -> String? in
            let name = object.name
            guard object.kind.meshData?.geometryGraph?.name == GeometryStarter.radial.title,
                  counts[name] == 1, name.utf8.count <= 63,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !name.contains("\0"), name.rangeOfCharacter(from: .newlines) == nil else { return nil }
            return name
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func arguments(mode: Mode, object: String?, source: URL, output: URL, edited: URL?,
                   script: URL, blender: URL, cli: URL) throws -> [String] {
        let files = LocalFileSystem()
        guard source.pathExtension.lowercased() == "macpoly", let savedManifest,
              (try? files.fileIdentity(at: source.appendingPathComponent("manifest.json"))) == savedManifest else {
            throw PolyCoreError.invalidOperation("The saved project changed. Reopen the unchanged original or send a fresh copy.")
        }
        let ext = edited == nil ? "blend" : "macpoly"
        guard output.pathExtension.lowercased() == ext, !files.itemExists(at: output),
              !output.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents.contains(where: {
                  $0.lowercased().hasSuffix(".macpoly")
              }) else {
            throw PolyCoreError.invalidOperation("Choose a new .\(ext) file outside any MacPoly project. Existing files can’t be replaced.")
        }
        var python = ["-IB"]
        var args = [script.path, source.path, output.path, "--blender", blender.path, "--cli", cli.path]
        if let flag = mode.flag {
            guard let object, let name = names.first(where: { $0.utf8.elementsEqual(object.utf8) }) else {
                throw PolyCoreError.invalidOperation("Choose one uniquely named Radial Array object from the saved project.")
            }
            args.append(flag)
            if name.utf8.contains(where: { $0 >= 128 }) {
                // Process decomposes accents in argv on macOS. The bridge compares exact Unicode
                // names, so pass the saved UTF-8 as data and restore it before argparse runs.
                python += ["-c", """
                    import base64, runpy, sys
                    name = base64.b64decode(sys.argv[1]).decode("utf-8")
                    sys.argv = sys.argv[2:] + ["--object=" + name]
                    runpy.run_path(sys.argv[0], run_name="__main__")
                    """, Data(name.utf8).base64EncodedString()]
            } else {
                // Keep a leading dash inside the value, even for a name like "--edited".
                args += name.hasPrefix("-") ? ["--object=" + name] : ["--object", name]
            }
        } else if object != nil {
            throw PolyCoreError.invalidOperation("Starter Sliders uses all supported starters. Choose a mode for a single object.")
        }
        if let edited {
            guard edited.pathExtension.lowercased() == "blend", FileManager.default.isReadableFile(atPath: edited.path) else {
                throw PolyCoreError.invalidOperation("Choose the edited .blend copy from this project.")
            }
            args += ["--edited", edited.path]
        }
        return python + args
    }

    static func status(log: Data, exitCode: Int32, output: URL) throws -> String {
        let lines = String(decoding: log, as: UTF8.self).split(separator: "\n")
        if exitCode != 0 {
            let prefix = "geometry_bridge.py: error: "
            let reason = lines.last(where: { $0.hasPrefix(prefix) }).map { String($0.dropFirst(prefix.count).prefix(600)) }
                ?? String(lines.suffix(4).joined(separator: "\n").suffix(600))
            throw PolyCoreError.invalidOperation(reason.isEmpty
                ? "Blender stopped before completing the exchange. Check Blender 5.3 and try a fresh copy." : reason)
        }
        let saved = "Saved \(output.lastPathComponent)"
        if let notice = lines.last(where: { $0.hasPrefix("Omitted preview.png ") }) {
            return "\(saved). \(notice)"
        }
        return saved
    }
}

@MainActor
private final class GeometryExchangeOptions: NSObject {
    let alert = NSAlert()
    private let modes = NSPopUpButton()
    private let objects = NSPopUpButton()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let names: [String]

    var mode: GeometryExchange.Mode { GeometryExchange.Mode.allCases[modes.indexOfSelectedItem] }
    var object: String? {
        let index = objects.indexOfSelectedItem - 1
        return mode != .starters && names.indices.contains(index) ? names[index] : nil
    }

    init(names: [String]) {
        self.names = names
        super.init()
        alert.messageText = "Blender Geometry Nodes"
        alert.informativeText = "Keep this project unchanged. Use the same mode and object to send and bring back edits. Each action creates a new file."
        alert.addButton(withTitle: "Send a Copy…")
        alert.addButton(withTitle: "Bring Edits Back…")
        alert.addButton(withTitle: "Cancel")

        modes.addItems(withTitles: GeometryExchange.Mode.allCases.map(\.rawValue))
        modes.selectItem(at: 0)
        modes.setAccessibilityLabel("Exchange mode")
        objects.addItem(withTitle: "")
        objects.addItems(withTitles: names)
        objects.setAccessibilityLabel("Saved object")
        for popup in [modes, objects] {
            popup.target = self
            popup.action = #selector(update)
            popup.widthAnchor.constraint(equalToConstant: 282).isActive = true
        }
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Mode"), modes],
                                      [NSTextField(labelWithString: "Object"), objects]])
        grid.rowAlignment = .firstBaseline
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 350
        hint.widthAnchor.constraint(equalToConstant: 350).isActive = true
        hint.heightAnchor.constraint(equalToConstant: 76).isActive = true
        let stack = NSStackView(views: [grid, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        update()
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        alert.window.initialFirstResponder = modes
    }

    @objc private func update() {
        let single = mode != .starters
        objects.isEnabled = single && !names.isEmpty
        if !single { objects.selectItem(at: 0) }
        objects.item(at: 0)?.title = single ? (names.isEmpty ? "No eligible objects" : "Choose a saved object…") : "All starters"
        let ready = !single || object != nil
        alert.buttons[0].isEnabled = ready
        alert.buttons[1].isEnabled = ready
        hint.stringValue = mode.guidance + (ready ? "" : "\nChoose a Radial Array mesh. If missing, give it a unique name up to 63 UTF-8 bytes and save.")
    }
}

extension StudioWindowController {
    @objc func exchangeGeometryNodes(_ sender: Any?) {
        let document = macPolyDocument
        guard let source = document.fileURL, source.pathExtension.lowercased() == "macpoly",
              !document.isDocumentEdited else {
            let notice = NSAlert()
            notice.messageText = "Save the project first"
            notice.informativeText = "Use the same saved project when sending a copy and bringing back edits."
            notice.runModal()
            return
        }
        let saved = document.saveState
        let exchange = GeometryExchange(snapshot: document.editorState.committedSnapshot,
                                        savedManifest: saved.lastSavedFileIdentity)
        let options = GeometryExchangeOptions(names: exchange.names)
        let edited: URL?
        switch options.alert.runModal() {
        case .alertFirstButtonReturn: edited = nil
        case .alertSecondButtonReturn:
            let panel = NSOpenPanel()
            panel.title = "Choose the edited Blender copy"
            panel.allowedContentTypes = [UTType(filenameExtension: "blend") ?? .data]
            guard panel.runModal() == .OK, let file = panel.url else { return }
            edited = file
        default: return
        }
        let mode = options.mode, object = options.object
        let save = NSSavePanel()
        let ext = edited == nil ? "blend" : "macpoly"
        save.title = "Choose a new file name"
        if edited != nil, mode == .nestedRing || mode == .animatedScale {
            save.message = "The new project omits any saved Finder preview to avoid a stale thumbnail. The original keeps its preview."
        }
        save.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        save.nameFieldStringValue = source.deletingPathExtension().lastPathComponent
            + (edited == nil ? ".blend" : " Edited.macpoly")
        guard save.runModal() == .OK, let output = save.url else { return }
        Task { @MainActor in
            do {
                guard document.fileURL == source, !document.isDocumentEdited, document.saveState == saved else {
                    throw PolyCoreError.invalidOperation("The project changed while choosing files. Start again from the unchanged original.")
                }
                document.editorState.statusBannerMessage = "Exchanging Geometry Nodes with Blender…"
                let status = try await Task.detached(priority: .userInitiated) {
                    try exchange.run(mode: mode, object: object, source: source, edited: edited, output: output)
                }.value
                document.editorState.statusBannerMessage = status
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch {
                document.editorState.statusBannerMessage = "Geometry Nodes exchange stopped"
                let message = NSAlert()
                message.messageText = "Couldn’t exchange Geometry Nodes"
                message.informativeText = error.localizedDescription
                message.runModal()
            }
        }
    }
}

private extension GeometryExchange {
    /// Run the bundled bridge with Blender's own Python, independent of PATH and user Python packages.
    func run(mode: Mode, object: String?, source: URL, edited: URL?, output: URL) throws -> String {
        let contents = URL(fileURLWithPath: "/Applications/Blender.app/Contents")
        let bin = contents.appendingPathComponent("Resources/5.3/python/bin")
        let files = FileManager.default
        let blender = contents.appendingPathComponent("MacOS/Blender")
        guard files.isExecutableFile(atPath: blender.path),
              let python = (try? files.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil))?
            .first(where: { $0.lastPathComponent.hasPrefix("python3.") && files.isExecutableFile(atPath: $0.path) }) else {
            throw PolyCoreError.invalidOperation("Install Blender 5.3 in Applications to exchange Geometry Nodes.")
        }
        let cli = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/macpoly")
        guard let script = Bundle.main.resourceURL?.appendingPathComponent("Scripting/geometry_bridge.py"),
              files.isReadableFile(atPath: script.path), files.isExecutableFile(atPath: cli.path) else {
            throw PolyCoreError.invalidOperation("The Geometry Nodes bridge or helper is missing. Use a complete copy of MacPoly.")
        }
        let task = Process()
        task.executableURL = python
        task.arguments = try arguments(mode: mode, object: object, source: source, output: output, edited: edited,
                                       script: script, blender: blender, cli: cli)
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let log = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return try Self.status(log: log, exitCode: task.terminationStatus, output: output)
    }
}
