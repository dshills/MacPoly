import AppKit
import PolyCore
import PolyStorage
import SwiftUI

/// The artist's own assets from every library, by catalog and search.
struct AssetsPage: View {
    @Bindable var editor: DocumentEditorState
    let chrome: StudioChrome
    let search: String
    @Bindable private var shelf = AssetShelf.shared
    @Environment(\.studioColors) private var colors
    @State private var catalog: String?
    @State private var kind = Kind.all

    enum Kind: String, CaseIterable, Identifiable {
        case all = "All", models = "Models", materials = "Materials", worlds = "Worlds", poses = "Poses", nodes = "Nodes"
        var id: Self { self }
        func shows(_ target: AssetTarget) -> Bool {
            switch self {
            case .all: true
            case .models: target.kind == .object || target.kind == .collection
            case .materials: target.kind == .material
            case .worlds: target.kind == .world
            case .poses: target.kind == .pose
            case .nodes: target.kind == .nodes || target.kind == .group
            }
        }
    }

    /// The open project shows its assets as they are now. Its saved copy is left out.
    private var all: [AssetEntry] {
        AssetCatalog.assets(in: editor.snapshot, url: editor.projectFile) + shelf.entries.filter { $0.projectID != editor.snapshot.documentID }
    }

    var body: some View {
        let all = all, catalogs = AssetCatalog.catalogs(of: all)
        let chosen = catalog.flatMap { catalogs.contains($0) ? $0 : nil }
        let shown = all.filter { entry in kind.shows(entry.target) && entry.matches(search) && (chosen.map { entry.isIn(catalog: $0) } ?? true) }
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $kind) { ForEach(Kind.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Kind of Asset")
            HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        row("All Assets", nil, depth: 0, chosen: chosen == nil)
                        ForEach(catalogs, id: \.self) { path in
                            let parts = path.split(separator: "/")
                            row(String(parts.last ?? ""), path, depth: parts.count - 1, chosen: chosen == path)
                        }
                    }
                }
                .accessibilityLabel("Catalogs")
                .frame(width: 138)
                ScrollView {
                    if shown.isEmpty { empty(nothingYet: all.isEmpty) } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 14)], spacing: 16) {
                            ForEach(shown) { entry in tile(entry) }
                        }
                        .padding(2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 10) {
                librariesMenu
                Spacer(minLength: 4)
                Picker("Bring in by", selection: $shelf.method) { ForEach(AssetMethod.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .fixedSize().help(shelf.method.detail).accessibilityLabel("Bring In By").accessibilityIdentifier("macpoly.assets.method")
            }
            if !shelf.unreadable.isEmpty {
                Label("Could not read \(shelf.unreadable.map(\.lastPathComponent).formatted(.list(type: .and)))", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1).truncationMode(.middle)
            }
        }
        .onAppear { shelf.refresh() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.assets")
    }

    private func row(_ title: String, _ path: String?, depth: Int, chosen: Bool) -> some View {
        Button { catalog = path } label: {
            Text(title).font(.system(size: 12, weight: chosen ? .semibold : .regular)).lineLimit(1)
                .padding(.leading, 8 + CGFloat(min(depth, 5)) * 11).padding(.trailing, 6)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
                .background(chosen ? colors.accent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path ?? title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var librariesMenu: some View {
        Menu {
            Button("Add Folder or Project…", action: chooseLibraries)
            Button("Look Again") { shelf.refresh() }
            if let id = editor.selection.activeObjectID, let object = editor.snapshot.objects[id] {
                Divider()
                Button("Add “\(object.name)” to the Library…") { mark(.object(id)) }
                ForEach(object.referencedMaterialIDs.sorted(), id: \.self) { material in
                    if let name = editor.snapshot.materials[material]?.name { Button("Add Material “\(name)”…") { mark(.material(material)) } }
                }
                if let graph = object.kind.meshData?.geometryGraph { Button("Add Geometry Nodes “\(graph.name)”…") { mark(.nodes(graph.id)) } }
                ForEach(object.kind.meshData?.geometryGraph?.directGroups ?? []) { group in
                    Button("Add Group “\(group.name)”…") { mark(.group(group.id)) }
                }
                if let binding = object.kind.meshData?.skinBinding {
                    ForEach(editor.snapshot.skeletons[binding.skeletonID]?.rigAuthoring?.poses ?? []) { pose in
                        Button("Add Pose “\(pose.name)”…") { mark(.pose(pose.id)) }
                    }
                }
            }
            Button("Add This Scene’s World…") { mark(.world) }
            let places = shelf.libraries.folders + shelf.libraries.projects
            if !places.isEmpty {
                Divider()
                Menu("Take Out of the Library") {
                    ForEach(places, id: \.self) { url in Button(url.lastPathComponent) { shelf.remove(url) } }
                }
            }
        } label: { Label("Libraries", systemImage: "folder") }
        .fixedSize()
        .accessibilityIdentifier("macpoly.assets.libraries")
    }

    private func tile(_ entry: AssetEntry) -> some View {
        let item = LibraryItem(title: entry.name, kind: entry.target.kind, origin: .asset(entry))
        let isHere = entry.projectID == editor.snapshot.documentID
        var menu: [(title: String, action: () -> Void)] = [("Add to Scene", { use(item) })]
        // Groups of other projects are not read yet. One that cannot be drawn says so.
        if entry.target.kind == .group, !isHere || editor.snapshot.nodeGroups.first(where: { $0.id.rawValue == entry.target.id })?.canBeDrawn == true {
            menu[0] = ("Add to Selected Object", {
                editor.add(item)
                chrome.panel = nil
            })
            menu.append(("Draw with “\(entry.name)”", {
                chrome.panel = nil
                editor.draw(with: item)
            }))
        }
        if isHere {
            menu.append(("Edit…", { mark(entry.target) }))
            menu.append(("Take Out of the Library", { editor.unmarkAsset(entry.target) }))
        } else if let url = entry.url, !AssetLibraries.isShipped(url) {
            menu.append(("Open “\(entry.projectName)”", {
                chrome.panel = nil
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in if let error { NSApp.presentError(error) } }
            }))
            menu.append(("Show in Finder", { NSWorkspace.shared.activateFileViewerSelecting([url]) }))
        }
        return AssetTile(entry: entry, isHere: isHere, action: { use(item) })
            .accessibilityHidden(true)
            .overlay {
                AssetDragSource(item: item, picture: { entry.picture?.read().flatMap(NSImage.init(data:)) }, editor: editor, chrome: chrome, menu: menu,
                                hint: entry.summary) { use(item) }
            }
    }

    @ViewBuilder private func empty(nothingYet: Bool) -> some View {
        VStack(spacing: 8) {
            if shelf.isReading { ProgressView().controlSize(.small) } else {
                Image(systemName: "shippingbox").font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary)
                Text(nothingYet ? "No assets yet" : "Nothing matches").font(.system(size: 13, weight: .semibold))
                if nothingYet {
                    Text("Right-click an object or collection in the Scene panel and choose Add to Library. Save the project, and it shows up here in all your projects.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 300)
                    if let id = editor.selection.activeObjectID, let object = editor.snapshot.objects[id] {
                        Button("Add “\(object.name)” to the Library…") { mark(.object(id)) }.padding(.top, 6)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 110)
    }

    private func use(_ item: LibraryItem) {
        // With nothing selected, or while drawing, a rope or a fence is there to draw with.
        if item.kind == .group, editor.curve.pieces.isActive || editor.activeObject?.kind.meshData == nil { editor.draw(with: item) { editor.add(item) } } else { editor.add(item) }
        chrome.panel = nil
    }

    private func mark(_ target: AssetTarget) {
        chrome.panel = nil
        editor.editAsset(target)
    }

    private func chooseLibraries() {
        chrome.panel = nil
        let panel = NSOpenPanel()
        panel.message = "Choose folders or projects. Their assets show up in the Library."
        panel.prompt = "Add"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [MacPolyDocument.sceneUTType, .folder]
        guard panel.runModal() == .OK else { return }
        shelf.add(panel.urls)
        chrome.openLibrary(.assets)
    }
}

/// An asset's picture with its name and project.
private struct AssetTile: View {
    /// Pictures seen lately, so that scrolling back does not blink.
    private static let pictures = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 300
        return cache
    }()
    let entry: AssetEntry
    let isHere: Bool
    let action: () -> Void
    @State private var image: NSImage?
    @State private var hovering = false

    /// A picture with a background of its own covers the tile. A cut-out stands whole in front of the dusk.
    private var fills: Bool { entry.target.kind == .world || image?.representations.first?.hasAlpha == false }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                // Over a space of its own, so that a picture wider than the tile cannot push it out.
                Color.clear.frame(height: 124).overlay {
                    if let image { Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: fills ? .fill : .fit) } else {
                        Image(systemName: entry.target.kind.symbol).font(.system(size: 22, weight: .light)).foregroundStyle(.tertiary)
                    }
                }
                .background { if image != nil { AssetDusk() } else { Color.primary.opacity(0.055) } }
                .overlay { Color.white.opacity(hovering ? 0.08 : 0) }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(hovering ? 0.22 : 0.07)) }
                Text(entry.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Text(isHere ? "This project" : AssetLibraries.isShipped(entry.url) ? "MacPoly" : entry.projectName).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .task(id: entry.picture?.sha256) {
            guard let picture = entry.picture else { return image = nil }
            if let ready = Self.pictures.object(forKey: picture.sha256 as NSString) { return image = ready }
            // Read and decoded away from the main thread, so that long libraries scroll smoothly.
            let isShipped = AssetLibraries.isShipped(entry.url) && entry.target.kind == .material
            let decoded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let data = picture.read(), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 384] as CFDictionary)
                return small.map { $0.hasBackground ? $0.withoutAlpha(widened: isShipped) : $0 }
            }.value
            guard !Task.isCancelled else { return }
            image = decoded.map(NSImage.init(tile:))
            if let image { Self.pictures.setObject(image, forKey: picture.sha256 as NSString) }
        }
    }

    private var help: String {
        [entry.name, entry.summary, entry.author.isEmpty ? "" : "By \(entry.author)", entry.tags.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

extension NSImage {
    /// At two pixels a point. The bitmap knows whether it has alpha, which an image made straight from a CGImage does not say.
    convenience init(tile picture: CGImage) {
        let bitmap = NSBitmapImageRep(cgImage: picture)
        bitmap.size = NSSize(width: picture.width / 2, height: picture.height / 2)
        self.init(size: bitmap.size)
        addRepresentation(bitmap)
    }
}

extension CGImage {
    /// True when all four corners are solid.
    var hasBackground: Bool {
        var pixel: [UInt8] = [0, 0, 0, 0]
        for (x, y) in [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)] {
            guard let corner = cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
                  let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            if pixel[3] < 255 { return false }
        }
        return true
    }

    /// The same picture as a solid one. `widened` carries a plain backdrop out to both sides, so that a wide tile shows
    /// the whole subject without cutting off its top and bottom.
    func withoutAlpha(widened: Bool) -> CGImage {
        let full = widened ? max(width, height * 9 / 4) : width, side = (full - width) / 2
        guard let context = CGContext(data: nil, width: full, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return self }
        if side > 0, let left = cropping(to: CGRect(x: 0, y: 0, width: 1, height: height)), let right = cropping(to: CGRect(x: width - 1, y: 0, width: 1, height: height)) {
            context.interpolationQuality = .none
            context.draw(left, in: CGRect(x: 0, y: 0, width: side + 1, height: height))
            context.draw(right, in: CGRect(x: side + width - 1, y: 0, width: full - side - width + 1, height: height))
        }
        context.draw(self, in: CGRect(x: side, y: 0, width: width, height: height))
        return context.makeImage() ?? self
    }
}

// MARK: - Marking something as an asset

/// What the asset sheet is open for.
struct AssetEditing: Identifiable {
    let target: AssetTarget
    var id: AssetTarget { target }
}

extension DocumentEditorState {
    var projectFile: URL? {
        NSDocumentController.shared.documents.compactMap { $0 as? MacPolyDocument }.first { $0.editorState === self }?.fileURL
    }

    func editAsset(_ target: AssetTarget) {
        guard !hasActivePreview else { return reportTransientError("Apply or cancel the open preview first.") }
        guard snapshot.assetName(target) != nil else { return }
        // A panel that is closing would take a sheet opened in the same moment with it.
        DispatchQueue.main.async { self.assetEditing = AssetEditing(target: target) }
    }

    /// Keeps the newest saved pose of the armature in hand, or its pose right now when none was saved.
    func addPoseAsset() {
        guard let id = rig.likelySkeleton(self) else { return reportTransientError("Add an armature and pose it first.") }
        if snapshot.skeletons[id]?.rigAuthoring?.poses.isEmpty ?? true {
            guard rig.isPosing(self) else { return reportTransientError("Start posing the armature first. Its pose can then go into the Library.") }
            rig.savePose("Pose 1", editor: self)
        }
        guard let pose = snapshot.skeletons[id]?.rigAuthoring?.poses.last else { return }
        editAsset(.pose(pose.id))
    }

    func addNodesAsset() {
        guard let graph = activeObject?.kind.meshData?.geometryGraph else { return reportTransientError("Select an object with geometry nodes first.") }
        editAsset(.nodes(graph.id))
    }

    /// Keeps a group of the selected object, first one that the library does not have yet.
    func addGroupAsset() {
        let groups = activeObject?.kind.meshData?.geometryGraph?.directGroups ?? []
        guard let group = groups.first(where: { snapshot.asset(.group($0.id)) == nil }) ?? groups.first else {
            return reportTransientError("Select an object whose geometry nodes have a group first. Add a Group in the inspector gives it one.")
        }
        editAsset(.group(group.id))
    }

    func unmarkAsset(_ target: AssetTarget) {
        let name = snapshot.assetName(target) ?? ""
        let isLast = target.kind == .group && snapshot.objects(usingGeometryGroup: .init(rawValue: target.id)).isEmpty
        do {
            guard commit(try AssetMark.remove([target], in: snapshot)) else { return }
            if isLast { statusBannerMessage = "No object used “\(name)”, so the group is gone from this project. Undo brings it back." }
        } catch { reportTransientError(error.localizedDescription) }
    }
}

/// The menu line that opens the sheet, for context menus.
struct AssetMenuButton: View {
    let editor: DocumentEditorState
    let target: AssetTarget

    var body: some View {
        Button(editor.snapshot.asset(target) == nil ? "Add to Library…" : "Edit in Library…") { editor.editAsset(target) }
            .disabled(editor.hasActivePreview || editor.snapshot.isReadOnly)
    }
}

struct AssetSheet: View {
    let editor: DocumentEditorState
    let target: AssetTarget
    @Environment(\.dismiss) private var dismiss
    @State private var mark: AssetMark
    @State private var tags: String
    @State private var picture: PolyCore.ImageResource?
    @State private var isDrawing = false
    @State private var failure: String?
    private let isNew: Bool

    init(editor: DocumentEditorState, target: AssetTarget) {
        self.editor = editor
        self.target = target
        let old = editor.snapshot.asset(target)
        isNew = old == nil
        _mark = State(initialValue: old ?? AssetMark(target: target, author: AssetShelf.shared.author))
        _tags = State(initialValue: old?.tags.joined(separator: ", ") ?? "")
        _picture = State(initialValue: old?.previewID.flatMap { editor.snapshot.images[$0] })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(isNew ? "Add to Library" : "Edit in Library").font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("“\(editor.snapshot.assetName(target) ?? "")” will be ready to use in all your projects once this one is saved.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    ZStack {
                        if let picture, let image = NSImage(data: picture.encodedBytes) { Image(nsImage: image).resizable().scaledToFit() }
                        if isDrawing { ProgressView().controlSize(.small) }
                    }
                    .frame(width: 132, height: 132)
                    .background { if picture != nil { AssetDusk() } else { Color.primary.opacity(0.055) } }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel(picture == nil ? "No picture" : "Picture of the asset")
                    Menu("Picture") {
                        Button("Draw Again") { draw() }
                        Button("Choose a File…", action: choosePicture)
                        if picture != nil { Button("Remove") { picture = nil } }
                    }
                    .fixedSize()
                }
                Form {
                    HStack(spacing: 4) {
                        TextField("Catalog", text: $mark.catalog, prompt: Text("Furniture/Chairs"))
                            .accessibilityLabel("Catalog").accessibilityIdentifier("macpoly.asset.catalog")
                        let known = AssetCatalog.catalogs(of: AssetShelf.shared.entries + AssetCatalog.assets(in: editor.snapshot, url: nil))
                        if !known.isEmpty {
                            Menu { ForEach(known, id: \.self) { path in Button(path) { mark.catalog = path } } } label: { Image(systemName: "chevron.down").accessibilityLabel("Existing Catalogs") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                    TextField("Tags", text: $tags, prompt: Text("wood, dining")).accessibilityLabel("Tags").accessibilityIdentifier("macpoly.asset.tags")
                    TextField("Author", text: $mark.author).accessibilityLabel("Author").accessibilityIdentifier("macpoly.asset.author")
                    TextField("Description", text: $mark.summary, axis: .vertical).lineLimit(2...4)
                        .accessibilityLabel("Description").accessibilityIdentifier("macpoly.asset.summary")
                }
                .textFieldStyle(.roundedBorder)
            }
            if let failure { Text(failure).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if !isNew {
                    Button("Take Out of the Library", role: .destructive) {
                        editor.unmarkAsset(target)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save", action: save).buttonStyle(.studioPrimary).keyboardShortcut(.defaultAction).disabled(isDrawing)
                    .accessibilityIdentifier("macpoly.asset.save")
            }
        }
        .padding(20).frame(width: 520)
        .onAppear { if isNew { draw() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.asset.sheet")
    }

    private func draw() {
        guard !isDrawing else { return }
        isDrawing = true
        failure = nil
        let scene = editor.snapshot, target = target
        Task {
            defer { isDrawing = false }
            do { picture = try await StudioThumbnails.shared.assetPicture(target, in: scene) } catch { failure = "No picture could be drawn. \(error.localizedDescription)" }
        }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                picture = try await Task.detached(priority: .userInitiated) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary)
                    else { throw LibraryError("This picture could not be read.") }
                    return try .assetPicture(image)
                }.value
                failure = nil
            } catch { failure = error.localizedDescription }
        }
    }

    private func save() {
        do {
            mark.tags = tags.split(separator: ",").map(String.init)
            mark.previewID = picture?.id
            let command = try AssetMark.set(mark, preview: picture, in: editor.snapshot)
            guard editor.commit(command) else { return }
            AssetShelf.shared.author = mark.author
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
