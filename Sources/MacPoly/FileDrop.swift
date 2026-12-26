import AppKit
import PolyCore
import PolyExchange
import PolyStorage
import SwiftUI

/// The mesh under a dropped picture and the material slot at that point.
struct DropTarget: Equatable {
    let objectID: ObjectID
    let slot: Int
}

/// One piece of a drop. A step that opens a sheet holds back the ones after it.
enum DropStep {
    case pictures([URL], DropTarget?, note: String?)
    case model(DroppedFiles.Model)
    /// Models that go through the import window together.
    case scenes([URL])
}

extension StudioWindowController {
    func connectDrops() {
        chrome.receive = { [weak self] urls in self?.receiveDrop(urls, on: nil) ?? false }
    }

    var acceptsDrops: Bool { window?.attachedSheet == nil && dropSteps.isEmpty }

    /// Sorts dropped files and sends each to the code its menu command runs. Returns false when nothing could be used.
    @discardableResult
    func receiveDrop(_ urls: [URL], on target: DropTarget?) -> Bool {
        chrome.isDropTarget = false
        guard !urls.isEmpty else { return false }
        guard acceptsDrops else {
            state.reportTransientError("Finish what is open in this window, then drop the files again.")
            return false
        }
        let drop = DroppedFiles(urls)
        if let refusal = drop.refusalText { state.reportTransientError(refusal) }
        if !drop.pictures.isEmpty { dropSteps.append(.pictures(drop.pictures, target, note: drop.refusalText)) }
        if !drop.scenes.isEmpty { dropSteps.append(.scenes(drop.scenes)) }
        dropSteps += drop.others.map(DropStep.model)
        // Finder waits for the drop to return, so open windows and sheets after it.
        DispatchQueue.main.async { [weak self] in
            for url in drop.projects {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error { NSApp.presentError(error) }
                }
            }
            self?.continueDrop()
        }
        return !drop.isEmpty
    }

    /// Runs the next steps until one opens a sheet. `windowDidEndSheet` calls this again.
    func continueDrop() {
        while !dropSteps.isEmpty, window?.attachedSheet == nil {
            switch dropSteps.removeFirst() {
            case .pictures(let urls, let target, let note): receive(pictures: urls, on: target, note: note)
            case .model(let model): importModel(model)
            case .scenes(let files): state.beginImport(files)
            }
        }
    }

    private func importModel(_ model: DroppedFiles.Model) {
        switch model.route {
        case .glb, .obj, .fbx, .usd, .stl: state.beginImport([model.url])
        case .blender: inspectBlend(model.url)
        case .motionCapture: presentMotionCapture(source: model.url)
        case .video: presentMatchVideo(source: model.url)
        case .profile(let format): presentExchangeProfiles(source: (format, model.url))
        }
    }

    /// One picture dropped on a mesh can color it. Any other picture becomes a reference.
    private func receive(pictures urls: [URL], on target: DropTarget?, note: String?) {
        guard urls.count == 1, let target, let object = state.snapshot.objects[target.objectID], let window else {
            state.references.add(urls, note: note, in: state)
            return
        }
        let sheet = NSWindow()
        sheet.title = "Use This Picture"
        sheet.styleMask = [.titled]
        let content = DroppedPictureSheet(file: urls[0], objectName: object.name, colors: state.preferences.appearance) { [weak self, weak sheet, weak window] use in
            if let sheet { window?.endSheet(sheet) }
            guard let self else { return }
            switch use {
            case .reference: state.references.add(urls, note: note, in: state)
            case .baseColor: applyBaseColor(urls[0], to: target)
            case nil: break
            }
        }
        sheet.contentViewController = NSHostingController(rootView: content)
        window.beginSheet(sheet)
    }

    @discardableResult
    func applyBaseColor(_ url: URL, to target: DropTarget) -> Task<Void, Never> {
        let editor = state
        editor.statusBannerMessage = "Adding “\(url.lastPathComponent)”…"
        return Task {
            do {
                let image = try await Task.detached(priority: .userInitiated) { try ReferenceImageFile.load(from: url) }.value
                if editor.commit(.applyMaterialTexture(objectID: target.objectID, slotIndex: target.slot, channel: .baseColor, image: image,
                                                       uvLayerID: nil, additionalTiles: nil, label: "Apply Base Color Picture")) {
                    editor.statusBannerMessage = "“\(url.lastPathComponent)” is now the base color."
                }
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }

    @objc func addReferencePicturesAction(_ sender: Any?) {
        guard window?.attachedSheet == nil else { return }
        state.references.chooseFiles(in: state)
    }
}

/// Asks what a picture dropped on a mesh is for.
struct DroppedPictureSheet: View {
    enum Use { case reference, baseColor }
    let file: URL
    let objectName: String
    let colors: StudioAppearance
    let choose: (Use?) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Use This Picture").font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(file.lastPathComponent).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            option("As a Reference Picture", "Shows while you model. It never appears in renders or exported files.", "photo", .reference, "reference")
            option("As the Color of “\(objectName)”", "Covers the object with the picture, in renders too.", "paintpalette", .baseColor, "baseColor")
            HStack {
                Spacer()
                Button("Cancel") { choose(nil) }.keyboardShortcut(.cancelAction).accessibilityIdentifier("macpoly.drop.cancel")
            }
        }
        .padding(20).frame(width: 400)
        .background(colors.palette(scheme: scheme).window)
        .tint(colors.palette(scheme: scheme).accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.drop.picture")
    }

    private func option(_ title: String, _ detail: String, _ symbol: String, _ use: Use, _ id: String) -> some View {
        Button { choose(use) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 18)).frame(width: 28).foregroundStyle(colors.palette(scheme: scheme).accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    StudioHint(detail)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title).accessibilityHint(detail)
        .accessibilityIdentifier("macpoly.drop.\(id)")
    }
}

// MARK: - The canvas as a drop target

extension ViewportMTKView {
    private var dropController: StudioWindowController? { window?.windowController as? StudioWindowController }

    private func files(_ sender: any NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// Who would wear clothes that are dropped here.
    private func dressed(_ sender: any NSDraggingInfo) -> ObjectID? {
        guard let controller = dropController, controller.window?.attachedSheet == nil else { return nil }
        return OutfitDrag.wearer(dropTarget(at: convert(sender.draggingLocation, from: nil))?.objectID, in: controller.macPolyDocument.editorState.snapshot)
    }

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let drag = assetDrag(sender) { return assetDragMoved(drag, sender) }
        if OutfitDrag.pieces(sender.draggingPasteboard) != nil { return dressed(sender) == nil ? [] : .copy }
        guard !files(sender).isEmpty else { return [] }
        guard let controller = dropController, controller.acceptsDrops else { return [] }
        if !controller.chrome.isDropTarget { controller.chrome.isDropTarget = true }
        return .copy
    }

    public override func draggingExited(_ sender: (any NSDraggingInfo)?) { endDrop() }
    public override func draggingEnded(_ sender: any NSDraggingInfo) { endDrop() }

    private func endDrop() {
        dropController?.chrome.isDropTarget = false
        for view in subviews where view is AssetLandingView { view.removeFromSuperview() }
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let drag = assetDrag(sender) { return assetDropped(drag, sender) }
        if let pieces = OutfitDrag.pieces(sender.draggingPasteboard) {
            guard let person = dressed(sender), let editor = dropController?.macPolyDocument.editorState else { return false }
            OutfitDrag.drop(pieces, on: person, in: editor)
            return true
        }
        return dropController?.receiveDrop(files(sender), on: dropTarget(at: convert(sender.draggingLocation, from: nil))) ?? false
    }
}

/// Shown around the window while files are over it.
struct DropOutline: View {
    @Environment(\.studioColors) private var colors

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(colors.accent, lineWidth: 3).padding(3)
            .overlay(alignment: .bottom) {
                Label("Drop pictures, models or projects", systemImage: "square.and.arrow.down")
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule()).padding(.bottom, 112)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
